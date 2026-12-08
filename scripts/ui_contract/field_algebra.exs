defmodule BizKit.UI.FieldAlgebra do
  @moduledoc """
  Compare a proposed field mapping with independent, trusted source and policy
  rows. No parsing, authorization, or effects. Maps provide unique field names.
  """

  @types [:string, :int, :hash, :pubkey, :bool, :bytes, :any, :positive_int]
  @modes [:context, :input, :internal]

  def check(fields, rules) when is_map(fields) and is_map(rules) do
    valid?(fields) and valid?(rules) and rows(fields) === rows(rules)
  end

  def check(_, _), do: false

  defp valid?(fields) do
    Enum.all?(fields, fn
      {name, %{type: type, required: required, mode: mode} = row} ->
        is_binary(name) and name != "" and map_size(row) == 3 and
          type in @types and is_boolean(required) and mode in @modes and
          (not required or mode != :internal)
      _ -> false
    end)
  end

  def rows(fields) do
    fields
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {name, f} -> {name, f.type, f.required, f.mode} end)
  end
end
