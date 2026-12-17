defmodule StorefrontHost.Verify do
  @moduledoc """
  W6 for a buyer with no Biz-kit: an entitlement document and the seller's
  published keys (`/keys.json`), both as JSON text, checked offline with
  `StorefrontCore.Receipt.verify/4`. Nothing here opens a connection.
  """

  @spec verify(String.t(), String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def verify(entitlement_json, keys_json, holder, lock) do
    with {:ok, doc} <- decode(entitlement_json),
         {:ok, keys} <- keys(keys_json) do
      StorefrontCore.Receipt.verify(doc, holder, lock, keys)
    end
  end

  defp decode(json) do
    case Jason.decode(json) do
      {:ok, %{} = doc} -> {:ok, doc}
      _ -> {:error, :malformed}
    end
  end

  defp keys(json) do
    with {:ok, encoded} when map_size(encoded) > 0 <- decode(json),
         decoded =
           Map.new(encoded, fn {id, key} -> {id, is_binary(key) && Base.decode64(key)} end),
         true <- Enum.all?(decoded, &match?({_, {:ok, _}}, &1)) do
      {:ok, Map.new(decoded, fn {id, {:ok, key}} -> {id, key} end)}
    else
      _ -> {:error, :malformed}
    end
  end
end
