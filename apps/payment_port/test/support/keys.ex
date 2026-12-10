defmodule PaymentPort.Test.Keys do
  @moduledoc false
  # Test-only key custody and a seller's shop: a host's signer is not part
  # of payment_port.

  alias EntitlementCore.Shop

  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  def signer(%{private: private}),
    do: fn payload -> :crypto.sign(:eddsa, :none, payload, [private, :ed25519]) end

  def shop(pair \\ keypair()),
    do: Shop.new("acme", %{"school" => String.duplicate("a", 64)}, "acme-1", signer(pair))
end
