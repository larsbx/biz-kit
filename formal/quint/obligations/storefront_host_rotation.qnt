// storefront_host.rotation: "A seller home can replace its signing key (gate
// N4; owner decision D3: each home controls its own keys). A buyer home
// moves its pin to the new key only on a membership certificate, signed by
// a vendor key it trusts, that vouches for it and is dated after the one it
// pinned by, so a stolen, replaced key can never take the pin back. What
// was bought under the old key keeps installing (S4); an entitlement signed
// by a replaced key installs only if dated no later than the replacement, and
// nothing removes an install."
//
// Rules modelled (apps/storefront_host/lib/storefront_host/peers.ex):
//   K1 a feed under a key id the buyer has not pinned moves the pin to that
//      key only if the feed carries a certificate for the same actor,
//      signed by a trusted vendor key, vouching for that key, dated no
//      earlier than the certificate the current pin rests on, and the key
//      was never pinned before; the old key is kept as retired, with the
//      new certificate's day
//   K2 an entitlement installs if signed under the pinned key, or under a
//      retired key and dated no later than the day it was retired (dates
//      are days: on the day of a rotation both keys sign), and in either
//      case not after today (V4); S4 installs are never removed
// Assumed: the buyer syncs between two rotations of a seller. A buyer that
// skips a key retires the old one from the later certificate's day, and
// cannot refuse the skipped key.
// Tested by: apps/storefront_host/test/storefront_host/rotation_test.exs
// and, across homes on a virtual network, scripts/virtual-network.sh.
// Abstracted: one buyer and one seller whose membership is otherwise
// active; keys 0..2 rotate in order, X is a key the vendor never vouched
// for; days as integers 0..5; signatures as verdicts; the attacker holds X
// and may steal any replaced key.
module storefront_host_rotation_spec {
  // GUARDED: the buyer applies K1-K2. The control moves the pin on any
  // vouching certificate and installs under any retired key, whatever the
  // dates.
  const GUARDED: bool
  pure val X = 9
  pure val LAST = 5

  var today: int
  var skey: int                  // the seller's current key
  var vouched: int -> int        // the day of the vendor's certificate for each key
  var stolen: Set[int]           // keys the attacker holds
  var ents: Set[(int, int)]      // entitlements in circulation: (signing key, date)
  var genuine: Set[(int, int)]   // those the seller sold
  var pinned: int
  var pinnedOn: int              // the day of the certificate the pin rests on
  var retired: int -> int        // each key the pin left, with the day it was retired
  var installs: Set[(int, int)]
  var lastInstalls: Set[(int, int)]  // ghost (S4)
  var maxPinned: int             // ghost: the newest key ever pinned
  var bad: bool                  // ghost: some step broke K1-K2
  var refused: bool              // ghost: a genuine sale under a key the buyer knew was refused
  var reached: bool              // ghost: a sale under a retired key installed after the move

  action init = all {
    today' = 0, skey' = 0, vouched' = Map(0 -> 0), stolen' = Set(X), ents' = Set(), genuine' = Set(),
    pinned' = 0, pinnedOn' = 0, retired' = Map(), installs' = Set(), lastInstalls' = Set(),
    maxPinned' = 0, bad' = false, refused' = false, reached' = false,
  }

  action world(t: int, s: int, v: int -> int, st: Set[int], e: Set[(int, int)], g: Set[(int, int)]): bool = all {
    today' = t, skey' = s, vouched' = v, stolen' = st, ents' = e, genuine' = g,
    pinned' = pinned, pinnedOn' = pinnedOn, retired' = retired, installs' = installs,
    lastInstalls' = installs, maxPinned' = maxPinned, bad' = bad, refused' = refused, reached' = reached,
  }

  action buyer(p: int, po: int, r: int -> int, i: Set[(int, int)], b: bool, rf: bool, w: bool): bool = all {
    today' = today, skey' = skey, vouched' = vouched, stolen' = stolen, ents' = ents, genuine' = genuine,
    pinned' = p, pinnedOn' = po, retired' = r, installs' = i, lastInstalls' = installs,
    maxPinned' = if (p > maxPinned and p != X) p else maxPinned, bad' = b, refused' = rf, reached' = w,
  }

  // The seller replaces its key; the vendor certifies the new one today.
  // The replaced key may be stolen. Assumed: the buyer has moved its pin to
  // the current key before the next rotation (it syncs in between).
  action rotate = all {
    skey < 2,
    pinned == skey,
    nondet leak = Set(true, false).oneOf()
    world(today, skey + 1, vouched.put(skey + 1, today),
          if (leak) stolen.union(Set(skey)) else stolen, ents, genuine),
  }

  // A sale today, signed under the seller's current key.
  action sell =
    world(today, skey, vouched, stolen, ents.union(Set((skey, today))), genuine.union(Set((skey, today))))

  // The attacker signs an entitlement, any date, under a key it holds.
  action forge = {
    nondet k = stolen.oneOf()
    nondet d = 0.to(LAST).oneOf()
    world(today, skey, vouched, stolen, ents.union(Set((k, d))), genuine)
  }

  // K1: a feed signed under key k reaches the buyer, carrying the vendor's
  // certificate for k when there is one.
  action feed = {
    nondet k = Set(skey).union(stolen).oneOf()
    val certified = vouched.keys().contains(k)
    val lawful = certified and vouched.get(k) >= pinnedOn and not(retired.keys().contains(k))
    val moves = k != pinned and (if (GUARDED) lawful else certified)
    val spec = certified and k >= maxPinned
    if (moves)
      buyer(k, vouched.get(k), retired.put(pinned, vouched.get(k)), installs, bad or not(spec), refused, reached)
    else buyer(pinned, pinnedOn, retired, installs, bad, refused, reached)
  }

  // K2, S4: installing an entitlement (k, d).
  action install = all {
    ents != Set(),
    nondet en = ents.oneOf()
    val k = en._1
    val d = en._2
    val lawful = d <= today and (k == pinned or (retired.keys().contains(k) and d <= retired.get(k)))
    val loose = d <= today and (k == pinned or retired.keys().contains(k))
    val accepts = if (GUARDED) lawful else loose
    // The spec, from what the vendor vouched: the key is the seller's, and
    // if the buyer has seen it replaced, the date is before that.
    val spec = d <= today and vouched.keys().contains(k)
      and (k >= maxPinned or d <= vouched.get(k + 1))
    val known = k == pinned or (retired.keys().contains(k) and d <= retired.get(k))
    if (accepts)
      buyer(pinned, pinnedOn, retired, installs.union(Set(en)), bad or not(spec), refused,
            reached or (retired.keys().contains(k) and genuine.contains(en)))
    else buyer(pinned, pinnedOn, retired, installs, bad,
               refused or (genuine.contains(en) and d <= today and known), reached),
  }

  action tick = all {
    today < LAST,
    world(today + 1, skey, vouched, stolen, ents, genuine),
  }

  action step = any { rotate, sell, forge, feed, install, tick }

  val obligation = and {
    not(bad),
    not(refused),
    lastInstalls.subseteq(installs),
    pinned != X,
    pinned >= maxPinned,
  }

  // A state worth reaching: a sale made under a key the buyer has since
  // retired installed after the pin moved.
  val obligationWitness = not(reached)
}
module storefront_host_rotation { import storefront_host_rotation_spec(GUARDED = true).* }
module storefront_host_rotation_control { import storefront_host_rotation_spec(GUARDED = false).* }
