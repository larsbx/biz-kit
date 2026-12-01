defmodule BizKit.UI.GenerationCanonical do
  @moduledoc """
  Versioned, domain-separated embedding of the bounded internal generation
  term model into CoopEventCanonicalV1. Not a generic external term decoder.
  No atoms are created from input; binary values are opaque bytes.
  """
  @domain "bizkit.ui.generation.commitment.v1"
  @max_depth 24
  @max_items 1024
  @max_binary 1_048_576

  def normalize(term) do
    with {:ok, encoded} <- node(term, 0) do
      {:ok, %{"domain" => @domain, "value" => encoded}}
    end
  end

  def hash!(term) do
    with {:ok, value} <- normalize(term),
         {:ok, bytes} <- CoopSubstrate.Canonical.encode(value) do
      :crypto.hash(:sha256, bytes)
    else
      _ -> raise ArgumentError, "unsupported UI commitment"
    end
  end

  defp node(_, depth) when depth > @max_depth, do: {:error, :depth}
  defp node(v, _) when is_binary(v) and byte_size(v) <= @max_binary,
    do: {:ok, ["binary", {:bytes, v}]}
  defp node(v, _) when is_integer(v) and v >= -9_223_372_036_854_775_808 and v <= 9_223_372_036_854_775_807,
    do: {:ok, ["integer", v]}
  defp node(v, _) when is_atom(v), do: {:ok, ["atom", Atom.to_string(v)]}
  defp node(v, d) when is_tuple(v) and tuple_size(v) <= @max_items,
    do: sequence("tuple", Tuple.to_list(v), d)
  defp node(v, d) when is_list(v) and length(v) <= @max_items,
    do: sequence("list", v, d)
  defp node(v, d) when is_map(v) and not is_struct(v) and map_size(v) <= @max_items do
    # Explicit key tags avoid atom/string aliasing. Sort by type then bytes.
    with true <- Enum.all?(Map.keys(v), &(is_atom(&1) or is_binary(&1))) do
      pairs = Enum.sort_by(v, fn {k, _} ->
        if is_atom(k), do: {0, Atom.to_string(k)}, else: {1, k}
      end)
      Enum.reduce_while(pairs, {:ok, []}, fn {k, val}, {:ok, acc} ->
        with {:ok, key} <- node(k, d + 1), {:ok, item} <- node(val, d + 1) do
          {:cont, {:ok, [[key, item] | acc]}}
        else
          error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, reversed} -> {:ok, ["map", Enum.reverse(reversed)]}
        error -> error
      end
    else
      _ -> {:error, :key}
    end
  end
  defp node(_, _), do: {:error, :unsupported}

  defp sequence(tag, values, d) do
    Enum.reduce_while(values, {:ok, []}, fn v, {:ok, acc} ->
      case node(v, d + 1) do
        {:ok, item} -> {:cont, {:ok, [item | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, [tag, Enum.reverse(reversed)]}
      error -> error
    end
  end
end
