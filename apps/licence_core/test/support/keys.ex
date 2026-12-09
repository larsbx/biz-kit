defmodule LicenceCore.Test.Keys do
  @moduledoc false
  # Test-only signing: the vendor's issuing tool is not part of licence_core.

  alias LicenceCore.{Certificate, RevocationList}

  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  def certificate(fields, key_id, %{private: private}) do
    cert = struct!(Certificate, Map.merge(fields, %{key_id: key_id, signature: <<>>}))
    %{cert | signature: sign(Certificate.payload(cert), private)}
  end

  def revocation_list(ids, key_id, %{private: private}) do
    list = %RevocationList{ids: ids, issued_on: ~D[2026-12-09], key_id: key_id, signature: <<>>}
    %{list | signature: sign(RevocationList.payload(list), private)}
  end

  defp sign(payload, private), do: :crypto.sign(:eddsa, :none, payload, [private, :ed25519])
end
