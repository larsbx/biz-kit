defmodule TaskCore.LegacyImportTest do
  @moduledoc """
  SpruceGoose handover M2 (decision S2a): governance carries a legacy
  task's state, description and place in the legacy hierarchy onto its
  baseline, once, as an attestation rather than a fabricated approval; and
  records each legacy project's roadmaps and workflows as inert structure.

  An imported task is left in shapes every later command already handles,
  so no command against it can raise in the appender.
  """
  use ExUnit.Case, async: true

  alias TaskCore.{Admission, Event, LegacyImport, State, TaskLifecycle}

  defmodule Host do
    @moduledoc false
    def hash(term), do: :crypto.hash(:sha256, :erlang.term_to_binary(term))
  end

  @chapter "acme"
  @scope {"acme", "ops", "kernel"}
  @where %{"tenant_id" => "ops", "project_id" => "kernel"}
  @head %{key_id: "head", pubkey: "head-public-key"}
  @ann %{key_id: "ann-phone", pubkey: "ann-public-key"}
  @intruder %{key_id: "intruder", pubkey: "intruder-key"}

  @roadmaps [
    %{
      "key" => "q4",
      "name" => "Q4",
      "workflows" => [%{"id" => "launch", "name" => "Launch"}, %{"id" => "ops", "name" => "Ops"}]
    }
  ]

  setup do
    s = %{
      state: State.init(Host),
      keys: %{{@chapter, "governance"} => %{"head" => "head-public-key"}}
    }

    # A project needs an eligible owner before any baseline (TaskCore.Projects).
    s =
      s
      |> gov!("TaskOperatorGrantedV1", %{
        "principal_id" => "ann",
        "key_id" => @ann.key_id,
        "pubkey" => {:bytes, @ann.pubkey}
      })
      |> gov!("TaskPrincipalKindDeclaredV1", %{"principal_id" => "ann", "kind" => "human"}, %{})
      |> gov!("TaskProjectOwnerAssignedV1", %{"principal_id" => "ann"})

    %{s: s}
  end

  # -- hierarchy ---------------------------------------------------------------

  describe "legacy hierarchy" do
    test "governance records a project's roadmaps and workflows once", %{s: s} do
      assert admit(event(@intruder, hierarchy()), s) == {:error, :task_governance_not_declared}

      s = fold!(s, event(@head, hierarchy()))

      assert LegacyImport.hierarchy(s.state, @scope) == %{
               project_name: "Kernel",
               roadmaps: %{
                 "q4" => %{name: "Q4", workflows: %{"launch" => "Launch", "ops" => "Ops"}}
               },
               source_digest: {:bytes, Host.hash(:hierarchy)},
               event_id: s.last
             }

      assert admit(event(@head, hierarchy()), s) == {:error, :legacy_hierarchy_already_recorded}
    end

    test "names are non-empty and keys unique", %{s: s} do
      bad = [
        %{"project_name" => " "},
        %{"roadmaps" => "q4"},
        %{"roadmaps" => [%{"key" => "", "name" => "Q4", "workflows" => []}]},
        %{"roadmaps" => [%{"key" => "q4", "name" => "Q4"}]},
        %{"roadmaps" => @roadmaps ++ @roadmaps},
        %{
          "roadmaps" => [
            %{
              "key" => "q4",
              "name" => "Q4",
              "workflows" => [%{"id" => "a", "name" => "A"}, %{"id" => "a", "name" => "B"}]
            }
          ]
        },
        %{
          "roadmaps" => [
            %{"key" => "q4", "name" => "Q4", "workflows" => [%{"id" => "a", "name" => ""}]}
          ]
        }
      ]

      for b <- bad,
          do:
            assert(
              admit(event(@head, hierarchy(b)), s) == {:error, :invalid_legacy_hierarchy},
              inspect(b)
            )
    end
  end

  # -- state attestation -------------------------------------------------------

  describe "legacy state" do
    test "only governance, only on its own unmoved baseline, once", %{s: s} do
      s = s |> fold!(event(@head, hierarchy())) |> fold!(baseline("t1"))

      assert admit(event(@intruder, attest("t1", "queued")), s) ==
               {:error, :task_governance_not_declared}

      assert admit(event(@head, attest("nope", "queued")), s) == {:error, :unknown_task}

      assert admit(event(@head, attest("t1", "queued", %{"legacy_row_id" => "row-other"})), s) ==
               {:error, :legacy_identity_mismatch}

      assert admit(
               event(
                 @head,
                 attest("t1", "queued", %{"source_digest" => {:bytes, Host.hash(:other)}})
               ),
               s
             ) ==
               {:error, :legacy_identity_mismatch}

      assert admit(event(@head, attest("t1", "paused")), s) == {:error, :unknown_state}

      assert admit(event(@head, attest("t1", "queued", %{"roadmap_key" => "q4"})), s) ==
               {:error, :invalid_legacy_placement}

      assert admit(
               event(
                 @head,
                 attest("t1", "queued", %{"roadmap_key" => "q4", "workflow_id" => "nope"})
               ),
               s
             ) ==
               {:error, :invalid_legacy_placement}

      s =
        fold!(
          s,
          event(@head, attest("t1", "in_progress", placed(%{"description" => "Legacy notes"})))
        )

      task = task(s, "t1")

      assert %{state: "in_progress", version: 2, description: "Legacy notes"} = task

      assert task.legacy_import == %{
               event_id: s.last,
               state: "in_progress",
               roadmap_key: "q4",
               workflow_id: "launch"
             }

      # The legacy Definition of Done becomes the task's criteria, with nothing submitted or reviewed.
      assert %{criteria: "Done t1", submission: nil, review: nil} = task.dod

      assert admit(event(@head, attest("t1", "completed")), s) ==
               {:error, :legacy_state_not_attestable}
    end

    test "a task that moved after its baseline is not attestable", %{s: s} do
      s = fold!(s, baseline("t1"))
      moved = put_in(s.state, [:tasks, Access.key({"acme", "ops", "kernel", "t1"}), :version], 2)

      assert admit(event(@head, attest("t1", "queued")), %{s | state: moved}) ==
               {:error, :legacy_state_not_attestable}

      operator_task =
        put_in(
          s.state,
          [:tasks, Access.key({"acme", "ops", "kernel", "t1"}), :baseline_event_id],
          nil
        )

      assert admit(event(@head, attest("t1", "queued")), %{s | state: operator_task}) ==
               {:error, :legacy_identity_mismatch}
    end

    test "placement needs the project's recorded hierarchy", %{s: s} do
      s = fold!(s, baseline("t1"))

      assert admit(event(@head, attest("t1", "queued", placed())), s) ==
               {:error, :invalid_legacy_placement}

      assert admit(event(@head, attest("t1", "queued")), s) == :ok
    end
  end

  # -- totality ----------------------------------------------------------------

  # Every task event type, aimed at an imported task in every lifecycle
  # state, is admitted or refused: none raises in the appender.
  test "no command against an imported task raises", %{s: s} do
    s = fold!(s, event(@head, hierarchy()))

    s =
      Enum.reduce(TaskLifecycle.states(), s, fn state, acc ->
        id = "t-#{state}"
        acc |> fold!(baseline(id)) |> fold!(event(@head, attest(id, "#{state}", placed())))
      end)

    for state <- TaskLifecycle.states(),
        {type, spec} <- Admission.event_types(),
        signer <- [@head, @ann],
        shape <- [:map, :list] do
      payload = Map.merge(sample(spec.payload.required, shape), %{"task_id" => "t-#{state}"})
      payload = Map.merge(payload, @where)

      result =
        try do
          admit(event(signer, type, payload), s)
        rescue
          e -> {:raised, type, state, Exception.message(e)}
        end

      assert match?(:ok, result) or match?({:error, _}, result), inspect(result)
    end
  end

  # -- helpers -----------------------------------------------------------------

  defp sample(fields, shape) do
    Map.new(fields, fn {name, type} ->
      {name,
       case type do
         :string -> "x"
         :int -> 1
         :hash -> {:bytes, Host.hash(name)}
         :pubkey -> {:bytes, "pk"}
         :any when shape == :map -> %{}
         :any -> []
       end}
    end)
  end

  defp hierarchy(extra \\ %{}),
    do:
      Map.merge(
        @where,
        Map.merge(
          %{
            "project_name" => "Kernel",
            "roadmaps" => @roadmaps,
            "source_digest" => {:bytes, Host.hash(:hierarchy)}
          },
          extra
        )
      )

  defp placed(extra \\ %{}),
    do: Map.merge(%{"roadmap_key" => "q4", "workflow_id" => "launch"}, extra)

  defp attest(task, state, extra \\ %{}) do
    Map.merge(
      @where,
      Map.merge(
        %{
          "task_id" => task,
          "legacy_row_id" => "row-#{task}",
          "state" => state,
          "source_digest" => {:bytes, Host.hash(task)}
        },
        extra
      )
    )
  end

  defp baseline(task),
    do:
      event(
        @head,
        "TaskBaselineRecordedV1",
        Map.merge(@where, %{
          "task_id" => task,
          "legacy_row_id" => "row-#{task}",
          "source_digest" => {:bytes, Host.hash(task)},
          "definition_ref" => {:bytes, Host.hash("Done #{task}")},
          "title" => "Baseline #{task}",
          "definition_of_done" => "Done #{task}"
        })
      )

  defp task(s, id), do: s.state.tasks[{"acme", "ops", "kernel", id}]

  defp gov!(s, type, payload, where \\ @where),
    do: fold!(s, event(@head, type, Map.merge(where, payload)))

  defp fold!(s, event) do
    assert admit(event, s) == :ok, "#{event.type} refused: #{inspect(admit(event, s))}"
    %{s | state: State.handle_event(event, s.state)} |> Map.put(:last, event.event_id)
  end

  defp admit(event, s), do: Admission.check(event, %{orchestration: s.state, role_keys: s.keys})

  defp event(signer, %{} = payload) do
    type =
      if Map.has_key?(payload, "roadmaps"),
        do: "TaskLegacyHierarchyRecordedV1",
        else: "TaskLegacyStateAttestedV1"

    event(signer, type, payload)
  end

  defp event(signer, type, payload),
    do: %Event{
      event_id: "e-#{System.unique_integer([:positive])}",
      chapter_id: @chapter,
      type: type,
      payload: payload,
      signers: [signer]
    }
end
