# Post-commit delivery model replay

These verification targets cover the synthetic School Ops reminder and make no
provider calls. The [delivery safety workflow](../../.github/workflows/taskcore-delivery-safety.yml)
runs the complete Quint, TLC and Apalache lanes against the PR head and retains
their receipts. The existing Lean proof-shard gate covers `BizKitDeliverySafety`.
These are model and synthetic-policy checks; production host refinement remains
open.

The [published delivery contract](../../apps/task_core/contracts/README.md)
adds deterministic Quint replays and a TLC run on the Quint translation, plus
Elixir replay receipts for the same scenarios.

## Abstraction and scope

`delivery_safety.qnt` and `DeliverySafety.tla` independently express the same
finite transition design: one already accepted source event, one logical effect,
two workers, two possible attempts, at most three lease generations and eight
row versions. Scope, recipient, provider/account and immutable bytes are
abstracted into one fixed binding. Deployment changes a worker revision while
preserving that binding. The mutation control changes the binding deliberately. Quint also names the
recorded attempt and its duplicate acknowledgement transition explicitly. The
independent TLA+ model abstracts that replay as a stuttering step.

The complete-bundle receipt/cursor premise comes from the existing effect-bundle
contract. The admission action treats those writes as atomic; neither model
proves SQL atomicity or authenticates the accepted source.

Grant withdrawal is modeled separately from later visits to the delivery row.
This makes the required fresh grant check visible even before a worker has
marked a row suppressed. Lease expiry permits replacing an unstarted lease but
does not turn `unknown` into `pending`. Provider acceptance is a separate action
from committed begin-attempt. It can occur after grant withdrawal, after lease
expiry, or after the local send window closes.

The models abstract the pure policy and deliberately permit some transitions
earlier: exact clock values become `window` and `expired`, the extra epoch
increase on reconciliation is abstracted, and final-absence recovery may retry
earlier than the runtime's additional lease-expiry check. The finite counter
bounds also restrict the histories explored. No global overapproximation or
step-for-step runtime refinement theorem is established. The synthetic runtime
tests cover the actual function guards separately. No temporal liveness
theorem is asserted.

## Conditional provider assumptions

The positive model assumes atomic idempotency by stable effect key, immutable
request binding, and retention through every possible delayed arrival. Two
deliveries of the same transport request are explicit actions, so deduplication
is actually exercised even though the host conservatively holds unknown calls.

`finalAbsence` is an oracle for authenticated final evidence that *every* earlier
request can no longer produce an effect. It fences all old attempts, including
requests still buffered in clients or provider queues. This is stronger than a
lookup miss. It is a provider/host assumption, not an implementation provided by
these models. A subsequent retry preserves the original logical key.

Provider acceptance is not recipient delivery. An authenticated contradiction of
final absence, or a second provider reference, is outside the positive provider
assumptions; the proposed runtime preserves such evidence and marks a provider
contract breach. That evidence-handling extension is not modeled here.

## Checks

The safety conjunction covers complete-bundle receipt before cursor advance,
immutable binding, current consent at begin, current lease/CAS on mutation,
holding unknown outcomes, conditional at-most-one provider acceptance, sound
suppression/final absence and positive evidence before `provider_accepted`.

Six deliberately unsafe configurations remove one condition each: consent check,
local fencing, hold-on-unknown, provider idempotency, provider key retention and
immutable binding. They must produce actual invariant violations, not parser
errors, timeouts or missing-tool failures.

Five false candidate invariants serve as reachable witnesses: an admitted bundle,
an expired unknown outcome, provider acceptance after withdrawal, a second
attempt following final absence, and retained acceptance evidence after
withdrawal. The withdrawal witness is an impossibility boundary: local database
consent checks alone do not imply no later provider acceptance.

## Reproduce

Use the repository's pinned Quint 0.32.0, Apalache 0.56.1 and TLC release
`v1.7.4` (whose banner is TLC2 2.19). Set `QUINT_HOME` to the installed Apalache
cache and pass the local binary/jar paths explicitly:

```sh
python3 formal/delivery/check_models.py \
  --quint "$QUINT" --quint-home "$QUINT_HOME" \
  --tlc-jar "$TLC_JAR" --evidence-dir /tmp/taskcore-delivery-evidence
```

`--backend quint`, `--backend apalache` and `--backend tlc` select individual
lanes. The default Apalache bound is eight steps. Quint simulation uses 1,000
traces of at most 30 steps with seed 563. TLC explores the complete reachable
finite graph rather than a chosen depth.

The runner records commands, exits, full logs, counterexample ITF traces,
configuration/model hashes and finite bounds. It accepts a negative result only
with the backend's exact violation exit/summary and actual trace. A timeout is a
failed verification attempt and cannot count as a successful negative control.

### Lean model and kernel audit

`BizKitDeliverySafety.lean` imports the existing `BizKitBundles` and
`BizKitLeases` modules. Its history proofs are unbounded for one fixed logical
effect. Its provider count bound assumes the explicit provider-deduplication
transition contract. Concrete reachable witnesses establish both late
acceptance after withdrawal and locally indistinguishable accepted/lost-reply
and unaccepted outcomes. These are statements of the abstract model; there is
no claimed Lean-to-Elixir or Lean-to-PostgreSQL refinement theorem.

`HostRefinement` and its transport theorems spell out what a concrete host must
prove to inherit model safety and preserve the committed begin journal after
withdrawal. The [Proof Bank binding](../../docs/proof-bank/task-core/REFINEMENT_V1.md)
records the required application observations and the open production instance.

With the repository-pinned Lean 4.35.0 toolchain and the existing `axiom-audit`
source pin (`46024e005996495c65ef609368e11ab39c4222e3`) built with that toolchain:

```sh
python3 formal/delivery/check_lean.py \
  --lean "$LEAN" --audit-checkout "$AXIOM_AUDIT" \
  --output /tmp/taskcore-delivery-lean
```

The runner rebuilds both imports and the delivery module in a fresh directory,
checks the module's recursive axiom dependencies against the existing
standard-only allowlist, and attempts `leanchecker --fresh` with a time limit.
If that CLI times out, `FreshReplay.lean` attempts the same stock-kernel replay
body directly, avoiding the CLI's recursive module discovery. The receipt
names the method that actually completed. A partial replay returns a nonzero
exit and is not a passed gate. `leanchecker` and the direct entry both use
Lean's kernel; neither is a second independent kernel implementation.

### Executable policy and synthetic host

With Elixir 1.18 or a compatible newer version and Erlang on `PATH`:

```sh
python3 formal/delivery/check_runtime.py \
  --output /tmp/taskcore-delivery-runtime
```

This loads only the existing dispatcher/recovery primitives, the two proposed
delivery modules, and their focused tests. It does not start the umbrella or a
provider. The new fixture serializes simulated host transactions into a local
snapshot and reloads it across a worker restart. The synthetic provider is an
in-process map with stable-key deduplication. This fixture tests restart and
failure behavior; it is not PostgreSQL concurrency or filesystem crash
consistency evidence.

The runner fixes seed 563, records source and log hashes, rejects incomplete
or excluded test runs, and checks that no source changed during verification.
The complete host protocol, provider assumptions, impossibility boundaries and
remaining refinement obligations are in the
[delivery contract](../../docs/architecture/2026-12-21-taskcore-postcommit-delivery.md).
