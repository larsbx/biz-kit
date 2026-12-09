defmodule LicenceCore.CanonicalTest do
  # ADR 0004 D3: licence_core signs and verifies only its own "biz-kit." domain,
  # never bytes in Hawala's signing domain, whatever the key.
  use ExUnit.Case, async: true

  alias LicenceCore.Canonical

  defp signed(payload) do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    {:crypto.sign(:eddsa, :none, payload, [private, :ed25519]), public}
  end

  test "a payload in the biz-kit domain verifies" do
    payload = Canonical.encode("biz-kit.licence.v1", ["a"])
    {signature, public} = signed(payload)
    assert Canonical.signed_by?(payload, signature, public)
  end

  test "a genuinely signed payload outside the domain never verifies" do
    for payload <- ["hawala", "hawala-identity-core/v1\0", "biz-kit", "", "x.biz-kit.licence"] do
      {signature, public} = signed(payload)
      refute Canonical.signed_by?(payload, signature, public)
    end
  end

  test "the encoding is the one formal/lean/BizKitLicenceCoreEncoding.lean proves injective" do
    # BizKitLicenceCoreEncoding.vector: the tag, then each field after its
    # 32-bit big-endian byte size.
    assert Canonical.encode("biz-kit.t", ["a", ""]) ==
             "biz-kit.t" <> <<0, 0, 0, 1, ?a>> <> <<0, 0, 0, 0>>
  end

  test "encoding refuses a tag outside the domain" do
    for tag <- ["hawala.licence.v1", "licence.v1", ""] do
      assert_raise FunctionClauseError, fn -> Canonical.encode(tag, []) end
    end
  end
end
