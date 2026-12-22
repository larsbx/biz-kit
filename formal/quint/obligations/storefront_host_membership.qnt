// storefront_host.membership: "Across homes, only a member sells: a buyer
// home shows and buys a peer's listings only while a membership certificate
// for that peer, signed by a cooperative key the buyer trusts, is active or in its
// grace period; in grace it accepts no new listing; after grace the listings
// are withdrawn; an older certificate never replaces a newer one; and none of
// this removes an install."
//
// Rules modelled (ADR 2026-12-09 owned software, S1, B1, M2 and S4 across
// homes; apps/storefront_host/lib/storefront_host/peers.ex):
//   V1 a certificate counts only if signed by a trusted cooperative key, for the
//      followed actor and its pinned key
//   V2 listings are shown only while the certificate's status is active or
//      grace (MembershipCore.Membership.status/2)
//   V3 in grace, a feed that adds a release is refused
//   V4 a purchase is accepted only from a listing shown that day
//   V5 a certificate replaces the held one only if it is paid further
//   S4 installs are never removed
// Tested by: apps/storefront_host/test/storefront_host/member_cert_test.exs,
// peers_test.exs and, across separately running homes,
// scripts/federation-two-homes.sh.
// Abstracted: one buyer and one followed peer; days as integers; the grace
// period as GRACE days; signatures as verdicts; releases as two names.
module storefront_host_membership_spec {
  // GUARDED: the buyer applies V1-V5. The control shows and sells whatever
  // a followed peer's feed lists, as the C4 gate alone did.
  const GUARDED: bool
  pure val GRACE = 2
  pure val Releases = Set("r1", "r2")

  var held: bool            // a counted certificate is held
  var paid: int             // its paid-through day
  var today: int
  var listed: Set[str]      // the last accepted feed's releases
  var installs: int
  var lastInstalls: int     // ghost (S4)
  var bad: bool             // ghost: some step broke V1-V5

  def status(h: bool, p: int, t: int): str =
    if (not(h)) "none" else if (t < p) "active" else if (t < p + GRACE) "grace" else "lapsed"
  val st = status(held, paid, today)
  def selling(s: str): bool = s == "active" or s == "grace"
  // What the buyer shows: under GUARDED only while selling (V2).
  val shown = if (not(GUARDED) or selling(st)) listed else Set()

  action init = all {
    held' = false, paid' = 0, today' = 0, listed' = Set(),
    installs' = 0, lastInstalls' = 0, bad' = false,
  }

  action keep(h: bool, p: int, t: int, l: Set[str], i: int, b: bool): bool = all {
    held' = h, paid' = p, today' = t, listed' = l, installs' = i, lastInstalls' = installs, bad' = b,
  }

  // V1, V5: a certificate arrives, trusted or not, paid through some day.
  action present = {
    nondet trusted = Set(true, false).oneOf()
    nondet p = 1.to(4).oneOf()
    val lawful = trusted and (not(held) or p > paid)
    if (not(GUARDED) or lawful) keep(true, p, today, listed, installs, bad or not(lawful))
    else keep(held, paid, today, listed, installs, bad)
  }

  // V2, V3: a signed feed arrives listing some releases.
  action ingest = {
    nondet r = Releases.powerset().oneOf()
    val lawful = selling(st) and (st == "grace" implies r.subseteq(listed))
    if (not(GUARDED) or lawful) keep(held, paid, today, r, installs, bad or not(lawful))
    else keep(held, paid, today, listed, installs, bad)
  }

  // V4: a purchase of a release.
  action buy = {
    nondet x = Releases.oneOf()
    val lawful = shown.contains(x) and selling(st)
    val accepts = if (GUARDED) lawful else listed.contains(x)
    if (accepts) keep(held, paid, today, listed, installs + 1, bad or not(lawful))
    else keep(held, paid, today, listed, installs, bad)
  }

  action tick = all { today < 6, keep(held, paid, today + 1, listed, installs, bad) }

  action step = any { present, ingest, buy, tick }

  val obligation = and {
    not(bad),
    installs >= lastInstalls,
    shown != Set() implies selling(st),
  }

  // A state worth reaching: a release bought while the seller was a member,
  // still installed after its listings were withdrawn on lapse.
  val obligationWitness = not(installs >= 1 and st == "lapsed" and shown == Set() and listed != Set())
}
module storefront_host_membership { import storefront_host_membership_spec(GUARDED = true).* }
module storefront_host_membership_control { import storefront_host_membership_spec(GUARDED = false).* }
