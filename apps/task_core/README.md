# TaskCore

Task and workflow rules for any application:
- lifecycles;
- dependency graphs;
- readiness and execution;
- project ownership: one eligible, accountable human owner per project,
  before any work, never orphaned (ownership confers no authority);
- Definitions of Done, evidence and review, and typed intake: request types
  a project's owner adopts, which fix a definition's shape, agreed to by the
  requester;
- timing, suggestions and delegation;
- roadmaps and workflows from reviewed blueprints, and workflow runs.

TaskCore is pure Elixir with no dependencies. Your application keeps
storage, signing and transport. See
[the design](../../docs/architecture/2026-10-20-task-core.md).

```elixir
{:task_core, git: "https://github.com/larsbx/biz-kit.git", sparse: "apps/task_core", ref: "<commit>"}
```

```elixir
defmodule MyApp.TaskHost do
  @behaviour TaskCore.Host
  @impl true
  def verify_artifact(digest, limit), do: MyApp.Store.verify(digest, limit)
  @impl true
  def hash(term), do: MyApp.Canonical.hash(term)
end

state = TaskCore.State.init(MyApp.TaskHost)
:ok = TaskCore.Admission.check(event, %{orchestration: state, role_keys: keys})
state = TaskCore.State.handle_event(event, state)
```

`test/lesson_workflow_test.exs` is a complete host in one file.

Model checks: `spec/check.sh` (Quint 0.25).

The [post-commit delivery contract](contracts/README.md) publishes the full Quint
model, TaskHost OpenAPI, checker pins, and deterministic replay scenarios.

## Portable blueprint consumers

`TaskCore.Blueprint.normalize/1` validates decoded schema-2 data without a
YAML, Ash, database or network dependency. The hierarchy is Project → Roadmap
→ Workflow → Task definition; the names can describe releases, maintenance,
research or a curriculum. All dependencies are local to a workflow.

```elixir
{:ok, source} = TaskCore.Blueprint.Source.normalize(%{
  "repository" => "acme/plans", "commit" => commit, "tree" => tree,
  "path" => "release.yaml", "manifest_digest" => {:bytes, digest}
})
{:ok, plan} = TaskCore.Workflow.plan(
  decoded_document, "q4", "release", %{"build" => "build-42", "publish" => "publish-42"},
  {MyApp.TaskLifecycle, 1}
)
```

A plan is a list of string-keyed task maps in dependency order, ties broken
by definition ID. Each keeps its definition's `id`, criteria and input names
and adds `task_id`, `predecessor_ids`, `state` and `lifecycle_version`. IDs
must cover every definition exactly once and be distinct safe segments.
Invalid documents, cycles, missing workflows, malformed ID maps and
unsupported lifecycle versions return `{:error, reason}` without effects.
The lifecycle module is trusted host code implementing `TaskCore.Lifecycle`;
never turn an untrusted document string into a module or atom. No lifecycle
module is serialized into the blueprint or inferred from a version number.

`Blueprint.normalize/1` preserves author order for signing; `Workflow.plan/5`
produces execution order separately. It does not claim that a valid plan is
ready to run. The host verifies Git objects and the manifest digest, decodes
bytes safely, authorizes use of the revision, checks ID availability, and
persists the whole run atomically. `Blueprint.Source` checks only identity
syntax: commit and tree must be lowercase 40-hex SHA-1 Git OIDs, the path must be relative with no empty, `.` or `..` segments, and
the manifest digest is a SHA-256 byte string.

For hosts using `State` and `Admission`, `Hierarchy` additionally enforces
current-revision admission, governance and operator grants, and binds
readiness to the run's predecessors and input names. Those commands use
`TaskCore.TaskLifecycle`; selecting another lifecycle for a standalone plan
does **not** change ledger admission. SpruceGoose retains its own lifecycle,
predecessor-at-start check and versioned SOP policy. The ledger retains its
predecessor-before-ready check and exact SOP digest. Both use the same DAG
and lifecycle contract, without treating their relations as equivalent.

The curriculum fixture is committed data in `test/fixtures/curriculum.exs`.
`LessonWorkflowTest` places it in a temporary local Git repository, reads
its pinned commit, applies it, instantiates both lessons, and completes the
first with verified evidence and a separate reviewer before the second can
become ready. Evaluating this trusted test fixture is **not** a production
decoder: production hosts must not evaluate source code from a blueprint.
The ledger/web fixtures separately cover YAML and source verification.

## Experiment tasks

An experiment uses the same task, workflow and Definition of Done as any
other task. Its plan records hypotheses, named business inputs and outputs
with units, an objective, and measurable constraints. Operators submit
observations under the plan used to collect them. Each revision keeps its
own results, including observations that missed a constraint.

An operator can classify an existing task or a reviewed workflow blueprint
can include an optional `experiment` plan on a task definition. Each run
starts that task at experiment revision 1 with its own observation history.
See [experiment commands and an example](docs/experiments.md).

## OpenShell sandbox candidate handoff (experimental)

`TaskCore.AgentCandidates.plan/2` is a **pure, non-authoritative** adapter
from the trusted TaskCore replay to the seven-field, content-free ticket used
by `experiments/openshell_taskcore`. It requires a ready or in-progress task
with a committed Definition of Done and a live matching suggester grant. The
host still must authenticate and authorize the agent's task read and execution
before calling it; a suggester grant alone does **not** authorize task reads
or general execution.

`AgentCandidates.current?/3` rechecks the ticket after execution against
current committed replay, refusing stale revisions, revoked agents and
cancelled tasks. Nothing in either function creates an execution ledger,
modifies the task, submits DoD evidence, or delegates a business command.
The signed CoopSubstrate append gate remains the only authoritative entry
point for subsequent task changes.

Signed operator run intents and cancellation are now modeled by
`TaskCore.AgentRuns` and registered through the existing TaskCore admission
and CoopSubstrate ledger path. Each intent binds a current task/version/DoD
reference, an agent principal/suggester grant, a generic execution-profile
ID and digest, and engine-independent duration/output limits.
`runnable?/2` rechecks live grants and task freshness. It is not an
execution service, task-read grant or runtime authorization.

`AgentCore` is a separate dependency-free sibling app that defines generic
execution ports and approved-profile lookup for *any* execution engine.
TaskCore does not depend on it, on OpenShell, or on a named agent framework.
See [the agent-agnostic run-intent ADR](../../docs/architecture/2026-10-24-signed-agent-runs.md).

See [the POC and its limitations](../../experiments/openshell_taskcore/README.md).

## Generic execution support

`ExecutionRecovery` provides pure effect/epoch-bound recovery decisions,
`ExecutionTools` independently authorizes an allowlisted task-read projection,
and `ExecutionWorker` supplies bounded monitored host ticks with redacted
status. These modules select no agent framework or backend and cannot write
business state. Database, credential, approved-profile and backend proof
integration remain host responsibilities. See
[execution recovery](../../docs/architecture/2026-10-24-execution-recovery.md).

The PostgreSQL durable-wait host stores the pinned definition and operational
receipts in one scoped row. Its transaction serializes consent withdrawal,
feedback, timeout, and reminder admission. Domain hosts remain responsible
for authenticating inputs and reporting outcomes after commit.
[Wait transaction and verification](../../formal/README.md#postgresql-host-for-durable-waits)

Waits that share a scoped consent grant use its lock to serialize withdrawal
against enrollment and new work. A single withdrawal fences every enrolled
wait while preserving its historical receipts.
[Shared grant migration and verification](../../formal/README.md#consent-shared-by-multiple-waits)

`Delivery` and `DeliveryDispatcher` propose the subsequent provider boundary.
They retain one immutable logical effect across retries and deployments,
require current consent and a fenced claim at a durable begin-attempt step,
and hold unknown outcomes until verified evidence resolves them. They reuse
`ExecutionRecovery` for final, fully fenced absence. The dispatcher has trusted
host ports and contains no provider client. Its synthetic tests call no real
provider. A PostgreSQL host refinement and provider capability evidence are
still required before deployment.
[Post-commit delivery contract](../../docs/architecture/2026-12-21-taskcore-postcommit-delivery.md)

## Estate integration programme

See the [source-bound consumer](docs/estate-integration.md). The reviewed programme is an imported schema-2 blueprint, not a new task or authority ledger.
