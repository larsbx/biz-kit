defmodule BizKit.Console.Session do
  @moduledoc """
  A console session: a signed cookie entry under `key` holding the ledger
  grant version, an expiry in milliseconds and the credential it was opened
  with. It is live only while all three still match.
  """

  import Plug.Conn

  @doc "Start a fresh session: a new CSRF token, nothing carried over, a renewed cookie."
  @spec open(Plug.Conn.t(), String.t(), integer(), integer(), String.t()) :: Plug.Conn.t()
  def open(conn, key, grant, expires, credential) do
    Plug.CSRFProtection.delete_csrf_token()

    conn
    |> clear_session()
    |> configure_session(renew: true)
    |> put_session(key, %{"grant" => grant, "expires" => expires, "credential" => credential})
  end

  @doc """
  `{:ok, expires}` while the session under `key` has this grant and
  credential and has not expired at `now_ms`.
  """
  @spec check(Plug.Conn.t(), String.t(), integer(), String.t(), integer()) ::
          {:ok, integer()} | {:error, :session_expired | :authentication_required}
  def check(conn, key, grant, credential, now_ms) do
    case get_session(conn, key) do
      %{"grant" => ^grant, "expires" => expires, "credential" => ^credential}
      when is_integer(expires) and expires > now_ms ->
        {:ok, expires}

      %{"grant" => _, "expires" => expires, "credential" => _} when is_integer(expires) ->
        {:error, :session_expired}

      _ ->
        {:error, :authentication_required}
    end
  end

  @doc "End the session and its CSRF token."
  @spec close(Plug.Conn.t()) :: Plug.Conn.t()
  def close(conn) do
    Plug.CSRFProtection.delete_csrf_token()
    configure_session(conn, drop: true)
  end
end
