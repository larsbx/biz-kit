ExUnit.start()

defmodule BizKit.UI.InventoryPilotTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.{FieldAlgebra, InventoryPilot}

  @scope %{"merchant" => "m", "item" => "i", "unit" => "kg"}
  @wire Map.merge(@scope, %{"schema" => "bizkit.inventory.command.v1", "op" => "receive",
                           "id" => "event", "expected_version" => 0,
                           "location" => "warehouse", "quantity" => 1})

  test "actual wire receive shape matches every descriptor field" do
    d = InventoryPilot.descriptor()
    assert InventoryPilot.validate(d)
    assert Map.keys(d.fields) |> Enum.sort() == Map.keys(@wire) |> Enum.sort()
    assert {:ok, %{op: :receive, quantity: 1}} = InventoryCore.Wire.decode(@wire, @scope)
    for key <- Map.keys(d.fields) do
      assert {:error, _} = InventoryCore.Wire.decode(Map.delete(@wire, key), @scope)
    end
    assert {:error, _} = InventoryCore.Wire.decode(Map.put(@wire, "extra", 1), @scope)
  end

  test "exact numeric boundary and authenticated scope remain decoder obligations" do
    for quantity <- [0, -1, 1.5, "1", 9_007_199_254_740_992] do
      assert {:error, _} = InventoryCore.Wire.decode(%{@wire | "quantity" => quantity}, @scope)
    end
    assert {:ok, _} = InventoryCore.Wire.decode(%{@wire | "quantity" => 9_007_199_254_740_991}, @scope)
    assert {:error, :wrong_inventory_scope} =
      InventoryCore.Wire.decode(%{@wire | "merchant" => "other"}, @scope)
  end

  test "field mapping refuses tampering, including string context injection" do
    d = InventoryPilot.descriptor()
    for key <- ~w(merchant item unit id expected_version schema op) do
      refute InventoryPilot.validate(put_in(d, [:fields, key, :mode], :input))
    end
    refute InventoryPilot.validate(put_in(d, [:fields, "quantity", :type], :int))
    refute InventoryPilot.validate(%{d | effect: :write})
    refute InventoryPilot.validate(%{d | fields: Map.delete(d.fields, "unit")})
    refute FieldAlgebra.check(%{"a" => %{type: :int, required: true, mode: :internal}},
                              %{"a" => %{type: :int, required: true, mode: :internal}})
  end
end
