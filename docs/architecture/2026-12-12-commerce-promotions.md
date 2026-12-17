# Commerce promotions — issue #514

The pure quote is deliberately inert: neither catalog admission nor restaurant
signed event replay is changed. A future separate signed promotion publication
must bind chapter, merchant, version, unique rule IDs, currency, validity,
priority and policy; the host must obtain the trusted cart, time and coupon
evidence, and serialize redemption. No caller-supplied rule is proof of authority.

* Historical line discount = signed per-item minor discount times quantity.
  Reject invalid historical amounts; never silently repair historical events.
  New restaurant menu publications still forbid discounts.
* Best-of: each line and the cart independently choose the largest capped
  eligible award, ties by ascending priority then binary ID. Zero offers omitted.
* Ordered: canonical priority/ID order, each offer capped by current remainder.
  Percent uses residual line balance, rounded down per line; fixed uses quantity.
  Threshold eligibility is frozen after line processing. Coupon is a gate,
  not an additional award, and duplicate codes have no multiplying effect.
* Buy-X-get-Y v1 is same SKU, same line, complete groups of X+Y units;
  free units valued at unit price and capped by remaining balance.
  Cross-SKU and split-line grouping are not supported. Hosts must canonicalize
  line grouping before quoting; no line splitting invariance is asserted.
* All money is integer minor units. Mixed-currency rules are rejected even
  if inactive. No tax calculation, fees discounting, or payment.
* Pricing.price rejects discounts above merchandise subtotal even if fees
  cover the excess; preserve the existing negative-total rejection first.
* Signed restaurant snapshots are not repriced; live promotion application to
  signed checkout is intentionally NOT enabled.

## Verification boundaries
ExUnit exercises the fee-offset defect, legacy amount, policy, tie, coupon,
expiry, rounding, malformed inputs and enumerated input permutations.
The Lean extension in BizKitCommerce proves the abstract cap, fee floor, ordered
bound and two-offer best amount commutativity, not source correspondence.
Quint promotions models the finite abstract cap and fee policy; run with
`quint verify formal/quint/promotions.qnt --invariant=safety --max-steps=2`.
Local Elixir, Lean and Quint executables were unavailable in the authoring
environment. Hosted checks must pass before merge. Source-level proof of
validator, canonical sorting, award provenance and signed admission remains
separate from these arithmetic checks.
