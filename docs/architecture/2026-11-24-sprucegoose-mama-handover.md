# SpruceGoose: handing Mama's authority to biz-kit

Date: 2026-11-24. Status: **decided; M0 tooling, the fence and M4's worker
ready, nothing run on Mama.** Completes the
[SpruceGoose decommission checklist](2026-11-06-sprucegoose-decommission.md)
after its surfaces moved to the [task host](2026-11-09-task-host.md). Sources:
`larsbx/sprucegoose` at `beb513d` (`ops/mama-authority/README.md`,
`MIGRATION_PROGRESS.md`, `docs/current-state.md`,
`docs/decisions/2026-10-30-biz-kit-retirement-storage.md`).

## Where authority is today

Mama runs the standalone SpruceGoose release (deployed commit `3a2dc63`, per
`docs/current-state.md`) on its own PostgreSQL. Ash/PostgreSQL owns projects,
roadmaps, workflows, tasks, lifecycle, actors, grants, receipts, permits and
evidence. Evergreen's `sprucegoose` CLI reaches it through an owner-only Unix
socket forwarded over SSH (`sprucegoose-remote-client.service`). A bounded
Oban worker (queue `derivations`) runs one action, `verify_artifact`. At the
August cutover Mama held 14 projects, 24 roadmaps, 33 workflows, 425 tasks and
64 todos.

Biz-kit's `apps/spruce_goose` is an imported copy that serves only the
`adder-ws` test stack, whose databases are recreated on every start. So
retiring SpruceGoose means moving Mama's live authority, not deleting an app.

## Decisions (owner, 2026-11-24)

| # | Decision | Consequence |
| --- | --- | --- |
| S1 | **Target: another host**, named by the owner | Biz-kit's `orchestration` release (ledger and task host) runs there durably, not on `adder-ws` |
| S2 | **Import Mama's data into the ledger** | A governance-signed import with stable IDs and provenance (`SpruceGoose.Ledger` import receipts and grandfathered baselines), checked against a frozen dump. Original rows and `certified_events` bytes are kept as inert audit data. No old signature is fabricated |
| S3 | **Move the derivation worker to the shared worker** | `verify_artifact` re-hosted on biz-kit's durable-intent worker with receipts; then Oban goes |
| S2a | **Attest legacy task state; import tasks and hierarchy only** (owner, 2026-11-30) | Each task's baseline gets one governance `TaskLegacyStateAttestedV1` carrying its legacy state, description and placement, marked as carried over, never as approvals. Projects, roadmaps and workflows are recorded as inert structure (`TaskLegacyHierarchyRecordedV1`). Todos, predecessors, derivation permits, actors and grants are not imported: they stay in the archive, and parity lists them as known differences |
| S4 | **Replace the CLI with biz-kit's mix tasks and the task host** | Operators use the signed `mix coop.*` tasks and the task host's web view and API; the `sprucegoose` CLI and its SSH bridge retire |

## Handover steps

Each step names its gate. Steps on `mama` or `evergreen` need the owner's
shell there; this environment cannot reach either host.

| Step | Work | Gate | Who |
| --- | --- | --- | --- |
| M0 inventory | Run [`scripts/sprucegoose-mama-readonly.sql`](../../scripts/sprucegoose-mama-readonly.sql) on Mama: core counts, tasks by state, open todos, permits by state, outbox and Oban queues, actors and grants, certified history, rows per table. Read-only, counts only | Output recorded with the date and Mama's deployed commit | Owner, on mama |
| M1 target | Durable `orchestration` deployment on the S1 host: its own PostgreSQL for the ledger and task host, `TaskHost.ReleaseTasks.migrate/0`, governance key ceremony, `COOP_ARTIFACT_DIR` | `scripts/release-smoke.sh` passes against it; every custody receipt re-hashes at its artifact location | Owner (host), with deploy files from biz-kit |
| M2 import rehearsal | Restore a fresh frozen Mama dump on the target, run the ledger import from it, compare | Imported counts equal M0's; each retained approval path admitted by a signed event with a refusal test (checklist §2); every live project has an owner; replay reproduces the projections | biz-kit, then owner on the host |
| M3 consumers | Map every `sprucegoose` CLI command evergreen uses to a `mix coop.*` task or a task-host call (S4) | Each retained command has a mix task and a test; nothing an operator needs is CLI-only | biz-kit |
| M4 worker | `verify_artifact` on the shared worker (S3), from durable intent with receipts | A permit is consumed exactly once across a worker restart; outcomes match Oban's for the same permits | biz-kit |
| M5 switch | Stop writes on Mama; drain `outbox_events` and `oban_jobs`; final dump; import the delta. Export and verify the final complete history archive (§3), retain it durably, and admit governance's `LegacyHistoryArchived` record before any fence order. Then governance signs `LegacyWriterFenced` for `spruce_goose`; `mix coop.fence_writer spruce_goose` verifies the selected archive and installs the fence on Mama's database. Disable Evergreen's bridge and activate the successor only after fence commit | Archive preflight matches the manifest digest, exact archive event, chapter and writer in the verified ledger prefix, before the first fence. A write to Mama's database is refused after the fence (`WriterFenceTest`, spruce_goose case); M0 counts plus the delta equal the ledger's; rollback preserves every new ledger event | Owner, on mama and the target |
| M6 retire | Reverify durable custody of M5's archive and retained `certified_events` bytes; remove `apps/spruce_goose`, its release wiring and settings from biz-kit; archive `larsbx/sprucegoose` | M5's archive remains readable and matches its recorded digest; post-fence restart/replay/recovery evidence is recorded; Proof Bank, formal coverage and CI updated as for Eatsbot R6 | biz-kit, then owner |

The [cutover acceptance runbook](2026-11-23-retirement-cutover-acceptance.md)
defines the archive, source-identity, quiescence and outbox evidence for M5.
Pass the archive directory, manifest digest and archive event ID to the fence
command. M6 retains and rechecks this evidence; it is not the first archive.

## Ready now

- **The fence covers SpruceGoose.** `CoopSubstrate.WriterFence` admits
  `spruce_goose` (one order fences the database its three writers share: task
  rows, certified events, actor registry), tested with SpruceGoose's tables and
  per-writer orders after a verified archive. The task host's native sessions
  and schema migrations remain writable; a recorded digest alone does not
  authorize installation.
- **M2's import.** `mix coop.legacy_import --database-url URL --chapter C
  --tenant T --out REPORT.json` reads a restored dump in one repeatable-read,
  read-only transaction (each row as JSON text, so the deployed schema's exact
  columns don't matter) and appends, per project that already has an eligible
  owner, its hierarchy, then each task's baseline and attestation together.
  The stable `tsk-…` ID is the task ID, the row UUID is `legacy_row_id`, and
  the SHA-256 of the row's JSON is its `source_digest`. Ownerless projects are
  refused (assign owners first with `mix coop.owner.backfill`). A re-run
  appends nothing; a row changed since its import is reported
  `changed_since_import`, not overwritten, so M5's delta is a reviewed
  decision. An attested task gets its legacy Definition of Done as criteria
  with nothing submitted or reviewed, so no later command can crash the
  appender on it (a totality test sends every task command at an imported task
  in every state). Checked against SpruceGoose's own migrated schema. The
  report's counts are compared with M0's; `mix coop.legacy_parity` (PR #467)
  compares field by field.
  Rehearse into a disposable ledger. The real import runs once, at M5, from
  the final dump taken after writes stop, so `changed_since_import` should
  then be empty.
- **M4's worker.** `CoopSubstrate.Derivations` admits SpruceGoose's
  `verify_artifact` on the ledger: governance admits a
  `DerivationPermitAdmittedV1` once per permit ID; a governance-declared
  `derivation_executor` key records one `DerivationOutcomeRecordedV1` per
  permit, and admission recomputes the evidence digest from the permit, so an
  executor cannot attest bytes it did not derive. The evidence is
  `sprucegoose-derivation-evidence-v1` byte for byte (golden test), so a permit
  yields the digest Mama's `derivation_outcome_receipts` recorded.
  `Derivations.Worker.run_once/2` keeps no queue or lease: the ledger is the
  durable intent, so two concurrent runs and a restarted one record exactly one
  outcome per permit (`derivations_test.exs`). Only a missing, altered or
  oversize input decides `failed`; any other error leaves the permit pending.
  `Derivations.Scheduler` runs a pass every `COOP_DERIVATIONS_INTERVAL_MS`
  (default 60 s), one per cluster, once `COOP_DERIVATIONS_CHAPTER` is set; it
  loads the key on each pass and logs a failed pass rather than stopping.
  Still open: Mama's unconsumed permits arrive with the S2 import, and setting
  those variables on the S1 host comes with M1.
- **Parity after the import.** `mix coop.legacy_parity` marks the todos and
  predecessors that S2a leaves behind on an attested task `not_imported_s2a`,
  so M2's review starts from the differences that are not decided.
- **The post-fence replay proof (M6).** `mix coop.replay_proof spruce_goose
  --chapter C --out FILE`, run on the target after the fence: a fresh process
  rebuilds the projections from the store, a verified replay from genesis
  must reproduce them at the same head, and the report names that head, the
  fence event and both projection digests. It refuses before the fence and
  appends nothing.
- **M0's check.** `scripts/sprucegoose-mama-readonly.sql`, run against a
  database migrated from `apps/spruce_goose`: every section resolves, and it
  ends in `ROLLBACK`.

## Open

- **S1's host.** Name the host, and M1's deployment files follow.
- **Mama's PostgreSQL major.** `ops/mama-authority/recovery/README.md` warns
  that the version must be read off the running server; the import rehearsal
  restores into the target's PostgreSQL.
