# TaskCore delivery implementation binding

## Proof Bank acceptance

Record each guarantee with its reviewed statement, scope and assumptions.
Identify every application entry point that can affect it, including background
workers, database routines and external adapters. Name the commit or external
effect that makes each change observable. Define a projection from concrete
state and events to the model. The projection must preserve the observations the
guarantee talks about, so a forbidden write or provider call cannot disappear
from the evidence.

Keep three kinds of evidence in the record.

| Evidence | What acceptance establishes |
| --- | --- |
| Lean proof and finite model check | The theorem holds under the stated model premises. Record checker versions, model inputs, finite bounds and expected counterexamples. |
| Implementation replay | The identified application build follows the expected behavior on the recorded corpus. Prefer model-derived commands and expected observations, steps through the normal API or worker entry point, and independent reads of durable state and external calls. Require a control that fails when the relevant implementation guard is removed. |
| Implementation refinement | A checked argument covers initialization and every relevant implementation transition under the stated environment assumptions. Each transition projects to a permitted model step or leaves the modeled state unchanged. |

Attach the exact source revision, build identity where applicable, model and
checker identity, assumptions and replay results to the claim. Reconcile these
identities before combining evidence. A receipt applies to that checked revision
and build. For an on-premises run, retain source, test data and raw traces
locally. An approved export can carry the claim, scope, assumptions, artifact
digest and result.

## Delivery consent objective

Once withdrawal of the scoped grant commits, the journal of committed begins
for an effect under that grant stays fixed in every later state. An earlier
authorized request may still reach the provider and its acceptance evidence may
be recorded. Task cancellation through TaskHost is a distinct operation.

| Model observation | Concrete boundary and projection |
| --- | --- |
| Scoped consent and `withdraw` | Read the authoritative grant for the exact home, tenant and grant identity. Project withdrawal at its commit, even if the effect row has yet to record it. `TaskCore.Delivery.withdraw/3` applies the per-effect policy; the production grant and effect transaction ordering is an open host obligation. |
| `beginAttempt` and begin journal | `TaskCore.Delivery.begin_attempt/4` checks current consent, the exact lease and the send window and returns an `:unknown` row and a request. The dispatcher's `begin_attempt` port must durably commit that row and attempt identity under the current grant and effect locks before releasing the request. Project the committed attempt identity and binding into the journal. |
| Provider invocation and acceptance | Observe the call through `TaskCore.DeliveryDispatcher.deliver/2` and its `invoke` port independently of the database. Match it to an already committed begin by effect, attempt and immutable provider key/binding. Project actual provider acceptance separately from the local receipt written by `TaskCore.Delivery.record_outcome/3`. |
| Restart, retry and duplicate acknowledgment | Read the surviving committed attempt, receipt and version after restart. Unknown stays unknown under lease expiry and reply loss. `TaskCore.Delivery.recover/5` requires authenticated final absence covering all earlier attempts before a retry. Repeated exact acknowledgment at the current version leaves the row unchanged. |

[Elixir policy](../../../apps/task_core/lib/task_core/delivery.ex) ·
[Dispatcher](../../../apps/task_core/lib/task_core/delivery_dispatcher.ex) ·
[Published model and replays](../../../apps/task_core/contracts/README.md)

In Lean, `HostRefinement` requires agreement between the host's observed
withdrawal and committed begins and the model's consent bit and journal.
`HostRefinement.project_history` composes the step obligations into an abstract
history. `HostRefinement.reachable_safety` uses the initial-state mapping to
transfer model safety. `HostRefinement.withdrawal_fences_history` transfers the
fixed-journal guarantee from any point where the host observes committed
withdrawal. These theorems are conditional on the host supplying the mapping
and its proofs. The current scope is one logical effect. [Lean source](../../../formal/lean/BizKitDeliverySafety.lean)

## Current evidence and production acceptance

The published contract pairs five Quint scenarios with eight named ExUnit
references. The contract check resolves the Lean declarations and confirms
that every reference belongs to the delivery runtime suite. Existing CI runs
the Quint replays and the ExUnit suite at the same source revision and retains
the mapping and receipts. The Elixir suite uses the real policy and dispatcher
with a synthetic file-backed host and provider. The scenario pairs establish
which behavior the tests exercise. A common input trace with per-step
implementation and model comparisons remains open. [Mapping](../../../apps/task_core/contracts/implementation-binding.json) ·
[CI](../../../.github/workflows/taskcore-delivery-safety.yml)

Production acceptance requires the installed PostgreSQL delivery host and the
normal worker entry point. Run withdrawal and begin on separate sessions and
hold each transaction in turn so both commit orders are observed. Withdrawal
first must leave zero new begins and zero calls. Begin first must leave a
durable `:unknown` attempt before any call for that attempt, with late evidence
still recordable. Repeat with rollback, ambiguous commit and provider replies,
stale CAS, deadline passage while blocked, restart and duplicate receipts.
Check the committed rows and independently captured calls at each boundary.
Keep a test-only lock-removal control that admits a begin after withdrawal
under the same controlled interleaving.

The existing durable-wait admission workflow is a precedent. It replays
Lean-derived decisions through installed SQL and exercises separate sessions
with a lock-removal control. Delivery has its own transaction and provider
obligations. Provider evidence must establish atomic stable-key deduplication,
retention or enforced expiry through delayed arrival, and the authority and
fencing scope of final absence. Recipient delivery and liveness remain separate
claims. [Durable-wait workflow](../../../.github/workflows/wait-postgres.yml) ·
[Delivery host contract](../../architecture/2026-12-21-taskcore-postcommit-delivery.md)
