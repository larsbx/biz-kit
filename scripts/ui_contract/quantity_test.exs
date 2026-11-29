ExUnit.start()
defmodule BizKit.UI.QuantityTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.Quantity

  test "canonical signed reduced quantities round trip without floating point" do
    for q <- [{0, 1, "kg"}, {-3, 2, "kg"}, {9007199254740993, 7, "kg"}, {1, 1, "each"}] do
      # 9007199254740993 is divisible by 3, not 7.
      assert {:ok, wire} = Quantity.encode(q, ["kg", "each"])
      assert {:ok, ^q} = Quantity.decode(wire, ["kg", "each"])
    end
  end

  test "refuse noncanonical values and unit substitution" do
    w = %{"numerator" => "1", "denominator" => "2", "unit" => "kg"}
    for bad <- [%{w | "numerator" => "01"}, %{w | "numerator" => 1.0},
                %{w | "denominator" => "0"}, %{w | "denominator" => "-2"},
                %{w | "numerator" => "2"}, %{w | "unit" => "lb"}, Map.put(w, "extra", 1)] do
      assert {:error, _} = Quantity.decode(bad, ["kg"])
    end
    assert {:error, _} = Quantity.integer_wire(w, "kg", 0, 100)
    assert {:ok, 1} = Quantity.integer_wire(%{w | "denominator" => "1"}, "kg", 0, 100)
    assert {:error, _} = Quantity.integer_wire(%{w | "denominator" => "1"}, "lb", 0, 100)
    assert {:error, _} = Quantity.integer_wire(%{w | "numerator" => "9007199254740993", "denominator" => "1"}, "kg", 0, 10 ** 30)
  end
end
