defmodule Mix.Tasks.Storefront.Peer do
  @shortdoc "Follows, syncs and buys from other homes (phase C4)"
  @moduledoc """
  A buyer home kept in `DIR` (`StorefrontHost.Federation`); each command is
  its own process and reads and writes only `DIR` and the followed URLs.

      mix storefront.peer init DIR HOLDER [TRUST_FILE]
      mix storefront.peer provision DIR TRUST_FILE
      mix storefront.peer recover DIR
      mix storefront.peer follow DIR ACTOR URL [FINGERPRINT]
      mix storefront.peer sync DIR
      mix storefront.peer list DIR
      mix storefront.peer buy DIR ACTOR RELEASE
      mix storefront.peer installed DIR
      mix storefront.peer unfollow DIR ACTOR

  `init` trusts the vendor keys in `TRUST_FILE` (`trust.json`), or the demo
  vendor's when none is given. `provision` supplies vendor keys to a home
  with empty trust. `recover` replays recorded purchases offline. `follow` without a fingerprint follows by the
  peer's membership certificate. Prints one line per result; exits
  non-zero, naming the reason, on a refusal. The `home` release runs the
  same commands (`StorefrontHost.CLI`).
  """
  use Mix.Task

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    case StorefrontHost.CLI.run(["peer" | args]) do
      {:ok, lines} -> Enum.each(lines, &Mix.shell().info(&1))
      {:error, message} -> Mix.raise(message)
    end
  end
end
