defmodule BizKit.UI.Quantity do
  @moduledoc """
  Exact, reduced rational presentation quantities with a trusted unit allowlist.
  No implicit rounding, unit conversion, or change to existing domain wires.
  """
  alias BizKit.UI.Value

  def decode(%{"numerator" => a, "denominator" => b, "unit" => unit} = wire, units)
      when map_size(wire) == 3 and is_list(units) and is_binary(unit) do
    with true <- unit != "" and Enum.all?(units, &(is_binary(&1) and &1 != "")) and unit in units,
         {:ok, n} <- Value.decode_integer(a),
         {:ok, d} <- Value.decode_integer(b),
         true <- d > 0 and Integer.gcd(abs(n), d) == 1 do
      {:ok, {n, d, unit}}
    else
      _ -> {:error, :invalid_quantity}
    end
  end
  def decode(_, _), do: {:error, :invalid_quantity}

  def encode({n, d, unit}, units) when is_integer(n) and is_integer(d) do
    with {:ok, a} <- Value.encode_integer(n),
         {:ok, b} <- Value.encode_integer(d),
         wire = %{"numerator" => a, "denominator" => b, "unit" => unit},
         {:ok, _} <- decode(wire, units) do
      {:ok, wire}
    else
      _ -> {:error, :invalid_quantity}
    end
  end
  def encode(_, _), do: {:error, :invalid_quantity}

  def integer_wire(wire, unit, lo, hi) do
    with {:ok, {n, 1, ^unit}} <- decode(wire, [unit]),
         {:ok, s} <- Value.encode_integer(n),
         {:ok, result} <- Value.safe_wire_integer(s, lo, hi) do
      {:ok, result}
    else
      _ -> {:error, :not_exact_integer_wire}
    end
  end
end
