// entitlement_core.delivery: "A sale gives its buyer a signed entitlement to
// the exact release it bought, which the buyer verifies offline: a home
// records only an entitlement the seller signed for it, records each once,
// installs only the release whose lock the entitlement names, keeps what it
// installed whatever the seller later does, and reconciles with the seller by
// entitlement id without ever finding a record the seller did not sell."
//
// Rules modelled (ADR 2026-12-09 owned software, S3, S4, B1; decision
// 2026-12-09-entitlement-core-delivery):
//   E1 sell       a seller sells only a listed release, under an id it has
//                 not used, and records the sale in its own ledger (S3)
//   E2 holder     a home records an entitlement only if it is its holder
//   E3 signed     a home records an entitlement only if a pinned seller key
//                 signed it: a forgery is refused (S3)
//   E4 once       receiving an entitlement again records nothing new
//   E5 lock       a home installs a release only from an entitlement it holds
//                 whose lock is the package's lock (S3)
//   E6 kept       withdrawing a listing, or anything else the seller does,
//                 never removes an install: an installed release is admitted
//                 for good (S4)
//   E7 reconcile  by entitlement id, with no shared ledger: what a home holds
//                 is always among the seller's sales to it (S3)
// Tested by: apps/entitlement_core/test/entitlement_core_test.exs (contract,
// E1-E7), and linked by apps/entitlement_core/test/entitlement_core/formal/
// delivery_replay_test.exs, which drives EntitlementCore.Shop and
// EntitlementCore.Owner through this model's committed traces.
// Abstracted: one seller; two buyer homes; two releases, each with its lock;
// three entitlement ids. A delivery is a copy (the network may duplicate or
// reorder; nothing is consumed); a forgery is a certificate a key the buyer
// does not pin signed. Signatures are assumed unforgeable (Ed25519).
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module entitlement_core_delivery_spec {
  const GUARDED: bool

  val Buyers = Set("b1", "b2")
  val Releases = Set("r1", "r2")
  val Ids = Set("e1", "e2", "e3")

  var listed: Set[str]               // releases the seller lists
  var soldTo: str -> str             // each id's holder, "" while unsold
  var soldRel: str -> str            // each id's release, "" while unsold
  var held: str -> Set[str]          // the ids each buyer home has recorded
  var installed: str -> Set[str]     // the releases each buyer home installed
  var keptAfterWithdraw: Set[str]    // ghost: used an install no longer listed
  var violated: bool                 // ghost: set by the step that breaks the obligation
  var label: str                     // link label: the behaviour the last step exercised

  // The ids sold to b: E7's bound on what b may hold.
  def soldToBuyer(b: str): Set[str] = Ids.filter(i => soldTo.get(i) == b)

  action init = all {
    listed' = Releases,
    soldTo' = Ids.mapBy(_ => ""),
    soldRel' = Ids.mapBy(_ => ""),
    held' = Buyers.mapBy(_ => Set()),
    installed' = Buyers.mapBy(_ => Set()),
    keptAfterWithdraw' = Set(),
    violated' = false,
    label' = "init",
  }

  // E1.
  action sell(b: str, r: str, i: str): bool = {
    val ok = listed.contains(r) and soldTo.get(i) == ""
    all {
      listed' = listed,
      soldTo' = if (ok) soldTo.set(i, b) else soldTo,
      soldRel' = if (ok) soldRel.set(i, r) else soldRel,
      held' = held, installed' = installed, keptAfterWithdraw' = keptAfterWithdraw,
      violated' = violated,
      label' = if (ok) "sell" else if (soldTo.get(i) != "") "sell_duplicate" else "sell_unlisted",
    }
  }

  // E2, E4: the genuine entitlement i, delivered (again, or to another home).
  // The control records an entitlement whoever its holder.
  action deliver(b: str, i: str): bool = {
    val mine = soldTo.get(i) == b
    val ok = if (GUARDED) mine else true
    all {
      soldTo.get(i) != "",
      listed' = listed, soldTo' = soldTo, soldRel' = soldRel,
      held' = if (ok) held.set(b, held.get(b).union(Set(i))) else held,
      installed' = installed, keptAfterWithdraw' = keptAfterWithdraw,
      violated' = (violated or ok != mine),
      label' = if (not(mine)) if (ok) "deliver_other_recorded" else "deliver_other"
               else if (held.get(b).contains(i)) "deliver_again" else "deliver",
    }
  }

  // E3: a certificate for b and r under id i, signed by a key b does not pin.
  // The control records it.
  action forge(b: str, r: str, i: str): bool = {
    val ok = not(GUARDED)
    all {
      listed' = listed, soldTo' = soldTo, soldRel' = soldRel,
      held' = if (ok) held.set(b, held.get(b).union(Set(i))) else held,
      installed' = installed, keptAfterWithdraw' = keptAfterWithdraw,
      violated' = (violated or ok),
      label' = if (ok) "forge_recorded" else "forge_refused",
    }
  }

  // E5: b installs the package of release r from the entitlement i it holds.
  action install(b: str, i: str, r: str): bool = {
    val holds = held.get(b).contains(i)
    val ok = holds and soldRel.get(i) == r
    all {
      listed' = listed, soldTo' = soldTo, soldRel' = soldRel, held' = held,
      installed' = if (ok) installed.set(b, installed.get(b).union(Set(r))) else installed,
      keptAfterWithdraw' = keptAfterWithdraw,
      violated' = violated,
      label' = if (ok) "install" else if (holds) "install_mismatch" else "install_unheld",
    }
  }

  // E6. The control uninstalls a withdrawn release from every home.
  action withdraw(r: str): bool = {
    val was = listed.contains(r)
    val lost = Buyers.filter(b => installed.get(b).contains(r))
    all {
      listed' = listed.exclude(Set(r)), soldTo' = soldTo, soldRel' = soldRel, held' = held,
      installed' = if (GUARDED) installed else Buyers.mapBy(b => installed.get(b).exclude(Set(r))),
      keptAfterWithdraw' = keptAfterWithdraw,
      violated' = (violated or (not(GUARDED) and lost != Set())),
      label' = if (not(was)) "withdraw_none" else if (lost != Set()) "withdraw_installed" else "withdraw",
    }
  }

  // E6, S4: b runs release r; admitted exactly when b installed it.
  action use(b: str, r: str): bool = {
    val ok = installed.get(b).contains(r)
    all {
      listed' = listed, soldTo' = soldTo, soldRel' = soldRel, held' = held, installed' = installed,
      keptAfterWithdraw' = if (ok and not(listed.contains(r))) keptAfterWithdraw.union(Set(b)) else keptAfterWithdraw,
      violated' = violated,
      label' = if (not(ok)) "use_missing" else if (listed.contains(r)) "use" else "use_withdrawn",
    }
  }

  // E7: the seller's sales to b against what b holds, by id.
  action reconcile(b: str): bool = {
    val unknown = held.get(b).exclude(soldToBuyer(b))
    val unreceived = soldToBuyer(b).exclude(held.get(b))
    all {
      listed' = listed, soldTo' = soldTo, soldRel' = soldRel, held' = held, installed' = installed,
      keptAfterWithdraw' = keptAfterWithdraw,
      violated' = (violated or unknown != Set()),
      label' = if (unknown != Set()) "reconcile_unknown" else if (unreceived != Set()) "reconcile_pending" else "reconcile_clean",
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet b = Buyers.oneOf()
    nondet r = Releases.oneOf()
    nondet i = Ids.oneOf()
    any { sell(b, r, i), deliver(b, i), forge(b, r, i), install(b, i, r), withdraw(r), use(b, r), reconcile(b) }
  }

  // No rule E2, E3, E6, E7 broken (E1, E4, E5 are deterministic: the replay
  // checks them), and what a home holds and installed stays within its sales.
  val obligation = not(violated)
    and Buyers.forall(b => held.get(b).subseteq(soldToBuyer(b)))
    and Buyers.forall(b => installed.get(b).forall(r => held.get(b).exists(i => soldRel.get(i) == r)))
  // A state worth reaching (S4 at its sharpest): a home runs a release its
  // seller has since withdrawn.
  val obligationWitness = keptAfterWithdraw == Set()
}
module entitlement_core_delivery { import entitlement_core_delivery_spec(GUARDED = true).* }
module entitlement_core_delivery_control { import entitlement_core_delivery_spec(GUARDED = false).* }
