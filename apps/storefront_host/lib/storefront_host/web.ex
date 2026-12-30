defmodule StorefrontHost.Web do
  @moduledoc """
  A home's public HTTP face: `StorefrontCore.Web`, plus `GET /feed.json`,
  the home's signed feed of its shown listings (`StorefrontHost.Feed`) for
  other homes to follow (phase C4), and `GET /member.json`, its membership
  certificate (`StorefrontHost.MemberCert`), which the feed also carries;
  and `POST /orders/:id/package` (token), a delivered order's standalone
  package, runtime licence and entitlement (`StorefrontHost.Standalone`,
  gate N3): 403 for a wrong token, 409 before the entitlement is issued,
  404 when the home has no package of the order's release or sold it on a
  day it was not a member. `GET /revocations.json` is the vendor's
  revocation list the home was given (`:revocations`, a file read on each
  request, so it can be replaced while the home runs; 404 while there is
  none), which buyers pick up when they sync (gate N4, rule R1).
  The feed's sequence is the time of the request in microseconds, so a later
  fetch always supersedes an earlier one.
  """
  @behaviour Plug

  import Plug.Conn

  @parsers Plug.Parsers.init(parsers: [:urlencoded], pass: ["*/*"])

  @impl true
  def init(opts),
    do: {opts, StorefrontCore.Web.init(Keyword.take(opts, [:store, :today, :commit]))}

  @impl true
  def call(%Plug.Conn{method: "GET", path_info: ["feed.json"]} = conn, {opts, _}) do
    store = Agent.get(opts[:store], & &1)

    feed =
      StorefrontHost.Feed.document(
        store,
        opts[:actor],
        System.os_time(:microsecond),
        opts[:sign],
        opts[:member]
      )

    json(conn, feed)
  end

  def call(%Plug.Conn{method: "GET", path_info: ["member.json"]} = conn, {opts, _}) do
    case opts[:member] do
      nil -> send_resp(conn, 404, "no membership certificate")
      cert -> json(conn, cert)
    end
  end

  def call(%Plug.Conn{method: "GET", path_info: ["revocations.json"]} = conn, {opts, _}) do
    with path when is_binary(path) <- opts[:revocations],
         {:ok, body} <- File.read(path) do
      conn |> put_resp_content_type("application/json") |> send_resp(200, body)
    else
      _ -> send_resp(conn, 404, "no revocation list")
    end
  end

  def call(%Plug.Conn{method: "POST", path_info: ["orders", id, "package"]} = conn, {opts, _}) do
    conn = Plug.Parsers.call(conn, @parsers)
    token = conn.body_params["token"]
    store = Agent.get(opts[:store], & &1)

    result =
      with true <-
             (is_binary(token) and StorefrontCore.authorized?(store, id, token)) ||
               {:error, :token},
           {:ok, doc} <- StorefrontCore.deliver(store, id, token),
           do: StorefrontHost.Standalone.bundle(opts[:standalone] || %{}, doc, opts[:sign])

    case result do
      {:ok, bundle} -> json(conn, bundle)
      {:error, :token} -> error(conn, 403, "token")
      {:error, :unready} -> error(conn, 409, "unready")
      {:error, :standalone} -> error(conn, 404, "standalone")
    end
  end

  def call(conn, {_, core}), do: StorefrontCore.Web.call(conn, core)

  defp error(conn, status, reason) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{"error" => reason}))
  end

  defp json(conn, doc) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, Jason.encode!(doc))
  end
end
