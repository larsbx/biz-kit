# Halaqa–Buzz integration v1

Status: conformance implementation; production effect authority disabled.

## Boundary

Buzz is the signed collaboration interface. It can carry authorship,
membership, rooms, threads, proposals, and typed attestations. It is not an
authorization oracle. `CoopSubstrate.Halaqa.BuzzBridge` admits an effect only
when the current Halaqa context, delegation derivation, evidence threshold,
tool ceiling, purpose, recipient class, and charter epoch all agree.

Silence is not permission. Every required fact must be present and well-formed;
an absent or malformed one refuses the proposal and never raises. Unknown
evidence, revocation or period is reported as `evidence_unresolved`,
`revocation_unresolved` or `delegation_period_unresolved`, so a caller can tell
"not known" from "known to fail".

A delegation is bound to one recipient, one circle and one period:

| Delegation field | Must satisfy | Otherwise |
|---|---|---|
| `to` | equals the proposal's `author` | `delegate_mismatch` |
| `halaqa_id` | equals the proposal's `halaqa_id` | `delegation_context_mismatch` |
| `not_before`, `expires_at` | `not_before <= policy.now < expires_at` | `delegation_not_in_force` |

Times are whole Unix seconds. `policy.now` must come from the caller's trusted
clock, never from the proposal.

The certificate records what the approval relied on: author, circle, charter,
epoch, capability, tool, evidence grade, the evidence threshold in force, and
the delegation ID. `resolution_hash` covers all of them and the effect hash. It
is unkeyed, so it detects altered fields but does not authenticate the
certificate. A proposal whose facts cannot be canonically encoded is refused as
`unencodable_proposal`.

Authority is checked twice, by the same function: in `resolve/1` against the
proposal, and in `commit_and_execute/4` against the certificate, using the
delegation and policy read immediately before the durable append. If they no
longer authorize what the certificate records, nothing is appended and no
adapter runs. Limits that remain:

- The append must itself reject a commitment whose authority changed after the
  read.
- The bridge receives an evidence grade, not the evidence. It cannot name the
  evidence or notice that it was withdrawn.
- The clock reading used at resolution is not recorded.
- The bridge does not authenticate members' responses or the circle's records,
  and does not say whether the author's own concurrence should count.
- An effect cannot go ahead provisionally while responses arrive, even where it
  could be undone.

## Decisions the members take together

A circle's policy must say whether its members decide an effect together:
`policy.consultation` is `"required"` or `"none"`, and anything else is refused
as `consultation_unresolved`. Where it is required, the proposal names an
`option`, and `CoopSubstrate.Halaqa.Consultation` computes what the circle's
records allow, as [`spec/consultation.md`][consultation] of `larsbx/halaqa.io`
specifies:

1. **Follow** an established rule that plainly applies. No one is asked.
2. **Resolve** otherwise, in the circle's own order of steps: a reconciliation
   on record, a later position on record, or weighing by cited proofs. Enough
   independent origins must then stand behind the option.
3. **Refer** what neither settles. The effect is refused.

| Refusal | Meaning |
|---|---|
| `decision_missing` | consultation is required and no option is named |
| `consultation_malformed` | the records are absent or cannot be read |
| `decision_referred` | nothing on record settles it |
| `option_not_open` | the course does not allow this option |
| `concurrence_lacking` | too few independent origins stand behind it |
| `decision_effect_mismatch` | the option is for a different effect |

The records (`consultation`: inquiry, reports, responses) come from the caller's
store, like the delegation and policy, never from the proposal. A course claimed
in a proposal is ignored. Each option on record carries the exact `effect` the
members considered, and only that effect is admitted. A named option is checked
even where consultation is not required.

A decision never replaces the delegation: both must hold. It is computed again
from the records read at commitment, so a late objection blocks the effect. The
certificate carries the decision as approved (option, course, sources, reports,
responses, dissent) under `resolution_hash`, and the appended commitment carries
it as it stood at commitment.

`priv/halaqa/consultation_vectors.json` is a byte-for-byte copy of
`spec/consultation/vectors.json` at `bb501ed`, pinned by hash in
`test/halaqa_consultation_test.exs`. The same test compares this module with all
49,152 courses the Lean model enumerates. That is evidence of agreement on those
cases, not a proof about this code.

[consultation]: https://github.com/larsbx/halaqa.io/blob/main/spec/consultation.md

The first slice is cooperative dispatch assignment. The bridge derives a
canonical resolution and effect hash, emits an admitted or refused card, and
requires a durable pre-effect append before it calls an adapter. Replay uses
the Buzz event ID as the effect identity. The same identity and bytes are a
duplicate; the same identity with different bytes is a conflict.

## Adoption inputs

The candidate HAI package is bound by its source manifest and by these exact
artifacts:

- `priv/halaqa/hai_v1_model.json`
- `priv/halaqa/hai_v1_envelope_defaults.json`
- `priv/halaqa/hai_v1_fixtures.json`

The focused corpus checks pass, and `test/halaqa_buzz_bridge_test.exs` maps
P1–P20 to executable fail-closed checks. Formal `SpecAdopted` execution remains
blocked because no charter-recognized governance signing key is configured for
this repository. An ephemeral key would not establish constitutional
provenance. Until that ceremony occurs, the implementation is conformance-only
and no Buzz input may produce a live effect.

## Twelve-Factor review

Baseline: upstream `twelve-factor/twelve-factor` `main` at
`655b020ac25eac8f912ccc845094ec16cdf6b30b`.

- Codebase: one versioned integration module in `coop_substrate`.
- Dependencies: no new runtime dependency.
- Configuration: policy, charter hash, epoch, and envelope inputs are explicit;
  no credentials are stored in the repository.
- Backing services: Buzz, PostgreSQL, and Valkey remain attached resources;
  PostgreSQL remains durable authority and Valkey remains non-authoritative.
- Build/release/run: this change is code and fixtures only. It does not deploy
  or enable an effect adapter.
- Processes and concurrency: resolution is pure and deterministic. Idempotency
  state must be made durable before production use.
- Disposability: refusal and append failure invoke no adapter.
- Environment parity: focused tests use the repository's normal EventStore
  setup. A live Buzz-to-ledger canary is still required before cutover.
- Logs: admitted and refused cards are attributable outputs, but production
  logging and metrics are not enabled by this slice.
- Administrative processes: the SpecAdopted ceremony and any production
  cutover remain separate human-governed operations.

## Rollback

Rollback is removal of the bridge call site and its conformance artifacts.
Because this slice does not enable a live adapter, rollback changes no external
effect or canonical ledger history. Once effects are enabled, rollback must
preserve committed certificates and receipts; revocation cannot rewrite them.
