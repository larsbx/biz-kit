defmodule LicenceCore.Trust do
  @moduledoc """
  What a home trusts: the pinned Biz-kit public keys (Ed25519, by key id) and
  the revoked ids from every list one of them signed.
  """

  alias LicenceCore.{Canonical, RevocationList}

  @enforce_keys [:keys, :revoked]
  defstruct @enforce_keys

  @type t :: %__MODULE__{keys: %{String.t() => binary()}, revoked: MapSet.t(String.t())}

  @doc "Trust in exactly `keys`, a map of key id to 32-byte Ed25519 public key."
  @spec new(%{String.t() => binary()}) :: t()
  def new(keys) when is_map(keys) do
    for {id, key} <- keys,
        not (Canonical.text?(id) and is_binary(key) and byte_size(key) == 32) do
      raise ArgumentError, "a pinned key is a key id and a 32-byte Ed25519 public key"
    end

    %__MODULE__{keys: keys, revoked: MapSet.new()}
  end

  @doc "The public key pinned under `key_id`, if any."
  @spec key(t(), String.t()) :: {:ok, binary()} | :error
  def key(%__MODULE__{keys: keys}, key_id), do: Map.fetch(keys, key_id)

  @doc """
  Accepts a revocation list a pinned key signed (R6), adding its ids; any other
  list is refused and changes nothing.
  """
  @spec accept(t(), RevocationList.t()) :: {:ok, t()} | {:error, :forged | :tampered | :malformed}
  def accept(%__MODULE__{} = trust, list) do
    with true <- RevocationList.well_formed?(list) || {:error, :malformed},
         {:ok, public} <- key(trust, list.key_id) |> pinned(),
         true <-
           Canonical.signed_by?(RevocationList.payload(list), list.signature, public) ||
             {:error, :tampered} do
      {:ok, %{trust | revoked: MapSet.union(trust.revoked, MapSet.new(list.ids))}}
    end
  end

  @spec revoked?(t(), String.t()) :: boolean()
  def revoked?(%__MODULE__{revoked: revoked}, id), do: MapSet.member?(revoked, id)

  defp pinned(:error), do: {:error, :forged}
  defp pinned(ok), do: ok
end
