defmodule TaskCore.LegacyImport do
  @moduledoc """
  A retired writer's tasks and hierarchy, carried onto the ledger by
  governance (SpruceGoose handover M2, decisions S2 and S2a,
  docs/architecture/2026-11-24-sprucegoose-mama-handover.md).

    * `TaskLegacyHierarchyRecordedV1`: a legacy project's name, roadmaps and
      workflows, recorded once per project with the digest of the rows read.
      The structure is inert: it places imported tasks and is shown beside
      blueprint hierarchy, but a legacy workflow has no definitions and
      cannot be run. Applying a blueprint is still the only way to create
      runnable hierarchy.
    * `TaskLegacyStateAttestedV1`: the legacy row's lifecycle state,
      description and placement, carried onto that row's own baseline
      (`TaskBaselineRecordedV1`, same legacy row and source digest) before
      anything else has moved it, once. It attests what the legacy writer
      held; it is not an approval, and nothing in the task's history claims
      the approvals the legacy writer recorded.

  An attested task gets the legacy Definition of Done as its criteria, with
  nothing submitted or reviewed, as a workflow run's tasks do at birth: so
  every later command meets the shapes it already handles, and finishing
  still needs an accepted review on the ledger.
  """

  alias TaskCore.{Admission, State, TaskLifecycle}

  @scope %{"tenant_id" => :string, "project_id" => :string}
  @subject Map.put(@scope, "task_id", :string)
  @hierarchy "TaskLegacyHierarchyRecordedV1"
  @attestation "TaskLegacyStateAttestedV1"
  @max_entries 1_000

  def event_types do
    %{
      @hierarchy => %{
        required_roles: ["governance"],
        disclosure_class: :edges,
        stream: {:payload_fields, "task_hierarchy", ~w(tenant_id project_id)},
        payload: %{
          required:
            Map.merge(@scope, %{
              "project_name" => :string,
              "roadmaps" => :any,
              "source_digest" => :hash
            }),
          optional: %{}
        }
      },
      @attestation => %{
        required_roles: ["governance"],
        disclosure_class: :edges,
        stream: {:payload_fields, "tasks", ~w(tenant_id project_id task_id)},
        payload: %{
          required:
            Map.merge(@subject, %{
              "legacy_row_id" => :string,
              "state" => :string,
              "source_digest" => :hash
            }),
          optional: %{
            "description" => :string,
            "roadmap_key" => :string,
            "workflow_id" => :string
          }
        }
      }
    }
  end

  def init, do: %{legacy_hierarchy: %{}}

  @doc "A project's recorded legacy hierarchy, or nil."
  def hierarchy(state, scope), do: state.legacy_hierarchy[scope]

  # -- admission ---------------------------------------------------------------

  def check(%{type: @hierarchy, payload: p} = env, state, keys) do
    with :ok <- Admission.governance_declared(env, keys),
         :ok <- roadmaps(p) do
      if Map.has_key?(state.legacy_hierarchy, State.scope(env)),
        do: {:error, :legacy_hierarchy_already_recorded},
        else: :ok
    end
  end

  def check(%{type: @attestation, payload: p} = env, state, keys) do
    with :ok <- Admission.governance_declared(env, keys),
         {:ok, task} <- fetch_task(state, env),
         :ok <- identity(task, p),
         :ok <- unmoved(task),
         {:ok, _} <- TaskLifecycle.parse(p["state"]),
         :ok <- description(p),
         do: placement(p, state.legacy_hierarchy[State.scope(env)])
  end

  defp fetch_task(state, env) do
    case state.tasks[State.task_key(env)] do
      nil -> {:error, :unknown_task}
      task -> {:ok, task}
    end
  end

  defp identity(%{baseline_event_id: id} = task, p) when is_binary(id) do
    if {task.legacy_row_id, task.source_digest} == {p["legacy_row_id"], p["source_digest"]},
      do: :ok,
      else: {:error, :legacy_identity_mismatch}
  end

  defp identity(_task, _p), do: {:error, :legacy_identity_mismatch}

  # An attestation moves the version past 1, so this also makes it once only.
  defp unmoved(%{state: "inbox", version: 1}), do: :ok

  defp unmoved(_task), do: {:error, :legacy_state_not_attestable}

  defp description(%{"description" => d}) when not is_binary(d) or d == "",
    do: {:error, :empty_task_field}

  defp description(_p), do: :ok

  defp placement(p, tree) do
    case {p["roadmap_key"], p["workflow_id"], tree} do
      {nil, nil, _} ->
        :ok

      {roadmap, workflow, %{roadmaps: roadmaps}}
      when is_binary(roadmap) and is_binary(workflow) ->
        if Map.has_key?(get_in(roadmaps, [roadmap, :workflows]) || %{}, workflow),
          do: :ok,
          else: {:error, :invalid_legacy_placement}

      _ ->
        {:error, :invalid_legacy_placement}
    end
  end

  defp roadmaps(%{"project_name" => name, "roadmaps" => roadmaps})
       when is_list(roadmaps) and length(roadmaps) <= @max_entries do
    valid =
      name?(name) and unique?(roadmaps, "key") and
        Enum.all?(roadmaps, fn
          %{"key" => key, "name" => n, "workflows" => workflows} when is_list(workflows) ->
            name?(key) and name?(n) and length(workflows) <= @max_entries and
              unique?(workflows, "id") and
              Enum.all?(
                workflows,
                &match?(%{"id" => id, "name" => n} when is_binary(id) and is_binary(n), &1)
              ) and
              Enum.all?(workflows, &(name?(&1["id"]) and name?(&1["name"])))

          _ ->
            false
        end)

    if valid, do: :ok, else: {:error, :invalid_legacy_hierarchy}
  end

  defp roadmaps(_p), do: {:error, :invalid_legacy_hierarchy}

  defp name?(v), do: is_binary(v) and String.trim(v) != ""

  defp unique?(entries, field),
    do:
      Enum.all?(entries, &is_map/1) and
        length(Enum.uniq_by(entries, & &1[field])) == length(entries)

  # -- folding -----------------------------------------------------------------

  def handle_event(%{type: @hierarchy, payload: p} = env, state) do
    roadmaps =
      Map.new(p["roadmaps"], fn r ->
        {r["key"],
         %{name: r["name"], workflows: Map.new(r["workflows"], &{&1["id"], &1["name"]})}}
      end)

    put_in(state, [:legacy_hierarchy, Access.key(State.scope(env))], %{
      project_name: p["project_name"],
      roadmaps: roadmaps,
      source_digest: p["source_digest"],
      event_id: env.event_id
    })
  end

  def handle_event(%{type: @attestation, payload: p} = env, state) do
    update_in(state, [:tasks, State.task_key(env)], fn task ->
      %{
        task
        | state: p["state"],
          version: task.version + 1,
          description: p["description"] || task.description,
          last_event_id: env.event_id,
          dod: %{
            event_id: env.event_id,
            criteria: task.definition_of_done,
            definition_ref: task.definition_ref,
            submission: nil,
            review: nil
          }
      }
      |> Map.put(:legacy_import, %{
        event_id: env.event_id,
        state: p["state"],
        roadmap_key: p["roadmap_key"],
        workflow_id: p["workflow_id"]
      })
    end)
  end

  def handle_event(_env, state), do: state
end
