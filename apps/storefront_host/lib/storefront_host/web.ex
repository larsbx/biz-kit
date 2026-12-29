defmodule StorefrontHost.Web do
  @moduledoc """
  A home's public HTTP face: `StorefrontCore.Web`, plus `GET /feed.json`,
  the home's signed feed of its shown listings (`StorefrontHost.Feed`) for
  other homes to follow (phase C4), and `GET /member.json`, its membership
  certificate (`StorefrontHost.MemberCert`), which the feed also carries.
  The feed's sequence is the time of the request in microseconds, so a later
  fetch always supersedes an earlier one.
  """
  @behaviour Plug

  import Plug.Conn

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

  def call(conn, {_, core}), do: StorefrontCore.Web.call(conn, core)

  defp json(conn, doc) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, Jason.encode!(doc))
  end
end
