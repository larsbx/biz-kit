# payment_port checkout: the seller's own provider, a visible fee, and an entitlement only for an exact capture

Induction: `payment_port.checkout` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I1**: the
model first (I0, I2), then the contract tests and the code (I1), then the
replay of the code through the model, its mutants and their CI (I3–I5), with
the Lean twin agreeing on the same traces (I6).
Implements invariant S1 (the member is the seller; Biz-kit holds no funds)
of [owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md),
and the payment half of S3 (an entitlement is issued for a sale), for any
buyer (B1).

## Decisions

- **A port, not a processor (S1).** `PaymentPort` is a behaviour with three
  callbacks: `fee/3` (the provider's fee for an amount), `charge/2` (a
  charge request under an idempotency key) and `lookup/2` (the provider's
  outcome for a key). Each home configures its own adapter with its own
  provider account; money moves from buyer to seller at the provider. Biz-kit
  holds no funds and sees no card data. This induction ships the port and a
  deterministic `PaymentPort.TestAdapter`; no live provider.
- **The fee is visible before the charge (Q2).** `PaymentPort.quote/5` asks
  the adapter for its fee and states who bears it. A seller-borne fee is the
  fee on the price, which is what is charged, and comes out of the seller's
  net. A buyer-borne fee is the fee on the total actually charged: the least
  total `t` with `t = price + fee(t)`, so the seller nets exactly the price
  (the adapter's fee must not decrease as the amount grows). The total is
  found by iterating from the price; the totals only rise, so the search ends
  at that total or once it passes the provider's maximum charge (an optional
  adapter callback, 99,999,999 minor units by default), where no chargeable
  total nets the price and the quote is refused as `:fee_unbounded`. A fee
  that falls is refused as `:fee_decreasing`. Biz-kit adds no cut
  (ADR open question 2 stays open; the quote has no slot for one).
- **The order id is the one key (S3).** It is the charge's idempotency key,
  the provider's reference and the entitlement's id, so the seller's ledger,
  the provider and the buyer's entitlement reconcile on one id.
- **Only an exact capture pays (Q4).** An outcome makes the order `:paid` only
  if it is for this order (Q7), captured, and exactly the quoted total in the
  quoted currency. Any other capture closes the order as `:mismatch` for the
  seller to refund at the provider; it is never entitled.
- **Pending is reconciled, never assumed (Q5).** A pending charge is looked up
  under its key; only the lookup's exact capture pays it.
- **The entitlement is issued once, after payment (Q6),** through
  `entitlement_core`'s `Shop.sell/5` under the order id, signed by the host's
  signer. A second request returns the same entitlement.
- **Not decided here**: refunds and chargebacks (the entitlement is
  irrevocable once issued, S4; a refund is the seller's matter at its
  provider), webhook authentication of a live provider, currency conversion,
  and taxes (a live adapter or the host's `commerce_core` computes them).

## Contract

| Rule | Statement |
| --- | --- |
| Q1 adapter | A charge goes to the seller's own adapter, for the quote's total, under the order's key (S1) |
| Q2 quote | The fee is the adapter's, shown before the charge, borne by buyer or seller; a buyer-borne fee is the fee on the total charged, so the seller nets the price; a fee above a seller-borne price is refused |
| Q3 idempotent | Paying again under the same key never charges twice: a paid order calls nothing, and the provider answers a retried key with its first outcome |
| Q4 exact | Only a capture of exactly the quoted total in its currency pays; any other capture closes the order as a mismatch |
| Q5 pending | A pending charge is reconciled by lookup, never taken as paid |
| Q6 entitle | An entitlement only for a paid order, at most once, under the order id (S3) |
| Q7 foreign | An outcome for another key changes nothing |

Each rule is a `describe` block of
`apps/payment_port/test/payment_port_test.exs`, written before the code.

## Formal model

`formal/quint/obligations/payment_port_checkout.qnt` (link:
`payment_port.checkout`) abstracts a provider's outcome to `captured` (the
quoted total), `captured_wrong` (another amount), `pending` or `declined`,
with two orders, and a provider that settles a pending charge on its own.
It states the obligation: no rule broken, each order entitled at most once,
an entitled order paid, and a paid order exactly captured. Its control takes
any capture as payment and entitles a pending order; it must violate the
obligation. Its witness is Q5 at its sharpest: a pending order paid on
reconciliation.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitPaymentPortCheckout.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/PaymentPortCheckoutAgreement.lean` | 10 traces, 250 steps |
| The code takes the model's steps | replay through `PaymentPort.Checkout` | 10 traces, 250 steps |
| Each rule is checked by that replay | `link.py mutants` | 9 of 9 mutants fail it |

Each issue increments the order's entitlement count, so "at most once" is a
checked bound, not true by construction.

The Lean twin keeps each order's slot (status, provider answer, entitlement
count) apart: an action changes only its own order's slot, through `move`. So
the obligation reduces to `move_good`, one order's step decided over every
slot and move, and `reachable_obligation` follows for every reachable state
of the guarded system. `paid_only_exact` (Q4), `entitled_once_paid` (Q6) and
`take_paid` (Q5: only a capture is taken as payment) are the rules as the
contract states them. `Instances` proves the witness reachable and the
control broken two ways: a capture of another amount taken as payment, and a
pending order entitled.

### Linking the code to the model

`apps/payment_port/test/payment_port/formal/checkout_replay_test.exs` plays
each model step against `PaymentPort.Checkout` and `PaymentPort.TestAdapter`:
a pay scripts the adapter's first answer for the order's key; a settle is the
provider's webhook, which the checkout is not told of; reconcile and entitle
call the code. `alpha/1` names the provider's stored outcome `captured` only
if it is exactly the order's quoted total. The ghosts are assertions about
what the code did: `violated` if an order became paid on anything but an
exact capture or an unpaid order was entitled; `paidAfterPending` if a
reconciliation paid a pending order. Q1, Q2 and Q7 are pure checks in the
contract tests.

Nine mutants each make the replay fail: a capture of another amount paid and
a mismatch taken as payment (Q4), a pending charge assumed paid and a
reconciliation that ignores the provider (Q5), a paid order charged again, a
closed order charged again and a declined order left open (Q3), and an unpaid
order entitled and a paid order entitled twice (Q6).

## Not delivered

- A live adapter (Stripe, Paddle, Polar, hawala): each is a later module
  behind this port, with its own webhook authentication.
- The public storefront (ADR component): the last induction.
