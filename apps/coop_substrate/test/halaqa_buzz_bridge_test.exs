defmodule CoopSubstrate.Halaqa.BuzzBridgeTest do
  use ExUnit.Case, async: true

  alias CoopSubstrate.Halaqa.BuzzBridge

  defp base do
    %{
      "event_id" => "buzz-1",
      "author" => "worker-1",
      "author_signature_valid" => true,
      "member" => true,
      "halaqa_id" => "dispatch-1",
      "charter_hash" => "charter-v1",
      "epoch" => 7,
      "capability" => "dispatch.assignment.create",
      "tool_sort" => "dispatch.write",
      "evidence_grade" => 3,
      "effect" => %{"load" => "L-1", "worker" => "worker-1"},
      "attestation" => %{"type" => "TypedAttestation", "revision" => 1},
      "delegation" => %{
        "id" => "del-1",
        "to" => "worker-1",
        "halaqa_id" => "dispatch-1",
        "not_before" => 1_000,
        "expires_at" => 2_000,
        "basis" => "inherited",
        "active" => true,
        "capabilities" => ["dispatch.assignment.create"],
        "tools" => ["dispatch.write"],
        "recipient_classes" => ["task_delegator"],
        "delegate_class" => "task_delegator",
        "may_delegate" => true,
        "remaining_depth" => 1,
        "purpose" => "dispatch:L-1",
        "parent_purpose" => "dispatch:*",
        "revoked" => false
      },
      "policy" => %{
        "min_evidence" => 2,
        "allowed_tools" => ["dispatch.write"],
        "current_charter_hash" => "charter-v1",
        "current_epoch" => 7,
        "consultation" => "none",
        "now" => 1_500
      }
    }
  end

  # The authority state as it stands when an effect is committed.
  defp authority(input \\ base()), do: fn "del-1" -> Map.take(input, ["delegation", "policy"]) end

  test "P1 valid authorship is not authority" do
    assert {:refused, :missing_delegation, _} =
             BuzzBridge.resolve(Map.delete(base(), "delegation"))
  end

  test "P2 membership is insufficient" do
    input = base() |> Map.delete("delegation") |> Map.put("member", true)
    assert {:refused, :missing_delegation, _} = BuzzBridge.resolve(input)
  end

  test "P3 only typed attestation changes authorization" do
    input = put_in(base(), ["attestation", "type"], "Reaction")
    assert {:refused, :invalid_attestation, _} = BuzzBridge.resolve(input)
  end

  test "P4 delegation must be active and permit the capability" do
    assert {:refused, :inactive_delegation, _} =
             BuzzBridge.resolve(put_in(base(), ["delegation", "active"], false))
  end

  test "P5 context binds halaqa charter and epoch" do
    assert {:refused, :context_mismatch, _} = BuzzBridge.resolve(put_in(base(), ["epoch"], 6))
  end

  test "P6 evidence and tool ceilings fail closed" do
    assert {:refused, :insufficient_evidence, _} =
             BuzzBridge.resolve(put_in(base(), ["evidence_grade"], 1))

    assert {:refused, :tool_not_allowed, _} =
             BuzzBridge.resolve(put_in(base(), ["tool_sort"], "shell.root"))
  end

  test "P7 commitment is appended before execution" do
    {:admitted, certificate, _} = BuzzBridge.resolve(base())
    parent = self()

    append = fn record ->
      send(parent, {:append, record})
      :ok
    end

    execute = fn effect ->
      send(parent, {:execute, effect})
      {:ok, "receipt-1"}
    end

    assert {:ok, _receipt} =
             BuzzBridge.commit_and_execute(certificate, authority(), append, execute)

    assert_receive {:append, %{kind: :pre_effect}}
    assert_receive {:execute, _}
  end

  test "P7 adversarial sibling: failed append invokes no adapter" do
    {:admitted, certificate, _} = BuzzBridge.resolve(base())
    parent = self()

    assert {:error, :durable_append_failed} =
             BuzzBridge.commit_and_execute(
               certificate,
               authority(),
               fn _ -> {:error, :durable_append_failed} end,
               fn _ -> send(parent, :forbidden_effect) end
             )

    refute_receive :forbidden_effect
  end

  test "P8 refusal produces one record and no effect" do
    {:refused, reason, card} = BuzzBridge.resolve(put_in(base(), ["member"], false))
    assert reason == :not_member
    assert card["kind"] == "refused"
    refute Map.has_key?(card, "effect")
  end

  test "P9 certificate effect hash binds execution bytes" do
    {:admitted, certificate, _} = BuzzBridge.resolve(base())
    assert :ok = BuzzBridge.verify_effect(certificate, base()["effect"])

    assert {:error, :effect_hash_mismatch} =
             BuzzBridge.verify_effect(certificate, %{"changed" => true})
  end

  test "P10 replay is idempotent and changed bytes conflict" do
    {:admitted, certificate, _} = BuzzBridge.resolve(base())
    assert {:execute, state} = BuzzBridge.reserve(certificate, %{})
    assert {:duplicate, ^state} = BuzzBridge.reserve(certificate, state)
    changed = %{certificate | effect_hash: :crypto.strong_rand_bytes(32)}
    assert {:error, :idempotency_conflict} = BuzzBridge.reserve(changed, state)
  end

  test "P11 resolution is deterministic across map construction order" do
    reversed = base() |> Enum.reverse() |> Map.new()
    assert BuzzBridge.resolve(base()) == BuzzBridge.resolve(reversed)
  end

  test "P12 projection rebuild cannot mutate ledger state" do
    {:admitted, certificate, card} = BuzzBridge.resolve(base())
    ledger = [certificate]
    assert ledger == BuzzBridge.rebuild_projection(ledger, [card]).ledger
    assert ledger == BuzzBridge.rebuild_projection(ledger, []).ledger
  end

  test "P13 exercise right does not imply delegation right" do
    input = put_in(base(), ["delegation", "may_delegate"], false)

    assert {:error, :delegation_not_permitted} =
             BuzzBridge.delegate(input, %{"class" => "task_delegator"})
  end

  test "P14 recipient class is constrained" do
    assert {:error, :recipient_class_not_allowed} =
             BuzzBridge.delegate(base(), %{"class" => "constitutive_agent"})
  end

  test "P15 inherited delegation depth is finite" do
    input = put_in(base(), ["delegation", "remaining_depth"], 0)

    assert {:error, :delegation_depth_exhausted} =
             BuzzBridge.delegate(input, %{"class" => "task_delegator"})
  end

  test "P16 child purpose stays within parent purpose" do
    assert {:error, :purpose_amplification} =
             BuzzBridge.delegate(base(), %{"class" => "task_delegator", "purpose" => "finance:*"})
  end

  test "P17 constitutive issuance requires charter office provenance" do
    input = put_in(base(), ["delegation", "basis"], "constitutive")
    assert {:refused, :missing_office_provenance, _} = BuzzBridge.resolve(input)
  end

  test "P18 parent revocation blocks uncommitted descendants" do
    input = put_in(base(), ["delegation", "revoked"], true)
    assert {:refused, :delegation_revoked, _} = BuzzBridge.resolve(input)
  end

  test "P19 revocation preserves committed history" do
    {:admitted, certificate, _} = BuzzBridge.resolve(base())
    assert [^certificate] = BuzzBridge.apply_revocation([certificate], "del-1")
  end

  test "P20 orchestrator and invoked actor remain distinct" do
    assert {:error, :actor_separation_required} =
             BuzzBridge.invoke(%{"orchestrator" => "agent-1", "target" => "agent-1"})

    assert {:ok, _} =
             BuzzBridge.invoke(%{
               "orchestrator" => "agent-1",
               "target" => "agent-2",
               "signatures" => ["sig-1", "sig-2"]
             })
  end

  describe "absent or malformed facts never admit" do
    @required [
      ["event_id"],
      ["author"],
      ["author_signature_valid"],
      ["member"],
      ["halaqa_id"],
      ["charter_hash"],
      ["epoch"],
      ["capability"],
      ["tool_sort"],
      ["evidence_grade"],
      ["effect"],
      ["attestation"],
      ["attestation", "type"],
      ["delegation"],
      ["delegation", "id"],
      ["delegation", "to"],
      ["delegation", "halaqa_id"],
      ["delegation", "not_before"],
      ["delegation", "expires_at"],
      ["delegation", "basis"],
      ["delegation", "active"],
      ["delegation", "revoked"],
      ["delegation", "capabilities"],
      ["delegation", "tools"],
      ["delegation", "recipient_classes"],
      ["delegation", "delegate_class"],
      ["delegation", "purpose"],
      ["delegation", "parent_purpose"],
      ["policy"],
      ["policy", "min_evidence"],
      ["policy", "allowed_tools"],
      ["policy", "current_charter_hash"],
      ["policy", "current_epoch"],
      ["policy", "consultation"],
      ["policy", "now"]
    ]

    defp without(input, path), do: input |> pop_in(path) |> elem(1)

    test "the baseline is admitted, so every refusal below has one cause" do
      assert {:admitted, _, _} = BuzzBridge.resolve(base())
    end

    for path <- @required do
      test "#{Enum.join(path, ".")} is required" do
        path = unquote(path)
        assert {:refused, _, _} = BuzzBridge.resolve(without(base(), path))

        for junk <- [nil, "", 3.5, [], [nil]] do
          assert {:refused, _, _} = BuzzBridge.resolve(put_in(base(), path, junk))
        end
      end
    end

    test "a fact missing on both sides of a comparison is not a match" do
      for pair <- [
            [["charter_hash"], ["policy", "current_charter_hash"]],
            [["epoch"], ["policy", "current_epoch"]],
            [["author"], ["delegation", "to"]],
            [["halaqa_id"], ["delegation", "halaqa_id"]],
            [["evidence_grade"], ["policy", "min_evidence"]],
            [["delegation", "purpose"], ["delegation", "parent_purpose"]]
          ] do
        assert {:refused, _, _} = BuzzBridge.resolve(Enum.reduce(pair, base(), &without(&2, &1)))
      end

      for {fact, list} <- [
            {["capability"], ["delegation", "capabilities"]},
            {["delegation", "delegate_class"], ["delegation", "recipient_classes"]}
          ] do
        input = base() |> put_in(fact, nil) |> put_in(list, [nil])
        assert {:refused, _, _} = BuzzBridge.resolve(input)
      end
    end

    test "an unknown fact is reported apart from a known failure" do
      for {path, known, unknown, failed, unresolved} <- [
            {["evidence_grade"], 1, "3", :insufficient_evidence, :evidence_unresolved},
            {["delegation", "revoked"], true, "unknown", :delegation_revoked,
             :revocation_unresolved}
          ] do
        assert {:refused, ^failed, _} = BuzzBridge.resolve(put_in(base(), path, known))
        assert {:refused, ^unresolved, card} = BuzzBridge.resolve(put_in(base(), path, unknown))
        assert {:refused, ^unresolved, _} = BuzzBridge.resolve(without(base(), path))
        assert card["reason"] == Atom.to_string(unresolved)
      end
    end

    test "an unrecognised basis cannot skip the office and purpose checks" do
      input = put_in(base(), ["delegation", "basis"], "ambient")
      assert {:refused, :unknown_delegation_basis, _} = BuzzBridge.resolve(input)
    end

    test "a constitutive delegation with its office on record is admitted" do
      input =
        update_in(
          base(),
          ["delegation"],
          &Map.merge(&1, %{"basis" => "constitutive", "office_ref" => "office-1"})
        )

      assert {:admitted, _, _} = BuzzBridge.resolve(input)
    end
  end

  describe "a delegation binds its recipient, circle and period" do
    test "only the named recipient may rely on it" do
      for path <- [["author"], ["delegation", "to"]] do
        assert {:refused, :delegate_mismatch, _} =
                 BuzzBridge.resolve(put_in(base(), path, "worker-2"))
      end
    end

    test "it holds only in the circle it was given for" do
      for path <- [["halaqa_id"], ["delegation", "halaqa_id"]] do
        assert {:refused, :delegation_context_mismatch, _} =
                 BuzzBridge.resolve(put_in(base(), path, "dispatch-2"))
      end
    end

    test "it holds from not_before up to, but not including, expires_at" do
      at = &BuzzBridge.resolve(put_in(base(), ["policy", "now"], &1))

      for now <- [1_000, 1_999], do: assert({:admitted, _, _} = at.(now))
      for now <- [999, 2_000], do: assert({:refused, :delegation_not_in_force, _} = at.(now))
    end

    test "an empty or reversed period is never in force" do
      for expires_at <- [1_000, 500], now <- [499, 500, 999, 1_000, 1_001] do
        input =
          base()
          |> put_in(["policy", "now"], now)
          |> put_in(["delegation", "expires_at"], expires_at)

        assert {:refused, :delegation_not_in_force, _} = BuzzBridge.resolve(input)
      end
    end

    test "an unknown time is reported apart from a delegation out of force" do
      for path <- [["policy", "now"], ["delegation", "not_before"], ["delegation", "expires_at"]] do
        assert {:refused, :delegation_period_unresolved, _} =
                 BuzzBridge.resolve(without(base(), path))
      end
    end
  end

  describe "authority is checked again at commitment" do
    defp commit(current) do
      {:admitted, certificate, _} = BuzzBridge.resolve(base())
      parent = self()

      BuzzBridge.commit_and_execute(
        certificate,
        fn id ->
          send(parent, {:read, id})
          current
        end,
        fn _ ->
          send(parent, :appended)
          :ok
        end,
        fn _ ->
          send(parent, :executed)
          {:ok, "receipt-1"}
        end
      )
    end

    defp assert_blocked(reason, current) do
      assert {:error, ^reason} = commit(current)
      refute_received :appended
      refute_received :executed
    end

    test "standing authority is read once, then appended, then executed" do
      assert {:ok, "receipt-1"} = commit(base())

      assert {:messages, [{:read, "del-1"}, :appended, :executed]} =
               Process.info(self(), :messages)
    end

    test "a change after resolution blocks the effect" do
      for {path, value, reason} <- [
            {["delegation", "revoked"], true, :delegation_revoked},
            {["delegation", "revoked"], "unknown", :revocation_unresolved},
            {["delegation", "active"], false, :inactive_delegation},
            {["policy", "now"], 2_000, :delegation_not_in_force},
            {["policy", "now"], 999, :delegation_not_in_force},
            {["delegation", "expires_at"], 1_500, :delegation_not_in_force},
            {["policy", "current_epoch"], 8, :context_mismatch},
            {["policy", "current_charter_hash"], "charter-v2", :context_mismatch},
            {["delegation", "id"], "del-2", :delegation_mismatch},
            {["delegation", "halaqa_id"], "dispatch-2", :delegation_context_mismatch},
            {["delegation", "to"], "worker-2", :delegate_mismatch},
            {["delegation", "capabilities"], ["other"], :capability_not_delegated},
            {["delegation", "tools"], ["other"], :tool_not_delegated},
            {["policy", "allowed_tools"], ["other"], :tool_not_allowed},
            {["policy", "min_evidence"], 4, :insufficient_evidence},
            {["delegation", "purpose"], "finance:*", :purpose_amplification}
          ] do
        assert_blocked(reason, put_in(base(), path, value))
      end
    end

    test "an absent or malformed fact blocks the effect" do
      for path <- [
            ["delegation"],
            ["delegation", "id"],
            ["delegation", "to"],
            ["delegation", "capabilities"],
            ["delegation", "tools"],
            ["delegation", "basis"],
            ["delegation", "halaqa_id"],
            ["delegation", "active"],
            ["delegation", "revoked"],
            ["delegation", "not_before"],
            ["delegation", "expires_at"],
            ["policy"],
            ["policy", "now"],
            ["policy", "min_evidence"],
            ["policy", "allowed_tools"],
            ["policy", "current_epoch"],
            ["policy", "current_charter_hash"],
            ["policy", "consultation"]
          ],
          current <- [
            without(base(), path) | Enum.map([nil, "", 3.5, []], &put_in(base(), path, &1))
          ] do
        assert {:error, _} = commit(current)
        refute_received :appended
        refute_received :executed
      end
    end

    test "authority that cannot be read blocks the effect" do
      for current <- [nil, :error, {:error, :unavailable}, %{}],
          do: assert_blocked(:missing_delegation, current)
    end
  end

  describe "the certificate records what the approval relied on" do
    # Each change keeps the proposal admissible.
    @relied_on [
      author: [{["author"], "worker-2"}, {["delegation", "to"], "worker-2"}],
      capability: [{["capability"], "c2"}, {["delegation", "capabilities"], ["c2"]}],
      tool_sort: [
        {["tool_sort"], "t2"},
        {["delegation", "tools"], ["t2"]},
        {["policy", "allowed_tools"], ["t2"]}
      ],
      evidence_grade: [{["evidence_grade"], 9}],
      min_evidence: [{["policy", "min_evidence"], 0}]
    ]

    defp certificate(changes \\ []) do
      input = Enum.reduce(changes, base(), fn {path, value}, acc -> put_in(acc, path, value) end)
      {:admitted, certificate, _} = BuzzBridge.resolve(input)
      certificate
    end

    test "approvals that relied on different facts have different hashes" do
      certificates = [certificate() | Enum.map(@relied_on, fn {_, c} -> certificate(c) end)]
      assert certificates |> Enum.uniq_by(& &1.resolution_hash) |> length() == 6
    end

    test "each fact is readable from the certificate" do
      for {field, [{_, value} | _] = changes} <- @relied_on,
          do: assert(Map.fetch!(certificate(changes), field) == value)
    end

    test "a later clock reading does not change the hash" do
      assert certificate() == certificate([{["policy", "now"], 1_600}])
    end

    test "a certificate altered after approval cannot be committed" do
      for {field, value} <- [author: "worker-2", evidence_grade: 9, tool_sort: "t2", epoch: 8] do
        altered = Map.replace!(certificate(), field, value)
        fail = fn _ -> flunk("must not run") end

        assert {:error, :resolution_hash_mismatch} =
                 BuzzBridge.commit_and_execute(altered, fail, fail, fail)
      end
    end

    test "a fact that cannot be hashed refuses instead of raising" do
      big = 0x8000000000000000

      for changes <- [
            [{["effect"], %{"weight" => 1.5}}],
            [{["effect"], %{"n" => big}}],
            [{["evidence_grade"], big}],
            [{["epoch"], big}, {["policy", "current_epoch"], big}],
            [{["author"], <<255>>}, {["delegation", "to"], <<255>>}]
          ] do
        input =
          Enum.reduce(changes, base(), fn {path, value}, acc -> put_in(acc, path, value) end)

        assert {:refused, :unencodable_proposal, _} = BuzzBridge.resolve(input)
      end
    end
  end

  describe "where the members decide together" do
    @other %{"load" => "L-1", "worker" => "worker-2"}

    # Two workers could take the load. Two origins must stand behind the choice.
    defp consulted(changes \\ []) do
      input =
        base()
        |> put_in(["policy", "consultation"], "required")
        |> Map.merge(%{
          "option" => "worker-1",
          "consultation" => %{
            "inquiry" => %{
              "rules" => [],
              "options" => %{
                "worker-1" => %{
                  "requires" => ["licensed"],
                  "proofs" => [%{"tier" => 1, "source" => "roster-1"}],
                  "effect" => base()["effect"]
                },
                "worker-2" => %{
                  "requires" => ["licensed"],
                  "proofs" => [%{"tier" => 1, "source" => "roster-2"}],
                  "effect" => @other
                }
              },
              "advantages" => %{"nearer" => [1]},
              "order" => ["reconciled", "later", "weighed"],
              "members" => %{"a" => "model-x", "b" => "model-y", "c" => "model-x"},
              "needed" => 2
            },
            "reports" => [["licensed", true]],
            "responses" => [concur("a"), concur("b")]
          }
        })

      Enum.reduce(changes, input, fn {path, value}, acc -> put_in(acc, path, value) end)
    end

    defp concur(member),
      do: %{"member" => member, "about" => "worker-1", "stance" => "concur", "grounds" => []}

    defp objection(grounds \\ ["log-9"]) do
      %{
        "member" => "c",
        "about" => "worker-1",
        "stance" => "object",
        "requirement" => "licensed",
        "maxim" => 10,
        "grounds" => grounds
      }
    end

    defp prefer_other do
      %{
        "member" => "b",
        "about" => "worker-1",
        "stance" => "prefer",
        "better" => "worker-2",
        "advantage" => "nearer",
        "maxim" => 33,
        "grounds" => ["map-3"]
      }
    end

    @responses ["consultation", "responses"]
    @options ["consultation", "inquiry", "options"]

    test "an accepted option is admitted, with its basis on the certificate" do
      assert {:admitted, certificate, _} = BuzzBridge.resolve(consulted())

      assert %{
               "option" => "worker-1",
               "course" => %{"choose" => ["worker-1", "worker-2"]},
               "sources" => ["roster-1"],
               "dissent" => []
             } = certificate.decision
    end

    test "a decision is not authority: the delegation is still required" do
      assert {:refused, :delegation_revoked, _} =
               BuzzBridge.resolve(consulted([{["delegation", "revoked"], true}]))
    end

    test "what the members did not accept is refused" do
      for {changes, reason} <- [
            {[{["option"], nil}], :decision_missing},
            {[{["option"], "worker-3"}], :option_not_open},
            {[{@responses, [concur("a")]}], :concurrence_lacking},
            # Members a and c share an origin.
            {[{@responses, [concur("a"), concur("c")]}], :concurrence_lacking},
            {[{@responses, [concur("a"), concur("stranger")]}], :concurrence_lacking},
            {[{@responses, [concur("a"), concur("b"), prefer_other()]}], :option_not_open},
            {[{@responses, [concur("a"), concur("b"), objection()]}], :decision_referred},
            {[{["consultation", "reports"], []}], :decision_referred},
            {[{["consultation"], nil}], :consultation_malformed}
          ] do
        assert {:refused, ^reason, _} = BuzzBridge.resolve(consulted(changes))
      end
    end

    test "an objection without grounds changes nothing, and is still recorded" do
      responses = [concur("a"), concur("b"), objection([])]

      assert {:admitted, certificate, _} =
               BuzzBridge.resolve(consulted([{@responses, responses}]))

      assert certificate.decision["dissent"] == [objection([])]
    end

    test "an option admits only the effect the members considered" do
      for changes <- [
            [{["effect"], @other}],
            [{["effect", "load"], "L-2"}],
            [{@options ++ ["worker-1", "effect"], nil}]
          ] do
        assert {:refused, :decision_effect_mismatch, _} = BuzzBridge.resolve(consulted(changes))
      end
    end

    test "a course claimed in the proposal is ignored" do
      claimed = %{"option" => "worker-1", "course" => %{"follow" => "worker-1"}}
      input = consulted([{@responses, []}]) |> Map.put("decision", claimed)
      assert {:refused, :concurrence_lacking, _} = BuzzBridge.resolve(input)
    end

    test "naming an option brings the check, even where none is required" do
      input = consulted([{["policy", "consultation"], "none"}, {@responses, []}])
      assert {:refused, :concurrence_lacking, _} = BuzzBridge.resolve(input)
    end

    test "the certificate hash covers the decision" do
      {:admitted, certificate, _} = BuzzBridge.resolve(consulted())
      fail = fn _ -> flunk("must not run") end

      for decision <- [nil, put_in(certificate.decision, ["sources"], ["other"])] do
        assert {:error, :resolution_hash_mismatch} =
                 BuzzBridge.commit_and_execute(
                   %{certificate | decision: decision},
                   fail,
                   fail,
                   fail
                 )
      end
    end

    defp commit_decided(resolved, current) do
      {:admitted, certificate, _} = BuzzBridge.resolve(resolved)
      parent = self()

      append = fn record ->
        send(parent, {:appended, record.decision})
        :ok
      end

      execute = fn _ ->
        send(parent, :executed)
        {:ok, "receipt-1"}
      end

      BuzzBridge.commit_and_execute(certificate, fn "del-1" -> current end, append, execute)
    end

    test "the decision is computed again at commitment, and that one is appended" do
      late = consulted([{@responses, [concur("a"), concur("b"), objection([])]}])
      assert {:ok, "receipt-1"} = commit_decided(consulted(), late)
      assert_received {:appended, %{"dissent" => [_]}}
      assert_received :executed
    end

    test "a change since approval blocks the effect" do
      agreed = [concur("a"), concur("b")]

      for {resolved, changes, reason} <- [
            {consulted(), [{@responses, agreed ++ [objection()]}], :decision_referred},
            {consulted(), [{@responses, agreed ++ [prefer_other()]}], :option_not_open},
            {consulted(), [{@responses, [concur("a")]}], :concurrence_lacking},
            {consulted(), [{["consultation"], nil}], :consultation_malformed},
            {consulted(), [{@options ++ ["worker-1", "effect"], @other}],
             :decision_effect_mismatch},
            # Dropping the requirement does not release what was being decided.
            {consulted(), [{["policy", "consultation"], "none"}, {@responses, []}],
             :concurrence_lacking},
            # Nor does an earlier approval survive a new requirement.
            {base(), [], :decision_missing}
          ] do
        assert {:error, ^reason} = commit_decided(resolved, consulted(changes))
        refute_received {:appended, _}
        refute_received :executed
      end
    end

    test "a decision that cannot be hashed refuses instead of raising" do
      odd = Map.put(concur("a"), "weight", 1.5)

      assert {:refused, :unencodable_proposal, _} =
               BuzzBridge.resolve(consulted([{@responses, [odd, concur("b")]}]))
    end
  end
end
