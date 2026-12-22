defmodule StorefrontHost.Marketplace do
  @moduledoc """
  A selling home as its host composes it: the seller's membership and
  listings (`MembershipCore.Seller`) with its public storefront
  (`StorefrontCore`) and its standalone packaging (`PackageCore`). Formal
  obligation `storefront_host.marketplace`
  (formal/quint/obligations/storefront_host_marketplace.qnt):

    H1 publishing and packaging need an active membership (M2, P1); a
       listing the storefront refuses is not recorded as published
    H2 a lapse withdraws listings from the seller and the storefront
       together, and nothing earlier, so the storefront's shown pages always
       equal the seller's published listings (M2)
    H3 nothing here removes a sale, an entitlement or an install (S4)

  The membership is the only place that decides H1: `publish/6` asks the
  seller, and `package/6` asks `MembershipCore.admit/3` for `:publish`.
  """

  alias MembershipCore.{Membership, Seller}

  @enforce_keys [:store, :seller]
  defstruct @enforce_keys

  @type t :: %__MODULE__{store: StorefrontCore.t(), seller: Seller.t()}

  @spec new(StorefrontCore.t(), Membership.t()) :: t()
  def new(%StorefrontCore{} = store, %Membership{} = membership),
    do: %__MODULE__{store: store, seller: Seller.new(membership)}

  @doc """
  H1: publishes a listing if the seller is active and the storefront admits
  it; otherwise nothing changes.
  """
  @spec publish(t(), map(), map(), ListingCore.host(), map(), Date.t()) ::
          {:ok, t()} | {:error, :not_active | term()}
  def publish(%__MODULE__{} = m, document, manifest, host, price, %Date{} = today) do
    release = get_in(document, ["software", "release", "id"])

    with {:ok, seller} <- Seller.publish(m.seller, release, today) |> two(),
         {:ok, store} <- StorefrontCore.publish(m.store, document, manifest, host, price) do
      {:ok, %{m | store: store, seller: seller}}
    else
      {:error, reason, _seller} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "H2: withdraws every listing of a lapsed seller from both sides; returns their ids."
  @spec sweep(t(), Date.t()) :: {t(), [String.t()]}
  def sweep(%__MODULE__{} = m, %Date{} = today) do
    {seller, gone} = Seller.sweep(m.seller, today)
    store = Enum.reduce(gone, m.store, &elem(StorefrontCore.withdraw(&2, &1), 0))
    {%{m | store: store, seller: seller}, gone}
  end

  @doc "Takes the membership the cooperative now grants the seller (`Seller.adopt/2`)."
  @spec adopt(t(), MembershipCore.Membership.t()) :: t()
  def adopt(%__MODULE__{} = m, membership), do: %{m | seller: Seller.adopt(m.seller, membership)}

  @doc """
  A purchase of `release` by `holder` as order `id`: checkout, payment and
  delivery, recorded as the seller's sale. Returns the portable entitlement,
  or nil when the order was not entitled.
  """
  @spec buy(t(), String.t(), String.t(), String.t(), String.t(), Date.t()) :: {t(), map() | nil}
  def buy(%__MODULE__{} = m, release, holder, id, token, %Date{} = today) do
    with {:ok, store} <- StorefrontCore.checkout(m.store, release, holder, id, token),
         {store, :captured} <- StorefrontCore.pay(store, id, today),
         {:ok, doc} <- StorefrontCore.deliver(store, id, token),
         {:ok, seller} <- Seller.sell(m.seller, release) |> two() do
      {%{m | store: store, seller: seller}, doc}
    else
      _ -> {m, nil}
    end
  end

  @doc "H1: a standalone package of `release`, built only while the seller is active."
  @spec package(t(), map(), map(), [map()], map(), Date.t()) ::
          {:ok, PackageCore.Package.t()} | {:error, PackageCore.build_error()}
  def package(%__MODULE__{} = m, release, manifest, pins, available, %Date{} = today),
    do:
      PackageCore.build(
        release,
        manifest,
        pins,
        available,
        MembershipCore.admit({:network, :publish}, m.seller.membership, today)
      )

  defp two({:ok, x}), do: {:ok, x}
  defp two({:error, reason, x}), do: {:error, reason, x}
end
