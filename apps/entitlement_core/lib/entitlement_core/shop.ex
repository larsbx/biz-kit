defmodule EntitlementCore.Shop do
  @moduledoc """
  A seller's side of a sale, as pure transitions: its listed releases and
  their locks, and its ledger of sales by entitlement id. Selling records the
  sale and issues the signed entitlement (E1); withdrawing a release stops
  its sale and touches nothing already sold (E6).
  """

  alias EntitlementCore.Entitlement

  @enforce_keys [:seller, :locks, :key_id, :signer]
  defstruct seller: nil, locks: %{}, key_id: nil, signer: nil, sales: %{}

  @type sale :: %{holder: String.t(), release: String.t()}
  @type t :: %__MODULE__{
          seller: String.t(),
          locks: %{String.t() => String.t()},
          key_id: String.t(),
          signer: (binary() -> binary()),
          sales: %{String.t() => sale()}
        }

  @doc "A shop listing `locks` (release to lock), signing with `signer` under `key_id`."
  @spec new(String.t(), %{String.t() => String.t()}, String.t(), (binary() -> binary())) :: t()
  def new(seller, locks, key_id, signer)
      when is_binary(seller) and is_map(locks) and is_binary(key_id) and is_function(signer, 1),
      do: %__MODULE__{seller: seller, locks: locks, key_id: key_id, signer: signer}

  @doc "Sells `release` to `holder` under the fresh `id` (E1); a refusal changes nothing."
  @spec sell(t(), String.t(), String.t(), String.t(), Date.t()) ::
          {:ok, t(), Entitlement.t()} | {:error, :duplicate | :unlisted, t()}
  def sell(%__MODULE__{} = shop, id, holder, release, %Date{} = today) do
    cond do
      Map.has_key?(shop.sales, id) ->
        {:error, :duplicate, shop}

      not Map.has_key?(shop.locks, release) ->
        {:error, :unlisted, shop}

      true ->
        entitlement =
          Entitlement.sign(
            %Entitlement{
              id: id,
              holder: holder,
              seller: shop.seller,
              release: release,
              lock: shop.locks[release],
              issued_on: today,
              key_id: shop.key_id,
              signature: <<>>
            },
            shop.signer
          )

        {:ok, put_in(shop.sales[id], %{holder: holder, release: release}), entitlement}
    end
  end

  @doc "Stops selling `release`, and whether it was listed. Sales stand (E6)."
  @spec withdraw(t(), String.t()) :: {t(), boolean()}
  def withdraw(%__MODULE__{} = shop, release),
    do: {%{shop | locks: Map.delete(shop.locks, release)}, Map.has_key?(shop.locks, release)}

  @spec sales(t()) :: %{String.t() => sale()}
  def sales(%__MODULE__{sales: sales}), do: sales

  @spec listed(t()) :: MapSet.t(String.t())
  def listed(%__MODULE__{locks: locks}), do: locks |> Map.keys() |> MapSet.new()
end
