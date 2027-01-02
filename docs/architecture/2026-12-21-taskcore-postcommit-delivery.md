# TaskCore post-commit delivery safety proposal

Status: experimental pure policy and proposed host contract, based on
`996ca8d7ec18641bf30164adf57675ff1e64ab52`
(merged BizKit #563). No provider integration or database migration is installed.
All recipient, provider and reminder examples are synthetic.

## The guarantee being added

The existing durable-wait transaction establishes that a reminder was admitted
while its consent grant was current. It does not establish that a later provider
request is authorized, that an HTTP timeout means nothing happened, or that a
student received a message. This proposal adds a separate delivery boundary.

**A successful local begin-attempt transaction requires current consent, an
unchanged effect binding, a current lease, and an unexpired dispatch window.
After that transaction, the effect is durably ambiguous until verified evidence
resolves it.** Withdrawal prevents subsequent begin-attempt transactions. It
does not retract requests already authorized or accepted by a remote system.

The conservative implementation holds unknown outcomes. It does not automatically
replay an unknown request even when the provider advertises idempotency. A retry
requires final evidence that all previous attempts cannot produce an effect,
followed by fresh authority checks. This sacrifices automatic progress when the
provider cannot establish final absence; it preserves the uncertainty instead
of inventing a successful cancellation or safe retry.

## Existing primitives reused

| Existing primitive | Role in this proposal | Boundary retained |
| --- | --- | --- |
| `bizkit_wait.apply` and the shared grant lock | Source admission and the grant-before-wait lock order for future delivery transactions | An admission receipt is not a provider receipt. |
| `BizKitBundles.BundleReady` and `atomicBundleCommit_preserves` | Every derived effect and the processed receipt must be durable before advancing the event cursor; zero-effect events still have a receipt | The theorem assumes one atomic host transaction. It does not supply that transaction. |
| `BizKitLeases` | Compare-and-swap version, monotone generation, selected owner, cancellation fencing | A database generation does not fence an independent provider. |
| `TaskCore.ExecutionRecovery.decide/2` | Reuse the existing verified, final-absence recovery decision | The host verifies provenance and must establish that absence covers in-flight requests and retained tombstones. |
| `TaskCore.Dispatcher` | Preserve the trusted-port separation between domain authority, durable storage and execution | Its existing launch API is unchanged; the delivery adapter has an explicit durable begin-attempt boundary. |

The proposal adds pure `TaskCore.Delivery` decisions and a trusted-port
`TaskCore.DeliveryDispatcher`. The modules perform no database access or network
calls themselves. The dispatcher invokes a host-supplied port only after the
host reports that begin-attempt committed. The synthetic tests supply that port.
Port arguments are trusted server functions, never public tool input.

## Durable identity and immutable binding

A logical reminder is identified by its independently administered home, tenant,
original consent grant, accepted source event and effect slot. The slot belongs
to the source event's complete effect bundle. Worker identity, attempt number,
lease generation, deployment revision and retry time are not new effect IDs.

The implementation uses an unambiguous, length-prefixed encoding of the identity.
It compares full immutable bindings. It does not require a new cryptographic
claim about a shortened identifier. A host that needs a shorter provider key
must persist an injective mapping for the provider's supported key space and
retain it for the entire effect lifetime.

An effect binds the provider and provider account, recipient reference, exact
payload bytes, the original workflow/adapter contract revision, its stable
provider idempotency key, dispatch deadline and guaranteed idempotency horizon.
Registration with the same identity and same binding is a replay. The same
identity with different binding is a conflict, including a changed recipient,
provider account, body, deadline or deployment contract. A deployment resumes
the stored definition or refuses it; it does not rerender the old reminder
using new code and quietly mint a new key.

Consent grants are never revived or reassigned. New consent requires a fresh
grant identity and a newly authorized business action. It does not reopen an
old ambiguous reminder. Recovery and provider receipts are operational facts;
they do not grant authority to change business state.

## State and evidence

| State | Meaning | Permitted next work |
| --- | --- | --- |
| `pending` | Durable identity exists; no attempt may still produce an effect | Claim under current consent. |
| `leased` | A worker owns a claim, but has not committed a provider attempt | Begin under fresh consent and current lease, or reclaim an expired unattempted lease. |
| `unknown` | An attempt has been committed; the request may be unsent, in flight, accepted, or have lost its reply | Reconcile. Expiry, restart and timeout do not reset this state. |
| `provider_accepted` | Verified evidence says the provider accepted this logical effect | Preserve evidence; do not interpret it as recipient delivery. |
| `suppressed` | Consent was withdrawn while no earlier attempt remained capable of producing an effect | Do not send. |
| `confirmed_no_effect` | Final evidence establishes that earlier attempts cannot produce the effect, and sending is closed | Preserve final evidence. |

Withdrawal is a monotone fact independent of delivery outcome. In particular,
`withdrawn + unknown` and `withdrawn + provider_accepted` are honest states.
Changing either to "cancelled successfully" would erase what is still possible
or what already occurred. A late accepted receipt must remain recordable after
withdrawal, using a fresh version read and a verified immutable binding.

Observation provenance is a host obligation. A boolean `verified` in a pure
function is an explicit assumption about its caller, not an authentication
mechanism. A production adapter must bind evidence to the effect, original
attempt, provider account, payload and provider reference, reject misbound or
unauthenticated observations, and distinguish an authoritative final response from an eventual-consistency
lookup. An ordinary "not found" is not proof that an earlier request can never
arrive.

Authenticated but contradictory acceptance is preserved as evidence. If the
provider later reports acceptance for an attempt it previously certified as
finally absent, or supplies incompatible accepted references for one effect,
the policy records `provider_contract_breach = true` and stops sending. This
detects a broken provider assumption; it cannot retroactively undo its effect.

## Required host transactions

These are the proposed PostgreSQL refinement obligations. The new pure
implementation and models do not prove that an installed SQL host satisfies
them. The #563 migration is unchanged.

### 1. Register the complete effect bundle

Authenticate the accepted source and derive the complete immutable bundle.
In one transaction, register every required effect, record the processed
source receipt, and advance the source cursor. Conflicting bindings abort the
whole transaction. An event with no effects still records its processed
receipt. Replaying an already registered bundle preserves all IDs and bodies.

For a direct durable-wait reminder, couple the admission receipt and delivery
registration in the same transaction, or consume an already durable source
through the complete-bundle protocol. Do not acknowledge admission and then
rely on an in-memory enqueue. Existing #563 admissions have no retroactive
proof of a new delivery binding: any backfill needs authenticated immutable
source material and an explicitly reviewed derivation.

### 2. Claim or reclaim an unattempted effect

Under READ COMMITTED, take the immutable grant's shared row lock, then the
wait/effect locks in a single documented order. Read current consent, the
database clock and the latest row after locking. Require the expected version,
eligible state and compatible stored contract. Increment version and epoch,
select the owner, and persist the lease expiry. Return only after commit.

Two competing claims cannot both win the same version. An expired `leased`
row may be reclaimed if it never crossed the attempt boundary. An expired
`unknown` row cannot be reclaimed for sending. A reconciliation worker may
perform reads and append verified evidence without obtaining send authority.

Clock values use one documented unit and epoch. The pure policy trusts its
`now` argument; the host must supply a fresh database clock reading after
locking, not a worker's cached timestamp. The send window is half-open:
`now < min(deadline_at, idempotency_valid_until)`, so equality refuses a new
claim or attempt. Relating that local clock to a provider's retention deadline
requires an explicit clock/skew assumption. It does not bound network delay or
replace provider-enforced expiry.

### 3. Begin an attempt

Acquire the same grant-before-wait/effect locks; compare the complete current
lease token and row version; read the clock after lock acquisition. Require
current grant and per-wait consent, the exact stored binding, an eligible
unattempted phase, and a time strictly before both the effect deadline and the
idempotency horizon. Atomically record the attempt identity and change the
row to `unknown`. Commit before exposing the request to the invocation port.

A refused or rolled-back begin produces no invocation. If the commit reply is
lost, the caller reconciles the durable row; it does not infer rollback and
issue a fresh attempt. Never hold a database transaction open while waiting
for a remote provider response. Doing so does not make the provider a member
of that transaction and can indefinitely delay withdrawal.

The invocation adapter must also account for SDK/proxy retries. It must not
silently convert one authorized invocation into fresh logical effects, change
keys or fail over to a different provider after an ambiguous response. Any
transport replay must preserve the exact key and body and be covered by the
provider's deduplication and delayed-arrival contract. The proposal contains
no automatically retrying provider client.

### 4. Record evidence or recover

Use an exact current-version CAS when applying provider evidence. A stale
worker cannot overwrite a newer row; a trusted reconciler may refresh the
row and apply the same historical evidence after verifying its binding.
Recording evidence is allowed after withdrawal because it neither sends a
message nor reactivates consent.

Provider observations belong to separate operational delivery records. They
do not modify the #563 wait's admission/progress receipts or weaken its
post-withdrawal freeze. They are also not accepted business evidence or a
student progress update without the existing domain admission path.

Unknown, malformed, mismatched, unverified or nonfinal observations leave the
effect held. A final-absence observation must cover all previous attempts,
including requests still buffered in clients, proxies or provider queues.
Only then may the recovery primitive suggest a pending retry; the delivery
policy additionally checks current consent and the original dispatch window.
This conservative implementation also waits for the old lease to expire
before returning an active effect to `pending`. Final absence learned after
the dispatch window closes resolves to `confirmed_no_effect`, with no renewed
send authority. Final absence after withdrawal has the same terminal result.
The recovered effect retains its identity and provider key. No recovery
refreshes a deadline, grants more budget or updates the pinned body.

Grant withdrawal keeps #563's exclusive grant-row lock and permanent receipt.
This serializes it with each new begin transaction. It need not acquire every
effect lock or erase historical effect rows. The host must prevent direct
table writes and alternate invocation paths that skip the delivery gate.

## Provider assumptions

| Assumption | Needed conclusion |
| --- | --- |
| Every request uses the stable logical key, scoped to the original provider account, with exactly the stored payload | Retries refer to the same logical effect. |
| The provider atomically binds a first key use to its payload and deduplicates concurrent/replayed requests | Multiple transport deliveries can produce at most one accepted logical effect. |
| Deduplication records or tombstones survive every possible arrival of the old requests; alternatively the provider enforces an expiry/fence before accepting them | The at-most-once claim survives delayed traffic and retention expiry. A local clock check alone is insufficient. |
| Lookup/receipts are authenticated, correctly bound and truthful; final absence also excludes all still-possible earlier arrivals | Recovery can distinguish accepted work from safely absent work. |
| A provider receipt means acceptance only, unless a separately specified delivery receipt says more | Provider acceptance is not silently promoted to human receipt or learning progress. |
| For strict remote revocation, the provider participates in the same acceptance fence or acknowledges an ordered cancellation barrier | A remote acceptance guarantee can begin at that coordinated barrier. Ordinary provider idempotency supplies no consent fence. |

These assumptions are capabilities an adapter must substantiate, not properties
inferred from a marketing label such as "exactly once". For example, published
[Stripe API idempotency documentation](https://docs.stripe.com/api/idempotent_requests)
allows pruning old keys and describes payload checks. Such a contract must be
translated into a concrete retention and delayed-request policy; it cannot be
treated as indefinite deduplication. This proposal does not call Stripe or
select it as a reminder provider.

## Boundaries that cannot be removed by local bookkeeping

**Local withdrawal and remote acceptance are different events.** A valid trace
is: commit admission; claim; commit begin-attempt while consent is active;
withdraw consent; deliver the delayed request to the provider; provider accepts;
lose the response. The local gate did not authorize a new attempt after
withdrawal, yet the provider accepted afterward. Checking consent once more
immediately before a socket write moves the race; it does not eliminate it.

**An unknown outcome contains two possible worlds.** In one, the request never
reached the provider. In another, the provider accepted it and its reply was
lost. Both have the same local durable state. A local-only reset cannot know
which world holds. A blind non-idempotent retry duplicates the second world;
refusing all retries can leave the first world unfinished. Additional provider
evidence or an appropriate provider idempotency contract is necessary to get
both duplicate avoidance and useful retry progress.

**Lease expiry is not remote cancellation.** Expiry prevents a new begin under
that lease. A takeover or withdrawal advances the version/epoch and fences
stale writes; verified evidence can still be recorded with a current-version
CAS after expiry. A provider that never receives the epoch cannot
reject an old request based on it. Even a provider high-watermark token rejects
an old epoch only after the provider has observed the newer fence, unless its
acceptance protocol checks a shared authoritative fence.

**Finite retention needs a traffic bound or provider-enforced expiry.** A
request delayed beyond deduplication expiry can be accepted again even if the
host stopped new requests before expiry. Retrying with a new key or another
provider after an ambiguous result has the same duplicate risk. This proposal
holds such effects instead of automatically failing over.

**Safety is not unconditional liveness.** A permanently unreachable provider,
an unverifiable ambiguous outcome, an expired dispatch window or withdrawn
consent can prevent completion. Eventual reconciliation needs fair worker
scheduling, durable storage, accessible truthful provider evidence and a
still-permitted action. Eventual recipient delivery needs still stronger
provider and recipient assumptions and is not claimed here.

## Verification and next refinement

The companion verification report records actual tool versions, source hashes,
successful checks, finite bounds and expected counterexamples. Lean proves
properties of an abstract transition system. Quint/Apalache explore bounded
histories; TLC explores the configured finite state space. Synthetic Elixir
tests exercise the proposed policy and trusted-port adapter. The dedicated
[delivery safety workflow](../../.github/workflows/taskcore-delivery-safety.yml)
runs all finite-model lanes at the PR head, and the existing Lean proof-shard
gate includes the new module. These are complementary evidence, not a proof
that the independent representations or an unwritten SQL adapter are identical.

The next implementation obligation is an installed PostgreSQL delivery host
with real separate-session interleavings: bundle rollback, duplicate
registration, grant withdrawal against begin, stale worker CAS, lost commit
reply, ambiguous provider reply, deadline passage while blocked, historical
receipt recording after withdrawal, and restart after each durable boundary.
Then add a source-bound Lean-to-host decision replay and register the concrete
host correspondence obligations alongside the model checks. A real provider
adapter additionally needs evidence for the
specific capabilities above. No production rollout follows merely from
passing the synthetic checks in this proposal.

The [Proof Bank implementation binding](../proof-bank/task-core/REFINEMENT_V1.md)
records the transaction observations, source-to-model mapping obligations,
and concrete acceptance cases for that host.

## Sources

- [Merged #563](https://github.com/larsbx/biz-kit/pull/563).
- [Pinned formal README](https://github.com/larsbx/biz-kit/blob/996ca8d7ec18641bf30164adf57675ff1e64ab52/formal/README.md).
- [Pinned execution recovery](https://github.com/larsbx/biz-kit/blob/996ca8d7ec18641bf30164adf57675ff1e64ab52/apps/task_core/lib/task_core/execution_recovery.ex).
- [Pinned bundle proofs](https://github.com/larsbx/biz-kit/blob/996ca8d7ec18641bf30164adf57675ff1e64ab52/formal/lean/BizKitBundles.lean).
- [Pinned lease proofs](https://github.com/larsbx/biz-kit/blob/996ca8d7ec18641bf30164adf57675ff1e64ab52/formal/lean/BizKitLeases.lean).
- [PostgreSQL 16 READ COMMITTED](https://www.postgresql.org/docs/16/transaction-iso.html#XACT-READ-COMMITTED).
- [PostgreSQL 16 row locks](https://www.postgresql.org/docs/16/explicit-locking.html#LOCKING-ROWS).
