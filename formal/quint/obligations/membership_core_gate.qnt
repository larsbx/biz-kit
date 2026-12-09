// membership_core.gate: "Membership gates network services only, and its lapse
// is graceful: a local command is admitted whatever the membership; a network
// service and publishing a listing need an active membership; a home's
// listings stay up and sellable through its grace period and are withdrawn
// only once it has lapsed; and no membership change undoes a sale."
//
// Rules modelled (ADR 2026-12-09 owned software, M1, M2, B1, S4; decision
// 2026-12-09-membership-core-gate):
//   G1 local     a local command is admitted whatever the membership (M1)
//   G2 service   a network service is admitted iff the membership is active
//   G3 publish   publishing a listing needs an active membership (M2)
//   G4 grace     through the grace period a home's listings stay published
//                and anyone may buy them (M2, B1)
//   G5 withdraw  a sweep withdraws every published listing of a lapsed home,
//                and nothing of an active or grace home (M2)
//   G6 sales     no membership change, sweep or lapse undoes a sale (M2, S4)
//   G7 renew     paying extends the membership from the later of today and
//                the paid-through day
// Tested by: apps/membership_core/test/membership_core_test.exs (contract,
// G1-G7), and linked by apps/membership_core/test/membership_core/formal/
// gate_replay_test.exs, which drives MembershipCore.Seller through this
// model's committed traces.
// Abstracted: two homes, two listings each, a payment buying Period days and
// Grace days of grace; time is a day counter. A buyer is anyone (B1), so the
// buyer is not modelled; a sale is recorded in the seller's home.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module membership_core_gate_spec {
  const GUARDED: bool

  val Homes = Set("acme", "beta")
  val Listings = Set("l1", "l2")
  val Period = 2
  val Grace = 1

  var now: int                     // today, in days
  var paid: str -> int             // the first day each home is no longer paid for
  var listing: str -> str -> str   // "none", "published" or "withdrawn"
  var sold: str -> Set[str]        // listings each home has sold
  var ownedAfterLapse: Set[str]    // ghost: lapsed, with a sale, a local command admitted
  var violated: bool               // ghost: set by the step that breaks the obligation
  var label: str                   // link label: the behaviour the last step exercised

  pure def max(a: int, b: int): int = if (a > b) a else b

  // MembershipCore.status/2.
  pure def status(today: int, through: int): str =
    if (today < through) "active" else if (today < through + Grace) "grace" else "lapsed"

  def st(h: str): str = status(now, paid.get(h))

  action init = all {
    now' = 0,
    paid' = Homes.mapBy(_ => Period),
    listing' = Homes.mapBy(_ => Listings.mapBy(_ => "none")),
    sold' = Homes.mapBy(_ => Set()),
    ownedAfterLapse' = Set(),
    violated' = false,
    label' = "init",
  }

  action tick = all {
    now' = now + 1, paid' = paid, listing' = listing, sold' = sold,
    ownedAfterLapse' = ownedAfterLapse, violated' = violated, label' = "tick",
  }

  // G7.
  action pay(h: str): bool = all {
    now' = now, paid' = paid.set(h, max(paid.get(h), now) + Period),
    listing' = listing, sold' = sold, ownedAfterLapse' = ownedAfterLapse,
    violated' = violated, label' = "pay",
  }

  // G3. The control lets a home in grace publish.
  action publish(h: str, l: str): bool = {
    val ok = if (GUARDED) st(h) == "active" else st(h) != "lapsed"
    all {
      now' = now, paid' = paid,
      listing' = if (ok) listing.set(h, listing.get(h).set(l, "published")) else listing,
      sold' = sold, ownedAfterLapse' = ownedAfterLapse,
      violated' = (violated or ok != (st(h) == "active")),
      label' = if (ok) "publish" else if (st(h) == "grace") "publish_refused_grace" else "publish_refused_lapsed",
    }
  }

  // G4, B1: anyone buys a published listing; the sale is recorded by the seller h.
  action buy(h: str, l: str): bool = {
    val ok = listing.get(h).get(l) == "published"
    all {
      now' = now, paid' = paid, listing' = listing,
      sold' = if (ok) sold.set(h, sold.get(h).union(Set(l))) else sold,
      ownedAfterLapse' = ownedAfterLapse, violated' = violated,
      label' = if (not(ok)) "buy_unlisted" else if (st(h) == "active") "buy" else if (st(h) == "grace") "buy_grace" else "buy_lapsed",
    }
  }

  // G5, G6. The control withdraws as soon as the home is not active and
  // forgets the withdrawn listings' sales.
  action sweep(h: str): bool = {
    val withdraw = if (GUARDED) st(h) == "lapsed" else st(h) != "active"
    val gone = Listings.filter(l => withdraw and listing.get(h).get(l) == "published")
    all {
      now' = now, paid' = paid,
      listing' = listing.set(h, Listings.mapBy(l => if (gone.contains(l)) "withdrawn" else listing.get(h).get(l))),
      sold' = if (GUARDED) sold else sold.set(h, sold.get(h).exclude(gone)),
      ownedAfterLapse' = ownedAfterLapse,
      violated' = (violated or (gone != Set() and st(h) != "lapsed")
                   or (not(GUARDED) and sold.get(h).intersect(gone) != Set())),
      label' = if (gone.size() > 1) "sweep_many" else if (gone != Set()) "sweep"
               else if (Listings.exists(l => listing.get(h).get(l) == "published")) if (st(h) == "grace") "sweep_kept_grace" else "sweep_kept_active"
               else "sweep_none",
    }
  }

  // G1, M1. The control admits a local command only for an active member.
  action local(h: str): bool = {
    val admitted = if (GUARDED) true else st(h) == "active"
    all {
      now' = now, paid' = paid, listing' = listing, sold' = sold,
      ownedAfterLapse' = if (admitted and st(h) == "lapsed" and sold.get(h) != Set())
                           ownedAfterLapse.union(Set(h)) else ownedAfterLapse,
      violated' = (violated or not(admitted)),
      label' = if (not(admitted)) "local_refused" else if (st(h) == "active") "local" else if (st(h) == "grace") "local_grace" else "local_lapsed",
    }
  }

  // G2. The control keeps serving a home in grace.
  action service(h: str): bool = {
    val admitted = if (GUARDED) st(h) == "active" else st(h) != "lapsed"
    all {
      now' = now, paid' = paid, listing' = listing, sold' = sold,
      ownedAfterLapse' = ownedAfterLapse,
      violated' = (violated or admitted != (st(h) == "active")),
      label' = if (admitted) "service" else if (st(h) == "grace") "service_refused_grace" else "service_refused_lapsed",
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet h = Homes.oneOf()
    nondet l = Listings.oneOf()
    any { tick, pay(h), publish(h, l), buy(h, l), sweep(h), local(h), service(h) }
  }

  // No rule G1-G6 broken (G7 is deterministic: the replay checks it).
  val obligation = not(violated)
  // A state worth reaching (M1 and S4 at their sharpest): a lapsed home with
  // a sale still has its local commands admitted.
  val obligationWitness = ownedAfterLapse == Set()
}
module membership_core_gate { import membership_core_gate_spec(GUARDED = true).* }
module membership_core_gate_control { import membership_core_gate_spec(GUARDED = false).* }
