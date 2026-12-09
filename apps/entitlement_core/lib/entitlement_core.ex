defmodule EntitlementCore do
  @moduledoc """
  Entitlement without a shared ledger (docs/architecture/2026-12-09-entitlement-core-delivery.md).

  A sale is recorded in the seller's `EntitlementCore.Shop`; its buyer gets a
  signed `EntitlementCore.Entitlement` to the exact release, which `verify/4`
  checks offline (S3), and an `EntitlementCore.Owner` keeps what it installed
  for good (S4). `reconcile/2` compares the two ledgers by entitlement id.
  """

  alias EntitlementCore.{Entitlement, Owner, Shop}
  alias LicenceCore.Canonical

  @type reason :: :malformed | :forged | :tampered | :wrong_holder | :lock_mismatch

  @doc """
  `:ok` when `entitlement` was signed by a key in `keys` (E3), is unaltered,
  names `holder` (E2) and `lock` (E5). Otherwise the first failing reason, in
  that order. A pure function: no network, clock, seller or membership.
  """
  @spec verify(term(), String.t(), String.t(), %{String.t() => binary()}) ::
          :ok | {:error, reason()}
  def verify(entitlement, holder, lock, keys) when is_map(keys) do
    cond do
      not Entitlement.well_formed?(entitlement) -> {:error, :malformed}
      not Map.has_key?(keys, entitlement.key_id) -> {:error, :forged}
      not signed?(entitlement, keys) -> {:error, :tampered}
      entitlement.holder != holder -> {:error, :wrong_holder}
      entitlement.lock != lock -> {:error, :lock_mismatch}
      true -> :ok
    end
  end

  @doc """
  The seller's sales to `owner`'s holder against what `owner` holds from
  that seller, by id
  (E7): `matched`, `unreceived` (sold, not yet held) and `unknown` (held, not
  sold). With unforgeable signatures `unknown` is always empty.
  """
  @spec reconcile(Shop.t(), Owner.t()) :: %{
          matched: MapSet.t(String.t()),
          unreceived: MapSet.t(String.t()),
          unknown: MapSet.t(String.t())
        }
  def reconcile(%Shop{} = shop, %Owner{} = owner) do
    sold =
      for {id, %{holder: h}} <- Shop.sales(shop), h == owner.holder, into: MapSet.new(), do: id

    held = Owner.held(owner, shop.seller)

    %{
      matched: MapSet.intersection(sold, held),
      unreceived: MapSet.difference(sold, held),
      unknown: MapSet.difference(held, sold)
    }
  end

  defp signed?(entitlement, keys),
    do:
      Canonical.signed_by?(
        Entitlement.payload(entitlement),
        entitlement.signature,
        keys[entitlement.key_id]
      )
end
