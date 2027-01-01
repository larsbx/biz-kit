defmodule CoopSubstrate.Feed.View do
  @moduledoc """
  What a change-feed client sees of one project: its tasks, suggestions,
  delegations and custody receipts, each reduced to a whitelisted, JSON-safe
  value (docs/architecture/2026-10-18-change-feed.md). A task carries its
  readiness definition and SOP acknowledgement, who started it, and its
  evidence submission and review (not the evidence), and a receipt its
  digest, so a person's device can take each lifecycle step
  (docs/architecture/2026-10-19-lifecycle.md, 2026-10-19-execution.md). A
  cancelled task carries who cancelled it (governance: none) and why
  (2026-10-19-cancel-reopen.md). A task carries its todos in the order they
  were added, and its readiness the SOP's version if governance named one
  (2026-10-20-sprucegoose-salvage.md).

  A project's view also carries its reader's own **devices** (`Devices.of/3`:
  operator and reviewer grants in the project, administrator keys of the
  chapter), so a person's page follows its access as it is granted and
  revoked (docs/architecture/2026-10-19-live-view.md). Another person's
  devices never appear; a view read without a reader has none.

  It carries the project's **workflows** under the blueprint revisions now
  governing them, and a task a workflow run made carries its `blueprint`:
  the revision, roadmap, workflow and definition it came from, its
  predecessors and its input names
  (docs/architecture/2026-10-20-workflow-view.md).

  A **chapter's** view, scope `{chapter}`, is for its administrators: its
  **projects** (`Administrators.projects/2`, keyed `tenant/project`, each
  part URI-encoded) and its **administrators** (`Administrators.keys/2`).

  Pure. `select/3` reads a view out of the membership projection; `diff/2`
  gives the changes between two views as whole-entity upserts; `apply/2`
  replays them. A client applying the diffs of successive views holds the
  latest view, however the events between them were batched.

  Derived fields (`delegation.delegator_grant_active`) are part of the value,
  so a change that affects an entity without touching its record (revoking the
  operator grant behind a delegation) still reaches the client.
  """

  alias CoopSubstrate.{Administrators, Devices}

  @project_kinds [:tasks, :suggestions, :delegations, :receipts, :devices, :workflows]
  @chapter_kinds [:projects, :administrators]

  @type project :: {chapter_id :: String.t(), tenant_id :: String.t(), project_id :: String.t()}
  @type scope :: project() | {chapter_id :: String.t()}
  @type kind ::
          :tasks
          | :suggestions
          | :delegations
          | :receipts
          | :devices
          | :workflows
          | :projects
          | :administrators
  @type t :: %{kind() => %{String.t() => map()}}
  @type change :: %{kind: kind(), id: String.t(), value: map() | nil}

  @doc "The empty view of a scope's shape: a project's (the default) or a chapter's."
  @spec empty(scope()) :: t()
  def empty(scope \\ {nil, nil, nil}), do: Map.new(kinds(scope), &{&1, %{}})

  defp kinds({_chapter}), do: @chapter_kinds
  defp kinds({_, _, _}), do: @project_kinds

  @doc "The view of `scope` as `principal` reads it (nil: no reader, so no devices)."
  @spec select(map(), scope(), String.t() | nil) :: t()
  def select(gate, scope, principal \\ nil)

  def select(gate, {chapter}, _principal) do
    %{
      projects:
        Map.new(
          Administrators.projects(gate.orchestration, chapter),
          &{project_id(&1), json(&1)}
        ),
      administrators:
        Map.new(Administrators.keys(gate, chapter), &{&1.key_id, Map.delete(&1, :key_id)})
    }
  end

  def select(gate, {_, _, _} = scope, principal) do
    o = gate.orchestration

    %{
      tasks: tasks(gate, scope),
      suggestions:
        for({id, s} <- o.suggestions, in_scope?(s, scope), into: %{}, do: {id, suggestion(s)}),
      delegations:
        for(
          {id, d} <- o.delegations,
          in_scope?(d, scope),
          into: %{},
          do: {id, delegation(d, o.grants)}
        ),
      receipts:
        for(
          {id, r} <- o.custody_receipts,
          in_scope?(r, scope),
          into: %{},
          do: {id, json(Map.take(r, [:digest, :principal_id]))}
        ),
      devices: Map.new(Devices.of(gate, principal, scope), &{&1.id, Map.delete(&1, :id)}),
      workflows: workflows(o, scope)
    }
  end

  @doc "The existing project task projection, before transport-specific field selection."
  def tasks(gate, {chapter, tenant, project}) do
    for {{^chapter, ^tenant, ^project, id}, record} <- gate.orchestration.tasks, into: %{} do
      {id, task(record)}
    end
  end

  @doc "One task at its full ledger key, with the same disclosure as the project feed."
  def fetch_task(gate, {chapter, tenant, project}, id) do
    case gate.orchestration.tasks[{chapter, tenant, project, id}] do
      nil ->
        {:error, :unknown_task}

      record ->
        view = Map.put(task(record), :task_id, id)
        {:ok, put_experiment(view, TaskCore.Experiments.history(record))}
    end
  end

  @doc "The scoped hierarchy, including projects without an applied blueprint."
  def hierarchy(gate, scope) do
    o = gate.orchestration

    case {o.hierarchy[scope], o.projects[scope]} do
      {nil, nil} ->
        {:error, :unknown_project}

      {tree, _project} ->
        roadmaps =
          for {key, roadmap} <- Enum.sort((tree && tree.roadmaps) || %{}) do
            workflows =
              for {id, %{revision: revision}} <- Enum.sort(roadmap.workflows) do
                %{blueprint: blueprint, source: source} = o.blueprints[revision]
                {:ok, workflow} = TaskCore.Blueprint.workflow(blueprint, key, id)

                %{
                  workflow_id: id,
                  name: workflow["name"],
                  revision_event_id: revision,
                  source: source,
                  definitions: workflow["tasks"]
                }
              end

            %{roadmap_key: key, name: roadmap.name, workflows: workflows}
          end

        {:ok,
         json(%{
           name: tree && tree.name,
           owner: TaskCore.Projects.owner(o, scope),
           roadmaps: roadmaps,
           legacy: legacy_hierarchy(TaskCore.LegacyImport.hierarchy(o, scope))
         })}
    end
  end

  # Imported structure (SpruceGoose handover M2): inert, so shown apart from
  # the blueprint hierarchy that can be run.
  defp legacy_hierarchy(nil), do: nil

  defp legacy_hierarchy(tree),
    do: %{
      project_name: tree.project_name,
      roadmaps:
        for {key, roadmap} <- Enum.sort(tree.roadmaps) do
          %{
            roadmap_key: key,
            name: roadmap.name,
            workflows:
              for({id, name} <- Enum.sort(roadmap.workflows), do: %{workflow_id: id, name: name})
          }
        end
    }

  @doc "Direct predecessor and successor edges, with the events that defined them."
  def dependencies(gate, {chapter, tenant, project}, task_id) do
    all = gate.orchestration.tasks

    case all[{chapter, tenant, project, task_id}] do
      nil ->
        {:error, :unknown_task}

      task ->
        {ids, origin} = dependency_definition(task)

        predecessors =
          for id <- Enum.sort(ids) do
            %{task_id: id, state: all[{chapter, tenant, project, id}][:state], defined_by: origin}
          end

        successors =
          for {{^chapter, ^tenant, ^project, id}, other} <- all,
              {ids, origin} = dependency_definition(other),
              task_id in ids do
            %{task_id: id, state: other.state, defined_by: origin}
          end

        {:ok,
         %{
           chapter_id: chapter,
           tenant_id: tenant,
           project_id: project,
           task_id: task_id,
           state: task.state,
           version: task.version,
           blocked: Enum.any?(predecessors, &(&1.state != "completed")),
           predecessors: predecessors,
           successors: Enum.sort_by(successors, & &1.task_id)
         }}
    end
  end

  defp dependency_definition(%{readiness: %{predecessor_ids: ids, event_id: event_id}}),
    do: {ids, %{kind: "readiness", event_id: event_id}}

  defp dependency_definition(%{blueprint: %{predecessor_ids: ids, run_event_id: event_id}}),
    do: {ids, %{kind: "workflow_run", event_id: event_id}}

  defp dependency_definition(_), do: {[], nil}

  # Every workflow the project's blueprints define, under the revision now
  # governing it, keyed `roadmap/workflow` (each part URI-encoded), with its
  # definitions in the blueprint's order: what a person needs to run it.
  defp workflows(o, scope) do
    for {roadmap_key, roadmap} <- get_in(o, [:hierarchy, scope, :roadmaps]) || %{},
        {workflow_id, %{revision: revision}} <- roadmap.workflows,
        into: %{} do
      %{blueprint: blueprint, source: source} = o.blueprints[revision]
      {:ok, workflow} = TaskCore.Blueprint.workflow(blueprint, roadmap_key, workflow_id)

      {URI.encode_www_form(roadmap_key) <> "/" <> URI.encode_www_form(workflow_id),
       json(%{
         roadmap_key: roadmap_key,
         roadmap_name: roadmap.name,
         workflow_id: workflow_id,
         name: workflow["name"],
         revision_event_id: revision,
         source: Map.take(source, [:repository, :commit, :path]),
         definitions:
           Enum.map(workflow["tasks"], &Map.take(&1, ~w(id title description depends_on)))
       })}
    end
  end

  defp project_id(p),
    do: URI.encode_www_form(p.tenant_id) <> "/" <> URI.encode_www_form(p.project_id)

  @doc "Entities whose value differs, in a stable order; `value: nil` would mean removed."
  @spec diff(t(), t()) :: [change()]
  def diff(old, new) do
    for kind <- @project_kinds ++ @chapter_kinds,
        Map.has_key?(new, kind),
        id <-
          old[kind]
          |> Map.keys()
          |> Enum.concat(Map.keys(new[kind]))
          |> Enum.uniq()
          |> Enum.sort(),
        old[kind][id] != new[kind][id],
        do: %{kind: kind, id: id, value: new[kind][id]}
  end

  @spec apply(t(), [change()]) :: t()
  def apply(view, changes) do
    Enum.reduce(changes, view, fn
      %{kind: kind, id: id, value: nil}, acc -> update_in(acc, [kind], &Map.delete(&1, id))
      %{kind: kind, id: id, value: value}, acc -> put_in(acc, [kind, id], value)
    end)
  end

  # -- public values ----------------------------------------------------------------

  defp in_scope?(entity, {chapter, tenant, project}),
    do: {entity.chapter_id, entity.tenant_id, entity.project_id} == {chapter, tenant, project}

  defp task(t) do
    t
    |> Map.take(~w(state version title description definition_of_done timing timing_version
                   timing_delegation_id last_event_id started_by cancellation artifact_sources)a)
    |> Map.put(:dod, dod(t.dod))
    |> Map.put(:readiness, readiness(t[:readiness]))
    |> Map.put(:blueprint, t[:blueprint])
    |> Map.put(:legacy_import, t[:legacy_import])
    |> put_experiment(TaskCore.Experiments.summary(t))
    |> Map.put(
      :todos,
      Enum.map(
        TaskCore.Todos.ordered(t),
        &Map.take(&1, [:id, :title, :depends_on, :state, :version, :principal_id, :reason])
      )
    )
    |> json()
  end

  defp put_experiment(view, nil), do: view
  defp put_experiment(view, experiment), do: Map.put(view, :experiment, experiment)

  # The acknowledging public key stays out; its key ID tells a device whether
  # the acknowledgement is its own, which queuing and readiness require.
  defp readiness(nil), do: nil

  defp readiness(r) do
    %{
      event_id: r.event_id,
      artifact_requirements: r.artifact_requirements,
      predecessor_ids: r.predecessor_ids,
      sop_digest: r.sop_digest,
      sop_version: r[:sop_version],
      acknowledgment:
        r.acknowledgment &&
          Map.take(r.acknowledgment, [:principal_id, :key_id, :custody_receipt_id])
    }
  end

  # Evidence and the submitter's key stay out: the feed says that evidence was
  # submitted and reviewed, not what it was.
  defp dod(nil), do: nil

  defp dod(d) do
    %{
      event_id: d.event_id,
      criteria: d.criteria,
      definition_ref: d.definition_ref,
      submission: d.submission && Map.take(d.submission, [:event_id, :principal_id]),
      review:
        d.review &&
          Map.take(d.review, [:event_id, :principal_id, :submission_event_id, :decision, :reason])
    }
  end

  defp suggestion(s) do
    s
    |> Map.take(~w(task_id kind change principal_id base_timing_version rationale
                   rationale_receipt_id status reason reason_receipt_id resolved_by_event_id)a)
    |> json()
  end

  defp delegation(d, grants) do
    d
    |> Map.take(~w(delegator_principal_id operator_grant_id principal_id key_id kinds task_ids
                   states window max_block_ms budget used active)a)
    |> Map.put(:delegator_grant_active, grants[d.operator_grant_id][:active] == true)
    |> json()
  end

  # Canonical byte strings become lowercase hex; everything else here is
  # already JSON-shaped (atoms encode as strings).
  defp json({:bytes, bytes}), do: Base.encode16(bytes, case: :lower)
  defp json(%{} = map), do: Map.new(map, fn {k, v} -> {k, json(v)} end)
  defp json(list) when is_list(list), do: Enum.map(list, &json/1)
  defp json(value), do: value
end
