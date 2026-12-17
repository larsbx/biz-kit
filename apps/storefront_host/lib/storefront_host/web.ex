defmodule StorefrontHost.Web do
  @moduledoc """
  A home's public HTTP face: `StorefrontCore.Web`, plus `GET /feed.json`,
  the home's signed feed of its shown listings (`StorefrontHost.Feed`) for
  other homes to follow (phase C4). The feed's sequence is the time of the
  request in microseconds, so a later fetch always supersedes an earlier one.
  """
  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: {opts, StorefrontCore.Web.init(Keyword.take(opts, [:store, :today]))}

  @impl true
  def call(%Plug.Conn{method: "GET", path_info: ["feed.json"]} = conn, {opts, _}) do
    store = Agent.get(opts[:store], & &1)

    feed =
      StorefrontHost.Feed.document(store, opts[:actor], System.os_time(:microsecond), opts[:sign])

    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, Jason.encode!(feed))
  end

  def call(conn, {_, core}), do: StorefrontCore.Web.call(conn, core)
end
