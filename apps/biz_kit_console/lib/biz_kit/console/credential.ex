defmodule BizKit.Console.Credential do
  @moduledoc """
  A console's sign-in token is configured only as the SHA-256 digest of a
  high-entropy token of 43 to 256 bytes; the token itself is never stored.
  """

  @token_bytes 43..256

  @doc "Whether `token` is the one whose SHA-256 is `digest`, compared in constant time."
  @spec matches?(term(), term()) :: boolean()
  def matches?(token, digest)
      when is_binary(token) and is_binary(digest) and byte_size(token) in @token_bytes,
      do: Plug.Crypto.secure_compare(:crypto.hash(:sha256, token), digest)

  def matches?(_, _), do: false

  # {key, required?, {:exactly | :at_least, bytes}}: optional secrets may be nil.
  @lengths [
    {:seed, true, {:exactly, 32}},
    {:login_digest, true, {:exactly, 32}},
    {:secret_key_base, true, {:at_least, 64}},
    {:api_digest, false, {:exactly, 32}},
    {:totp_secret, false, {:at_least, 20}}
  ]

  @doc """
  Return `settings` if each secret has its length: a 32-byte signing `seed`
  and `login_digest`, a `secret_key_base` of at least 64 bytes and, when
  present, a 32-byte `api_digest` and a `totp_secret` of at least 20 bytes.
  Otherwise raise `invalid <label> secret lengths`, refusing to boot.
  """
  @spec validate!(map(), String.t()) :: map()
  def validate!(settings, label) do
    ok? =
      Enum.all?(@lengths, fn {key, required?, rule} ->
        case Map.get(settings, key) do
          nil -> not required?
          value when is_binary(value) -> fits?(byte_size(value), rule)
          _ -> false
        end
      end)

    if ok?, do: settings, else: raise("invalid #{label} secret lengths")
  end

  defp fits?(size, {:exactly, n}), do: size == n
  defp fits?(size, {:at_least, n}), do: size >= n
end
