defmodule BizKit.UI.Value do
  @moduledoc """
  Offline, closed, recursive value validation. No wire coercion or authority.
  Optional presence belongs to object fields, not to nullability.
  """
  @max_safe 9_007_199_254_740_991
  def max_safe, do: @max_safe

  def valid?(schema, value), do: schema?(schema, 0) and check(schema, value, 0)

  defp schema?(_, d) when d > 16, do: false
  defp schema?({:literal, s}, _), do: is_binary(s)
  defp schema?({:text, lo, hi}, _), do: is_integer(lo) and is_integer(hi) and lo >= 0 and hi >= lo
  defp schema?({:integer, lo, hi}, _), do: is_integer(lo) and is_integer(hi) and lo <= hi
  defp schema?({:enum, choices}, _) when is_list(choices),
    do: choices != [] and Enum.all?(choices, &is_binary/1) and length(choices) == length(Enum.uniq(choices))
  defp schema?(:decimal_integer, _), do: true
  defp schema?({:nullable, s}, d), do: schema?(s, d + 1)
  defp schema?({:list, s, lo, hi}, d),
    do: is_integer(lo) and is_integer(hi) and lo >= 0 and hi >= lo and schema?(s, d + 1)
  defp schema?({:object, req, opt}, d) when is_map(req) and is_map(opt) do
    MapSet.disjoint?(MapSet.new(Map.keys(req)), MapSet.new(Map.keys(opt))) and
      Enum.all?(Map.merge(req, opt), fn {key, s} ->
        is_binary(key) and key != "" and schema?(s, d + 1)
      end)
  end
  defp schema?(_, _), do: false

  defp check(_, _, depth) when depth > 16, do: false
  defp check({:literal, expected}, value, _), do: is_binary(expected) and value === expected
  defp check({:text, lo, hi}, value, _) when is_integer(lo) and is_integer(hi) and lo >= 0 and hi >= lo,
    do: is_binary(value) and byte_size(value) in lo..hi
  defp check({:enum, choices}, value, _) when is_list(choices),
    do: is_binary(value) and Enum.all?(choices, &is_binary/1) and value in choices
  defp check({:integer, lo, hi}, value, _) when is_integer(lo) and is_integer(hi),
    do: lo <= hi and is_integer(value) and value >= lo and value <= hi
  defp check(:decimal_integer, value, _), do: match?({:ok, _}, decode_integer(value))
  defp check({:nullable, _}, nil, _), do: true
  defp check({:nullable, schema}, value, d), do: check(schema, value, d + 1)
  defp check({:list, schema, lo, hi}, value, d) when is_integer(lo) and is_integer(hi) and lo >= 0 and hi >= lo,
    do: is_list(value) and length(value) in lo..hi and Enum.all?(value, &check(schema, &1, d + 1))
  defp check({:object, required, optional}, value, d)
       when is_map(required) and is_map(optional) and is_map(value) do
    req = MapSet.new(Map.keys(required))
    opt = MapSet.new(Map.keys(optional))
    keys = MapSet.new(Map.keys(value))
    MapSet.disjoint?(req, opt) and MapSet.subset?(req, keys) and
      MapSet.subset?(keys, MapSet.union(req, opt)) and
      Enum.all?(value, fn {key, v} ->
        is_binary(key) and check(Map.fetch!(Map.merge(required, optional), key), v, d + 1)
      end)
  end
  defp check(_, _, _), do: false

  # Explicit decimal-string presentation codec, not a replacement for existing
  # JSON integer wire contracts. Canonical signed decimal, bounded input size.
  def decode_integer(s) when is_binary(s) and byte_size(s) in 1..256 do
    if Regex.match?(~r/\A(?:0|-?[1-9][0-9]*)\z/, s),
      do: {:ok, String.to_integer(s)}, else: {:error, :invalid_integer}
  end
  def decode_integer(_), do: {:error, :invalid_integer}

  def encode_integer(n) when is_integer(n) do
    s = Integer.to_string(n)
    if byte_size(s) <= 256, do: {:ok, s}, else: {:error, :integer_too_large}
  end
  def encode_integer(_), do: {:error, :invalid_integer}

  def safe_wire_integer(s, lo, hi) when is_integer(lo) and is_integer(hi) do
    with {:ok, n} <- decode_integer(s),
         true <- valid?({:integer, max(lo, -@max_safe), min(hi, @max_safe)}, n) do
      {:ok, n}
    else
      _ -> {:error, :unsafe_wire_integer}
    end
  end
  def safe_wire_integer(_, _, _), do: {:error, :unsafe_wire_integer}
end
