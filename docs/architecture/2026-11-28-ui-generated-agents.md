# Generated agents as composable UI components

Tracks #460, follows merged #462. AgentCore is a first-class participant in
both directions: authorized agents may propose UI definitions; generated
agent definitions may themselves contribute presentation components.
Generation is a proposal, not approval, activation, or execution.

## Target lifecycle

1. Generate an inert data definition, including immutable artifact and
   profile digests, intended task and project scope, requested features.
2. Independently review the exact definition and artifact. Presentation
   approval is separate from profile publication, agent enrollment, and
   read/execute/tool grants.
3. Resolve an approved component in a trusted, current, scope-filtered
   catalog. Compose through selection ports, not executable callbacks.
4. Request a signed TaskCore run intent; separately check current read and
   execute grants via TaskCore.AgentRuns.authorized?/3.
5. Resolve the immutable approved execution profile and trusted requirements
   through AgentCore.Preflight.prepare/4. The durable coordinator checks
   leases, revocation, and idempotency. AgentCore.ExecutionPort is the
   execution boundary; no UI starts a backend directly.
6. Treat outputs as candidates; independent review and domain-specific
   admission are required before any business effect. Cancellation intent
   is not proof the backend stopped.

## Delivered

Closed bounded generated-definition candidate schema; canonical hash
callback supplied by trusted host; exact digest/scope/purpose/review
matching for offline catalog entry; new agent panel and candidate/run
reference selection types. The review input is assumed authentic and
current, not checked by this pure library. No generated code is executed.
No storage, actual agent generation, artifact verification, independent
review authentication, profile approval, or live UI is delivered. Host
must also bind selection to the exact reviewed task; the current compiler
only checks types and project scope, not individual selection values.
A host must derive budgets/capabilities itself, not trust requested features.
Component IDs must be reserved/unique within the authorized catalog;
this increment does not implement catalog persistence or collision handling.

The two actual TaskCore agent run intent event schemas are checked
against explicit offline field mappings. All launch-request fields are
trusted context; only cancellation reason is an input. These are ledger
event descriptors, not new HTTP actions. AgentCore runtime remains unchanged. A separate offline preview calls the real
AgentCore.Preflight.prepare/4 only after exact reviewed task, scope, profile
ID/digest and requested-feature matching against host-derived requirements.
The output is limited to run/profile identifiers and an inert effect marker.
It does not authenticate the run or requirements, claim a lease, or launch.
The fixture's adapter raises if launch, poll or cancel is called.

Lean proves abstract exact digest/scope/purpose/active review conditions and
authority preservation by an inert presentation operation. These are not
proofs of cryptography, review authenticity, revocation propagation, graph
compiler refinement or runtime grants. Tests include substitution, unknown
fields, unapproved review, cross-scope refusal and candidate-only composition.

Next: source-pinned artifact generation and custody, host-controlled
review and catalog admission with uniqueness and exact task selection
bindings, Quint current-authority/lease interleavings, actual AgentCore
host authorization and coordinator correspondence, and authenticated renderer. Generated
workspace proposals must undergo the same closed composition checks.
