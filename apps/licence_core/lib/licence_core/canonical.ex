defmodule LicenceCore.Canonical do
  @moduledoc false
  # The bytes a signature covers: a domain tag, then each field length-prefixed,
  # so no two field lists encode alike and a licence payload is never a list's.
  # Every tag, and so every signed or verified payload, starts with @domain:
  # never Hawala's "hawala" signing domain (ADR 0004 D3).

  @domain "biz-kit."

  @spec encode(String.t(), [binary()]) :: binary()
  def encode(@domain <> _ = tag, fields) when is_list(fields) do
    IO.iodata_to_binary([tag | Enum.map(fields, &[<<byte_size(&1)::32>>, &1])])
  end

  @spec signed_by?(binary(), binary(), binary()) :: boolean()
  def signed_by?(@domain <> _ = payload, signature, public_key)
      when is_binary(signature) and byte_size(signature) == 64 and
             is_binary(public_key) and byte_size(public_key) == 32 do
    :crypto.verify(:eddsa, :none, payload, signature, [public_key, :ed25519])
  end

  def signed_by?(_payload, _signature, _public_key), do: false

  def text?(value), do: is_binary(value) and value != ""
end
