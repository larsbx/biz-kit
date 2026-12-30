defmodule Mix.Tasks.Storefront.Peer do
  @shortdoc "Follows, syncs and buys from other homes (phase C4)"
  @moduledoc """
  A buyer home kept in `DIR` (`StorefrontHost.Federation`); each command is
  its own process and reads and writes only `DIR` and the followed URLs.

      mix storefront.peer init DIR HOLDER [COOPERATIVE_KEYS_FILE]
      mix storefront.peer follow DIR ACTOR URL [FINGERPRINT]
      mix storefront.peer sync DIR
      mix storefront.peer list DIR
      mix storefront.peer buy DIR ACTOR RELEASE
      mix storefront.peer installed DIR
      mix storefront.peer unfollow DIR ACTOR

  `init` trusts the cooperative keys in `COOPERATIVE_KEYS_FILE` (key id to
  Base64) for membership, or the demo cooperative's when none is given. `follow` without a fingerprint follows by the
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
