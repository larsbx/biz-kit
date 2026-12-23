defmodule ScfHost.Auth do
  @moduledoc """
  One accountant per deployment: a high-entropy console token and an optional
  API token, each configured only as a SHA-256 digest, an optional
  authenticator (TOTP) secret for console sign-in (`ScfHost.LoginGuard`), and
  an independently granted server-held signing key. The ledger grant is authoritative: every
  sign-in, read and write is re-checked against it inside the Log.
  """
  import Plug.Conn
  alias BizKit.Console.{Credential, Session}
  alias CoopSubstrate.{Log, Scf}

  @session_ms 14_400_000
  @api_ms 300_000

  @doc "Settings from an environment map (the process env, or a setup env file)."
  def from_env!(env \\ System.get_env()) do
    fetch = &Map.fetch!(env, &1)
    hex = &Base.decode16!(fetch.(&1), case: :mixed)
    seed = hex.("SCF_SIGNING_SEED_HEX")
    login = hex.("SCF_LOGIN_SHA256")
    api = if env["SCF_API_SHA256"] in [nil, ""], do: nil, else: hex.("SCF_API_SHA256")
    secret = fetch.("SCF_SECRET_KEY_BASE")

    totp =
      case env["SCF_TOTP_SECRET"] do
        b32 when b32 in [nil, ""] -> nil
        b32 -> Base.decode32!(b32, padding: false)
      end

    Credential.validate!(
      %{
        chapter_id: fetch.("SCF_CHAPTER"),
        entity_id: fetch.("SCF_ENTITY"),
        accountant_id: fetch.("SCF_ACCOUNTANT"),
        key_id: fetch.("SCF_KEY_ID"),
        grant_version: String.to_integer(fetch.("SCF_GRANT_VERSION")),
        seed: seed,
        login_digest: login,
        api_digest: api,
        totp_secret: totp,
        secret_key_base: secret
      },
      "SCF"
    )
  end

  def settings, do: Application.fetch_env!(:scf_host, :settings)
  def server, do: Application.get_env(:scf_host, :log_server, Log.server())

  @doc """
  Exchange an authenticator code or the console token for a session, if the
  ledger grant is current. `{:error, :totp_locked}` while code sign-in is
  locked after repeated misses; the token still works then.
  """
  def login(conn, input) do
    config = settings()
    expires = Scf.clock_ms() + @session_ms

    with :ok <- authenticate(config, input),
         {:ok, _} <- Scf.book(context(config, expires), server()) do
      {:ok, Session.open(conn, "accountant", config.grant_version, expires, credential(config))}
    else
      {:error, :totp_locked} -> {:error, :totp_locked}
      _ -> {:error, :invalid_credentials}
    end
  end

  # Six digits (Google Authenticator shows them as "123 456") are a TOTP code
  # when an authenticator is enrolled; anything else is the console token.
  defp authenticate(config, input) when is_binary(input) do
    code = String.replace(input, ~r/\s/u, "")

    case Map.get(config, :totp_secret) do
      secret when is_binary(secret) and byte_size(code) == 6 ->
        if code =~ ~r/\A[0-9]{6}\z/,
          do: ScfHost.LoginGuard.verify(secret, code, Scf.clock_ms()),
          else: {:error, :invalid}

      _ ->
        if Credential.matches?(input, config.login_digest), do: :ok, else: {:error, :invalid}
    end
  end

  defp authenticate(_, _), do: {:error, :invalid}

  # What a session is bound to: rotating the token or re-enrolling the
  # authenticator ends every session.
  defp credential(config),
    do:
      Base.encode16(
        :crypto.hash(:sha256, [config.login_digest, Map.get(config, :totp_secret) || ""])
      )

  @doc "The signing context of a live console session."
  def session_context(conn) do
    config = settings()

    with {:ok, expires} <-
           Session.check(
             conn,
             "accountant",
             config.grant_version,
             credential(config),
             Scf.clock_ms()
           ),
         do: {:ok, context(config, expires)}
  end

  @doc "The signing context of an API call (`Authorization: Bearer <token>`)."
  def api_context(conn) do
    config = settings()

    with %{api_digest: digest} when digest != nil <- config,
         ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         true <- Credential.matches?(token, digest) do
      {:ok, context(config, Scf.clock_ms() + @api_ms)}
    else
      _ -> {:error, :authentication_required}
    end
  end

  defp context(config, expires),
    do:
      config
      |> Map.take(~w(chapter_id entity_id accountant_id key_id seed grant_version)a)
      |> Map.put(:session_expires_at_ms, expires)
end
