defmodule TaskCore.LessonWorkflowTest do
  @moduledoc """
  The task core in a host that is not the ledger: a school's lessons, kept
  in memory, with no signatures checked and no store but a map. A lesson is
  a task; its prerequisite lesson a predecessor; the assessment its
  Definition of Done; the learner's work the evidence; the teacher's
  marking the review.
  """
  use ExUnit.Case, async: true

  alias TaskCore.{Admission, Event, Experiments, State, Steps}

  defmodule Host do
    @moduledoc false
    @behaviour TaskCore.Host

    # What the school's store holds, by digest.
    @store Map.new(
             ["Lesson SOP", "Worksheet", "Learner's answers"],
             &{:crypto.hash(:sha256, &1), &1}
           )

    def digest(bytes), do: :crypto.hash(:sha256, bytes)

    @impl true
    def verify_artifact(digest, limit) do
      case @store do
        %{^digest => bytes} when byte_size(bytes) <= limit -> {:ok, byte_size(bytes)}
        %{^digest => _} -> {:error, :too_large}
        _ -> {:error, :not_found}
      end
    end

    @impl true
    def hash(term), do: :crypto.hash(:sha256, :erlang.term_to_binary(term))

    # Blueprints: the school keeps them as encoded terms, by digest.
    @impl true
    def read_blueprint(digest) do
      case Enum.find(
             [curriculum(), curriculum_v2(), experimental_curriculum()],
             &(digest(encode(&1)) == digest)
           ) do
        nil -> {:error, :not_found}
        doc -> {:ok, doc}
      end
    end

    def curriculum do
      {document, _} = Code.eval_file(Path.join(__DIR__, "fixtures/curriculum.exs"))
      document
    end

    def encode(doc) do
      if doc == curriculum(),
        do: File.read!(Path.join(__DIR__, "fixtures/curriculum.exs")),
        else: :erlang.term_to_binary(doc)
    end

    # The second term's revision: fractions gains a test after adding.
    def curriculum_v2 do
      test = %{
        "id" => "test",
        "title" => "End of unit test",
        "definition_of_done" => [%{"id" => "paper", "description" => "The test, marked"}],
        "depends_on" => ["adding"]
      }

      update_in(
        curriculum(),
        ["roadmaps", Access.at(0), "workflows", Access.at(0), "tasks"],
        &(&1 ++ [test])
      )
    end

    def experimental_curriculum do
      update_in(
        curriculum(),
        ["roadmaps", Access.at(0), "workflows", Access.at(0), "tasks", Access.at(1)],
        &Map.put(&1, "experiment", %{
          "hypotheses" => ["A worked example reduces errors."],
          "inputs" => %{"examples" => "count"},
          "outputs" => %{"errors" => "count"},
          "objective" => %{"metric" => "errors", "direction" => "minimize"},
          "constraints" => %{
            "example_budget" => %{
              "on" => "inputs",
              "metric" => "examples",
              "op" => "at_most",
              "limit" => 1
            }
          }
        })
      )
    end
  end

  @chapter "school"
  @scope {@chapter, "year-7", "maths"}
  @where %{"tenant_id" => "year-7", "project_id" => "maths"}

  @head %{key_id: "head", pubkey: "head-public-key"}
  @teacher %{key_id: "teacher-laptop", pubkey: "teacher-public-key"}
  @marker %{key_id: "marker-tablet", pubkey: "marker-public-key"}

  setup do
    school = %{
      state: State.init(Host),
      keys: %{{@chapter, "governance"} => %{"head" => "head-public-key"}}
    }

    school =
      school
      |> admit!(@head, "TaskOperatorGrantedV1", grant("teacher", @teacher), "teacher-grant")
      |> admit!(@head, "TaskReviewerGrantedV1", grant("marker", @marker), "marker-grant")
      # The school's head declares the teacher human and makes them the
      # project's accountable owner, before any work (TaskCore.Projects).
      |> fold!(%Event{
        event_id: "teacher-human",
        chapter_id: @chapter,
        type: "TaskPrincipalKindDeclaredV1",
        payload: %{"principal_id" => "teacher", "kind" => "human"},
        signers: [@head]
      })
      |> admit!(@head, "TaskProjectOwnerAssignedV1", %{"principal_id" => "teacher"})

    school =
      for lesson <- ~w(intro fractions), reduce: school do
        s ->
          admit!(s, @teacher, "TaskCreatedV1", %{
            "principal_id" => "teacher",
            "authorization_event_id" => "teacher-grant",
            "lifecycle_version" => 1,
            "task_id" => lesson,
            "title" => "Lesson: #{lesson}",
            "timing" => %{"schedule" => nil, "due_ms" => nil}
          })
      end

    school =
      for bytes <- ["Lesson SOP", "Worksheet"], reduce: school do
        s -> step!(s, {:record_custody, Host.digest(bytes)}, "custody #{bytes}")
      end

    %{school: school}
  end

  test "a lesson runs from inbox to completed, and its successor waits for it", %{school: s} do
    s = s |> planned("intro", []) |> planned("fractions", ["intro"]) |> ready("intro")

    # Fractions cannot be readied before the introduction is completed.
    assert prepare(s, {:queue, "fractions"}) |> admit(s) == :ok
    s = step!(s, {:queue, "fractions"})
    ready = prepare(s, {:ready, "fractions", %{"worksheet" => "custody Worksheet"}})
    assert admit(ready, s) == {:error, :incomplete_predecessors}

    s =
      s
      |> step!({:start, "intro"})
      |> step!({:record_custody, Host.digest("Learner's answers")}, "answers")

    s = step!(s, {:submit_evidence, "intro", %{"answers" => "answers"}})
    s = step!(s, {:review, "intro", "accept", "All correct"}, nil, @marker, "marker-grant")
    review = s.state.tasks[key("intro")].dod.review.event_id
    s = step!(s, {:complete, "intro", review})

    assert s.state.tasks[key("intro")].state == "completed"

    assert s
           |> step!({:ready, "fractions", %{"worksheet" => "custody Worksheet"}})
           |> state_of("fractions") == "ready"
  end

  test "evidence the store does not hold is refused, and nothing changes", %{school: s} do
    s = s |> planned("intro", []) |> ready("intro") |> step!({:start, "intro"})

    missing = prepare(s, {:record_custody, Host.digest("Never uploaded")}, "missing")
    assert admit(missing, s) == {:error, :not_found}
  end

  test "completing without an accepting review is refused by the lifecycle's own rules", %{
    school: s
  } do
    s = s |> planned("intro", []) |> ready("intro")

    assert prepare(s, {:complete, "intro", "no-review"}) |> admit(s) ==
             {:error, {:invalid_task_transition, "ready", "completed"}}
  end

  describe "a curriculum as a blueprint" do
    test "an experiment stays attached to its workflow task and ranks observations by plan", %{
      school: s
    } do
      {s, blueprint_revision} = apply_blueprint!(s, Host.experimental_curriculum(), "v2")
      assert Experiments.history(s.state.tasks[key("intro")]) == nil

      s =
        step!(
          s,
          {:instantiate, blueprint_revision, "autumn", "fractions",
           %{"intro" => "pilot", "adding" => "next"}},
          "workflow-run"
        )

      task = s.state.tasks[key("pilot")]

      assert [%{revision: 1, event_id: "workflow-run", definition: plan}] =
               Experiments.history(task).revisions

      observe = fn revision, id, time, examples, errors ->
        {:record_experiment_observation, "pilot", revision, id,
         %{
           "observed_at_ms" => time,
           "source" => "classroom worksheet",
           "inputs" => %{"examples" => examples},
           "outputs" => %{"errors" => errors}
         }}
      end

      assert admit(prepare(s, observe.(2, "test", 30, 1, 1)), s) ==
               {:error, :unknown_experiment_revision}

      assert admit(prepare(s, observe.(1, "test", 30, 1, 1.0)), s) ==
               {:error, :invalid_experiment_observation}

      revised = put_in(plan, ["constraints", "example_budget", "limit"], 2)

      edit =
        prepare(s, {:define_experiment, "pilot", 1, revised, "The lesson now has more time."})

      s = fold!(s, edit)
      assert admit(edit, s) == {:error, {:stale_experiment_revision, 1, 2}}

      late = prepare(s, observe.(1, "late", 10, 1, 3))
      assert admit(%{late | signers: [@marker]}, s) == {:error, :task_operator_key_mismatch}

      s =
        s
        |> step!(observe.(1, "over-budget", 20, 2, 0))
        |> fold!(late)
        |> step!(observe.(1, "same-score-later", 40, 1, 2))
        |> step!(observe.(1, "better", 30, 1, 2))
        |> step!(observe.(2, "over-budget", 20, 2, 0))

      assert admit(late, s) == {:error, :experiment_observation_exists}

      assert %{
               revision: 2,
               observation_count: 5,
               revisions: [previous, current]
             } = Experiments.history(s.state.tasks[key("pilot")])

      assert previous.best_observation_id == "better"

      assert Enum.map(previous.observations, &{&1.id, &1.violated_constraints}) ==
               [
                 {"late", []},
                 {"over-budget", ["example_budget"]},
                 {"better", []},
                 {"same-score-later", []}
               ]

      assert current.best_observation_id == "over-budget"
      assert Map.delete(s.state.tasks[key("pilot")], :experiment) == Map.delete(task, :experiment)
      assert s.state.tasks[key("next")].blueprint.predecessor_ids == ["pilot"]
    end

    test "applying it builds the hierarchy; a run creates every lesson", %{school: s} do
      {s, revision} = apply_blueprint!(s, Host.curriculum(), "v1")

      assert %{name: "Year 7 maths", roadmaps: %{"autumn" => %{workflows: workflows}}} =
               s.state.hierarchy[@scope]

      assert workflows == %{"fractions" => %{name: "Fractions", revision: revision}}

      run = %{"intro" => "intro-7a", "adding" => "adding-7a"}
      s = step!(s, {:instantiate, revision, "autumn", "fractions", run})

      intro = s.state.tasks[key("intro-7a")]
      adding = s.state.tasks[key("adding-7a")]

      assert {intro.state, intro.title, intro.description} ==
               {"inbox", "Introducing fractions", "Halves, thirds and quarters"}

      assert adding.dod.criteria == [%{"id" => "quiz", "description" => "quiz, done"}]
      assert adding.blueprint.predecessor_ids == ["intro-7a"]
      assert intro.blueprint.artifact_requirements == ["worksheet"]

      # Readiness binds digests, and keeps the blueprint's predecessors and inputs.
      s = step!(s, {:propose, "adding-7a"})

      wrong = %{
        "artifact_requirements" => %{},
        "predecessor_ids" => [],
        "sop_digest" => {:bytes, Host.digest("Lesson SOP")}
      }

      assert govern(s, "adding-7a", "TaskReadinessDefinedV1", wrong) ==
               {:error, :blueprint_readiness_mismatch}

      s =
        govern!(s, "adding-7a", "TaskReadinessDefinedV1", %{
          wrong
          | "predecessor_ids" => ["intro-7a"]
        })

      assert s.state.tasks[key("adding-7a")].readiness.predecessor_ids == ["intro-7a"]
    end

    test "Git-defined lessons progress through prerequisites, evidence and review", %{school: s} do
      {document, source} = git_curriculum!()
      {:ok, blueprint} = TaskCore.Blueprint.normalize(document)
      applied = blueprint_event(document, blueprint, "v1")
      applied = %{applied | payload: Map.merge(applied.payload, source)}
      s = fold!(s, applied)
      revision = applied.event_id
      assert s.state.blueprints[revision].source.commit == source["commit"]

      s =
        step!(
          s,
          {:instantiate, revision, "autumn", "fractions", %{"intro" => "i", "adding" => "a"}}
        )

      s =
        Enum.reduce(
          [{"i", [], %{"worksheet" => {:bytes, Host.digest("Worksheet")}}}, {"a", ["i"], %{}}],
          s,
          fn {id, predecessors, inputs}, acc ->
            acc
            |> step!({:propose, id})
            |> govern!(id, "TaskReadinessDefinedV1", %{
              "artifact_requirements" => inputs,
              "predecessor_ids" => predecessors,
              "sop_digest" => {:bytes, Host.digest("Lesson SOP")}
            })
            |> step!({:acknowledge_sop, id, "custody Lesson SOP"})
            |> step!({:queue, id})
          end
        )

      assert admit(prepare(s, {:ready, "a", %{}}), s) == {:error, :incomplete_predecessors}
      s = s |> step!({:ready, "i", %{"worksheet" => "custody Worksheet"}}) |> step!({:start, "i"})
      s = step!(s, {:record_custody, Host.digest("Learner's answers")}, "curriculum-work")
      s = step!(s, {:submit_evidence, "i", %{"worksheet" => "curriculum-work"}})
      s = step!(s, {:review, "i", "accept", "Correct"}, nil, @marker, "marker-grant")
      s = step!(s, {:complete, "i", s.state.tasks[key("i")].dod.review.event_id})
      s = step!(s, {:ready, "a", %{}})
      assert state_of(s, "a") == "ready"
      assert s.state.tasks[key("i")].blueprint.revision_event_id == revision
    end

    test "blueprint runs reject another lifecycle version before creating tasks", %{school: s} do
      {s, revision} = apply_blueprint!(s, Host.curriculum(), "v1")

      run =
        prepare(
          s,
          {:instantiate, revision, "autumn", "fractions", %{"intro" => "i", "adding" => "a"}}
        )

      assert admit(put_in(run.payload["lifecycle_version"], 2), s) ==
               {:error, :unsupported_task_lifecycle}

      refute Map.has_key?(s.state.tasks, key("i"))
    end

    test "a run is new work: refused while the project has no owner", %{school: s} do
      {s, revision} = apply_blueprint!(s, Host.curriculum(), "a1")
      ids = %{"intro" => "i", "adding" => "a"}

      # Governance can apply a blueprint without an owner; a run cannot start.
      ownerless = %{s | state: %{s.state | projects: %{}}}

      assert admit(
               prepare(ownerless, {:instantiate, revision, "autumn", "fractions", ids}),
               ownerless
             ) ==
               {:error, :project_has_no_owner}

      assert admit(prepare(s, {:instantiate, revision, "autumn", "fractions", ids}), s) == :ok
    end

    test "a run names every definition with new, distinct tasks", %{school: s} do
      {s, revision} = apply_blueprint!(s, Host.curriculum(), "v1")
      run = &prepare(s, {:instantiate, revision, "autumn", "fractions", &1})

      for ids <- [
            %{"intro" => "a"},
            %{"intro" => "a", "adding" => "a"},
            %{"intro" => "a", "adding" => "b", "extra" => "c"},
            %{"intro" => "a", "adding" => "no spaces"}
          ],
          do: assert(admit(run.(ids), s) == {:error, :invalid_workflow_run})

      assert admit(run.(%{"intro" => "intro", "adding" => "b"}), s) == {:error, :task_exists}

      assert admit(prepare(s, {:instantiate, revision, "autumn", "decimals", %{}}), s) ==
               {:error, :unknown_workflow}
    end

    test "a new revision governs the workflow; runs of the old one are refused", %{school: s} do
      {s, v1} = apply_blueprint!(s, Host.curriculum(), "v1")
      {s, v2} = apply_blueprint!(s, Host.curriculum_v2(), "v2")

      assert s.state.hierarchy[@scope].roadmaps["autumn"].workflows["fractions"].revision == v2

      old = %{"intro" => "i", "adding" => "a"}

      assert admit(prepare(s, {:instantiate, v1, "autumn", "fractions", old}), s) ==
               {:error, :stale_blueprint_revision}

      s = step!(s, {:instantiate, v2, "autumn", "fractions", Map.put(old, "test", "t")})
      assert s.state.tasks[key("t")].blueprint.predecessor_ids == ["a"]
    end

    test "only the stored, matching blueprint of this project, once per source", %{school: s} do
      doc = Host.curriculum()
      {:ok, blueprint} = TaskCore.Blueprint.normalize(doc)
      applied = blueprint_event(doc, blueprint, "v1")

      assert admit(%{applied | signers: [@teacher]}, s) == {:error, :task_governance_not_declared}

      tampered = put_in(blueprint, ["project", "name"], "Something else")
      assert admit(blueprint_event(doc, tampered, "v1"), s) == {:error, :blueprint_mismatch}

      unknown = Map.put(applied.payload, "manifest_digest", {:bytes, Host.digest("nothing")})
      assert admit(%{applied | payload: unknown}, s) == {:error, :not_found}

      bad_source = Map.put(applied.payload, "commit", "main")
      assert admit(%{applied | payload: bad_source}, s) == {:error, :invalid_blueprint_source}

      # SHA-256 object IDs are refused until a verifier checks them.
      sha256 = Map.put(applied.payload, "commit", String.duplicate("a", 64))
      assert admit(%{applied | payload: sha256}, s) == {:error, :invalid_blueprint_source}

      elsewhere = Map.put(applied.payload, "project_id", "english")
      assert admit(%{applied | payload: elsewhere}, s) == {:error, :blueprint_project_mismatch}

      s = fold!(s, applied)

      assert admit(blueprint_event(doc, blueprint, "v1"), s) ==
               {:error, :blueprint_already_applied}
    end
  end

  # An offline Git repository, with real commit/tree identities. Only the
  # trusted Elixir fixture is evaluated; a production host uses a data decoder.
  defp git_curriculum! do
    directory = Path.join(System.tmp_dir!(), "curriculum-#{System.unique_integer([:positive])}")
    File.mkdir_p!(directory)
    on_exit(fn -> File.rm_rf!(directory) end)
    bytes = File.read!(Path.join(__DIR__, "fixtures/curriculum.exs"))
    File.write!(Path.join(directory, "curriculum.exs"), bytes)

    git = fn args ->
      {output, 0} = System.cmd("git", args, cd: directory, stderr_to_stdout: true)
      String.trim(output)
    end

    git.(["init", "--quiet"])
    git.(["add", "curriculum.exs"])

    git.([
      "-c",
      "user.name=School fixture",
      "-c",
      "user.email=fixture@example.invalid",
      "commit",
      "--quiet",
      "-m",
      "Pin curriculum"
    ])

    commit = git.(["rev-parse", "HEAD"])
    tree = git.(["rev-parse", "HEAD^{tree}"])
    {pinned, 0} = System.cmd("git", ["show", "#{commit}:curriculum.exs"], cd: directory)
    assert pinned == bytes
    {document, _} = Code.eval_string(pinned)

    {document,
     %{
       "repository" => "school/curriculum",
       "commit" => commit,
       "tree" => tree,
       "path" => "curriculum.exs"
     }}
  end

  defp apply_blueprint!(s, doc, commit) do
    {:ok, blueprint} = TaskCore.Blueprint.normalize(doc)
    event = blueprint_event(doc, blueprint, commit)
    {fold!(s, event), event.event_id}
  end

  defp blueprint_event(doc, blueprint, commit) do
    event(
      @head,
      "TaskBlueprintAppliedV1",
      Map.merge(@where, %{
        "repository" => "school/curriculum",
        "commit" => String.duplicate(if(commit == "v1", do: "a", else: "b"), 40),
        "tree" => String.duplicate("c", 40),
        "path" => "apps/task_core/test/fixtures/curriculum.exs",
        "manifest_digest" => {:bytes, Host.digest(Host.encode(doc))},
        "blueprint" => blueprint
      }),
      nil
    )
  end

  # -- the school's side: build, check, fold ---------------------------------

  defp planned(s, lesson, prerequisites) do
    s
    |> step!({:propose, lesson})
    |> govern!(lesson, "TaskDoDDefinedV1", %{
      "criteria" => [%{"id" => "answers", "description" => "The worksheet, answered"}]
    })
    |> govern!(lesson, "TaskReadinessDefinedV1", %{
      "artifact_requirements" => %{"worksheet" => {:bytes, Host.digest("Worksheet")}},
      "predecessor_ids" => prerequisites,
      "sop_digest" => {:bytes, Host.digest("Lesson SOP")}
    })
    |> step!({:acknowledge_sop, lesson, "custody Lesson SOP"})
  end

  defp ready(s, lesson) do
    s
    |> step!({:queue, lesson})
    |> step!({:ready, lesson, %{"worksheet" => "custody Worksheet"}})
  end

  defp grant(principal, signer),
    do: %{
      "principal_id" => principal,
      "key_id" => signer.key_id,
      "pubkey" => {:bytes, signer.pubkey}
    }

  defp govern!(s, lesson, type, payload), do: fold!(s, governed(s, lesson, type, payload))
  defp govern(s, lesson, type, payload), do: admit(governed(s, lesson, type, payload), s)

  defp governed(s, lesson, type, payload) do
    expected = s.state.tasks[key(lesson)].version
    payload = Map.merge(payload, %{"task_id" => lesson, "expected_version" => expected})
    event(@head, type, Map.merge(@where, payload), nil)
  end

  # A person's step, as `TaskCore.Steps` builds it from the state.
  defp prepare(s, action, id \\ nil, signer \\ @teacher, grant \\ "teacher-grant") do
    principal = if signer == @marker, do: "marker", else: "teacher"

    actor = %{
      "principal_id" => principal,
      "authorization_event_id" => grant,
      "lifecycle_version" => 1
    }

    {:ok, type, payload} = Steps.command(s.state, @scope, action, actor)
    event(signer, type, payload, id)
  end

  defp step!(s, action, id \\ nil, signer \\ @teacher, grant \\ "teacher-grant"),
    do: fold!(s, prepare(s, action, id, signer, grant))

  defp admit!(s, signer, type, payload, id \\ nil),
    do: fold!(s, event(signer, type, Map.merge(@where, payload), id))

  defp fold!(s, event) do
    assert admit(event, s) == :ok, "#{event.type} refused"
    %{s | state: State.handle_event(event, s.state)}
  end

  defp admit(event, s), do: Admission.check(event, %{orchestration: s.state, role_keys: s.keys})

  defp event(signer, type, payload, id) do
    %Event{
      event_id: id || "e-#{System.unique_integer([:positive])}",
      chapter_id: @chapter,
      type: type,
      payload: payload,
      signers: [signer]
    }
  end

  defp key(lesson), do: {@chapter, "year-7", "maths", lesson}
  defp state_of(s, lesson), do: s.state.tasks[key(lesson)].state
end
