defmodule CoopSubstrate.ReplayProof do
  @moduledoc """
  The post-fence replay proof for a retired writer
  (docs/architecture/2026-11-06-sprucegoose-decommission.md, §2: "replay after
  the fence reproduces the projections").

  At one ledger head it takes the live admission projections the log server
  holds, replays the whole ledger from genesis with `Log.replay_verified/2`
  (signatures and both chains checked on the very records folded), and
  compares the two. The proof only counts after the fence. The writer's first
  `LegacyWriterFenced` order is selected from that same verified fold
  (`HistoryArchive.Governance`, which also checks governance authority at each
  record's position), never from a derived stream index. A writer whose
  history is kept must have an archive record for the same chapter before
  that fence.

  Run in a fresh process (`mix coop.replay_proof`), the live side is itself a
  restart: the log server rebuilt it from the store on boot. So one report
  covers restart, recovery and an independent verified replay.

  Nothing is written to the ledger. A projection that does not reproduce is
  reported (`"reproduced" => false`, with both digests), not hidden.
  """

  alias CoopSubstrate.{HistoryArchive, Log}
  alias CoopSubstrate.HistoryArchive.Governance
  alias CoopSubstrate.Projections.AdmissionGate, as: Gate

  defmodule Fold do
    @moduledoc false
    # The admission projections and the archive/fence selection, in one
    # verified pass over the same records.
    def init, do: {Gate.init(), Governance.init()}

    def handle_event(env, {gate, governance}),
      do: {Gate.handle_event(env, gate), Governance.handle_event(env, governance)}
  end

  @schema "biz-kit.replay-proof.v1"

  @doc "Prove that replay reproduces the projections after `writer`'s fence in `chapter`."
  def prove(chapter, writer, server \\ Log.server()) do
    {live, {seq, hash}} = Log.read_snapshot(server)

    with {:ok, {replayed, governance}} <-
           Log.replay_verified(Fold, %{global_seq: seq, global_hash: hash}),
         {:ok, fence} <- fence(governance, chapter, writer),
         :ok <- archived(governance, fence, chapter, writer) do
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

  defp fence(%{error: error}, _chapter, _writer) when error != nil, do: {:error, error}

  defp fence(governance, chapter, writer) do
    case governance.fences[{chapter, writer}] do
      nil -> {:error, :not_fenced}
      fence -> {:ok, fence}
    end
  end

  defp archived(governance, fence, chapter, writer) do
    if HistoryArchive.spec(writer) == nil or
         Enum.any?(
           Map.values(governance.archives),
           &(&1.chapter_id == chapter and &1.writer == writer and
               &1.global_seq < fence.global_seq)
         ),
       do: :ok,
       else: {:error, :history_not_archived}
  end

  defp digest(gate),
    do: hex(:crypto.hash(:sha256, :erlang.term_to_binary(gate, [:deterministic])))

  defp hex(nil), do: nil
  defp hex(bytes), do: Base.encode16(bytes, case: :lower)
end
