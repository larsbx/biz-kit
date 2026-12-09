# membership_core

Platform membership for a Biz-kit home: a pure, dependency-free kernel
([decision](../../docs/architecture/2026-12-09-membership-core-gate.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `MembershipCore` | `admit/3`: the gate. A local command is admitted whatever the membership; a network service needs an active one |
| `MembershipCore.Membership` | The paid-through day and grace days; `status/2` (active, grace, lapsed) and `renew/3` |
| `MembershipCore.Seller` | A selling home's listings and sales through lapse and grace: `publish/3`, `sell/2`, `sweep/2` |

Membership decides network services only (M1). A lapse is graceful (M2): a
home in grace cannot publish, but its listings stay up and sellable; once it
has lapsed, `sweep/2` withdraws them and reports them for tombstones; no
change undoes a sale. The rules are modelled in
`formal/quint/obligations/membership_core_gate.qnt` and
`formal/lean/BizKitMembershipCoreGate.lean`;
`test/membership_core/formal/gate_replay_test.exs` drives `MembershipCore.Seller`
through the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants membership_core.gate
```
