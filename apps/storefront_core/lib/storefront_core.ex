defmodule StorefrontCore do
  @moduledoc """
  The public storefront of one seller's home (ADR 2026-12-09 owned software,
  B1; decision 2026-12-09-storefront-core-purchase), as pure transitions.
  `StorefrontCore.Web` is the thin web layer a host mounts.

    * W1 `publish/5` shows a page only for a listing `ListingCore.admit/3`
      admits whose release lock is the one the shop sells
    * W2 `checkout/5` needs no account: any holder name, a fresh order id and
      a token the store keeps only as a digest
    * W3 a captured charge (`pay/3`, `reconcile/3`) is entitled at once, once
    * W4 `deliver/3` checks the order's token before anything else
    * W5 `withdraw/2` hides the page and cancels uncharged checkouts at once;
      the shop stops selling the release only when no charge is pending
    * W6 the delivered document (`StorefrontCore.Receipt`) verifies offline
      against `keys/1`

  Order ids, tokens and the date are the host's (randomness and the clock
  are not this module's). The model is
  `formal/quint/obligations/storefront_core_purchase.qnt`.
  """

  alias EntitlementCore.Shop
  alias PaymentPort.Checkout
  alias StorefrontCore.Receipt

  @enforce_keys [:shop, :adapter, :payments, :keys]
  defstruct @enforce_keys ++ [pages: %{}, hiding: MapSet.new(), orders: %{}]

  @type t :: %__MODULE__{}

  @spec new(Shop.t(), module(), term(), %{String.t() => binary()}) :: t()
  def new(%Shop{} = shop, adapter, payments, keys) when is_map(keys),
    do: %__MODULE__{shop: shop, adapter: adapter, payments: payments, keys: keys}

  @doc "The seller's published verification keys (W6)."
  @spec keys(t()) :: %{String.t() => binary()}
  def keys(%__MODULE__{keys: keys}), do: keys

  @doc "The shown pages, by release. Reading changes nothing."
  @spec catalogue(t()) :: [map()]
  def catalogue(%__MODULE__{pages: pages}),
    do: pages |> Map.values() |> Enum.sort_by(& &1.release)

  @doc """
  W1: shows `document`'s release at `price` (`%{amount, currency, bearer}`)
  when the shop sells it, no page for it exists, `ListingCore.admit/3`
  admits it for `manifest` and `host`, and its lock is the shop's.
  """
  @spec publish(t(), map(), map(), ListingCore.host(), map()) ::
          {:ok, t()} | {:error, :published | :unlisted | :refused | :lock | :price}
  def publish(%__MODULE__{} = store, document, manifest, host, price) do
    release = get_in(document, ["software", "release", "id"])

    cond do
      Map.has_key?(store.pages, release) or MapSet.member?(store.hiding, release) ->
        {:error, :published}

      not Map.has_key?(store.shop.locks, release) ->
        {:error, :unlisted}

      true ->
        with {:ok, admitted} <- admit(document, manifest, host),
             :ok <- same_lock(admitted, store.shop.locks[release]),
             {:ok, offer} <- offer(store, price) do
          page = %{
            release: release,
            name: admitted.listing["name"],
            summary: admitted.listing["summary"],
            stage: admitted.stage,
            unreviewed: admitted.unreviewed,
            lock: store.shop.locks[release],
            quote: offer
          }

          {:ok, %{store | pages: Map.put(store.pages, release, page)}}
        end
    end
  end

  @doc "W5: hides `release`'s page, cancels its uncharged checkouts, and withdraws it once nothing is pending."
  @spec withdraw(t(), String.t()) :: {t(), :withdrawn | :deferred | :none}
  def withdraw(%__MODULE__{} = store, release) do
    if Map.has_key?(store.pages, release) do
      orders =
        Map.new(store.orders, fn
          {id, %{release: ^release, checkout: %Checkout{status: :quoted}} = o} ->
            {id, %{o | cancelled: true}}

          other ->
            other
        end)

      store =
        settle(%{
          store
          | pages: Map.delete(store.pages, release),
            hiding: MapSet.put(store.hiding, release),
            orders: orders
        })

      {store, if(MapSet.member?(store.hiding, release), do: :deferred, else: :withdrawn)}
    else
      {store, :none}
    end
  end

  @doc "W2: starts order `id` for `holder` on `release`'s shown page, keeping a digest of `token`."
  @spec checkout(t(), String.t(), term(), String.t(), String.t()) ::
          {:ok, t()} | {:error, :taken | :hidden | :holder}
  def checkout(%__MODULE__{} = store, release, holder, id, token)
      when is_binary(id) and is_binary(token) do
    cond do
      Map.has_key?(store.orders, id) ->
        {:error, :taken}

      not Map.has_key?(store.pages, release) ->
        {:error, :hidden}

      not holder?(holder) ->
        {:error, :holder}

      true ->
        page = store.pages[release]
        checkout = Checkout.new(id, store.shop.seller, holder, release, page.quote)
        order = %{release: release, checkout: checkout, token: digest(token), cancelled: false}
        {:ok, %{store | orders: Map.put(store.orders, id, order)}}
    end
  end

  @doc "W3: charges a live quoted order through the seller's adapter; a capture is entitled at once."
  @spec pay(t(), String.t(), Date.t()) ::
          {t(), :captured | :pending | :declined | :mismatch | :none}
  def pay(%__MODULE__{} = store, id, today) do
    case store.orders[id] do
      %{cancelled: false, checkout: %Checkout{status: :quoted} = c} ->
        {c, payments, event} = Checkout.pay(c, store.adapter, store.payments)
        store = %{store | payments: payments}
        record(store, id, c, event, today)

      _ ->
        {store, :none}
    end
  end

  @doc "W3, W5: looks up a pending order's charge; a capture is entitled at once."
  @spec reconcile(t(), String.t(), Date.t()) ::
          {t(), :captured | :pending | :declined | :mismatch | :none}
  def reconcile(%__MODULE__{} = store, id, today) do
    case store.orders[id] do
      %{checkout: %Checkout{status: :pending} = c} ->
        {c, payments, event} = Checkout.reconcile(c, store.adapter, store.payments)
        event = if event == :paid, do: :captured, else: event
        {store, event} = record(%{store | payments: payments}, id, c, event, today)
        {settle(store), event}

      _ ->
        {store, :none}
    end
  end

  @doc "W4, W6: the order's entitlement as a portable document, for its own token only."
  @spec deliver(t(), String.t(), String.t()) :: {:ok, map()} | {:error, :token | :unready}
  def deliver(%__MODULE__{} = store, id, token) when is_binary(token) do
    cond do
      not authorized?(store, id, token) -> {:error, :token}
      store.orders[id].checkout.entitlement == nil -> {:error, :unready}
      true -> {:ok, Receipt.encode(store.orders[id].checkout.entitlement)}
    end
  end

  @doc "Whether `token` is order `id`'s own."
  @spec authorized?(t(), String.t(), String.t()) :: boolean()
  def authorized?(%__MODULE__{} = store, id, token) when is_binary(token) do
    case store.orders[id] do
      nil -> false
      order -> authorized?(order, token)
    end
  end

  defp authorized?(%{token: digest}, token), do: :crypto.hash_equals(digest, digest(token))

  # W3: a paid checkout is entitled at once. Only a shop that stopped selling
  # the release refuses, and W5 keeps it selling while a charge is pending.
  defp record(store, id, %Checkout{status: :paid} = c, event, today) do
    case Checkout.entitle(c, store.shop, today) do
      {:ok, c, shop, _e} -> {put_in(%{store | shop: shop}.orders[id].checkout, c), event}
      {:error, _} -> {put_in(store.orders[id].checkout, c), event}
    end
  end

  defp record(store, id, c, event, _today), do: {put_in(store.orders[id].checkout, c), event}

  # W5: a hidden release leaves the shop once no charge for it is pending.
  defp settle(store) do
    done =
      Enum.reject(store.hiding, fn release ->
        Enum.any?(store.orders, fn {_, o} ->
          o.release == release and o.checkout.status == :pending
        end)
      end)

    shop = Enum.reduce(done, store.shop, &elem(Shop.withdraw(&2, &1), 0))
    %{store | shop: shop, hiding: MapSet.difference(store.hiding, MapSet.new(done))}
  end

  defp admit(document, manifest, host) do
    case ListingCore.admit(document, manifest, host) do
      {:ok, admitted} -> {:ok, admitted}
      {:error, _} -> {:error, :refused}
    end
  end

  defp same_lock(admitted, lock),
    do: if(admitted.release["manifest_sha256"] == lock, do: :ok, else: {:error, :lock})

  defp offer(store, %{amount: amount, currency: currency, bearer: bearer}) do
    case PaymentPort.quote(store.adapter, store.payments, amount, currency, bearer) do
      {:ok, offer} -> {:ok, offer}
      {:error, _} -> {:error, :price}
    end
  end

  defp offer(_store, _price), do: {:error, :price}

  defp holder?(h),
    do:
      is_binary(h) and byte_size(h) in 1..200 and String.valid?(h) and
        not String.match?(h, ~r/[[:cntrl:]]/u)

  defp digest(token), do: :crypto.hash(:sha256, token)
end
