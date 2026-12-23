defmodule ProcurementHost.Auth do
  @moduledoc "A single coordinator credential, not general identity/onboarding. Ledger grants are authoritative."
  alias BizKit.Console.{Credential, Session}
  alias CoopSubstrate.Procurement
  alias ProcurementHost.Admission
  @lifetime 14_400_000

  def from_env! do
    seed = Base.decode16!(System.fetch_env!("PROCUREMENT_SIGNING_SEED_HEX"), case: :mixed)
    digest = Base.decode16!(System.fetch_env!("PROCUREMENT_LOGIN_SHA256"), case: :mixed)
    secret = System.fetch_env!("PROCUREMENT_SECRET_KEY_BASE")
    Credential.validate!(%{chapter_id: System.fetch_env!("PROCUREMENT_CHAPTER"),
      cooperative_id: System.fetch_env!("PROCUREMENT_COOPERATIVE"),
      operator_id: System.fetch_env!("PROCUREMENT_OPERATOR"),
      key_id: System.fetch_env!("PROCUREMENT_KEY_ID"), seed: seed,
      grant_version: String.to_integer(System.fetch_env!("PROCUREMENT_GRANT_VERSION")),
      login_digest: digest, secret_key_base: secret}, "procurement")
  end

  def settings, do: Application.fetch_env!(:procurement_host, :settings)
  def server, do: Application.get_env(:procurement_host, :log_server, CoopSubstrate.Log.server())

  def login(conn, token) do
    config = settings()
    expires = Procurement.clock_ms() + @lifetime
    with true <- Credential.matches?(token, config.login_digest),
         {:ok, _} <- Admission.run(fn -> Procurement.snapshot(context(config, expires), server()) end) do
      {:ok, Session.open(conn, "operator", config.grant_version, expires, credential(config))}
    else
      _ -> {:error, :invalid_credentials}
    end
  end

  def context(conn) do
    config = settings()
    with {:ok, expires} <- Session.check(conn, "operator", config.grant_version,
           credential(config), Procurement.clock_ms()),
         do: {:ok, context(config, expires)}
  end

  defp context(config, expires), do: Map.put(config, :session_expires_at_ms, expires)
  # Rotating the token ends every session.
  defp credential(config), do: Base.encode16(config.login_digest)
end
