defmodule CoopSubstrate.ReplayProofTest do
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{Log, ReplayProof}

  @chapter "chapter-genesis"

  setup do
    gov = new_member("governance")

    {:ok, _} =
      Log.append(
        signed_event(gov, "RoleKeyDeclared", %{
          "role" => "governance",
          "key_id" => gov.signer.key_id,
          "pubkey" => {:bytes, gov.signer.pubkey}
        })
      )

    {:ok, _} = Log.append(CoopSubstrate.TaskTimingFixtures.project_owner(gov))
    %{gov: gov}
  end

  defp archive!(c, writer \\ "spruce_goose"),
    do:
      {:ok, _} =
        Log.append(
          signed_event(c.gov, "LegacyHistoryArchived", %{
            "writer" => writer,
            "manifest_sha256" => String.duplicate("a", 64)
          })
        )

  defp fence!(c, writer \\ "spruce_goose"),
    do:
      {:ok, _} =
        Log.append(
          signed_event(c.gov, "LegacyWriterFenced", %{"writer" => writer, "reason" => "cutover"})
        )

  test "after the fence, verified replay reproduces the live projections", c do
    # Some task state, so the comparison covers the orchestration projections.
    {:ok, _} =
      Log.append(
        signed_event(c.gov, "TaskBaselineRecordedV1", %{
          "tenant_id" => "tenant-1",
          "project_id" => "project-1",
          "task_id" => "task-a",
          "legacy_row_id" => "00000000-0000-0000-0000-00000000000a",
          "title" => "Carried",
          "definition_of_done" => "Filed",
          "source_digest" => {:bytes, :crypto.hash(:sha256, "a")},
          "definition_ref" => {:bytes, :crypto.hash(:sha256, "Carried")}
        })
      )

    archive!(c)
    {:ok, [fenced]} = fence!(c)

    assert {:ok, proof} = ReplayProof.prove(@chapter, "spruce_goose")
    # The fence is the record admitted in the verified prefix, not an index entry.
    assert proof["fence"]["event_id"] == fenced.event_id
    {_gate, {seq, hash}} = Log.read_snapshot()

    assert %{
             "reproduced" => true,
             "head" => %{"global_seq" => ^seq},
             "fence" => %{"event_id" => _, "global_seq" => fence_seq}
           } = proof

    assert proof["head"]["global_hash"] == Base.encode16(hash, case: :lower)
    assert fence_seq <= seq
    assert proof["live_projection_sha256"] == proof["replayed_projection_sha256"]
    assert Jason.encode!(proof)
    assert map_size(elem(Log.read_snapshot(), 0).orchestration.tasks) == 1
  end

  test "no proof before the writer is fenced", c do
    assert {:error, :not_fenced} = ReplayProof.prove(@chapter, "spruce_goose")
    archive!(c)
    assert {:error, :not_fenced} = ReplayProof.prove(@chapter, "spruce_goose")
    assert {:error, :not_fenced} = ReplayProof.prove("chapter-other", "spruce_goose")
  end

  test "a projection the ledger does not reproduce is reported, not hidden", c do
    archive!(c)
    fence!(c)
    # A live state the log never admitted: the server's gate, altered in place.
    :sys.replace_state(Log.server(), fn state ->
      update_in(state.gate.legacy_archived_writers, &MapSet.put(&1, {"forged", "x"}))
    end)

    assert {:ok, %{"reproduced" => false} = proof} = ReplayProof.prove(@chapter, "spruce_goose")
    assert proof["live_projection_sha256"] != proof["replayed_projection_sha256"]
  end

  test "mix coop.replay_proof writes the proof to a new file and never overwrites one", c do
    archive!(c)
    fence!(c)
    out = Path.join(System.tmp_dir!(), "replay-#{System.unique_integer([:positive])}.json")
    on_exit(fn -> File.rm(out) end)
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    run = fn ->
      Mix.Tasks.Coop.ReplayProof.run(~w(spruce_goose --chapter #{@chapter} --out #{out}))
    end

    run.()
    assert_received {:mix_shell, :info, ["replay reproduced the projections at " <> _]}
    assert %{"reproduced" => true} = out |> File.read!() |> Jason.decode!()
    assert_raise Mix.Error, ~r/never overwritten/, run
    assert_raise Mix.Error, ~r/usage/, fn -> Mix.Tasks.Coop.ReplayProof.run([]) end
  end
end
