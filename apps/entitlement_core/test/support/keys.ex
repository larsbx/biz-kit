defmodule EntitlementCore.Test.Keys do
  @moduledoc false
  # Test-only key custody: a host's signer is not part of entitlement_core.

  alias EntitlementCore.Entitlement

  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  def signer(%{private: private}),
    do: fn payload -> :crypto.sign(:eddsa, :none, payload, [private, :ed25519]) end

  @doc "An entitlement for seller acme, issued today, signed by `pair` under `key_id`."
  def entitlement(id, holder, release, lock, key_id, pair) do
    Entitlement.sign(
      %Entitlement{
        id: id,
        holder: holder,
        seller: "acme",
        release: release,
        lock: lock,
        issued_on: ~D[2026-12-09],
        key_id: key_id,
        signature: <<>>
      },
      signer(pair)
    )
  end
end
