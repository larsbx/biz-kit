defmodule CoopSubstrate.LegacyParityTest do
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{LegacyDb, LegacyParity, Log}

  @chapter "chapter-genesis"
  @scope %{"tenant_id" => "tenant-1", "project_id" => "project-1"}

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
    {legacy, opts} = LegacyDb.create!("legacy_parity")

    for sql <- [
          "CREATE TABLE workflow_tasks (id uuid PRIMARY KEY, title text, definition_of_done text, " <>
            "description text, state text, workflow_id uuid)",
          "CREATE TABLE task_todos (id uuid PRIMARY KEY, task_id uuid, todo_id text, body text, " <>
            "completed boolean, position int)",
          "CREATE TABLE task_dependencies (id uuid PRIMARY KEY, predecessor_id uuid, successor_id uuid)"
        ],
        do: Postgrex.query!(legacy, sql, [])

    %{gov: gov, legacy: legacy, opts: opts}
  end

  @a "00000000-0000-0000-0000-00000000000a"
  @b "00000000-0000-0000-0000-00000000000b"
  @c "00000000-0000-0000-0000-00000000000c"

  defp row!(c, id, title, state),
    do:
      Postgrex.query!(
        c.legacy,
        "INSERT INTO workflow_tasks VALUES ($1::text::uuid, $2, 'Filed', NULL, $3, NULL)",
        [id, title, state]
      )

  defp baseline!(c, task_id, legacy_id, title) do
    {:ok, _} =
      Log.append(
        signed_event(
          c.gov,
          "TaskBaselineRecordedV1",
          Map.merge(@scope, %{
            "task_id" => task_id,
            "legacy_row_id" => legacy_id,
            "title" => title,
            "definition_of_done" => "Filed",
            "source_digest" => {:bytes, :crypto.hash(:sha256, legacy_id)},
            "definition_ref" => {:bytes, :crypto.hash(:sha256, title)}
          })
        )
      )
  end

  test "reports matched, missing, unexpected and every differing field, with both heads", c do
    row!(c, @a, "Same", "inbox")
    row!(c, @b, "Legacy title", "in_progress")
    row!(c, @c, "Never imported", "inbox")

    Postgrex.query!(
      c.legacy,
      "INSERT INTO task_todos VALUES (gen_random_uuid(), $1::text::uuid, 't1', 'Draft', true, 1)",
      [@c]
    )

    Postgrex.query!(
      c.legacy,
      "INSERT INTO task_dependencies VALUES (gen_random_uuid(), $1::text::uuid, $2::text::uuid)",
      [@a, @b]
    )

    baseline!(c, "task-a", @a, "Same")
    baseline!(c, "task-b", @b, "Ledger title")
    baseline!(c, "task-x", "not-in-source", "Imported from elsewhere")

    assert {:ok, report} = LegacyParity.report(c.opts, @chapter)

    assert %{"database" => _, "tasks" => 3, "todos" => 1, "dependencies" => 1, "snapshot" => _} =
             report["source"]

    {_gate, {seq, hash}} = Log.read_snapshot()

    assert report["target"] == %{
             "chapter" => @chapter,
             "global_seq" => seq,
             "global_hash" => Base.encode16(hash, case: :lower),
             "tasks_with_legacy_id" => 3
           }

    assert report["matched"] == 1
    assert report["missing_in_target"] == [@c]
    assert report["unexpected_in_target"] == ["not-in-source"]

    assert Enum.map(report["differences"], &{&1["legacy_row_id"], &1["field"]}) == [
             {@b, "predecessors"},
             {@b, "state"},
             {@b, "title"}
           ]

    assert Enum.all?(report["differences"], &(&1["disposition"] == nil))
    assert %{"source" => [@a], "target" => []} = hd(report["differences"])
    assert Jason.encode!(report)
  end

  test "an identity two ledger tasks claim is a duplicate, counted in full, not missing", c do
    row!(c, @a, "Same", "inbox")
    baseline!(c, "task-a1", @a, "Same")
    baseline!(c, "task-a2", @a, "Same")
    baseline!(c, "task-a3", @a, "Same")

    assert {:ok, report} = LegacyParity.report(c.opts, @chapter)
    assert report["duplicate_in_target"] == [@a]
    assert report["target"]["tasks_with_legacy_id"] == 3
    assert report["missing_in_target"] == []
    assert report["matched"] == 0
  end

  defp attest!(c, task_id, legacy_id, state) do
    {:ok, _} =
      Log.append(
        signed_event(
          c.gov,
          "TaskLegacyStateAttestedV1",
          Map.merge(@scope, %{
            "task_id" => task_id,
            "legacy_row_id" => legacy_id,
            "state" => state,
            "source_digest" => {:bytes, :crypto.hash(:sha256, legacy_id)}
          })
        )
      )
  end

  test "an attested import's todos and predecessors are known S2a differences; others stay open",
       c do
    row!(c, @a, "First", "in_progress")
    row!(c, @b, "Second", "queued")
    row!(c, @c, "Not attested", "inbox")

    for id <- [@a, @c],
        do:
          Postgrex.query!(
            c.legacy,
            "INSERT INTO task_todos VALUES (gen_random_uuid(), $1::text::uuid, 't1', 'Draft', false, 1)",
            [id]
          )

    Postgrex.query!(
      c.legacy,
      "INSERT INTO task_dependencies VALUES (gen_random_uuid(), $1::text::uuid, $2::text::uuid)",
      [@a, @b]
    )

    baseline!(c, "task-a", @a, "First")
    baseline!(c, "task-b", @b, "Second")
    baseline!(c, "task-c", @c, "Not attested")
    attest!(c, "task-a", @a, "in_progress")
    attest!(c, "task-b", @b, "queued")

    assert {:ok, report} = LegacyParity.report(c.opts, @chapter)

    assert Enum.map(report["differences"], &{&1["legacy_row_id"], &1["field"], &1["disposition"]}) ==
             [
               {@a, "todos", "not_imported_s2a"},
               {@b, "predecessors", "not_imported_s2a"},
               {@c, "todos", nil}
             ]
  end

  test "it only reads: the legacy database and the ledger are unchanged", c do
    row!(c, @a, "Same", "inbox")
    baseline!(c, "task-a", @a, "Same")
    before = Log.read_snapshot()
    rows = Postgrex.query!(c.legacy, "SELECT * FROM workflow_tasks", []).rows

    {:ok, _} = LegacyParity.report(c.opts, @chapter)

    assert Log.read_snapshot() == before
    assert Postgrex.query!(c.legacy, "SELECT * FROM workflow_tasks", []).rows == rows
  end

  test "mix coop.legacy_parity writes the report to a new file and never overwrites one", c do
    row!(c, @a, "Same", "inbox")
    baseline!(c, "task-a", @a, "Same")
    out = Path.join(System.tmp_dir!(), "parity-#{System.unique_integer([:positive])}.json")
    on_exit(fn -> File.rm(out) end)
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    run = fn ->
      Mix.Tasks.Coop.LegacyParity.run(
        ~w(--database-url #{LegacyDb.url(c.opts)} --chapter #{@chapter} --out #{out})
      )
    end

    run.()
    assert_received {:mix_shell, :info, ["parity: 1 matched, 0 missing from the ledger" <> _]}
    assert %{"matched" => 1, "differences" => []} = out |> File.read!() |> Jason.decode!()
    assert_raise Mix.Error, ~r/never overwritten/, run
  end
end
