# guidance_core

Professional guidance as a scoped grant (ADR G1): a pure, dependency-free
kernel ([decision](../../docs/architecture/2026-12-14-guidance-core-grant.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `GuidanceCore.Ledger` | One member's grants and append-only ledger: `grant/6`, `revoke/3`, `read/4`, `admits?/4`, `entries/1` |

Only the member grants, and a grant names one advisor, one scope and a term.
A read is admitted only under a live grant of its scope; revocation takes
effect at once; every grant, refusal, revocation and read attempt is
recorded. No function takes a membership, so an advisor's own membership
admits nothing. The rules are modelled in
`formal/quint/obligations/guidance_core_grant.qnt` and
`formal/lean/BizKitGuidanceCoreGrant.lean`;
`test/guidance_core/formal/grant_replay_test.exs` drives `GuidanceCore.Ledger`
through the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants guidance_core.grant
```
