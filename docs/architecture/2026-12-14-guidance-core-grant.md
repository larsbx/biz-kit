# guidance_core grant: an advisor sees a member's records only through the member's grant

Induction: `guidance_core.grant` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: I6.

This is rule G1 of the [owned software ADR](2026-12-09-owned-software-membership-marketplace.md):
professional guidance that needs to see a member's records happens through an
explicit, time-bounded, revocable grant to the advisor, recorded in the
member's ledger. Membership alone grants an advisor nothing. Phase C1's exit
test ("an advisor grant is issued, used and revoked") rests on it.

## Decisions

| Question | Decision |
| --- | --- |
| Who grants | Only the member whose ledger it is (A6). An advisor cannot grant itself or another advisor; the attempt is refused and recorded |
| What a grant covers | One advisor, one scope (a kind of record, such as `books` or `payroll`) and a term (A2, A3). A new grant to the same advisor replaces the previous one, so widening or narrowing is explicit and recorded |
| Term | A grant admits from the day it is given until the day before `until`; `until` must be after the day it is given |
| Revocation | By the member, at once; the next read is refused (A4). Re-access needs a new grant |
| What is recorded | Every grant, refused grant, revocation and read attempt, admitted or not, appends one entry to the member's ledger, dated; nothing removes one (A5). `admits?/4` is the predicate and records nothing |
| Membership | No function takes a membership: the read decision depends only on the member's own grants (A7). The control in the model, which admits a member advisor, violates the obligation |
| Storage and identity | The host's. `GuidanceCore.Ledger` is a pure value; the host persists it in the member's event ledger and authenticates the principal before calling it |

## Flow

1. The member calls `Ledger.grant(ledger, member, advisor, scope, today, until)`.
2. The advisor's host calls `Ledger.read(ledger, advisor, scope, today)` before
   releasing any record of that scope; `{:ok, ledger}` admits, `{:error,
   reason, ledger}` refuses with `:no_grant`, `:scope`, `:not_started` or
   `:expired`. Both
   return the ledger with the attempt recorded.
3. The member calls `Ledger.revoke(ledger, advisor, today)` whenever they choose.

## Contract

`apps/guidance_core/test/guidance_core_test.exs`, written first:

- **A1 grant.** A read is admitted only under the advisor's live grant (`Ledger.read/4`).
- **A2 scope.** A grant covers the one scope it names (`refusal/4`, `:scope`).
- **A3 term.** It admits from the day it is given (`:not_started` before it) until
  the day before `until` (`:expired` from then).
- **A4 revoke.** `Ledger.revoke/3` removes the grant at once.
- **A5 ledger.** Each call but `admits?/4` appends exactly one dated entry (`record/7`).
- **A6 grantor.** `Ledger.grant/6` succeeds only for `by == member`.
- **A7 membership.** No membership input exists; a member advisor without a grant is refused.

## Formal models

`formal/quint/obligations/guidance_core_grant.qnt` (registry:
`guidance_core.grant`) states the obligation: no grant by anyone but the
member succeeds and the member's always does, and every read is admitted
exactly when the advisor holds a live grant of that scope. Its control lets
anyone grant and admits a member advisor without a grant, and violates it;
its witness is an advisor refused after an admitted read (revoked or
expired). `formal/lean/BizKitGuidanceCoreGrant.lean` proves the obligation
for every reachable state, at any depth, plus `read_iff_live` (A1-A3, A7),
`non_member_grants_nothing` (A6), `revoke_kills` (A4) and `ledger_appends` /
`tick_keeps_ledger` (A5) for any single step.

### Linking the code to the model

`test/guidance_core/formal/grant_replay_test.exs` drives one real
`GuidanceCore.Ledger` through the committed traces (4 traces, 80 steps).
`alpha/1` reads each advisor's grant (scope, and `until` in model days) and
the ledger's entries field by field, checking each entry's date; the ghosts
are computed from the code's outcomes. Ten mutants, each removing one rule
(anyone grants, an advisor grants itself, any scope, the `until` day admits,
no expiry, another scope admits, revoke is a no-op, a refused read, a refused
grant or a revocation goes unrecorded), each fail the replay.
`formal/link/lean/GuidanceCoreGrantAgreement.lean` shows Lean and Quint take
the same steps on those traces.

## Not delivered

- Refinement for all histories: the link is the committed sequences.
- The model has one member, two advisors, two scopes and a two-day term, and
  its days only advance; the contract tests check other days, a read dated
  before the grant (`:not_started`) and the advisor-is-member case.
- Persisting the ledger in the member's event ledger, authenticating the
  principal, and what a scope contains are the host's.
- Releasing the records themselves: the host must call `read/4` before it
  releases any record and release only that scope.

## Verify

```sh
python3 -I formal/link/link.py check --fresh
cd apps/guidance_core && mix test
cd ../.. && python3 -I formal/link/link.py mutants guidance_core.grant
python3 -I formal/link/link.py agree guidance_core.grant
```
