ExUnit.start()

# Same isolated locale startup as CommerceCore's own test helper.
Application.put_env(:localize, :otp_app, :localize)
{:ok, _apps} = Application.ensure_all_started(:localize)

defmodule BizKit.UI.ValueTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.{CommercePilot, Value}
  @wire %{"schema" => "bizkit.catalog.product.v1", "merchant" => "m",
    "expected_version" => 0, "id" => "p", "sku" => "s", "visibility" => "hidden",
    "prices" => [%{"currency" => "USD", "minor_units" => 123}],
    "variants" => [], "tax_context" => "tax"}
  @trusted %{merchant: "m", allow_publish: false}

  test "exact canonical integer codec and safe wire boundary" do
    for n <- [0, -1, 1, 9_007_199_254_740_991, 9_007_199_254_740_992, -10 ** 40] do
      assert {:ok, s} = Value.encode_integer(n)
      assert {:ok, ^n} = Value.decode_integer(s)
    end
    for s <- ["-0", "+1", "01", "1.0", "1e2", " 1", "1\n", 1, 1.0, String.duplicate("9", 257)] do
      assert {:error, _} = Value.decode_integer(s)
    end
    assert {:ok, 9_007_199_254_740_991} = Value.safe_wire_integer("9007199254740991", 0, 10 ** 30)
    assert {:error, _} = Value.safe_wire_integer("9007199254740992", 0, 10 ** 30)
  end

  test "presence is independent of nullable values and object keys are closed" do
    s = {:object, %{"required" => {:nullable, {:text, 1, 8}}}, %{"optional" => {:text, 1, 8}}}
    assert Value.valid?(s, %{"required" => nil})
    refute Value.valid?(s, %{})
    refute Value.valid?(s, %{"required" => nil, "optional" => nil})
    refute Value.valid?(s, %{"required" => nil, "extra" => 1})
    assert Value.valid?(s, %{"required" => "a", "optional" => "b"})
  end

  test "invalid schemas cannot hide behind absent, empty or null values" do
    refute Value.valid?({:nullable, :unknown}, nil)
    refute Value.valid?({:list, :unknown, 0, 1}, [])
    refute Value.valid?({:object, %{}, %{"x" => :unknown}}, %{})
    refute Value.valid?({:object, %{}, %{bad: :decimal_integer}}, %{})
    refute Value.valid?({:enum, ["a", "a"]}, "a")
  end

  test "catalog decoder and recursive shape agree on valid and invalid inputs" do
    assert CommercePilot.shape?(@wire)
    assert CommercePilot.preview(@wire, @trusted) == CommerceCore.CatalogWire.decode(@wire, @trusted)
    assert {:ok, _} = CommercePilot.preview(@wire, @trusted)
    price = fn n -> %{"currency" => "USD", "minor_units" => n} end
    bad = Enum.map(Map.keys(@wire), &Map.delete(@wire, &1)) ++ [
      Map.put(@wire, "unknown", true),
      %{@wire | "prices" => [price.(0)]},
      %{@wire | "prices" => [price.(1.0)]},
      %{@wire | "prices" => [price.(9_007_199_254_740_992)]},
      %{@wire | "prices" => [price.(1), price.(2)]},
      %{@wire | "prices" => [%{"currency" => "XYZ", "minor_units" => 1}]},
      %{@wire | "variants" => [%{"id" => "v", "sku" => "s", "prices" => [price.(1)], "extra" => 1}]}
    ]
    for wire <- bad do
      refute CommercePilot.shape?(wire)
      assert {:error, _} = CommerceCore.CatalogWire.decode(wire, @trusted)
      assert {:error, _} = CommercePilot.preview(wire, @trusted)
    end
    nested = %{@wire | "variants" => [%{"id" => "v", "sku" => "s", "prices" => [price.(2)]}]}
    assert CommercePilot.shape?(nested)
    assert {:ok, _} = CommercePilot.preview(nested, @trusted)
  end

  test "shape is not publication or merchant authority" do
    published = %{@wire | "visibility" => "published"}
    assert CommercePilot.shape?(published)
    assert {:error, :publication_not_authorized} = CommercePilot.preview(published, @trusted)
    assert {:ok, _} = CommercePilot.preview(published, %{merchant: "m", allow_publish: true})
    assert {:error, :wrong_merchant} = CommercePilot.preview(@wire, %{merchant: "other", allow_publish: true})
  end
end
