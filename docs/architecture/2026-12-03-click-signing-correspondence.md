# Candidate: click-to-sign consent correspondence (2026-12-03)

Proposed induction of `task_host.click_signing` and `task_host.click_signing_ui`.
Source base: biz-kit PR #483 merge `b385f01588cde8171e5d9d11ad55675eff4d956b`;
module induction PR #480 merge `0471a6ad37847f2ff09285d8e00e9c98fdceb394`.
This is a proposed decision at I0, not a verified production signing change.

## Contract

C1. Final human action creates an immutable, single-use intent from the rendered
act and current prompt/form values, independently of the prepared response.
Prefill and assistant output never create this intent. Prompt cancel never creates it.
C2. The device signs only the canonical bytes checked against this intent.
Match all signers, command discriminant, workspace, principal/key, subject,
version or exact reviewed source/submission, and all meaning-bearing payload
fields. Unknown fields fail closed. Any server-produced field must be classified
per command and independently constrained (never implicitly allowed).
C3. Capture a monotonic context epoch, including observed session/key/scope and
relevant task/suggestion/review versions. Invalidate on change, including ABA;
check after prepare, after confirmation, immediately before each signing call.
A remote change unknown to the browser remains a ledger obligation; a change
while an async cryptographic call is already running cannot undo the signature.
C4. Serialize a complete human act (including evidence custody + submission);
consume the intent at most once, including refusal/unknown result. Retry submission
only by exact held-command identity and original signature subject to ledger
idempotency, not by silently minting a new intent. Reload/tab/device duplicates
require server-side receipt/idempotency and version controls; local lock alone
cannot cover them. No atomicity is asserted for separately recorded custody acts.
C5. Governance (including knowledge review) and every batch require affirmative
confirmation for the exact checked immutable group. Preserve explicit yes/no
questions for own-device revocation and delegation. Production must derive mode
from independent action policy, not from server data or arbitrary caller flags.
C6. Assistant prefill may provide text only; scope, target and action must be
answer-bound and fresh, and the person's subsequent edited final act is the
consent source. No approval or permission is derived from assistant output.
C7. Device key custody stays unchanged; ledger alone determines admission,
including active grants, replay/version checks, and independence of reviewer.
Governance authorization reads and enrollment signatures are separate domains,
not command signatures; never conflate them in an instrumented sign trace.

## Source findings / integration obligations

- `apps/task_host/priv/static/app/device.js`: non-exact is a subset test;
  chapter is optional; add tests for extra payload fields and workspace mismatch.
  `same` uses `k in b`, not an own-key test. Inspect canonical CBOR map decoding
  (duplicate keys, non-minimal encodings, prototype keys) and use strictly
  validated canonical bytes, preserving interoperability with the ledger.
- `apps/task_host/priv/static/app/app.js`: `signAndSubmit` defaults confirmation
  from `expected.exact`; ordinary acts often bind a task ID and selected fields
  but do not bind chapter/tenant/project explicitly. `signEach` captures decoded
  bytes but does not recheck observed epoch after asynchronous waits; `deciding`
  locks only a single call, not `submitEvidence` from beginning to end.
  `reviewKnowledge` requests explicit confirmation; retain this behavior.
- `prefill.js`: scope and TTL checked at load, one-use text consumed at prompt;
  this does not prove the answer was originally produced for that scope.
- `#status[data-signed]` / `data-seq` evidence is recorded after accepted submit;
  not a signing oracle. A refused submission might already have been signed.
- PR #483's reported browser and JS results predate this candidate and are not
  its verification evidence. Git 2.45+ prerequisite noted in that PR.

## Models and abstraction

Candidate repository paths:
`formal/quint/obligations/task_host_click_signing.qnt`,
`formal/tla/ClickSigning.tla`, `formal/lean/BizKitClickSigning.lean`.
A single episode represents a complete authorized group by a semantic identity
(two values in Quint/TLC, arbitrary Nat in Lean). Freshness is monotone per
consent, governance denotes any mandatory confirmation, and signed counts group
signing, not individual cryptographic calls. The bad ghost records an invalid
sign transition, appended counts an admitted group. Admit abstracts a positive
ledger verdict; refuse abstracts a negative one. It does not model the actual
ledger predicates or prove independent reviewer policy. No liveness, distributed
exact-once guarantee, cryptographic theorem, or all-history runtime refinement.
The Lean proof script, Quint and TLC files require actual engine execution.

For I3 the abstraction must observe actual signing calls (test-only WebCrypto
spy, distinguish enrollment/governance reads from command domain), exact signed
bytes, confirmation choices, prepared response, ledger events and receipt IDs.
Read-only abstraction must not reimplement the guard to manufacture observations.
Browser intercept the prepare route; preserve real signing and test ledger.
Compare every transition. Hold responses to deterministically interleave stale
state, duplicate clicks and confirmations. Include reviewer self-review refusal,
revoked grant, lost response and exact replay; verify ledger head separately from
signature count. For batches include set/multiplicity, reorder and partial failure.

## Induction gate

Only I0 is proposed. I1 needs real app tests and integrated code; I2 needs pinned
Quint/TLC verification plus registry entry; I3 needs committed fresh sequences
and actual TaskHost replay; I4 needs actual code mutants killed; I5 workflow wiring;
I6 needs executable Lean agreement and fresh kernel replay with axiom audit.
Existing I6 links, formal registry ratchets and assistant boundaries are unchanged.

Portable prototypes and reproduction commands: [candidate evidence](../../archive/2026-12-03/click-signing/README.md).
