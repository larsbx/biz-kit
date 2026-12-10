// storefront_core.purchase: "A public storefront shows only a listing that was
// admitted and whose lock the shop sells; anyone may buy without an account;
// a captured payment yields the entitlement at once, at most once; only the
// order's token fetches it; and withdrawing a listing never strands a charge
// already in flight."
//
// Rules modelled (ADR 2026-12-09 owned software, B1, S2, S3, S4; decision
// 2026-12-09-storefront-core-purchase):
//   W1 shown      a page is shown only for an admitted listing of the lock the shop sells
//   W3 capture    a captured charge is entitled at once, at most once
//   W4 token      only the order's own token delivers its entitlement
//   W5 withdraw   withdrawing hides the page and cancels uncharged checkouts at
//                 once; the shop stops selling only when no charge is pending
// W2 (no account: any holder name) and W6 (the delivered document verifies
// offline against the published key) are checked by the contract tests and
// by the replay on every delivery. Tested by:
// apps/storefront_core/test/storefront_core_test.exs, and linked by
// apps/storefront_core/test/storefront_core/formal/purchase_replay_test.exs,
// which drives StorefrontCore through this model's committed traces.
// Abstracted: one release; the provider answers captured, pending or declined
// (payment_port.checkout proves the checkout's own rules); a token is the
// order's own or another.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module storefront_core_purchase_spec {
  const GUARDED: bool

  val Orders = Set("o1", "o2")

  var page: str              // none shown hiding
  var shopListed: bool       // the shop sells the release
  var status: str -> str     // none quoted cancelled pending closed entitled
  var entitled: str -> int   // entitlements issued for the order
  var delivered: Set[str]    // orders whose entitlement was delivered
  var honoured: bool         // ghost: an order entitled while its page was hidden
  var violated: bool         // ghost: a rule broken
  var label: str

  // W5: the shop stops selling once no charge is pending (the control at once).
  pure def settled(guarded: bool, pg: str, listed: bool, st: str -> str): (str, bool) =
    if (pg == "hiding" and (not(guarded) or Orders.forall(o => st.get(o) != "pending")))
      ("none", false)
    else (pg, listed)

  // W3: a capture is entitled at once, if the shop still sells the release.
  pure def capture(o: str, listed: bool, st: str -> str, en: str -> int): (str -> str, str -> int) =
    if (listed) (st.set(o, "entitled"), en.set(o, en.get(o) + 1)) else (st.set(o, "closed"), en)

  action init = all {
    page' = "none", shopListed' = true, status' = Orders.mapBy(_ => "none"),
    entitled' = Orders.mapBy(_ => 0), delivered' = Set(), honoured' = false,
    violated' = false, label' = "init",
  }

  // W1: `truthful` is ListingCore's verdict; `lock` whether it is the shop's lock.
  action publish(truthful: bool, lock: str): bool = {
    val ok = and { page == "none", shopListed, truthful, lock == "match" }
    all {
      page' = if (ok) "shown" else page,
      label' = if (page != "none") "publish_again"
        else if (not(shopListed)) "publish_unlisted"
        else if (not(truthful)) "publish_refused"
        else if (lock != "match") "publish_lock"
        else "publish",
      shopListed' = shopListed, status' = status, entitled' = entitled,
      delivered' = delivered, honoured' = honoured, violated' = violated,
    }
  }

  action withdraw: bool = {
    val st = if (page == "shown") Orders.mapBy(o => if (status.get(o) == "quoted") "cancelled" else status.get(o)) else status
    val pg = if (page == "shown") "hiding" else page
    val after = settled(GUARDED, pg, shopListed, st)
    all {
      status' = st, page' = after._1, shopListed' = after._2,
      label' = if (page != "shown") "withdraw_none" else if (after._2) "withdraw_deferred" else "withdraw",
      violated' = or { violated, and { not(after._2), Orders.exists(o => st.get(o) == "pending") } },
      entitled' = entitled, delivered' = delivered, honoured' = honoured,
    }
  }

  // B1, W2: anyone starts a checkout of a shown page.
  action start(o: str): bool = all {
    status' = if (and { status.get(o) == "none", page == "shown" }) status.set(o, "quoted") else status,
    label' = if (status.get(o) != "none") "start_taken" else if (page != "shown") "start_hidden" else "start",
    page' = page, shopListed' = shopListed, entitled' = entitled, delivered' = delivered,
    honoured' = honoured, violated' = violated,
  }

  action pay(o: str, outcome: str): bool = {
    val calls = status.get(o) == "quoted"
    val c = capture(o, shopListed, status, entitled)
    val st = if (not(calls)) status
      else if (outcome == "captured") c._1
      else if (outcome == "pending") status.set(o, "pending")
      else status.set(o, "closed")
    val en = if (and { calls, outcome == "captured" }) c._2 else entitled
    all {
      status' = st, entitled' = en,
      honoured' = or { honoured, and { en.get(o) > entitled.get(o), page == "hiding" } },
      violated' = or { violated, and { calls, outcome == "captured", st.get(o) != "entitled" } },
      label' = if (not(calls)) "pay_none" else if (outcome == "captured") "pay_captured" else if (outcome == "pending") "pay_pending" else "pay_declined",
      page' = page, shopListed' = shopListed, delivered' = delivered,
    }
  }

  // The provider resolves a pending charge; the storefront looks it up.
  action reconcile(o: str, outcome: str): bool = {
    val pend = status.get(o) == "pending"
    val c = capture(o, shopListed, status, entitled)
    val st = if (not(pend)) status
      else if (outcome == "captured") c._1
      else if (outcome == "pending") status
      else status.set(o, "closed")
    val en = if (and { pend, outcome == "captured" }) c._2 else entitled
    val after = settled(GUARDED, page, shopListed, st)
    all {
      status' = st, entitled' = en, page' = after._1, shopListed' = after._2,
      honoured' = or { honoured, and { en.get(o) > entitled.get(o), page == "hiding" } },
      violated' = or { violated, and { pend, outcome == "captured", st.get(o) != "entitled" } },
      label' = if (not(pend)) "reconcile_none" else if (outcome == "captured") "reconcile_captured" else if (outcome == "pending") "reconcile_pending" else "reconcile_declined",
      delivered' = delivered,
    }
  }

  // W4: the entitlement goes to the holder of the order's own token. The control ignores it.
  action deliver(o: str, token: str): bool = {
    val ready = status.get(o) == "entitled"
    // An order that does not exist has no token of its own.
    val own = and { token == "own", status.get(o) != "none" }
    val ok = and { ready, or { own, not(GUARDED) } }
    all {
      delivered' = if (ok) delivered.union(Set(o)) else delivered,
      violated' = or { violated, and { ok, not(own) } },
      label' = if (not(own)) "deliver_token" else if (not(ready)) "deliver_unready"
        else if (delivered.contains(o)) "deliver_again" else "deliver",
      page' = page, shopListed' = shopListed, status' = status, entitled' = entitled,
      honoured' = honoured,
    }
  }

  action step = {
    nondet o = Orders.oneOf()
    nondet truthful = Set(true, false).oneOf()
    nondet lock = Set("match", "other").oneOf()
    nondet outcome = Set("captured", "pending", "declined").oneOf()
    nondet token = Set("own", "other").oneOf()
    any { publish(truthful, lock), withdraw, start(o), pay(o, outcome), reconcile(o, outcome), deliver(o, token) }
  }

  // No rule broken; a shown page is sold by the shop; no pending charge outlives
  // the shop's sale; each order is entitled at most once, exactly when entitled.
  val obligation = and {
    not(violated),
    page != "none" implies shopListed,
    Orders.forall(o => and {
      status.get(o) == "pending" implies shopListed,
      entitled.get(o) <= 1,
      (entitled.get(o) == 1) iff (status.get(o) == "entitled"),
    }),
  }
  // W5 at its sharpest: an order paid after its page was withdrawn is still entitled.
  val obligationWitness = not(honoured)
}
module storefront_core_purchase { import storefront_core_purchase_spec(GUARDED = true).* }
module storefront_core_purchase_control { import storefront_core_purchase_spec(GUARDED = false).* }
