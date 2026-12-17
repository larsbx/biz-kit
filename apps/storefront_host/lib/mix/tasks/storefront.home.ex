defmodule Mix.Tasks.Storefront.Home do
  @shortdoc "Serves one home's store and signed feed on localhost"
  @moduledoc """
  Starts a home (`StorefrontHost.Server`) as seller `ACTOR`, selling one
  `RELEASE` under a fresh signing key, and keeps it running (phase C4).

      mix storefront.home ACTOR RELEASE --port 4101 --info home.json

  `--info` writes the home's actor, URL and key fingerprint as JSON: what its
  owner hands another home out of band so it can follow this one with
  `mix storefront.peer follow`. Payments use the test adapter only.
  """
  use Mix.Task

  alias StorefrontHost.{Demo, Feed, Server}

  @impl true
  def run(args) do
    case OptionParser.parse(args, strict: [port: :integer, info: :string]) do
      {opts, [actor, release], []} ->
        Mix.Task.run("app.start")
        pair = Demo.keypair()

        {:ok, server} =
          Server.start_link(
            port: Keyword.get(opts, :port, 0),
            keypair: pair,
            seller: actor,
            release: release
          )

        info = %{
          "actor" => actor,
          "url" => "http://127.0.0.1:#{Server.port(server)}",
          "fingerprint" => Feed.fingerprint(pair.public)
        }

        if path = opts[:info], do: File.write!(path, Jason.encode!(info))
        Mix.shell().info("home #{actor} at #{info["url"]}, key #{info["fingerprint"]}")
        Process.sleep(:infinity)

      _ ->
        Mix.raise("usage: mix storefront.home ACTOR RELEASE [--port PORT] [--info FILE]")
    end
  end
end
