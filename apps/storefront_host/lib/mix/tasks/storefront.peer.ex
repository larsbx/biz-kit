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

  `init` trusts, for membership, the cooperative keys in
  `COOPERATIVE_KEYS_FILE` (key id to Base64), or the demo cooperative's when
  none is given. `follow` without a fingerprint follows by the
  peer's membership certificate. Prints one line per result; exits
  non-zero, naming the reason, on a refusal.
  """
  use Mix.Task

  alias StorefrontHost.Federation

  @impl true
  def run(args) do
    Mix.Task.run("app.start")
    args |> command() |> report()
  end

  defp command(["init", dir, holder]),
    do: Federation.init(dir, holder, StorefrontHost.Demo.cooperative_keys())

  defp command(["init", dir, holder, keys]),
    do: Federation.init(dir, holder, keys |> File.read!() |> Jason.decode!() |> decode_keys())

  defp command(["follow", dir, actor, url]), do: Federation.follow(dir, actor, url)
  defp command(["follow", dir, actor, url, fp]), do: Federation.follow(dir, actor, url, fp)
  defp command(["unfollow", dir, actor]), do: Federation.unfollow(dir, actor)
  defp command(["buy", dir, actor, release]), do: Federation.buy(dir, actor, release)

  defp command(["sync", dir]) do
    verdicts = Federation.sync(dir)
    Enum.each(verdicts, fn {actor, v} -> Mix.shell().info("sync #{actor}: #{inspect(v)}") end)
    if Enum.all?(verdicts, &match?({_, :ok}, &1)), do: :ok, else: {:error, :sync}
  end

  defp command(["list", dir]),
    do:
      lines(
        Federation.listings(dir),
        &"#{&1.actor} #{&1.release} #{&1.lock} #{&1.total} #{&1.currency}"
      )

  defp command(["installed", dir]),
    do: lines(Federation.installed(dir), &"#{&1.actor} #{&1.release} #{&1.lock}")

  defp command(_),
    do:
      Mix.raise("usage: mix storefront.peer init|follow|sync|list|buy|installed|unfollow DIR ...")

  defp decode_keys(keys), do: Map.new(keys, fn {id, key} -> {id, Base.decode64!(key)} end)

  defp lines(items, f), do: Enum.each(items, &Mix.shell().info(f.(&1)))

  defp report(:ok), do: Mix.shell().info("ok")
  defp report({:ok, entry}), do: Mix.shell().info("ok: installed #{entry.release} #{entry.lock}")
  defp report({:error, reason}), do: Mix.raise("refused: #{inspect(reason)}")
end
