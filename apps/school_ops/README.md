# SchoolOps — the school domain within biz-kit

SchoolOps is a **domain app**, just as Dispatch is. Its administration, task
management, review, authorization and event history should use **the same
biz-kit platform services** as the other domains. Only the school-specific
vocabulary, records, rules and interfaces belong here.

## Delivered domain features

- `SchoolOps.Catalog`: stable-ID lookup for the first Grade 2 course, unit,
  six lessons, two assessments and seven reviewed optional resources. It reads
  the bundled public curriculum content and does not infer learner mastery.
- `SchoolOps.Workflows`: the first **staff** readiness workflow for the
  place-value unit. It proposes five linked tasks: scope, resource suitability,
  lesson preparation, assessment review and a weekly teaching plan.
  It emits TaskCore schema-2 data and delegates validation and planning to
  `TaskCore.Blueprint` / `TaskCore.Workflow` with
  `TaskCore.TaskLifecycle`. SchoolOps has no parallel task state machine.
- `SchoolOps.read/1`: safe read-only access to public authored content.
  Source materials remain pinned from
  [larsbx/school-ops](https://github.com/larsbx/school-ops) at
  `ccacc596d63a7b04d33d62bc77636fd93de9f995` (original Git blob IDs in
  [source-manifest.tsv](source-manifest.tsv)).

Example from inside the umbrella:

```elixir
{:ok, unit} = SchoolOps.Catalog.fetch("U-MATH-001-01")
{:ok, blueprint} = SchoolOps.Workflows.validate()

ids = %{
  "scope_review" => "scope-42",
  "resource_review" => "resources-42",
  "lesson_review" => "lessons-42",
  "assessment_review" => "assessment-42",
  "weekly_plan" => "weekly-42"
}

{:ok, proposed_tasks} = SchoolOps.Workflows.plan(ids)
```

These are **proposals**, not persisted or authorized tasks. Using them in the
shared platform still requires source attestation, scoped principal/grant
checks, atomic task-ID allocation, the normal signed admission command and
evidence custody/review. `SchoolOps` does not bypass those services.

## Shared platform versus school-specific features

| Shared from biz-kit | Added by SchoolOps |
| --- | --- |
| `task_core` DAG, lifecycle, Definition of Done and reviews | Course → unit → lesson planning and prerequisites |
| `coop_substrate` authorized ledger admission and provenance | Lesson preparation, material/assessment readiness criteria |
| `biz_kit_identity` principal, authentication and grants | Teacher/reviewer school roles **mapped to** scoped grants (future integration) |
| Task timing, delegation, workflow runs and change feed | Teaching calendar, resource suitability, class and learner workflows (future reviewed slices) |

Learner identity, scores, accommodations and class-specific assignment links
must never enter this public source package, proposed task descriptions or logs.
Student-facing operations require an explicitly scoped private storage and
access-control design; they will still reuse common platform admission, rather
than establish another source of business truth. Material `ready`, completed
staff tasks and learner mastery are separate facts.

The original `school-ops` repository can continue as a **versioned source
of educational materials**. There is no school-app *migration*, repo archival,
editorial cutover or task-system replacement prerequisite to developing
domain features in this app. When materials change upstream, review and pin a
new content revision here, preserving all stable identifiers and source rights.

See [domain architecture](../../docs/architecture/2026-10-23-school-ops.md)
and [the source curriculum](priv/content/README.md). Run `mix test` from
this app to exercise catalog and shared-workflow contracts.

SchoolOps.Extension is now a read-only ExtensionV1 reference descriptor.
It declares no business writer or new authorization. See the
[extension contract](../../docs/architecture/2026-10-31-extension-v1-first-slice.md).

## Protected assessment pilot

A SchoolOps host can run a protected assessment as a single WebSocket sitting.
A learner signs in and opens the assigned form between `opens_at` and
`latest_start`. TclMesh commits a school-signed grant's one use before
decrypting the questions. `ends_at` is the exclusive deadline for the active
sitting. The server closes the attempt on submission, disconnect, expiry, or
process loss. A missed WebSocket ping response closes a silent connection.
A new socket can report refusal but cannot obtain the form or saved work.
Previously saved answers remain available through the authorized `review/4` API.

For the opt-in single-host pilot, configure `:school_ops, :protected_assessment`
with these options.

| Option | Purpose |
| --- | --- |
| `:private_store` | Private DETS file in an operator-owned directory with mode 0700. Holds assessment attempts and saved answers for this pilot. Use the same path across restarts. |
| `:forms` | The reviewed, server-side catalog. Key by form ID with values `%{scope: {class, assessment_id, route}, digest: sha256_hex, artifact: sealed_form_path}`. The digest identifies the exact learner sheet; keys and scoring material stay in teacher custody. |
| `:admit` | Trusted host callback `(principal, action, %{scope: scope, learner: learner}) -> {:ok, admission_receipt} | {:error, reason}`. Resolve against current signed school staff admission for that learner and scope. Actions are `:assign`, `:retest`, and `:review`. The runtime records the actor and receipt. |
| `:max_decryptions` | Maximum simultaneous opens, default 4. A full pool returns `:unavailable` before consuming an assigned attempt. |
| `:decrypt_timeout_ms` | Positive integer up to 60,000, default 10,000. The earlier of this budget and the exclusive start deadline governs question release. |
| `:tclmesh` | Map with `:python`, `:backend`, `:ledger`, `:deployment`, `:signing_key`, `:verification_key`, and `:product_key`. Use the pinned TclMesh assessment driver and deployment-specific keys in private operator storage. |

Mount `SchoolOps.AssessmentSocket.upgrade/6` after host authentication with a
server-derived BizKit session reference and the configured HTTPS origin. The
socket returns the learner sheet on its initial `started` message and accepts
JSON `save` and `submit` actions with an `answers` string. A teacher reissues
through `SchoolOps.ProtectedAssessment.retest/6` after the previous sitting
closes. Each learner has one assignment for the exact assessment scope.
SchoolOps checks the current attempt ID, the same scope and a new learner-sheet
digest across the entire assignment history.

The existing release leaves this pilot disabled until an operator supplies
its host bindings and scoped school admission. CI exercises actual encrypted
synthetic Grade 2 PV2 forms, an authenticated live connection, a real TCP
disconnect, expiry, teacher-only retests, and closed state after restart.
Locally, set `TCLMESH_ASSESSMENT_BACKEND` to the pinned checkout's
`backends/license`, install Python `cryptography`, and run `mix test` from
`apps/school_ops`.

### Grant execution and recovery

The assessment server reserves a temporary worker and monitors the original
caller. It syncs `:active` to DETS **before** sending the worker its grant.
During that pending phase status reports the consumed attempt as active, but
writes are refused. Only a matching worker result, a live original caller,
a still-valid session and unexpired deadlines permit delivery. Only the
original owner may explicitly disconnect during the wait. No call to
TclMesh runs in the shared server. The server still serializes DETS syncs,
session checks and host admission callbacks.

Once consumed, a timed-out or failed open closes as unavailable. Transport
loss or session withdrawal at release closes as disconnected. Both pending
and delivered attempts recover as disconnected after restart. A worker may
already have consumed the signed grant when cancelled. Never retry it.
Use the scoped teacher retest with a different reviewed digest.

The pilot requires a POSIX host with Python 3 on PATH for the standard-library
watchdog. It launches the configured interpreter in its own process group
and kills that group on timeout or port EOF. The adapter accepts at most
1 MiB of encoded output. The Linux tests check process exit through /proc.
A barrier in the synthetic interpreter holds just one grant before the real
pinned driver. Tests exercise a second WebSocket's save and submit, another
sitting's deadline, slot exhaustion, worker loss, session revocation, start
expiry, restart and late messages after a fresh-form retest.

### Lifecycle evidence

From this directory, use the repository Lean toolchain and Quint 0.32.0.

```sh
lean -DwarningAsError=true formal/ProtectedAssessment.lean
quint typecheck formal/protected_assessment.qnt
quint test formal/protected_assessment.qnt --backend=typescript
quint run formal/protected_assessment.qnt --backend=typescript --invariant=safety --max-samples=1000 --max-steps=20 --seed=595
```

Lean proves properties of per-assignment transitions, including commutation
with a distinct learner's submission at fixed time. Quint samples schedules
and checks explicit traces with a pending opener and a second active learner.
The models assume fresh tokens, durable writes, reliable clocks and correct
host admission. They do not establish scheduler latency, OS cleanup or
implementation correspondence. The integration tests exercise those runtime
boundaries with synthetic data.
