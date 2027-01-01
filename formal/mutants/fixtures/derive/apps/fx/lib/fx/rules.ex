defmodule Fx.Rules do
  @moduledoc "Reached from Fx.apply/2 through an alias and an import; filtered/1 is not."

  def token?(value) when is_binary(value) and byte_size(value) in 1..8,
    do:
      String.match?(value, ~r/\A[a-z0-9][a-z0-9.]*\z/) and
        value != "x" and
        not String.contains?(value, "..")

  def token?(nil), do: match?({:error, _}, reason(nil))
  def token?(_), do: false

  defp reason(nil), do: {:error, :no_token}
  defp reason(_), do: {:error, :bad_token}

  def short?(s), do: byte_size(s) < 4

  def filtered(xs), do: Enum.filter(xs, &(&1 != nil)) ++ [false]
end
