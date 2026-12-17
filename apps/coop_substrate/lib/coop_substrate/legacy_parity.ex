defmodule CoopSubstrate.LegacyParity do
  @moduledoc """
  Dual-read parity for a retired writer's tasks: a read-only comparison of
  SpruceGoose's task rows with the common ledger's `TaskCore` projection
  (docs/architecture/2026-11-06-sprucegoose-decommission.md, §2).

  Identity is the baseline's `legacy_row_id` (`TaskBaselineRecordedV1`): a
  ledger task carrying it stands for the legacy `workflow_tasks` row with that
  id. For each identity both sides are reduced to the fields they share, with
  legacy predecessors and ledger predecessors both named by legacy row id:

    * `title`, `definition_of_done`, `description`, `state` (one lifecycle
      relation on both sides, `TaskCore.TaskLifecycle`);
    * `todos`, in order, as title and state (a legacy `completed` todo is
      `completed`, any other `open`);
    * `predecessors`, as a sorted list.

  The report names both heads (the source's PostgreSQL snapshot, the ledger's
  global sequence and hash), every row missing from the ledger, every ledger
  identity with no source row, and every differing field with both values and
  a `disposition` for the reviewer. Counts alone are not parity.

  One disposition is decided, not left to the reviewer: a task imported with
  an attested legacy state (`TaskLegacyStateAttestedV1`, owner decision S2a)
  carries no todos or predecessors, by design. Where such a task's ledger side
  of `todos` or `predecessors` is empty, the difference is `"not_imported_s2a"`.
  Any other difference, including todos or predecessors added on the ledger
  since, keeps an empty disposition.

  Nothing is written: the source is read in one repeatable-read, read-only
  transaction and the ledger from one `Log.read_snapshot/0`.
  """

  alias CoopSubstrate.Log

  @schema "biz-kit.legacy-parity.v1"
  @fields ~w(definition_of_done description predecessors state title todos)
  @not_imported ~w(predecessors todos)

  @doc "Compare the legacy database `conn_opts` with the ledger's `chapter`."
  def report(conn_opts, chapter, server \\ Log.server()) do
    with {:ok, _} <- Application.ensure_all_started(:postgrex),
         {:ok, source} <- source(conn_opts) do
      {gate, {seq, hash}} = Log.read_snapshot(server)
      target = target(gate.orchestration, chapter)
      diff = diff(source.tasks, target.tasks)

      {:ok,
       %{
         "schema" => @schema,
         "source" =>
           Map.merge(
             source.meta,
             Map.new(Keyword.take(conn_opts, [:hostname, :database]), fn {k, v} -> {"#{k}", v} end)
           ),
         "target" => %{
           "chapter" => chapter,
           "global_seq" => seq,
           "global_hash" => hash && Base.encode16(hash, case: :lower),
           "tasks_with_legacy_id" => target.carried
         },
         "matched" => diff.matched,
         # A row two ledger tasks claim is reported as a duplicate, not missing.
         "missing_in_target" => diff.missing_in_target -- target.duplicates,
         "unexpected_in_target" => diff.unexpected_in_target,
         "duplicate_in_target" => target.duplicates,
         "differences" =>
           Enum.map(diff.differences, fn d ->
             %{
               "legacy_row_id" => d.legacy_row_id,
               "field" => d.field,
               "source" => d.source,
               "target" => d.target,
               "disposition" => disposition(d, target.attested)
             }
           end)
       }}
    end
  end

  # S2a: an attested import deliberately leaves todos and predecessors behind.
  defp disposition(%{field: field, target: [], legacy_row_id: id}, attested)
       when field in @not_imported,
       do: if(MapSet.member?(attested, id), do: "not_imported_s2a")

  defp disposition(_difference, _attested), do: nil

  @doc """
  The pure comparison of two maps `legacy_row_id => task`, each task holding
  `@fields` as strings. Results are sorted by row id, then field.
  """
  def diff(source, target) do
    ids = fn m -> m |> Map.keys() |> MapSet.new() end
    both = MapSet.intersection(ids.(source), ids.(target)) |> Enum.sort()

    differences =
      for id <- both, field <- @fields, source[id][field] != target[id][field] do
        %{legacy_row_id: id, field: field, source: source[id][field], target: target[id][field]}
      end

    differing = MapSet.new(differences, & &1.legacy_row_id)

    %{
      matched: Enum.count(both, &(not MapSet.member?(differing, &1))),
      missing_in_target: MapSet.difference(ids.(source), ids.(target)) |> Enum.sort(),
      unexpected_in_target: MapSet.difference(ids.(target), ids.(source)) |> Enum.sort(),
      differences: differences
    }
  end

  # -- the legacy database ------------------------------------------------------

  defp source(conn_opts) do
    {:ok, conn} = Postgrex.start_link(conn_opts)

    try do
      Postgrex.transaction(conn, &read_source!/1, timeout: :infinity)
    after
      GenServer.stop(conn)
    end
  end

  defp read_source!(conn) do
    Postgrex.query!(conn, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY", [])
    q = &Postgrex.query!(conn, &1, []).rows

    [[snapshot, taken_at]] = q.("SELECT pg_current_snapshot()::text, now()")

    rows =
      q.(
        "SELECT id::text, row_to_json(t)->>'title', row_to_json(t)->>'definition_of_done', " <>
          "row_to_json(t)->>'description', row_to_json(t)->>'state' FROM workflow_tasks t"
      )

    todos =
      q.(
        "SELECT task_id::text, body, completed FROM task_todos ORDER BY task_id, position, todo_id"
      )
      |> Enum.group_by(&hd/1, fn [_, body, done] ->
        %{"title" => body, "state" => if(done, do: "completed", else: "open")}
      end)

    deps = q.("SELECT successor_id::text, predecessor_id::text FROM task_dependencies")
    predecessors = Enum.group_by(deps, &hd/1, &List.last/1)

    tasks =
      Map.new(rows, fn [id, title, dod, description, state] ->
        {id,
         %{
           "title" => title,
           "definition_of_done" => dod,
           "description" => description,
           "state" => state,
           "todos" => Map.get(todos, id, []),
           "predecessors" => predecessors |> Map.get(id, []) |> Enum.sort()
         }}
      end)

    %{
      tasks: tasks,
      meta: %{
        "snapshot" => snapshot,
        "taken_at" => DateTime.to_iso8601(taken_at),
        "tasks" => length(rows),
        "todos" => todos |> Map.values() |> Enum.map(&length/1) |> Enum.sum(),
        "dependencies" => length(deps)
      }
    }
  end

  # -- the ledger ---------------------------------------------------------------

  # Ledger tasks of `chapter` that carry a legacy row id, as `legacy_row_id =>
  # task`; the legacy ids more than one ledger task claims; how many ledger
  # tasks carry a legacy row id at all; and which of them were imported with
  # an attested legacy state.
  defp target(orchestration, chapter) do
    carried =
      for {{^chapter, _, _, _} = key, %{legacy_row_id: id} = task} <- orchestration.tasks,
          is_binary(id),
          do: {key, task}

    legacy_of = Map.new(carried, fn {key, task} -> {key, task.legacy_row_id} end)
    by_id = Enum.group_by(carried, fn {_, task} -> task.legacy_row_id end)
    duplicates = for {id, [_, _ | _]} <- by_id, do: id

    tasks =
      for {id, [{key, task}]} <- by_id, into: %{} do
        {id,
         %{
           "title" => task.title,
           "definition_of_done" => task.definition_of_done,
           "description" => task.description,
           "state" => task.state,
           "todos" =>
             Enum.map(TaskCore.Todos.ordered(task), &%{"title" => &1.title, "state" => &1.state}),
           "predecessors" => predecessors(task, key, legacy_of)
         }}
      end

    %{
      tasks: tasks,
      duplicates: Enum.sort(duplicates),
      carried: length(carried),
      attested:
        for(
          {_, %{legacy_import: %{}} = task} <- carried,
          into: MapSet.new(),
          do: task.legacy_row_id
        )
    }
  end

  # A ledger predecessor is named by the legacy row it stands for; one with no
  # legacy row keeps its ledger task id, so it shows as a difference.
  defp predecessors(task, {ch, tenant, project, _}, legacy_of) do
    (get_in(task, [Access.key(:readiness, %{}), Access.key(:predecessor_ids)]) || [])
    |> Enum.map(&Map.get(legacy_of, {ch, tenant, project, &1}, "ledger:" <> &1))
    |> Enum.sort()
  end
end
