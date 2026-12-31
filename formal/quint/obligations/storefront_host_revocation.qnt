// storefront_host.revocation: "Biz-kit, as vendor, can revoke a seller's
// membership before its paid-through day (owner decision D3, 2026-12-29). A
// buyer home learns of it from a signed revocation list, carried by any
// peer's feed; from the revocation's day it shows none of the seller's
// listings and installs no entitlement the seller dated that day or later,
// while an entitlement dated before it still installs (S4: what was bought
// is owned for good). An older or untrusted list never undoes or forges a
// revocation, and nothing removes an install."
//
// Rules modelled (apps/storefront_host/lib/storefront_host/revocations.ex and
// peers.ex):
//   R1 a list counts only if signed by a vendor key the buyer trusts, and
//      replaces the held one only if its sequence number is higher; the
//      vendor's lists are cumulative, so a held revocation is never dropped
//   R2 from the day a held list revokes the seller, its listings are not
//      shown and nothing is sold from them (V2 extended)
//   R3 an entitlement installs only if dated before that day and not after
//      today (V4 extended); one dated earlier always does (S4)
//   S4 installs are never removed
// The vendor revokes from today or a later day, never from a past one: a
// revocation stops sales, it does not reach back to purchases already made.
// Tested by: apps/storefront_host/test/storefront_host/revocations_test.exs,
// peers_test.exs and, across homes on a virtual network,
// scripts/virtual-network.sh.
// Abstracted: one buyer and one seller, whose membership is otherwise
// active; days as integers 0..6 (NONE = no revocation); signatures as
// verdicts; at most three published lists.
module storefront_host_revocation_spec {
  // GUARDED: the buyer applies R1-R3. The control is the rule before
  // revocation existed for sales and installs, and takes any trusted list
  // it is handed, however old.
  const GUARDED: bool
  pure val NONE = 99
  pure val LAST = 6

  var today: int
  var vendorFrom: int            // the day the vendor revokes the seller from, or NONE
  var vseq: int                  // the last list the vendor published
  var published: int -> int      // each published list's revocation day, by sequence number
  var heldSeq: int
  var heldFrom: int              // the buyer's held revocation day, or NONE
  var sales: Set[int]            // the days of entitlements sold to the buyer
  var installs: int
  var lastInstalls: int          // ghost (S4)
  var lastHeldFrom: int          // ghost (R1)
  var bad: bool                  // ghost: some step broke R1-R3
  var refused: bool              // ghost: an entitlement dated before the revocation was refused
  var reached: bool              // ghost: one dated before a held revocation installed

  def revoked(from: int, d: int): bool = from <= d
  val shown = not(revoked(heldFrom, today))

  action init = all {
    today' = 0, vendorFrom' = NONE, vseq' = 0, published' = Map(), heldSeq' = 0, heldFrom' = NONE,
    sales' = Set(), installs' = 0, lastInstalls' = 0, lastHeldFrom' = NONE,
    bad' = false, refused' = false, reached' = false,
  }

  action move(t: int, vf: int, vs: int, p: int -> int, hs: int, hf: int, s: Set[int], i: int,
               b: bool, r: bool, w: bool): bool = all {
    today' = t, vendorFrom' = vf, vseq' = vs, published' = p, heldSeq' = hs, heldFrom' = hf,
    sales' = s, installs' = i, lastInstalls' = installs, lastHeldFrom' = heldFrom,
    bad' = b, refused' = r, reached' = w,
  }

  action buyer(hs: int, hf: int, s: Set[int], i: int, b: bool, r: bool, w: bool): bool =
    move(today, vendorFrom, vseq, published, hs, hf, s, i, b, r, w)

  // The vendor revokes the seller, from today or a later day.
  action revoke = all {
    vendorFrom == NONE,
    nondet d = today.to(LAST).oneOf()
    move(today, d, vseq, published, heldSeq, heldFrom, sales, installs, bad, refused, reached),
  }

  // The vendor publishes its current, cumulative list.
  action publish = all {
    vseq < 3,
    move(today, vendorFrom, vseq + 1, published.put(vseq + 1, vendorFrom), heldSeq, heldFrom,
         sales, installs, bad, refused, reached),
  }

  // R1: a list reaches the buyer through some peer's feed: any published
  // one, replayed or not, or one not signed by a trusted vendor key.
  action deliver = {
    nondet trusted = Set(true, false).oneOf()
    nondet k = 1.to(3).oneOf()
    nondet forged = Set(0, 3, NONE).oneOf()
    val genuine = trusted and published.keys().contains(k)
    val from = if (genuine) published.get(k) else forged
    val lawful = genuine and k > heldSeq
    val takes = if (GUARDED) lawful else genuine
    if (takes) buyer(k, from, sales, installs, bad or not(lawful), refused, reached)
    else buyer(heldSeq, heldFrom, sales, installs, bad, refused, reached)
  }

  // R2: a sale today, made only while the seller's listings are shown.
  action sell = {
    val sells = not(GUARDED) or shown
    if (sells) buyer(heldSeq, heldFrom, sales.union(Set(today)), installs, bad or not(shown), refused, reached)
    else buyer(heldSeq, heldFrom, sales, installs, bad, refused, reached)
  }

  // R3, S4: installing an entitlement sold on day d.
  action install = all {
    sales != Set(),
    nondet d = sales.oneOf()
    val lawful = d <= today and not(revoked(heldFrom, d))
    val accepts = if (GUARDED) lawful else d <= today
    if (accepts)
      buyer(heldSeq, heldFrom, sales, installs + 1, bad or not(lawful), refused,
            reached or (heldFrom != NONE and d < heldFrom))
    else buyer(heldSeq, heldFrom, sales, installs, bad, refused or d < vendorFrom, reached),
  }

  action tick = all {
    today < LAST,
    move(today + 1, vendorFrom, vseq, published, heldSeq, heldFrom, sales, installs, bad, refused, reached),
  }

  action step = any { revoke, publish, deliver, sell, install, tick }

  val obligation = and {
    not(bad),
    not(refused),
    installs >= lastInstalls,
    heldFrom <= lastHeldFrom,
  }

  // A state worth reaching: an entitlement dated before a held revocation
  // installed after the buyer learned of it.
  val obligationWitness = not(reached)
}
module storefront_host_revocation { import storefront_host_revocation_spec(GUARDED = true).* }
module storefront_host_revocation_control { import storefront_host_revocation_spec(GUARDED = false).* }
