defmodule CoopSubstrate.Commands.Wire do
  @moduledoc """
  How a held command (`CoopSubstrate.Commands`) travels over HTTP, for every
  host that offers prepare → sign → submit (`TaskHost`, `RestaurantHost`).

      POST …            → 201 held(pending)     the bytes for the device to sign
      POST …/:held_id   {"signature": "<64 bytes, base64url>"}
                        → 201 appended(event)

  Bytes are unpadded base64url. The server never signs: it only holds the
  envelope and admits the signature the device returns.
  """

  @doc "A held command: what the device must sign, and until when."
  @spec held(map()) :: map()
  def held(pending),
    do: %{
      id: pending.id,
      type: pending.type,
      signing_bytes: encode(pending.signing_bytes),
      expires_at: pending.expires_at
    }

  @doc "The appended event, or `%{events: [...]}` for a batch."
  @spec appended(map() | [map()]) :: map()
  def appended([_ | _] = envs), do: %{events: Enum.map(envs, &appended/1)}
  def appended(env), do: %{event_id: env.event_id, global_seq: env.global_seq}

  @doc "The one Ed25519 signature of a submit body, which holds nothing else."
  @spec signature(term()) :: {:ok, <<_::512>>} | {:error, :bad_request}
  def signature(%{"signature" => text} = body) when map_size(body) == 1 do
    case decode(text) do
      {:ok, <<_::512>> = signature} -> {:ok, signature}
      _ -> {:error, :bad_request}
    end
  end

  def signature(_), do: {:error, :bad_request}

  @spec encode(binary()) :: String.t()
  def encode(bytes), do: Base.url_encode64(bytes, padding: false)

  @spec decode(term()) :: {:ok, binary()} | {:error, :bad_request}
  def decode(text) when is_binary(text) do
    case Base.url_decode64(text, padding: false) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> {:error, :bad_request}
    end
  end

  def decode(_), do: {:error, :bad_request}
end
