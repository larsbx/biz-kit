defmodule Mix.Tasks.Storefront.Home do
  @shortdoc "Serves one home's store and signed feed"
  @moduledoc """
  Starts a home as seller `ACTOR`, selling one `RELEASE`, and keeps it
  running (phase C4; durable with `--dir`, gate N1).

      mix storefront.home ACTOR RELEASE [--dir DIR] [--port PORT] [--ip IP]
                                        [--url URL] [--info FILE]
                                        [--lapsed | --no-member] [--standalone]

  The options are `StorefrontHost.CLI`'s, which the `home` release runs
  too. Payments use the test adapter only.
  """
  use Mix.Task

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    case StorefrontHost.CLI.run(["home" | args]) do
      {:error, message} -> Mix.raise(message)
    end
  end
end
