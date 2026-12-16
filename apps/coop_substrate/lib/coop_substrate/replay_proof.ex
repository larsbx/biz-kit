defmodule CoopSubstrate.ReplayProof do
  @moduledoc """
  The post-fence replay proof for a retired writer
  (docs/architecture/2026-11-06-sprucegoose-decommission.md, §2: "replay after
  the fence reproduces the projections").

  At one ledger head it takes the live admission projections the log server
  holds, replays the whole ledger from genesis with `Log.replay_verified/2`
  (signatures and both chains checked on the very records folded), and
  compares the two. The proof only counts after the fence: the writer's
  `LegacyWriterFenced` order must be admitted at or before the head, and a
  writer whose history is kept must have its archive recorded in the replayed
  state.

  Run in a fresh process (`mix coop.replay_proof`), the live side is itself a
  restart: the log server rebuilt it from the store on boot. So one report
  covers restart, recovery and an independent verified replay.

  Nothing is written to the ledger. A projection that does not reproduce is
  reported (`"reproduced" => false`, with both digests), not hidden.
  """

  alias CoopSubstrate.{HistoryArchive, Log, WriterFence}
  alias CoopSubstrate.Projections.AdmissionGate, as: Gate

  @schema "biz-kit.replay-proof.v1"

  @doc "Prove that replay reproduces the projections after `writer`'s fence in `chapter`."
  def prove(chapter, writer, server \\ Log.server()) do
    {live, {seq, hash}} = Log.read_snapshot(server)

    with {:ok, fence} <- fence(chapter, writer, seq),
         {:ok, replayed} <- Log.replay_verified(Gate, %{global_seq: seq, global_hash: hash}),
         :ok <- archived(replayed, chapter, writer) do
      {:ok,
       %{
         "schema" => @schema,
         "chapter" => chapter,
         "writer" => writer,
         "head" => %{"global_seq" => seq, "global_hash" => hex(hash)},
         "fence" => %{"event_id" => fence.event_id, "global_seq" => fence.global_seq},
         "live_projection_sha256" => digest(live),
         "replayed_projection_sha256" => digest(replayed),
         "reproduced" => replayed == live
       }}
    end
  end

  defp fence(chapter, writer, seq) do
    case WriterFence.order(chapter, writer) do
      {:ok, %{global_seq: at} = fence} when at <= seq -> {:ok, fence}
      {:ok, _after_head} -> {:error, :not_fenced}
      {:error, :not_ordered} -> {:error, :not_fenced}
      error -> error
    end
  end

  defp archived(gate, chapter, writer) do
    if HistoryArchive.spec(writer) == nil or
         MapSet.member?(gate.legacy_archived_writers, {chapter, writer}),
       do: :ok,
       else: {:error, :history_not_archived}
  end

  defp digest(gate),
    do: hex(:crypto.hash(:sha256, :erlang.term_to_binary(gate, [:deterministic])))

  defp hex(nil), do: nil
  defp hex(bytes), do: Base.encode16(bytes, case: :lower)
end
