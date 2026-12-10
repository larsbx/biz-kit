// payment_port.checkout: "A sale is paid only when the seller's own payment
// adapter captured exactly the quoted total for that order; each order is
// charged under one idempotency key, so a retry never pays twice; a pending
// charge is reconciled, never assumed; and an entitlement is issued only for
// a paid order, at most once, under the order id."
//
// Rules modelled (ADR 2026-12-09 owned software, S1, S3; decision
// 2026-12-09-payment-port-checkout):
//   Q3 idempotent  a retry returns the provider's first outcome for the key
//   Q4 exact       only a capture of exactly the quoted total pays the order
//   Q5 pending     a pending charge is reconciled, never taken as paid
//   Q6 entitle     an entitlement only for a paid order, at most once
// Q1 (the seller's adapter, no held funds), Q2 (the quote's arithmetic) and
// Q7 (a foreign outcome) are pure checks in the contract tests and the Lean
// twin. Tested by: apps/payment_port/test/payment_port_test.exs, and linked
// by apps/payment_port/test/payment_port/formal/checkout_replay_test.exs,
// which drives PaymentPort.Checkout and PaymentPort.TestAdapter through this
// model's committed traces.
// Abstracted: a provider outcome is "captured" (the quoted total),
// "captured_wrong" (another amount), "pending" or "declined"; once the
// provider has answered for a key it answers the same until a pending charge
// settles.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module payment_port_checkout_spec {
  const GUARDED: bool

  val Orders = Set("o1", "o2")
  val Outcomes = Set("captured", "captured_wrong", "pending", "declined")

  var status: str -> str     // the seller's checkout: none quoted pending paid declined mismatch
  var provider: str -> str   // the provider's answer for the order's key: none or an outcome
  var entitled: str -> int   // entitlements issued for the order
  var paidAfterPending: bool // ghost: an order paid on reconciliation after pending
  var violated: bool         // ghost: a rule broken
  var label: str             // link label: the behaviour the last step exercised

  // How the checkout takes a provider outcome. The control trusts any capture.
  pure def take(guarded: bool, outcome: str): str =
    if (outcome == "captured") "paid"
    else if (outcome == "captured_wrong") (if (guarded) "mismatch" else "paid")
    else outcome

  action init = all {
    status' = Orders.mapBy(_ => "none"), provider' = Orders.mapBy(_ => "none"),
    entitled' = Orders.mapBy(_ => 0), paidAfterPending' = false, violated' = false,
    label' = "init",
  }

  action quote(o: str): bool = all {
    status' = if (status.get(o) == "none") status.set(o, "quoted") else status,
    label' = if (status.get(o) == "none") "quote" else "quote_again",
    provider' = provider, entitled' = entitled, paidAfterPending' = paidAfterPending,
    violated' = violated,
  }

  // The checkout charges through the seller's adapter under the order's key.
  // `first` is the provider's answer if it has none yet for the key.
  action pay(o: str, first: str): bool = {
    val s = status.get(o)
    val answer = if (provider.get(o) == "none") first else provider.get(o)
    val calls = or { s == "quoted", s == "pending" }
    val after = if (calls) take(GUARDED, answer) else s
    all {
      provider' = if (calls) provider.set(o, answer) else provider,
      status' = status.set(o, after),
      violated' = or { violated, and { after == "paid", answer != "captured" } },
      label' = if (s == "none") "pay_unquoted"
        else if (s == "paid") "pay_paid"
        else if (or { s == "declined", s == "mismatch" }) "pay_closed"
        else if (after == "paid") "pay_captured"
        else if (after == "mismatch") "pay_mismatch"
        else if (after == "pending") "pay_pending"
        else "pay_declined",
      entitled' = entitled, paidAfterPending' = paidAfterPending,
    }
  }

  // The provider settles a pending charge (its webhook; the checkout is not told).
  action settle(o: str, outcome: str): bool = all {
    provider.get(o) == "pending",
    outcome != "pending",
    provider' = provider.set(o, outcome),
    label' = "settle",
    status' = status, entitled' = entitled, paidAfterPending' = paidAfterPending,
    violated' = violated,
  }

  // The checkout looks up a pending charge's outcome under its key.
  action reconcile(o: str): bool = {
    val s = status.get(o)
    val answer = provider.get(o)
    val after = if (s == "pending") take(GUARDED, answer) else s
    all {
      status' = status.set(o, after),
      paidAfterPending' = or { paidAfterPending, and { s == "pending", after == "paid" } },
      violated' = or { violated, and { s == "pending", after == "paid", answer != "captured" } },
      label' = if (s != "pending") "reconcile_none"
        else if (after == "paid") "reconcile_paid"
        else if (after == "mismatch") "reconcile_mismatch"
        else if (after == "declined") "reconcile_declined"
        else "reconcile_pending",
      provider' = provider, entitled' = entitled,
    }
  }

  // Q6: the entitlement for the order, issued once. The control also entitles a pending order.
  action entitle(o: str): bool = {
    val s = status.get(o)
    val may = or { s == "paid", and { not(GUARDED), s == "pending" } }
    val issue = and { may, entitled.get(o) == 0 }
    all {
      entitled' = if (issue) entitled.set(o, entitled.get(o) + 1) else entitled,
      violated' = or { violated, and { issue, s != "paid" } },
      label' = if (not(may)) "entitle_unpaid" else if (issue) "entitle" else "entitle_again",
      status' = status, provider' = provider, paidAfterPending' = paidAfterPending,
    }
  }

  action step = {
    nondet o = Orders.oneOf()
    nondet first = Outcomes.oneOf()
    nondet late = Set("captured", "captured_wrong", "declined").oneOf()
    any { quote(o), pay(o, first), settle(o, late), reconcile(o), entitle(o) }
  }

  // No rule broken; an entitled order is paid at most once, on a capture of
  // exactly its quoted total.
  val obligation = and {
    not(violated),
    Orders.forall(o => and {
      entitled.get(o) <= 1,
      or { entitled.get(o) == 0, status.get(o) == "paid" },
      or { status.get(o) != "paid", provider.get(o) == "captured" },
    }),
  }
  // Q5 at its sharpest: a pending order is paid on reconciliation.
  val obligationWitness = not(paidAfterPending)
}
module payment_port_checkout { import payment_port_checkout_spec(GUARDED = true).* }
module payment_port_checkout_control { import payment_port_checkout_spec(GUARDED = false).* }
