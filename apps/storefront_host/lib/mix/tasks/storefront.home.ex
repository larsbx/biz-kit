defmodule Mix.Tasks.Storefront.Home do
  @shortdoc "Serves one home's store and signed feed on localhost"
  @moduledoc """
  Starts a home (`StorefrontHost.Server`) as seller `ACTOR`, selling one
  `RELEASE` under a fresh signing key, and keeps it running (phase C4).

      mix storefront.home ACTOR RELEASE --port 4101 --info home.json

  `--info` writes the home's actor, URL and key fingerprint as JSON. The
  home serves a demo membership certificate (`/member.json`) paid through a
  year from today, so other homes can follow it by certificate; `--lapsed`
  makes it one that ran out, grace included, and `--no-member` serves none.
  `--standalone` lists the release as a standalone product as well as an
  extension, bundling the Biz-kit components it uses.
  Payments use the test adapter only.
  """
  use Mix.Task

  alias StorefrontHost.{Demo, Feed, Server}

  @impl true
  def run(args) do
    case OptionParser.parse(args,
           strict: [
             port: :integer,
             info: :string,
             lapsed: :boolean,
             member: :boolean,
             standalone: :boolean
           ]
         ) do
      {opts, [actor, release], []} ->
        Mix.Task.run("app.start")
        pair = Demo.keypair()
        today = Date.utc_today()
        paid = if opts[:lapsed], do: Date.add(today, -30), else: Date.add(today, 365)
        member = if Keyword.get(opts, :member, true), do: Demo.member(actor, pair.public, paid)

        {:ok, server} =
          Server.start_link(
            port: Keyword.get(opts, :port, 0),
            keypair: pair,
            seller: actor,
            release: release,
            member: member,
            forms: if(opts[:standalone], do: ["extension", "standalone"], else: ["extension"])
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
        Mix.raise(
          "usage: mix storefront.home ACTOR RELEASE [--port PORT] [--info FILE] " <>
            "[--lapsed | --no-member] [--standalone]"
        )
    end
  end
end
