defmodule Mix.Tasks.Storefront.Local do
  @shortdoc "Runs one command on an installed home (phase C1)"
  @moduledoc """
  One command on the home installed in `DIR` (`StorefrontHost.Install`),
  each call its own process; the home is restored from `DIR` and saved back.

      mix storefront.local demo-files DIR
      mix storefront.local install DIR
      mix storefront.local suite DIR
      mix storefront.local grant DIR ADVISOR SCOPE UNTIL ON
      mix storefront.local read DIR ADVISOR SCOPE ON
      mix storefront.local relay DIR ADVISOR SCOPE ON
      mix storefront.local revoke DIR ADVISOR ON
      mix storefront.local export DIR ON

  `demo-files` writes a demo install directory (`StorefrontHost.Demo.install_files/1`)
  whose membership has lapsed. `suite` prints `digest HEX`, the C1 local
  suite's digest, membership aside. Days are `YYYY-MM-DD`. Exits non-zero,
  naming the reason, on a refusal. The `home` release runs the same
  commands (`StorefrontHost.CLI`).
  """
  use Mix.Task

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    case StorefrontHost.CLI.run(["local" | args]) do
      {:ok, lines} -> Enum.each(lines, &Mix.shell().info(&1))
      {:error, message} -> Mix.raise(message)
    end
  end
end
