defmodule CoopSubstrate.DerivationsTest do
  @moduledoc """
  SpruceGoose handover M4: `verify_artifact` derivations on the ledger. A
  governance-admitted permit is decided exactly once by a declared executor
  key, with evidence bytes identical to SpruceGoose's, so a restarted or
  racing worker can never record a second outcome.
  """
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{Derivations, Log}
  alias CoopSubstrate.Derivations.Worker
  alias CoopSubstrate.Harness.Artifacts
  alias CoopSubstrate.Projections.Membership

  @chapter "chapter-genesis"

  setup do
    gov = new_member("governance")
    executor = new_member("derivation_executor")

    {:ok, _} = Log.append(declare(gov, gov))
    {:ok, _} = Log.append(declare(gov, executor))

    %{gov: gov, executor: executor}
  end

  defp declare(gov, member),
    do:
      signed_event(gov, "RoleKeyDeclared", %{
        "role" => member.signer.role,
        "key_id" => member.signer.key_id,
        "pubkey" => {:bytes, member.signer.pubkey}
      })

  defp hex(bin), do: Base.encode16(bin, case: :lower)

  defp permit(gov, id, digest_hex, extra \\ %{}),
    do:
      signed_event(
        gov,
        "DerivationPermitAdmittedV1",
        Map.merge(
          %{
            "permit_id" => id,
            "action" => "verify_artifact",
            "task_id" => "tsk-1",
            "repository" => "larsbx/sprucegoose",
            "commit_sha" => String.duplicate("a", 40),
            "input_artifact_digest" => digest_hex
          },
          extra
        )
      )

  defp outcome(executor, payload),
    do: signed_event(executor, "DerivationOutcomeRecordedV1", payload)

  test "evidence bytes are SpruceGoose's sprucegoose-derivation-evidence-v1, byte for byte" do
    p = %{
      "permit_id" => "prm-1",
      "repository" => "larsbx/sprucegoose",
      "commit_sha" => "abc123",
      "input_artifact_digest" => "00ff"
    }

    # lib/spruce_goose/derivations/verify_artifact.ex at larsbx/sprucegoose@beb513d
    assert Derivations.evidence(p) ==
             "sprucegoose-derivation-evidence-v1\n" <>
               "action=verify_artifact\n" <>
               "permit_id=prm-1\n" <>
               "repository=larsbx/sprucegoose\n" <>
               "commit_sha=abc123\n" <>
               "input_artifact_digest=00ff\n" <>
               "result=verified\n"
  end

  test "only governance admits a permit, once, for verify_artifact over a sha256 digest", ctx do
    d = hex(:crypto.hash(:sha256, "x"))
    # The executor's key, claiming governance: not a key governance declared for it.
    posing = put_in(ctx.executor, [:signer, :role], "governance")
    assert {:error, _} = Log.append(permit(posing, "prm-1", d))
    assert {:error, _} = Log.append(permit(ctx.gov, "prm-1", d, %{"action" => "build_release"}))
    assert {:error, _} = Log.append(permit(ctx.gov, "prm-1", "not-a-digest"))
    assert {:ok, _} = Log.append(permit(ctx.gov, "prm-1", d))
    assert {:error, _} = Log.append(permit(ctx.gov, "prm-1", d))
    assert [%{permit_id: "prm-1"}] = Derivations.pending(Log.gate(), @chapter)
  end

  test "a declared executor decides a permit exactly once, with evidence the ledger recomputes",
       ctx do
    d = hex(:crypto.hash(:sha256, "x"))
    {:ok, _} = Log.append(permit(ctx.gov, "prm-1", d))
    [p] = Derivations.pending(Log.gate(), @chapter)
    good = hex(:crypto.hash(:sha256, Derivations.evidence(p.payload)))

    stranger = new_member("derivation_executor")

    assert {:error, _} =
             Log.append(
               outcome(stranger, %{
                 "permit_id" => "prm-1",
                 "outcome" => "succeeded",
                 "evidence_digest" => good
               })
             )

    assert {:error, _} =
             Log.append(
               outcome(ctx.executor, %{
                 "permit_id" => "prm-1",
                 "outcome" => "succeeded",
                 "evidence_digest" => hex(:crypto.hash(:sha256, "forged"))
               })
             )

    assert {:error, _} =
             Log.append(
               outcome(ctx.executor, %{
                 "permit_id" => "prm-9",
                 "outcome" => "succeeded",
                 "evidence_digest" => good
               })
             )

    assert {:error, _} =
             Log.append(outcome(ctx.executor, %{"permit_id" => "prm-1", "outcome" => "failed"}))

    # One shape per outcome: a failure carries no evidence digest.
    assert {:error, _} =
             Log.append(
               outcome(ctx.executor, %{
                 "permit_id" => "prm-1",
                 "outcome" => "failed",
                 "failure_reason" => "x",
                 "evidence_digest" => good
               })
             )

    assert {:ok, _} =
             Log.append(
               outcome(ctx.executor, %{
                 "permit_id" => "prm-1",
                 "outcome" => "succeeded",
                 "evidence_digest" => good
               })
             )

    assert {:error, _} =
             Log.append(
               outcome(ctx.executor, %{
                 "permit_id" => "prm-1",
                 "outcome" => "failed",
                 "failure_reason" => "second thoughts"
               })
             )

    assert Derivations.pending(Log.gate(), @chapter) == []

    assert %{outcome: "succeeded", evidence_digest: ^good} =
             Derivations.outcome(Log.gate(), @chapter, "prm-1")
  end

  test "the worker verifies, stores evidence, and decides each permit once across restarts and races",
       ctx do
    {:ok, input} = Artifacts.put("artifact bytes #{System.unique_integer()}")
    {:ok, _} = Log.append(permit(ctx.gov, "prm-ok", hex(input)))

    {:ok, _} =
      Log.append(
        permit(
          ctx.gov,
          "prm-missing",
          hex(:crypto.hash(:sha256, "never stored #{System.unique_integer()}"))
        )
      )

    signer = Map.put(ctx.executor.signer, :seed, ctx.executor.seed)

    # Two workers at once, as after a restart that overlaps the old one.
    results =
      [fn -> Worker.run_once(@chapter, signer) end, fn -> Worker.run_once(@chapter, signer) end]
      |> Enum.map(&Task.async/1)
      |> Enum.map(&Task.await(&1, 30_000))

    assert Enum.sum(Enum.map(results, &length(&1.recorded))) == 2

    ok = Derivations.outcome(Log.gate(), @chapter, "prm-ok")
    assert ok.outcome == "succeeded"
    {:ok, evidence_hash} = Base.decode16(ok.evidence_digest, case: :lower)
    assert {:ok, _} = Artifacts.verify(evidence_hash)

    assert %{outcome: "failed", failure_reason: "input artifact unavailable or altered"} =
             Derivations.outcome(Log.gate(), @chapter, "prm-missing")

    # A restarted worker finds nothing left to decide.
    assert %{recorded: []} = Worker.run_once(@chapter, signer)

    events = Log.read_all() |> elem(1) |> Enum.filter(&(&1.type == "DerivationOutcomeRecordedV1"))
    assert length(events) == 2

    {:ok, replayed} = Log.replay(Membership)
    assert replayed.derivations == Log.gate().derivations
  end

  test "no outcome is admitted in a chapter that has not declared an executor key", ctx do
    # Governance declared here, but no derivation_executor: the registry's
    # bootstrap rule would otherwise accept any key claiming the role.
    other = [chapter_id: "chapter-other"]

    {:ok, _} =
      Log.append(
        signed_event(ctx.gov, "RoleKeyDeclared", declare(ctx.gov, ctx.gov).payload, other)
      )

    d = hex(:crypto.hash(:sha256, "x"))

    {:ok, _} =
      Log.append(
        signed_event(
          ctx.gov,
          "DerivationPermitAdmittedV1",
          permit(ctx.gov, "prm-o", d).payload,
          other
        )
      )

    anyone = new_member("derivation_executor")
    failed = %{"permit_id" => "prm-o", "outcome" => "failed", "failure_reason" => "nope"}

    assert {:error, {:reject, 0, :executor_not_declared}} =
             Log.append(signed_event(anyone, "DerivationOutcomeRecordedV1", failed, other))

    assert Derivations.pending(Log.gate(), "chapter-other") |> Enum.map(& &1.permit_id) == [
             "prm-o"
           ]
  end

  describe "the scheduler" do
    alias CoopSubstrate.Derivations.Scheduler

    test "decides pending permits on every interval, including ones admitted later", ctx do
      signer = Map.put(ctx.executor.signer, :seed, ctx.executor.seed)
      {:ok, input} = Artifacts.put("scheduled bytes #{System.unique_integer()}")
      {:ok, _} = Log.append(permit(ctx.gov, "prm-a", hex(input)))

      # As the application starts it: one per cluster.
      start_supervised!(
        {BizKit.Cluster.Singleton,
         {Scheduler, chapter: @chapter, interval_ms: 20, signer: fn -> {:ok, signer} end}}
      )

      assert eventually(fn -> Derivations.outcome(Log.gate(), @chapter, "prm-a") end).outcome ==
               "succeeded"

      {:ok, _} = Log.append(permit(ctx.gov, "prm-b", hex(input)))

      assert eventually(fn -> Derivations.outcome(Log.gate(), @chapter, "prm-b") end).outcome ==
               "succeeded"
    end

    test "a pass that fails is logged and the next one still runs", ctx do
      signer = Map.put(ctx.executor.signer, :seed, ctx.executor.seed)
      {:ok, input} = Artifacts.put("retry bytes #{System.unique_integer()}")
      {:ok, _} = Log.append(permit(ctx.gov, "prm-r", hex(input)))
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      # The first pass has no key, the second raises, the third has the key.
      flaky = fn ->
        case Agent.get_and_update(calls, &{&1, &1 + 1}) do
          0 -> {:error, {:key_missing, "derivation_executor"}}
          1 -> raise "disk unreadable"
          _ -> {:ok, signer}
        end
      end

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          pid = start_supervised!({Scheduler, chapter: @chapter, interval_ms: 20, signer: flaky})

          assert eventually(fn -> Derivations.outcome(Log.gate(), @chapter, "prm-r") end).outcome ==
                   "succeeded"

          assert Process.alive?(pid)
        end)

      assert log =~ "key_missing"
      assert log =~ "disk unreadable"
    end

    test "is not started unless configured" do
      refute Enum.any?(Supervisor.which_children(CoopSubstrate.Supervisor), fn {id, _, _, _} ->
               id == Scheduler
             end)
    end
  end

  defp eventually(fun, tries \\ 200) do
    case fun.() do
      nil when tries > 0 ->
        Process.sleep(10)
        eventually(fun, tries - 1)

      result ->
        result
    end
  end
end
