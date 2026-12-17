defmodule Mix.Tasks.Coop.ReplayProof do
  @shortdoc "Prove post-fence replay reproduces the projections: coop.replay_proof WRITER --chapter C --out FILE"
  @moduledoc """
  The post-fence replay proof (`CoopSubstrate.ReplayProof`):

      mix coop.replay_proof spruce_goose --chapter C --out proof.json

  Starts the application (the log server rebuilds its projections from the
  store), replays the verified ledger from genesis to the same head, and
  writes the comparison to the new file `FILE`: the head, the writer's fence
  event, and both projection digests. Refuses before the fence. Exits non-zero
  when the replay does not reproduce the projections; the report is written
  either way. Nothing is signed or appended.
  """

  use Mix.Task

  alias CoopSubstrate.ReplayProof

  @usage "usage: mix coop.replay_proof WRITER --chapter C --out FILE"

  @impl true
  def run(args) do
    with {opts, [writer], []} <-
           OptionParser.parse(args, strict: [chapter: :string, out: :string]),
         chapter when is_binary(chapter) <- opts[:chapter],
         out when is_binary(out) <- opts[:out] do
      prove(writer, chapter, out)
    else
      _ -> Mix.raise(@usage)
    end
  end

  defp prove(writer, chapter, out) do
    if File.exists?(out), do: Mix.raise("#{out} exists; a proof is never overwritten")
    Mix.Task.run("app.start")

    case ReplayProof.prove(chapter, writer) do
      {:ok, report} ->
        File.write!(out, Jason.encode!(report, pretty: true))
        head = report["head"]["global_seq"]

        if report["reproduced"],
          do: Mix.shell().info("replay reproduced the projections at #{head}; proof in #{out}"),
          else: Mix.raise("replay did NOT reproduce the projections at #{head}; report in #{out}")

      {:error, reason} ->
        Mix.raise("no proof: #{inspect(reason)}")
    end
  end
end
