defmodule CoopSubstrate.LegacyImport do
  @moduledoc """
  SpruceGoose handover M2 (decisions S2, S2a): carry a legacy SpruceGoose
  database's projects, roadmaps, workflows and tasks onto the ledger, signed
  by governance.

  Run it against a restored, frozen dump of Mama's database, never the live
  one. The source is read in one repeatable-read, read-only transaction, each
  row as its JSON text, so the import does not depend on the exact columns of
  the deployed schema. Each row's SHA-256 over that text is its
  `source_digest`.

  For each project, in key order (the ledger scope is `{chapter, tenant,
  project key}`):

    * it needs an eligible owner already (`mix coop.owner.backfill`);
      otherwise it and its tasks are refused, and nothing is appended for them;
    * its roadmaps and workflows are recorded once
      (`TaskLegacyHierarchyRecordedV1`).

  For each task, in legacy row order, its baseline (`TaskBaselineRecordedV1`,
  the stable `tsk-…` ID as the task ID and the row's UUID as `legacy_row_id`)
  and its attested legacy state, description and placement
  (`TaskLegacyStateAttestedV1`) are appended together or not at all.

  A re-run appends nothing that is already there. A task row, or a project's
  rows with its roadmaps and workflows, whose digest differs from the one
  imported is reported `changed_since_import` and left alone:
  the M5 delta is a decision, not an overwrite. The report names both heads
  and every project's and task's disposition.
  """

  alias CoopSubstrate.Harness.Ops
  alias CoopSubstrate.Log

  @schema "biz-kit.legacy-import.v1"

  @doc "Import from the legacy database at `conn_opts` into `chapter` under `tenant`, signing with `governance`."
  def run(conn_opts, chapter, tenant, governance, server \\ Log.server()) do
    with {:ok, _} <- Application.ensure_all_started(:postgrex),
         {:ok, source} <- read(conn_opts) do
      orchestration = Log.gate(server).orchestration
      ctx = %{chapter: chapter, tenant: tenant, signer: governance, server: server}

      projects =
        Map.new(source.projects, fn project ->
          {project["id"], import_project(project, source, orchestration, ctx)}
        end)

      tasks = Enum.map(source.tasks, &import_task(&1, source, projects, orchestration, ctx))
      %{global_seq: seq, global_hash: hash} = Log.head(server)

      {:ok,
       %{
         "schema" => @schema,
         "source" => source.meta,
         "target" => %{
           "chapter" => chapter,
           "tenant" => tenant,
           "global_seq" => seq,
           "global_hash" => hash && hex(hash)
         },
         "projects" =>
           source.projects
           |> Enum.map(&Map.put(projects[&1["id"]], "project_id", &1["key"]))
           |> Enum.sort_by(& &1["project_id"]),
         "tasks" => tasks
       }}
    end
  end

  # -- projects ----------------------------------------------------------------

  defp import_project(project, source, o, ctx) do
    scope = {ctx.chapter, ctx.tenant, project["key"]}
    roadmaps = Enum.filter(source.roadmaps, &(&1["project_id"] == project["id"]))
    roadmap_ids = Enum.map(roadmaps, & &1["id"])
    workflows = Enum.filter(source.workflows, &(&1["roadmap_id"] in roadmap_ids))
    digest = digest([project | roadmaps ++ workflows])

    cond do
      TaskCore.Projects.owner(o, scope) == nil ->
        refused(:project_has_no_owner)

      recorded = TaskCore.LegacyImport.hierarchy(o, scope) ->
        if bytes(recorded.source_digest) == digest,
          do: %{"disposition" => "already_imported"},
          else: %{"disposition" => "changed_since_import"}

      true ->
        payload = %{
          "tenant_id" => ctx.tenant,
          "project_id" => project["key"],
          "project_name" => project["name"],
          "roadmaps" =>
            roadmaps
            |> Enum.map(fn r ->
              %{
                "key" => r["key"],
                "name" => r["name"],
                "workflows" =>
                  workflows
                  |> Enum.filter(&(&1["roadmap_id"] == r["id"]))
                  |> Enum.map(&%{"id" => &1["workflow_id"], "name" => &1["name"]})
                  |> Enum.sort_by(& &1["id"])
              }
            end)
            |> Enum.sort_by(& &1["key"]),
          "source_digest" => {:bytes, digest}
        }

        append(ctx, [{"TaskLegacyHierarchyRecordedV1", payload}])
    end
  end

  # -- tasks -------------------------------------------------------------------

  defp import_task(row, source, projects, o, ctx) do
    with {:ok, workflow, roadmap, project} <- place(row, source),
         %{"disposition" => d} when d in ~w(imported already_imported changed_since_import) <-
           projects[project["id"]],
         {:ok, _} <- TaskCore.TaskLifecycle.parse(row["state"]) do
      key = {ctx.chapter, ctx.tenant, project["key"], row["task_id"]}

      existing(o.tasks[key], row) ||
        append(ctx, task_events(row, workflow, roadmap, project, ctx))
    else
      {:error, reason} -> refused(reason)
      %{"disposition" => "refused"} = project -> project
    end
    |> Map.put("legacy_row_id", row["id"])
    |> Map.put("task_id", row["task_id"])
  end

  defp place(row, source) do
    with %{} = workflow <- source.by_id[row["workflow_id"]],
         %{} = roadmap <- source.by_id[workflow["roadmap_id"]],
         %{} = project <- source.by_id[roadmap["project_id"]] do
      {:ok, workflow, roadmap, project}
    else
      _ -> {:error, :row_outside_hierarchy}
    end
  end

  defp existing(nil, _row), do: nil

  defp existing(%{legacy_row_id: id} = task, %{"id" => id} = row) do
    cond do
      bytes(task.source_digest) != digest([row]) -> %{"disposition" => "changed_since_import"}
      Map.has_key?(task, :legacy_import) -> %{"disposition" => "already_imported"}
      true -> refused(:baseline_without_attestation)
    end
  end

  defp existing(_task, _row), do: refused(:task_id_taken)

  defp task_events(row, workflow, roadmap, project, ctx) do
    subject = %{
      "tenant_id" => ctx.tenant,
      "project_id" => project["key"],
      "task_id" => row["task_id"]
    }

    identity = %{"legacy_row_id" => row["id"], "source_digest" => {:bytes, digest([row])}}

    attested =
      %{
        "state" => row["state"],
        "roadmap_key" => roadmap["key"],
        "workflow_id" => workflow["workflow_id"]
      }
      |> then(
        &if(present?(row["description"]),
          do: Map.put(&1, "description", row["description"]),
          else: &1
        )
      )

    [
      {"TaskBaselineRecordedV1",
       subject
       |> Map.merge(identity)
       |> Map.merge(%{
         "title" => row["title"],
         "definition_of_done" => row["definition_of_done"],
         "definition_ref" => {:bytes, :crypto.hash(:sha256, row["definition_of_done"] || "")}
       })},
      {"TaskLegacyStateAttestedV1", subject |> Map.merge(identity) |> Map.merge(attested)}
    ]
  end

  # -- the ledger --------------------------------------------------------------

  # The events of one row, or one project, are admitted together or not at all.
  defp append(ctx, events) do
    with {:ok, envelopes} <- sign_all(ctx, events),
         {:ok, _} <- Log.append(envelopes, ctx.server) do
      %{"disposition" => "imported"}
    else
      {:error, reason} -> refused(reason)
    end
  end

  defp sign_all(ctx, events) do
    Enum.reduce_while(events, {:ok, []}, fn {type, payload}, {:ok, acc} ->
      case Ops.sign([ctx.signer], ctx.chapter, type, payload) do
        {:ok, env} -> {:cont, {:ok, acc ++ [env]}}
        error -> {:halt, error}
      end
    end)
  end

  defp refused(reason),
    do: %{
      "disposition" => "refused",
      "reason" => if(is_atom(reason), do: "#{reason}", else: inspect(reason))
    }

  # -- the legacy database -----------------------------------------------------

  defp read(conn_opts) do
    {:ok, conn} = Postgrex.start_link(conn_opts)

    try do
      Postgrex.transaction(conn, &read!/1, timeout: :infinity)
    after
      GenServer.stop(conn)
    end
  end

  defp read!(conn) do
    Postgrex.query!(conn, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY", [])

    [[snapshot, taken_at]] =
      Postgrex.query!(conn, "SELECT pg_current_snapshot()::text, now()", []).rows

    rows = fn table ->
      Postgrex.query!(conn, "SELECT row_to_json(t)::text FROM #{table} t ORDER BY t.id", []).rows
      |> Enum.map(fn [json] -> Map.put(JSON.decode!(json), :json, json) end)
    end

    [projects, roadmaps, workflows, tasks] =
      Enum.map(~w(projects roadmaps workflows workflow_tasks), rows)

    %{
      projects: projects,
      roadmaps: roadmaps,
      workflows: workflows,
      tasks: tasks,
      by_id: Map.new(projects ++ roadmaps ++ workflows, &{&1["id"], &1}),
      meta: %{
        "snapshot" => snapshot,
        "taken_at" => DateTime.to_iso8601(taken_at),
        "projects" => length(projects),
        "roadmaps" => length(roadmaps),
        "workflows" => length(workflows),
        "tasks" => length(tasks)
      }
    }
  end

  # The digest of rows exactly as read: their JSON texts, one per line.
  defp digest(rows), do: :crypto.hash(:sha256, Enum.map_join(rows, "\n", & &1.json))

  defp bytes({:bytes, b}), do: b
  defp bytes(b), do: b

  defp present?(v), do: is_binary(v) and String.trim(v) != ""
  defp hex(bin), do: Base.encode16(bin, case: :lower)
end
