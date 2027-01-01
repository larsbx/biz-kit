# Proof-driven EventStore consumer alignment (Lean 4 + Quint)

Status: **scoped proofs and host evidence**. PostgreSQL durable waits are
implemented. The post-commit delivery extension is a proposed TaskCore policy
and host-port contract with synthetic verification; its database/provider host
refinement remains open.
Authority: [CoopSubstrate.Log](../apps/coop_substrate/lib/coop_substrate/log.ex);
target: [platform alignment #161](https://github.com/larsbx/biz-kit/issues/161)
and [agent coordinator #92](https://github.com/larsbx/biz-kit/issues/92).

The EventStore source is the signed, append-only `ledger` stream **per
independently administered business home**. The consumer is a non-authoritative
operational projection. An ActivityPub peer has its own ledger; foreign
notifications do not license writes at the receiving home.

## Formal models and what they actually establish

### PostgreSQL host for durable waits

`bizkit_wait.apply` acquires the scoped row under READ COMMITTED, reads the
database clock after the lock, evaluates the decision and writes the resulting
receipt once. The lock is held through commit or rollback. A resolved signal
carries its progress reference in the same row. A timed-out row is eligible
for reminder admission only while consent is current and the row has no
dispatch receipt. Withdrawal closes a pending wait or suppresses an existing
reminder candidate. Earlier completed receipts remain intact.
[PostgreSQL implementation](../deploy/execution-waits/postgres.sql)

| Verification | Result and boundary |
| --- | --- |
| Lean 4 | `transaction_refines` proves acquisition, rollback and unavailability stutter on the committed row. A commit projects to one decision on the shared committed row. `transaction_preserves` and `reachable_safety` prove the frame and safety conditions for arbitrary histories, given the modeled lock discipline. |
| Lean-to-SQL replay | The checked Lean module generates decisions for eight initial row states, ten inputs and five clock values. The PostgreSQL harness compares all 400 verdicts, resulting receipts, consent and dispatch state, and immutable address and definition fields against the installed SQL function. |
| PostgreSQL interleavings | Separate sessions observe real row blocking before withdrawal/feedback, rollback/retry, duplicate feedback, and reminder cases. The clock test waits through the actual deadline. In a separate database, removing the lock loses a committed withdrawal. |
| Quint and Apalache | The registry checks the two-session transaction model to depth eight, including a discarded draft and a stale prefetch followed by a fresh read after withdrawal. The stale-snapshot control must violate the invariant. |
| TLA+ and TLC | The finite model checks committed safety and eventual lock release under weak fairness of transaction completion. The controls exercise loss of withdrawal through a stale write and indefinite lock ownership without fairness. |

The SQL mapping uses the PostgreSQL READ COMMITTED rule for `SELECT … FOR UPDATE`:
a contender waits and then locks and reads the updated row. The host provisions
the row and grants the application role access to the entry point without
granting direct table writes. The caller authenticates the scope, withdrawal
and receipt references, and only reports a result after commit. The proof is
conditional on these boundaries. The executable checks exercise the database
implementation on a finite corpus and selected interleavings. This migration
provides an operational receipt for reminder admission. A provider call after
commit needs its own authority and delivery guarantees. [PostgreSQL isolation](https://www.postgresql.org/docs/16/transaction-iso.html)

The dedicated PostgreSQL 16 workflow installs the migration in disposable
databases and runs `formal/postgres/check_wait_host.py`. The formal registry,
Lean proof shards and TLC runner check the models independently.
[PostgreSQL workflow](../.github/workflows/wait-postgres.yml) · [Formal registry](registry.json)

### Consent shared by multiple waits

Apply [the consent-grant migration](../deploy/execution-waits/consent-grants.sql)
after the single-wait migration. A consent grant is identified by its home,
tenant, and grant ID. The authenticated authority provisions a fresh grant
identity and retains its withdrawal record. Each enrolled wait binds to
that identity at creation. Existing standalone waits keep their per-wait
consent.

Open and apply transactions take a shared grant-row lock before touching a
wait. Apply then locks the individual wait row and runs the existing wait
decision. Independent siblings can share the grant lock. Withdrawal takes
the exclusive lock and commits one irreversible receipt on the grant row.
Every later open or apply on that grant refuses, including attempts to admit
queued reminders. Withdrawal touches no wait rows, and completed progress
and dispatch receipts remain available to authorized readers. The worker
and grant-withdrawal entry points have separate execute privileges.
[PostgreSQL row lock compatibility](https://www.postgresql.org/docs/16/explicit-locking.html#LOCKING-ROWS)

| Evidence | Scope |
| --- | --- |
| Lean 4 | Under the lock discipline, arbitrary histories preserve the single-wait safety predicate, and every row linked to a withdrawn grant stays fixed. The model keeps immutable bindings and distinguishes separate grant identities. |
| Quint and Apalache | The registered two-sibling model checks to depth eight and requires shared-lock and sibling-withdrawal witnesses. Its control allows withdrawal while a sibling still holds a lock. |
| TLA+ and TLC | The finite model checks no post-withdrawal commit, and eventual lock release under weak fairness of each owner's completion or rollback. The unfair scheduler and removal of the withdrawal guard produce counterexamples. |
| PostgreSQL | Real sessions exercise grant-lock compatibility, both commit orders, rollback, scope isolation, legacy privilege preservation and refusal of new enrollment. The 400 single-wait decisions replay with the new immutable column. A separate database demonstrates a reminder admitted after withdrawal when apply omits the grant lock. |

The host authenticates and resolves consent provenance before calling the
database. The SQL routines provide a durable admission boundary. Provider
activity after an admission has already committed requires separate
delivery evidence and authority checks.
[Lean proof](lean/BizKitWaitConsentGrant.lean) · [PostgreSQL interleavings](postgres/check_wait_grants.py)

### Proposed post-commit reminder delivery

The [delivery safety proposal](../docs/architecture/2026-12-21-taskcore-postcommit-delivery.md)
adds pure TaskCore delivery decisions, a trusted-port dispatcher, a Lean model
and synthetic Quint/TLA+ scenarios. It retains the existing complete-bundle,
lease and final-absence recovery boundaries. A new begin-attempt transaction
must check current consent and lease ownership, then persist an `unknown`
outcome before exposing a request to the provider port. Expiry, deployment,
restart and a missing reply never turn an unknown effect into a pending one.

The local guarantee is **no new begin-attempt after withdrawal**. A request
authorized earlier may still be accepted by a provider after withdrawal;
that trace is an expected witness. Provider at-most-once acceptance requires
atomic same-key deduplication and retention or provider-enforced expiry that
covers delayed traffic. It is not a guarantee of recipient delivery.

The dedicated checks live in `formal/delivery/`. The
[delivery safety workflow](../.github/workflows/taskcore-delivery-safety.yml)
runs every Quint/TLC/Apalache control and witness at the PR head and retains
receipts; the existing Lean proof-shard gate includes `BizKitDeliverySafety`.
These checks distinguish positive results from deliberately violated
witness/control properties. The models do not claim a proved equivalence with the Elixir implementation or
an installed PostgreSQL delivery host. The #563 database migrations remain
unchanged. No production provider adapter or automatic retry of unknown
outcomes is added.

### EventStore consumers

The [TigerBeetle outcome-admission proof target](../docs/architecture/2026-10-29-tb-outcome-admission-proof-target.md)
adds `BizKitOutcomeAdmission.lean` and `tb_outcome_admission.qnt`: exact
source-slot/body binding, one durable business append per original operation,
independent destination cursors and lost-reply recovery. This separate model
uses **one-based complete-group ordinals** throughout; `Source.anchor` maps
them to original native IDs. It assumes an immutable verified source snapshot
and does not implement Log admission or cryptographic verification.

| Obligation | Lean kernel statement | Quint bounded check | Not yet established |
| --- | --- | --- | --- |
| Prefix safety | `Safe`: every checkpointed ledger position has its durably registered effect bundle | `noPrematureCheckpoint`, `cursorWithinHead` | Real SQL effects/cursor transaction and EventStore integration |
| Guarded cursor advance | `acknowledge_preserves` requires effect already committed and cursor within head | `checkpoint` requires effect; `cursor_first_bug` must violate safety | SQL rejection of cursor-only write |
| Idempotent registration | `register_idempotent` (set membership) | `register` uses union, including duplicate registrations | External API side effects exactly once |
| Append does not acknowledge | `append_preserves` | `append` leaves cursor/effects alone | Verified EventStore append chronology under real transactions |
| Notification non-authority | `wakeOrCrash_preserves` | lost/bursty wakeups and restart preserve durable facts | Fair eventual catch-up and scheduler availability |
| Arbitrary transition safety | `step_preserves` for declared safe transitions | Bounded safety through Quint/Apalache | Absent real software refinement proof |

### Additional proof obligations — lease fencing and complete effect bundles

The EventStore consumer must handle **zero, one or multiple** derived effects
per accepted event. A single `effect registered` flag can hide a partial
write. The stronger `BizKitBundles.lean` proof defines:

```text
BundleReady(s, position) =
  DurableProcessedReceipt(s, position)
  ∧ ∀ effect, Required(s, position, effect) → Registered(s, position, effect)
```

A cursor advance is permissible only after the *entire* required bundle and
its processed receipt have committed. For a zero-effect event the receipt
remains mandatory. This is a proof of an abstract condition, **not** proof
that the SQL effects and cursor actually share a transaction.

`effect_bundles.qnt` checks a three-event scenario with two effects at
position 1, **zero** at position 2 and one at position 3. Its
`bundle_partial_bug.qnt` negative control loses the second effect when the
cursor is advanced after inserting only the first.

Separately, `BizKitLeases.lean` proves the CAS generation and cancellation
boundary for one operational effect. A stale competing claimant cannot
reuse the claimed row version, and cancellation invalidates the old holder.
`lease_fencing.qnt` explores two independent workers and crash-stutter
without silently freeing a lease. `lease_crash_bug.qnt` deliberately
forgets the backend launch during restart and must expose a duplicate
external launch. Neither model assumes a particular agent framework,
backend, volume manager, nor vendor.

The strengthened Lean `atomicBundleCommit_preserves` theorem models
**one indivisible commit** of every required effect, the processed receipt,
and the cursor watermark. `formal/quint/cursor_transaction.qnt` provides a
second, more operational refinement model with separate volatile staging,
a commit action and crash/rollback. Its safety conditions prohibit any
**committed partial effect bundle**. A staged partial bundle is allowed,
but rollback must leave both the durable cursor and effects unchanged.
The bounded verifier explores ten steps for this model so it can reach a
two-event history containing a no-op receipt.

This strengthens the formal **target contract**, not the existing runtime:
the actual `Postgrex` implementation must implement these three writes in
one transaction under a current row-version predicate. Committing
`agent_ops` state through independent SQL statements and advancing the
cursor afterward without transactional rollback would not establish the
proved atomic-refinement property. Cross-instance home scope and real
signed-envelope provenance are extra authorization assumptions.

The **negative controls must be observed as violations** in CI; writing
them alone is not evidence of successful model checking.

### Lean 4 — general mathematical safety

`formal/lean/BizKitEventProofs.lean` contains kernel-checked proofs for
the prefix invariant, registration idempotence and preservation under
appending, registering, acknowledging, wakeups and crashes. A theorem
provides a genuine counterexample for *cursor-first* acknowledgment after one event has already been committed.

This proof quantifies mathematically over event indices; it never
computes an infinite stream. **It proves properties of an abstract
transition relation, not properties of arbitrary Elixir/PostgreSQL code.**
No `sorry`, `admit`, untrusted axioms or `native_decide` are permitted.
CI installs the SHA-256-pinned Lean 4.35.0 release archive, rebuilds from
source, replays the entire imported environment with `leanchecker --fresh`,
and audits declarations defined in **each** library module, including the
separate outcome-admission module.
`leanchecker` uses Lean's kernel; it is not a different kernel implementation.

### Quint — finite adversarial histories

`formal/quint/event_cursor.qnt` models up to three committed events and
nondeterministic registration order, duplicate registration, checkpoint
advance, unreliable notifications and crash/restart. The checked
`safety` invariant requires a gapless durable prefix.

`formal/quint/cursor_first_bug.qnt` is a deliberately incorrect design
in which the consumer advances its cursor before materializing its effect.
The check script must find a **real invariant violation** on that model;
a tool/typecheck failure is not acceptable as counterexample evidence.
Two nonvacuity witnesses require reachable staged/out-of-order states.

Quint/Apalache checks are **bounded**. Their successful execution is not an
unbounded proof of arbitrary database histories, cryptographic admission,
network liveness or backend finality. Lost notification recovery requires a
periodic/fair replay or durable cursor worker that actually runs.

## Executable checks

From `formal/lean`:

```sh
lake build
```

For the full CI checks on Linux x86_64, starting at the repository root:

```sh
bash formal/lean/install-toolchain.sh /tmp/bizkit-lean
export PATH="/tmp/bizkit-lean/bin:$PATH"
bash formal/lean/check.sh
```

The installation directory must be new. The installer downloads directly
from the official GitHub release (bypassing the failed release redirect),
retries transient download failures with TLS verification enabled, and
checks the committed SHA-256 **before extraction**. `BIZKIT_LEAN_ARCHIVE_CACHE`
can name an offline archive cache; cached bytes undergo the same check on
every installation. CI caches only that archive, never compiled project
proofs. A corrupt cache or unavailable download fails the installation gate;
neither is a proof result. The full audit also needs access to the pinned
`axiom-audit` source commit. Quint needs its evaluator and Apalache/Java.

Formal and PostgreSQL workflows check out the literal PR head and log its
SHA. Formal, cursor, signed-source and storage changes run both acceptance
lanes; Consolidation continues to run the real signed-source tests. Compare
all three runs on the same head before integrating a future change.

From `formal/quint` with a pinned `quint` CLI:

```sh
bash check.sh
```

The dedicated GitHub workflow
[EventStore consumer proofs](../.github/workflows/event-consumer-proofs.yml)
runs the Lean kernel/axiom audit and the Quint typecheck, simulation,
bounded model check and all three negative controls. **Do not merge a runtime consumer
before its proof obligations and refinement tests are green.**

### TLA+ — page-level placement (TLC)

`formal/tla/OperationsChat.tla` models where the Operations assistant's chat
is, under every interleaving of asking, expanding, collapsing, docking and
refreshing. `formal/tla/check.sh` downloads `tla2tools.jar` v1.8.0, checks
its SHA-256, and runs TLC on five configurations:
- the model, which must pass its invariants and the liveness property
  `Returns` under fairness on the refresh;
- the witness `NeverInline`, which must be violated;
- two re-introduced bugs, each of which must violate its invariant;
- an unfair specification, which must violate `Returns`.

TLC is exhaustive over its small instance, not unbounded. The model is linked
to the real page as `task_host.chat_placement` in
[module induction](link/README.md): `link.py generate` turns TLC's state
graph into paths that take every edge, `TaskHost.Formal.ChatPlacementReplayTest`
clicks through them on the real page, and three mutants of `operations.js`
must make that replay diverge.
[Operations workspace acceptance](../.github/workflows/operations-workspace-acceptance.yml)
runs it. Its Quint companion, `task_host.assistant_effects`, is a registry
obligation (below). See
[the assistant decision](../docs/architecture/2026-12-02-operations-assistant.md#formal-models).

## Formal obligation registry

`formal/registry.json` (`biz-kit.formal-registry.v2`) names, for each formal
obligation of a Proof Bank catalog app, the artifacts that check it: a bounded
Quint model, an unbounded Lean theorem, or both. It replaced
`formal/coverage.json`: `scripts/formal_registry_migrate.py` converted the last
v1 file (kept as `scripts/tests/fixtures/formal_coverage_v1.json`) into 36
obligations, and its tests show that no Quint check or Lean theorem was lost.
Each obligation's `level` must equal the level its evidence supports, and a test
holds the committed registry to it. Each level adds to the one before:
`modeled`, a Quint model or a Lean theorem states and checks the obligation;
`dual`, both, with a Lean witness for every Quint witness, a Lean control
wherever the Quint model has one, and statement pins that compile; `agreed`, the
Lean twin agrees with the Quint model at Quint's instance (the `sameness`
block); `conformant`, the app's code replays committed, kernel-checked vectors
of the twin, with receipts and killed mutants (the `conformance` block);
`boundary`, that code is a production admission boundary, `Validity.check/2`
with `AdmissionGate.handle_event/2`. The key fences are the pilot:
`coop_substrate.key_fence` is at `boundary`, its vectors replayed through the
append gate, and `restaurant_core.key_fence` at `conformant`, through
RestaurantCore's own judge and fold. Their twins are `K`, `R` and `P`, the fence
the append gate implements for the holders their statements name (role keys,
restaurant grants, dispatchers, procurement routes and operators, SCF
accountants, merchant catalog keys), in `formal/lean/BizKitKeyFence.lean`,
proved for every reachable state. `dispatch_core.last_mile` is the first
obligation of the rollout's F2
(`docs/architecture/2026-12-30-formal-layer-f2.md`): in
`formal/lean/BizKitDispatchCoreLastMile.lean`, `M` transliterates its Quint
model, which method `reachable` certifies against it through the codec in
`formal/lean/BizKitDispatchCoreLastMileVectors.lean`, `P` follows the shape of
`DispatchCore.LastMile.apply/4`, and every state the fenced `P` (the code's
`:cancel_confirmed` clause) reaches projects to one where `M`'s obligation holds
(`P.reachable_last_mile`). The projection reads the ghosts from the admitted
events, and `P.reachable_seen` states the bridge on `P`'s own fields: a pickup
or proof ref is set exactly when its event was admitted, a cancelled delivery
admitted no pickup, and an admitted delivery leaves the phase `delivered`. Its
committed vectors, `apps/dispatch_core/test/fixtures/formal/last_mile.vec`, are
checked by the kernel and replayed through `apply/4`
(`formal/vectors/README.md`), and its mutant file records code mutants of its
guard, of its vacuous conjuncts and of what the app's own tests leave unpinned,
and adapter mutants. `group_buy_core.binding` is at `agreed`: in
`formal/lean/BizKitGroupBuyCoreBinding.lean`, `M` transliterates its Quint
model, which method `reachable` certifies against it through the codec in
`formal/lean/BizKitGroupBuyCoreBindingVectors.lean`, `P` follows the shape of
`GroupBuyCore.BindingRound.apply/4` on the instance offer, and every state the
fenced `P` (the code's `:binding_pledge_cannot_be_withdrawn` clause) reaches
projects to one where `M`'s obligation holds (`P.reachable_binding`).
`P.activated_once` and `P.reachable_bound` state the bridge on `P`'s own fields:
a step sets the activation once, to pledges that reach the first tier's minimum,
and never changes it after; an activated round bound at least that many pledges,
and each bound buyer still holds one. Its committed vectors,
`apps/group_buy_core/test/fixtures/formal/binding.vec`, are checked by the
kernel and replayed through `apply/4` (`formal/vectors/README.md`); with no code
mutant per guard and no adapter mutants recorded, it stays `agreed`. This README
states no other obligation's
level: the audit's JSON report lists every obligation's level under `levels`.
Each obligation's `not_established` lists what it leaves open, and
`refinement_claimed` is false: no entry claims that the Elixir implementation
refines its model. Phase 4a of the ledger below states exactly what the levels
establish.

```sh
python3 -I -m unittest discover -s scripts/tests -p 'test_formal_registry*.py' -v
python3 -I scripts/formal_registry_audit.py --base-ref origin/main
python3 -I scripts/formal_registry_audit.py --emit-pins /tmp/RegistryPins.lean
(cd formal/lean && lake env lean -DwarningAsError=true /tmp/RegistryPins.lean)
bash formal/check_coverage.sh
bash formal/sameness/check.sh coop_substrate.key_fence restaurant_core.key_fence
bash formal/vectors/check.sh coop_substrate.key_fence restaurant_core.key_fence
python3 -I formal/mutants/run.py --obligations coop_substrate.key_fence,restaurant_core.key_fence --kinds quint,lean
mkdir -p /tmp/receipts && (cd apps/coop_substrate && BIZKIT_FORMAL=1 BIZKIT_FORMAL_RECEIPTS=/tmp/receipts \
  mix test test/formal/key_fence_vectors_test.exs)
(cd apps/restaurant_core && BIZKIT_FORMAL=1 BIZKIT_FORMAL_RECEIPTS=/tmp/receipts \
  mix test --no-start test/formal/key_fence_vectors_test.exs)
python3 -I scripts/formal_registry_audit.py --check-receipts /tmp/receipts --head "$(git rev-parse HEAD)"
python3 -I formal/mutants/run.py --obligations coop_substrate.key_fence,restaurant_core.key_fence --kinds code,adapter
```

`.github/workflows/formal-coverage.yml` runs these. Its `plan` job
(`formal_registry_audit.py --affected <base>`) names the obligations a change
affects: each whose links read a changed file (its Quint file and what that
imports; its Lean modules, the `formal_vectors` root for a sameness or vector
link and the conformance root for a vector link, with what they import; its
test, vectors and mutant file; its mutants' targets), each whose app, or an app
it needs, changed a file the path filters run on (its `mix.exs`, `lib/`, and
its own `test/formal/` and `test/fixtures/formal/`), and every obligation on a
change to the shared harness (the registry, the drivers and tools, the Lean
project's configuration, the workflow). An app's other files (other tests, test
support, `priv/`, native code) neither run the workflow nor affect its
obligations: the app's own lane replays the vectors, without receipts, and the
nightly run checks every link. The base is the merge base with the target
branch on a pull request and the previous head on a push, each push to main in
a concurrency group of its own, so that no newer push cancels its pending run;
a dispatch with scope `affected` plans the change since the default branch,
nothing on the default branch itself. The nightly run checks every obligation
and mutates those changed in the last day, the weekly run (or a dispatch with
scope `all`) everything. The Quint and Lean jobs run on any change but app
code, which the two app test fixtures the Lean job's fixture checks read are
not. `sameness`, `vectors`, `conformance` and `mutation` each run on the
affected obligations that have the link: `vectors` adds `--replay` off pull
requests, `conformance` checks the receipts of the affected vector links at the
literal head, and `mutation` runs one shard per toolchain its mutants' builds
need (code and adapter, Quint and conjunct, Lean mutants), each installing only
the toolchains its builds and links run on (`run.py`'s `toolchains`: mix for
code and adapter builds and the conformance test, Lean for Lean builds and the
kernel check, Quint for Quint and conjunct builds and `quint verify`, Lean and
Quint for the sameness links) and starting Postgres, which the conformance test
uses, only with mix. A test requires the workflow's path filters to cover every
file the registry's links read, the harness and those app files. Another holds
the `formal` job of `proof-bank-dispatch-pilot.yml`, which runs the full Lean
and Quint checks, to 150 minutes or more, this workflow's `sameness` job to 45
and each of its mutation shards to 75, and the filters to cover that workflow.

Scheduled runs can delay or block a deploy, though the design wants a failing
nightly run not to block one: `deploy/adder-ws-cd/bin/biz-kit-cd-gate` keeps
the latest run of each workflow on the head of `main`, whatever its event, so
a nightly or weekly run of this workflow there counts in place of any push
run. While it runs, a head not yet deployed waits for it; if it fails, that
head is not deployed until a later run of this workflow on it passes or `main`
moves on. A deployed head is unaffected. The gate runs on adder-ws
(`deploy/adder-ws-cd/` holds the installed copy) and F1 does not change it; it
already counts the nightly runs of the CI impact and location workflows the
same way.

The audit is static. It checks that the named artifacts exist and are wired
and, against the base branch, that no evidence shrinks; a v1 base is converted
in memory. `check_coverage.sh` runs the Quint obligations: typecheck,
simulation, bounded Apalache verification, a negative control that must
violate the invariant, and every witness, which simulation and Apalache
(within `witness_max_steps`) must both reach. These checks are bounded and at
one instance. `formal/lean/check.sh` checks the Lean modules. `RegistryPins.lean`,
which the audit generates, fails to compile unless each model and bridge
theorem has exactly its pinned statement, every other registered name (`also`,
the witnesses, the control) exists, each vector link's `inv` tokens are
`decide` of what the registry proves of its product, and every declaration of a
registered module uses only `propext`, `Classical.choice` and `Quot.sound`. The
`inv` pin is built from the spec the vector file's header names and the
conclusion, after the last `→`, of the bridge theorem (else the model theorem)
of every obligation whose theorem shares the link's namespace: for both key
fences, `BizKitKeyFence.P`'s `K.Obligation σ.k` and `R.Obligation σ.r`. A
statement reaches Lean only as a string literal: it must parse as exactly one
term and elaborate, with no hole (`_`, `sorry`) left, to the theorem's type; so
must each conclusion an `inv` pin decides parse as one term. Two controls at
the top of the file require `pin` and `bridge` to refuse a wrong statement
(`True.intro` pinned as `False`, and as a bridge from `True` to `True`), each by
`#guard_msgs` on its exact error, so a pin that accepted any statement fails the
file. Compiled with `-DwarningAsError=true`, the file also fails on any warning.
These checks are trusted meta code the audit generates into the file:
`RegistryPins.stated`, `pin`, `bridge` and `inv` parse and elaborate the
statements and compare them, and a `run_cmd` collects each registered
declaration's axioms.
RegistryPins checks the witness and control theorems for existence only; S3
below pins their statements.

`formal/sameness/check.sh` compares a Lean twin with its Quint model at Quint's
instance, the only one it has, through `formal_vectors` (`lake build
formal_vectors` in `formal/lean`), the twin's codec in
`formal/lean/BizKitKeyFenceVectors.lean` for the key fences,
`formal/lean/BizKitDispatchCoreLastMileVectors.lean` for the last mile or
`formal/lean/BizKitGroupBuyCoreBindingVectors.lean` for the binding round. With
method `local`, the key fences', the link `local` is exhaustive there, relative
to the shape classifier `formal/sameness/shape.py`: every action instance on the
probe family of its Lean shape, in both modes, the invariant on every state of
at most two elements, and Apalache on the initial states. With method
`reachable`, the last mile's and the binding round's, `local` is exhaustive
there too, for a twin that is deterministic per action instance, relative to
shape.py's reachable reading (`--method reachable`: every action body one
`all { … }` assigning every var once): `formal_vectors quint-reach` runs every
action instance at every state Lean reaches in each mode, at most `max_states`
of them, a tool error above that (the family is never cut short), each run
expecting every registered predicate before its step and, where Lean steps,
after it (`.fail()` where Lean refuses), with the same initial-state checks; the
alphabets and initial states being equal, so are the reachable sets. The last
mile's and the binding round's codecs list every var as a component and no
ghost, since every ghost var of their models is read by their invariants, and
`quint-reach` refuses a codec that lists a ghost (`FAIL local: ghosts: …`).
Method `depth` has no family: `formal_vectors` has no depth-bounded family, so
the audit refuses it and `check.sh` stops on it with a tool error. For the key
fences, the ghost `revoked`, which no guard and not the invariant reads (`local`
refuses a spec where one does), is compared only by S1 to S3, and their
witnesses only by S2 and S3. For the last mile and the binding round, `local`
compares every var, their models' ghosts included (the last mile's `pickedUp`
and `delivered`, the binding round's `activations`, `boundAtActivation`,
`stockMoved` and `moneyMoved`), and their witnesses are compared by `local`, S2
and S3, not by S1: the reachable family expects every registered predicate, and
S1 the invariant alone. For the key fences, the last mile and the binding round
alike, S1 runs in Quint every distinct edge the projections of the obligation's
committed vectors traverse or, without vector conformance, the edges of seeded
Lean walks of the twin in both modes, each from the whole state before its step,
any ghost included, both polarities of the invariant among them; S2 replays
Quint's walks in Lean, every successor and predicate value compared; S3
certifies Apalache's shortest trace to each witness and to the control's
violation as reachable in Lean, by `decide`, and pins the registered witness or
control theorem to the proposition certified. S1 to S3 are sampled.
`formal/mutants/<obligation>.json` lists Quint and Lean mutants, each with the
link that must kill it; `run.py` checks that it does. For each obligation whose
conformance block names its mutant file, RegistryPins also checks that the Lean
twin's `fenceConjuncts` equals the guards the file lists.

Each key fence's committed vectors
(`apps/<app>/test/fixtures/formal/key_fence.vec`, format in
`formal/vectors/README.md`) are histories of `P` at two instances: ι₀, Quint's
constants with a third key, and ι₁, which adds atoms the code tells apart and
`P` does not. `formal_vectors gen <obligation>` writes them, deterministically;
`formal/vectors/check.sh` requires the committed bytes to be what it writes,
twice, then proves `checkAll` of each file by `decide +kernel`, one kernel check
per 50 vectors (`formal/lean/BizKitKeyFenceCheck.lean`, no default target, so no
CI shard replays it: `--replay` replays `BizKitConformance.lean`, which imports
every such library), pins each theorem's statement to `checkAll` of the header's
spec over every vector of the file, and requires the kernel to refute a copy
with a flipped verdict, one with a dropped delta line and a truncated one. So
every verdict, state change, probe, `inv` token and final state in the files is
what `P.pstep` computes, and the `inv` tokens are the two obligations `P` is
proved to keep. These theorems rest on `propext` and `Quot.sound` only. The
term the kernel checks is built by trusted meta code, the only meta code they
depend on: `vector_lines%` and `vector_parts%`
(`formal/lean/BizKitVectorFile.lean`) read and tokenize the file, and
`vector_parts%` splits it into runs of whole vectors; the kernel checks that
term, not the file's bytes, and freshness trusts the compiled generator. The
audit checks that each file names its obligation, spec and generator, keeps
within the budgets, takes every registered verdict class on a fenced step,
that every `surface` entry is a def of its module, and that each app's copy of
the reader is the canonical one; and once, that `BizKitConformance.lean`
imports exactly the other vector libraries.

`apps/coop_substrate/test/formal/key_fence_vectors_test.exs` replays its file
against the append gate: the code's judge (the Log's live checks in the Log's
order, `Procurement.live_check/2`, `Scf.live_check/2` and
`GroupBuys.live_check/2`, then `Validity.check/2`) and fold
(`AdmissionGate.handle_event/2`), one test per vector by
`FormalVectors.replay/2`, every step's verdict, rule by rule, and state
compared, the probed states on the whole alphabet, and frame events of two types
the fence does not read, each admitted and folded. The adapter in that file
builds the envelopes, reads them and the gate back and names the code's
verdicts, a fence refusal by a fixed table of each rule's refusal; it decides
none (`formal/vectors/README.md`). With `BIZKIT_FORMAL_RECEIPTS` set, the replay
writes a receipt; `--check-receipts` requires one per expected link, written at
the head on the committed file, meeting the registry's minimums, naming the
registry's `frame_types` in order (the adapter's `frame_types/0`) with at least
two frame events of each and no frame event of another type, and the reviewed
type inventory (`types_reviewed_sha256`: the production `TypeRegistry.types()`,
the registry's own types and those `CoopSubstrate.Log.register_types!/0`
registers at boot, as the adapter's setup does, without the test-only types
`test_helper.exs` injects). The audit reads that each link's test calls
`FormalVectors.replay(<path>, <adapter>)` on its file, outside comments,
strings, charlists and sigils: without it a link supports no level above
`agreed`. That check (A8) is a static pre-check; the receipt is the evidence
that a replay ran. A call in dead code, such as under `if false`, or in a string
nested in an interpolation, which A8 does not parse, passes A8, and
only `--check-receipts` refuses it: no receipt is written.

`apps/restaurant_core/test/formal/key_fence_vectors_test.exs` replays its file
against RestaurantCore alone, with nothing outside the app and no Postgres:
`Admission.check/2` judges a grant or its revocation and `Admission.fold/2` folds
it, `Admission.role_key_conflicts/3` judges a role declaration, and the probed
states are judged on every grant event. Role keys are the gate's environment:
the adapter writes the role events into `role_keys` and never compares them, and
their fold and the role-slot refusals are the coop link's. The adapter admits a
role revocation, which no RestaurantCore function judges; the vectors revoke
declared slots only. The code mutants of the two mutant files each change one
rule of the fence, its refusal or a domain refusal, the adapter mutants one map
of an adapter; `run.py --kinds code,adapter` requires each replay to refute each
by its recorded check.

## Index convention and refinement boundary

The Lean modules use **zero-based indices**: committed entries are
`0 .. head - 1`, and `cursor` is the exclusive end of a processed prefix.
The Quint specifications use event positions **1 through head**, where
`cursor` is the greatest acknowledged sequence or zero. EventStore's
`global_seq` is also one-based. Thus:

```text
Lean index n         = EventStore.global_seq - 1
Quint event position = EventStore.global_seq
All cursor values    = number of consecutively completed ledger events
```

An operational consumer stores `cursor` as a **one-based ledger watermark**
(0 before any event); a pure Lean transition for index `n` corresponds to
SQL accepting `global_seq = n + 1`.

This mapping is essential: a SQL cursor advanced by one without an
atomic **complete effect bundle + processed receipt** contradicts both the
Lean invariant and Quint safety. The model assumes one independently
administered home; every cursor/receipt/effect identifier must also be
scoped to that home to prevent cross-installation collisions.

**Proof scope and authority contract:** these models assume the appender
has *already* verified the canonical envelope, signatures and chain.
No event notification, foreign federation payload or model output may
supply authoritative `global_seq` to the consumer. The host must retrieve
accepted events through the trusted EventStore read API, not accept
indices from a message body.

## Proof-to-implementation refinement ledger

**Phase 0 — proofs (this PR).** Establish a stable mathematical vocabulary:
committed `head`, acknowledged `cursor`, effect bundle per ledger event,
duplicate registration and crash/restart stuttering. Produce exact-head CI
evidence and review the negative control.

**Phase 1 — specify real event derivation.** The complete-bundle and
processed-no-op rules above must be reflected in every derived event type. Define a pure mapping from one
accepted signed `CoopSubstrate.Protocol.Envelope` at `global_seq` to zero
or more tenant-scoped operational effect IDs. A zero-effect event still
needs a durable *processed* receipt. Reject unknown event types/versions
rather than silently skipping required effects. Keep one coherent identity
per aggregate and one effect owner.

**Phase 2 — cursor/registration atomicity.** Add one `agent_ops` (or
existing operational-storage family) cursor table keyed by the subscriber
and business home. In a single PostgreSQL transaction under compare-and-swap
or row lock, register all derived effect IDs (or a durable no-op receipt)
**then** advance cursor, fenced to the observed global sequence.
On failure rollback both. A stored cursor must never refer to an event
whose required effects are absent. No second authoritative ledger.

**Phase 3 — catch-up and live signals.** Read bounded pages from
`CoopSubstrate.Log.read_all(from: ..., as_of: ...)`, compare with the
committed ledger head, persist effects + cursor, and repeat after restart.
`CoopSubstrate.Feed` `:pg` events wake the consumer only. Out-of-order,
missed or forged in-memory notifications never license a command.
Use current TaskCore scoped grants and administrator-approved profiles for
every candidate launch.

**Phase 4a — sequential correspondence on committed vectors.** For an
obligation whose Lean twin has a code-shaped step function, a deterministic
generator commits histories of it to the app, the kernel certifies them, and
the app's own test replays them through the named Elixir surface, one event
after another, in memory. The registry records this as `conformant`, and as
`boundary` when that surface is a production admission boundary (see
[Formal obligation registry](#formal-obligation-registry)). It is in place for
the obligations the audit lists at `conformant` or `boundary` (`levels` in its
JSON report); the consumer's transitions above, and every other obligation, have
no such link yet. The rows that name the key fences' theorems and files hold for
them, an obligation's own row for it, a row that names a sameness method for the
obligations whose `sameness` block names that method, and every other row for
each. It establishes exactly:

| Artifact | Establishes | Trusted base | Bound |
| --- | --- | --- | --- |
| `K.reachable_obligation`, `R.reachable_obligation` | Every state the fenced Lean twin reaches satisfies the Quint `obligation` it transliterates | Lean kernel, `leanchecker --fresh` per module; axioms ⊆ {`propext`, `Classical.choice`, `Quot.sound`} | Unbounded: any atom types, any history |
| `P.reachable_proj`, `P.reachable_key_fence`, `P.reachable_restaurant_key_fence`, `P.ok_iff`, `P.rrule_*`, `P.refused_stutters`, `P.frame_stutters` | Every state the code-shaped gate `P` reaches (domain refusals, rule-ranked verdicts, revocations, frame events) projects to reachable `K` and `R` states, so both obligations hold; `P` admits an event exactly when it is no frame event, no domain rule refuses it and both Quint guards hold; RestaurantCore's ranked rules refuse nothing exactly when the Quint guard holds; a refused or frame event changes nothing | Same | Unbounded; the *order* of the rules only by the vectors |
| Witness and control theorems (`Instances.*`) | Each state a Quint `obligationWitness` negates is Lean-reachable, so the witness is found there as simulation and Apalache find it; the unguarded twin breaks the obligation | Kernel (`decide`) | ι₀ |
| RegistryPins | Each pinned statement is its theorem's type; the vectors' `inv` tokens decide the bridge conclusions; the registered modules use only the three axioms; the twin's fence has as many conjuncts as the mutant file has guards | Elaborator and kernel; the meta code the audit generates (`pin`, `bridge`, `inv`, the axiom audit) | – |
| `check_coverage.sh` | `obligation` holds on every history of at most `max_steps` steps; simulation and Apalache reach each witness; the control violates `obligation` | Quint, Apalache, Z3 | Bounded, ι₀ |
| Sameness, method `local` | Twin and model agree on every state and action of ι₀ (enabledness, successors, the invariant), so the bounded check is about the twin's transition system | The shape classifier `formal/sameness/shape.py`; Quint's evaluator; the Lean-proved locality; the literal printers | Exhaustive at ι₀, given the classifier |
| Sameness S1 to S3 | The compared transitions and predicates agree both ways; Apalache's witness and control traces are Lean-reachable | The ITF reader, Quint's evaluator, `formal_vectors` | Sampled, ι₀ |
| Quote tripwires (A7) | The Quint text a Lean docstring quotes is the current definition | The audit's extractor | Syntactic: forces a review, not evidence |
| `coop_vectors_hold`, `restaurant_vectors_hold` | Every verdict, state change, probe, `inv` token and final state in the committed files is what `P.pstep` computes | Kernel; `vector_lines%` and `vector_parts%`, which read the file; axioms `propext`, `Quot.sound` | The files: 1,326 and 400 vectors at ι₀ and ι₁ |
| Freshness (`formal/vectors/check.sh`) | Each file is byte for byte the generator's output | The Lean compiler | – |
| ExUnit replay | The adapter reads every envelope it built back as its event (`[SEC]`); on those envelopes the real surface gives every verdict rule by rule, domain atoms included, and folds exactly the admitted events (`[VC_T]`), reaches the model's state after every step (`[ST]`), judges the probe alphabet at every probed state (`[VC_P]`) and (coop) admits frame events without effect (`[FR]`) | The adapter (γ, α_ev, α, ρ, π; mutation-tested, it decides nothing), the reader and driver `formal_vectors.ex`, ExUnit and the BEAM | Finite: the committed histories |
| Receipts (`--check-receipts`) | The replay ran at the head on the committed file and met the registry's minimums, frame types and reviewed type inventory | The receipt checker | – |
| Mutants (`run.py`) | Each code, adapter, Quint, conjunct and Lean mutant of an obligation's file behaves as recorded: killed by the named check, or, recorded equivalent or a model gap, passed by every check of its kind; the key fences' 128 are 127 killed and one equivalent | The mutant list and the runner | Finite |
| The audit and ratchet | Every level is the computed one, names resolve in scope, no evidence shrinks against the base | `scripts/formal_registry*.py` | Static |
| `dispatch_core.last_mile`: `M.reachable_obligation`; `P.reachable_proj`, `P.reachable_last_mile`, `P.reachable_seen`; sameness method `reachable`; `last_mile_vectors_hold`; its replay and its 74 mutants | Every state the fenced `M` reaches satisfies the Quint `obligation`, and every state the code-shaped `P` (`DispatchCore.LastMile.apply/4`) reaches projects to one where it holds; `M` and the Quint model agree at every state Lean reaches at ι₀, on every action instance there (enabledness, successors, every var and registered predicate); every verdict, state change, probe and `inv` token in the committed file is what `P.step` computes, and `apply/4` replays them; 73 mutants are killed by the named check and one, a resend changed under its id, which no vector sends, is a model gap | As the rows above; for sameness, shape.py's reachable reading and the alphabet comparison in place of the Lean-proved locality | The theorems unbounded; sameness exhaustive at ι₀, given the reading; the file: 181 vectors at ι₀ |

It does not establish refinement for other histories, inputs outside the
adapter's image, keys bound by event types the fence does not hold (member keys,
task grants, group-buy keys, interview consents), constants beyond ι₀ and ι₁, an
expired SCF accountant grant (the fence still counts its key; no vector's grant
expires), the refusals of the Log's live checks, which γ never produces, Quint
runs that bind an accountant's or a merchant's catalog key (`PLACES` names
neither), a catalog product's signer check (`P` has no catalog put), the Log's
append path beyond `Validity.check/2` (signatures, chains, batches,
EventStore), concurrency, Postgres, cryptography, time (clocks are injected), host duties
such as serialization by the single appender, liveness, the correctness of the
tools in the Trusted base column, or that a model states its obligation's
business intent; each obligation's `not_established` lists its own gaps.

**Phase 4b — fault injection, crash and restart, concurrency (open).** For
every Lean transition of the consumer, provide a named Elixir/SQL operation and
an isolated PostgreSQL test. For every Quint scenario, provide a
concurrency/restart fault-injection test: before effect insert, after
insert/before cursor update, after commit/before ack, duplicate delivery,
cursor lag and producer append during catch-up. Track the exact code and proof
revision that were jointly accepted. Phase 4a covers none of this: its vectors
are sequential histories of one appender, judged and folded in memory.

**Phase 5 — external effects and release.** Demonstrate durable effect-ID
deduplication, recovery of unknown backend handles, signed/grant-aware
cancellation, candidate custody without unauthorized DoD completion, and
real local/remote agents through the same engine-neutral port. Then
complete historical writer fencing, Dispatch/Keel and domain cutovers
tracked in issue #161. Production activation is a separate gate.

## Non-goals

No second EventStore, global federation ledger, redefinition of existing
cooperative signatures, arbitrary agent-framework coupling, direct model
business writer, production Podman/Docker switch, or automatic migration
of legacy business rows. This PR intentionally makes **no** claim that
the whole platform or its actual database implementation has been proved.
