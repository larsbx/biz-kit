ExUnit.start()
defmodule BizKit.UI.GenerationCanonicalTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.{GenerationCanonical, GenerationCustody}

  test "actual canonical NIF preserves key types, tuple/list, raw bytes and map order" do
    hash = &GenerationCanonical.hash!/1
    assert hash.(Map.new([{:a, 1}, {"b", <<0, 255>>}])) ==
      hash.(Map.new([{"b", <<0, 255>>}, {:a, 1}]))
    for {a, b} <- [{:a, "a"}, {%{a: 1}, %{"a" => 1}}, {{1, 2}, [1, 2]},
                  {true, "true"}, {nil, "nil"}, {1, "1"}] do
      refute hash.(a) == hash.(b)
    end
    assert {:ok, value} = GenerationCanonical.normalize(%{:a => 1, "a" => 2})
    assert {:ok, bytes} = CoopSubstrate.Canonical.encode(value)
    assert {:ok, ^value} = CoopSubstrate.Canonical.decode(bytes)
    assert hash.(%{:a => 1, "a" => 2}) == :crypto.hash(:sha256, bytes)
  end

  test "unsupported terms and out of range integers refuse" do
    for term <- [1.0, self(), fn -> :ok end, %{1 => "x"}, ~D[2026-11-28], 9_223_372_036_854_775_808] do
      assert {:error, _} = GenerationCanonical.normalize(term)
      assert_raise ArgumentError, fn -> GenerationCanonical.hash!(term) end
    end
  end

  test "custody verifies actual bytes on each scoped read, not receipt existence" do
    bytes = "opaque"
    digest = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
    scope = {"c", "t", "p"}
    reader = fn
      "operator", ^scope, "receipt" -> {:ok, bytes}
      _, _, _ -> {:error, :no_grant}
    end
    assert {:ok, ^bytes} = GenerationCustody.read_verified(reader, "operator", scope, "receipt", digest)
    for {p, s, r} <- [{"agent", scope, "receipt"}, {"operator", {"c", "t", "other"}, "receipt"},
                       {"operator", scope, "missing"}] do
      assert {:error, :generation_custody_unavailable} = GenerationCustody.read_verified(reader, p, s, r, digest)
    end
    assert {:error, :generation_custody_unavailable} =
      GenerationCustody.read_verified(fn _, _, _ -> {:ok, bytes <> "tampered"} end, "operator", scope, "receipt", digest)
    assert {:error, :generation_custody_unavailable} =
      GenerationCustody.read_verified(fn _, _, _ -> raise "unavailable" end, "operator", scope, "receipt", digest)
  end
end
