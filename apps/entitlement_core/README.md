# entitlement_core

Entitlement without a shared ledger: a pure kernel for a sale's two sides
([decision](../../docs/architecture/2026-12-09-entitlement-core-delivery.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `EntitlementCore` | `verify/4`: offline verification of an entitlement for a holder and a package lock; `reconcile/2`: the two ledgers compared by entitlement id |
| `EntitlementCore.Entitlement` | The signed certificate: holder, seller, release, lock, issue date, id; the licence's canonical encoding under its own tag (O2) |
| `EntitlementCore.Shop` | The seller's side: listed releases and their locks, `sell/5` (records the sale, issues the entitlement), `withdraw/2` |
| `EntitlementCore.Owner` | The buyer's side: pinned seller keys, `accept/2` (records an entitlement once), `install/3`, `admit?/2`, by `{seller, id}` and `{seller, release}`; nothing removes an install |

A sale is recorded in the seller's shop; the buyer gets an entitlement to
the exact release and verifies it with no service (S3); what a home
installed keeps running whatever the seller later does (S4). The host keeps
the signing key: `Shop` takes a signer function, never a key. The only
dependency is `licence_core`, for the canonical signed encoding. The rules
are modelled in `formal/quint/obligations/entitlement_core_delivery.qnt` and
`formal/lean/BizKitEntitlementCoreDelivery.lean`;
`test/entitlement_core/formal/delivery_replay_test.exs` drives `Shop` and
`Owner` through the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants entitlement_core.delivery
```
