defmodule CoopSubstrate.LegacyImportTest do
  @moduledoc """
  SpruceGoose handover M2: Mama's projects, roadmaps, workflows and tasks
  carried onto the ledger from a (restored, frozen) legacy database, read
  only, by governance, with stable IDs, legacy state attested (S2a) and a
  report of every row's disposition. Re-running appends nothing.
  """
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{LegacyImport, Log}

  @chapter "chapter-genesis"
  @tenant "mama"
  @owned %{"tenant_id" => @tenant, "project_id" => "ops"}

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

    # `ops` has an eligible owner; `orphan` has none.
    {:ok, _} = Log.append(CoopSubstrate.TaskTimingFixtures.project_owner(gov, @owned))

    db = "legacy_import_#{System.unique_integer([:positive])}"
    admin = conn_opts("postgres")
    {:ok, a} = Postgrex.start_link(admin)
    Postgrex.query!(a, ~s{CREATE DATABASE "#{db}"}, [])
    opts = conn_opts(db)
    {:ok, legacy} = Postgrex.start_link(opts)

    on_exit(fn ->
      {:ok, a} = Postgrex.start_link(admin)
      Postgrex.query!(a, ~s{DROP DATABASE IF EXISTS "#{db}" WITH (FORCE)}, [])
    end)

    for sql <- [
          "CREATE TABLE projects (id uuid PRIMARY KEY, key text, name text)",
          "CREATE TABLE roadmaps (id uuid PRIMARY KEY, key text, name text, project_id uuid)",
          "CREATE TABLE workflows (id uuid PRIMARY KEY, workflow_id text, name text, roadmap_id uuid, definition jsonb)",
          "CREATE TABLE workflow_tasks (id uuid PRIMARY KEY, task_id text, title text, " <>
            "definition_of_done text, description text, state text, workflow_id uuid)",
          "INSERT INTO projects VALUES ('00000000-0000-0000-0000-0000000000a1', 'ops', 'Operations'), " <>
            "('00000000-0000-0000-0000-0000000000a2', 'orphan', 'Orphan')",
          "INSERT INTO roadmaps VALUES ('00000000-0000-0000-0000-0000000000b1', 'q4', 'Q4', '00000000-0000-0000-0000-0000000000a1'), " <>
            "('00000000-0000-0000-0000-0000000000b2', 'later', 'Later', '00000000-0000-0000-0000-0000000000a2')",
          "INSERT INTO workflows VALUES ('00000000-0000-0000-0000-0000000000c1', 'launch', 'Launch', '00000000-0000-0000-0000-0000000000b1', '{}'), " <>
            "('00000000-0000-0000-0000-0000000000c2', 'idle', 'Idle', '00000000-0000-0000-0000-0000000000b2', '{}')"
        ],
        do: Postgrex.query!(legacy, sql, [])

    task!(legacy, "d1", "tsk-20260801T000000Z-00000001", "Ship it", "in_progress", "c1", "Notes")
    task!(legacy, "d2", "tsk-20260801T000000Z-00000002", "Done long ago", "completed", "c1", nil)
    task!(legacy, "d3", "tsk-20260801T000000Z-00000003", "Odd one", "paused", "c1", nil)
    task!(legacy, "d4", "tsk-20260801T000000Z-00000004", "Nobody owns me", "queued", "c2", nil)

    %{gov: gov, legacy: legacy, opts: opts}
  end

  defp conn_opts(database),
    do: [
      hostname: "localhost",
      username: "postgres",
      password: System.get_env("PGPASSWORD", "postgres"),
      database: database
    ]

  defp uuid(suffix), do: "00000000-0000-0000-0000-0000000000" <> suffix

  defp task!(legacy, id, task_id, title, state, workflow, description),
    do:
      Postgrex.query!(
        legacy,
        "INSERT INTO workflow_tasks VALUES ($1::text::uuid, $2, $3, $4, $5, $6, $7::text::uuid)",
        [uuid(id), task_id, title, "DoD of #{title}", description, state, uuid(workflow)]
      )

  defp signer(gov), do: Map.put(gov.signer, :seed, gov.seed)

  defp ledger_task(task_id),
    do: Log.gate().orchestration.tasks[{@chapter, @tenant, "ops", task_id}]

  test "imports owned projects' hierarchy and tasks with attested state, and reports the rest",
       c do
    assert {:ok, report} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))

    assert %{
             "schema" => "biz-kit.legacy-import.v1",
             "source" => %{"snapshot" => _, "projects" => 2, "tasks" => 4},
             "target" => %{"chapter" => @chapter, "tenant" => @tenant, "global_seq" => _}
           } = report

    assert report["projects"] == [
             %{"project_id" => "ops", "disposition" => "imported"},
             %{
               "project_id" => "orphan",
               "disposition" => "refused",
               "reason" => "project_has_no_owner"
             }
           ]

    assert Enum.map(report["tasks"], &Map.take(&1, ~w(legacy_row_id disposition reason))) == [
             %{"legacy_row_id" => uuid("d1"), "disposition" => "imported"},
             %{"legacy_row_id" => uuid("d2"), "disposition" => "imported"},
             %{
               "legacy_row_id" => uuid("d3"),
               "disposition" => "refused",
               "reason" => "unknown_state"
             },
             %{
               "legacy_row_id" => uuid("d4"),
               "disposition" => "refused",
               "reason" => "project_has_no_owner"
             }
           ]

    assert %{
             title: "Ship it",
             state: "in_progress",
             description: "Notes",
             definition_of_done: "DoD of Ship it",
             legacy_row_id: legacy,
             legacy_import: %{roadmap_key: "q4", workflow_id: "launch"}
           } = ledger_task("tsk-20260801T000000Z-00000001")

    assert legacy == uuid("d1")
    assert %{state: "completed"} = ledger_task("tsk-20260801T000000Z-00000002")
    assert ledger_task("tsk-20260801T000000Z-00000003") == nil

    assert %{
             project_name: "Operations",
             roadmaps: %{"q4" => %{workflows: %{"launch" => "Launch"}}}
           } =
             TaskCore.LegacyImport.hierarchy(Log.gate().orchestration, {@chapter, @tenant, "ops"})

    # The task host's reads show the legacy structure and each task's place in it.
    scope = {@chapter, @tenant, "ops"}
    {:ok, tree} = CoopSubstrate.Feed.View.hierarchy(Log.gate(), scope)

    assert tree.legacy == %{
             project_name: "Operations",
             roadmaps: [
               %{
                 roadmap_key: "q4",
                 name: "Q4",
                 workflows: [%{workflow_id: "launch", name: "Launch"}]
               }
             ]
           }

    {:ok, shown} =
      CoopSubstrate.Feed.View.fetch_task(Log.gate(), scope, "tsk-20260801T000000Z-00000001")

    assert %{state: "in_progress", roadmap_key: "q4", workflow_id: "launch"} = shown.legacy_import

    # Stored and decoded, the import replays to the same state.
    {:ok, replayed} = Log.replay(CoopSubstrate.Projections.Membership)
    assert replayed.orchestration.tasks == Log.gate().orchestration.tasks
    assert replayed.orchestration.legacy_hierarchy == Log.gate().orchestration.legacy_hierarchy
  end

  test "re-running appends nothing, and a row or hierarchy changed since its import is reported, not overwritten",
       c do
    {:ok, _} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))
    head = Log.head()

    Postgrex.query!(
      c.legacy,
      "UPDATE workflow_tasks SET title = 'Renamed' WHERE id = $1::text::uuid",
      [uuid("d2")]
    )

    assert {:ok, again} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))
    assert Log.head() == head

    assert Enum.map(again["tasks"], &{&1["legacy_row_id"], &1["disposition"]}) == [
             {uuid("d1"), "already_imported"},
             {uuid("d2"), "changed_since_import"},
             {uuid("d3"), "refused"},
             {uuid("d4"), "refused"}
           ]

    assert hd(again["projects"])["disposition"] == "already_imported"
    assert %{title: "Done long ago"} = ledger_task("tsk-20260801T000000Z-00000002")

    # So is a renamed roadmap: its project's hierarchy is reported, not overwritten.
    Postgrex.query!(c.legacy, "UPDATE roadmaps SET name = 'Q4 renamed' WHERE key = 'q4'", [])
    assert {:ok, third} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))
    assert Log.head() == head
    assert hd(third["projects"])["disposition"] == "changed_since_import"

    assert %{roadmaps: %{"q4" => %{name: "Q4"}}} =
             TaskCore.LegacyImport.hierarchy(Log.gate().orchestration, {@chapter, @tenant, "ops"})
  end

  test "a ledger task already holding the ID for another row is a conflict", c do
    {:ok, _} =
      Log.append(
        signed_event(
          c.gov,
          "TaskBaselineRecordedV1",
          Map.merge(@owned, %{
            "task_id" => "tsk-20260801T000000Z-00000001",
            "legacy_row_id" => "someone-else",
            "title" => "Other",
            "definition_of_done" => "Other",
            "source_digest" => {:bytes, :crypto.hash(:sha256, "x")},
            "definition_ref" => {:bytes, :crypto.hash(:sha256, "y")}
          })
        )
      )

    {:ok, report} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))

    assert %{"disposition" => "refused", "reason" => "task_id_taken"} =
             Enum.find(report["tasks"], &(&1["legacy_row_id"] == uuid("d1")))
  end

  test "the source is only read", c do
    before =
      Postgrex.query!(
        c.legacy,
        "SELECT md5(string_agg(t::text, '' ORDER BY id)) FROM workflow_tasks t",
        []
      )

    {:ok, _} = LegacyImport.run(c.opts, @chapter, @tenant, signer(c.gov))

    assert Postgrex.query!(
             c.legacy,
             "SELECT md5(string_agg(t::text, '' ORDER BY id)) FROM workflow_tasks t",
             []
           ).rows == before.rows
  end
end
