# payment_port

Checkout through the seller's own payment provider: a port each home
implements with its own provider account, so Biz-kit holds no funds (S1)
([decision](../../docs/architecture/2026-12-09-payment-port-checkout.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `PaymentPort` | The behaviour (`fee/3`, `charge/2`, `lookup/2`) and `quote/5` (Q2: the adapter's fee, shown before the charge, borne by buyer or seller) |
| `PaymentPort.Quote` | Price, fee, total, the seller's net and who bears the fee; no Biz-kit cut |
| `PaymentPort.Checkout` | One order: `pay/3` under the order id as idempotency key (Q1, Q3), paid only on an exact capture (Q4, Q7), `reconcile/3` of a pending charge (Q5), `entitle/3` once through `entitlement_core` (Q6) |
| `PaymentPort.TestAdapter` | A deterministic adapter with no live provider, for tests and the replay |

The order id is the charge's key, the provider's reference and the
entitlement's id, so the seller's ledger, the provider and the buyer
reconcile on one id (S3). The host keeps the signing key: entitlements are
issued through `EntitlementCore.Shop` with the host's signer. The rules are
modelled in `formal/quint/obligations/payment_port_checkout.qnt` and
`formal/lean/BizKitPaymentPortCheckout.lean`;
`test/payment_port/formal/checkout_replay_test.exs` drives
`PaymentPort.Checkout` through the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants payment_port.checkout
```
