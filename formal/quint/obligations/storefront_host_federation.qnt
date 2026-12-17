// storefront_host.federation: "A home shows a remote listing only from the
// latest feed of a peer it follows, signed under the key it pinned when it
// followed; it installs a peer's release only from an entitlement signed
// under that pinned key whose lock is the lock that feed listed; an older
// feed never replaces a newer one; nothing a peer does afterwards, going
// offline or being unfollowed, removes an install. No central service is
// consulted: a home learns of a peer only by following it."
//
// Rules modelled (ADR 2026-12-09 owned software, phase C4;
// apps/storefront_host/lib/storefront_host/peers.ex):
//   F1 only a followed peer's feed is ingested; following pins its key
//   F2 a feed is accepted only if signed under the pinned key
//   F3 a feed is accepted only if its sequence is above the last accepted
//   F4 an install needs an entitlement signed under the pinned key whose lock
//      is the lock the accepted feed listed
//   F5 installs are never removed
// Tested by: apps/storefront_host/test/storefront_host/peers_test.exs and,
// across two separately running homes, scripts/federation-two-homes.sh.
// Abstracted: one buyer home and one peer; signatures as verdicts; locks as
// two values; the feed as its sequence and its one listing's lock.
module storefront_host_federation_spec {
  // GUARDED: the buyer checks. The control ingests any feed and installs any
  // entitlement, as a home that trusts what arrives would.
  const GUARDED: bool

  var followed: bool
  var seq: int                  // last accepted feed's sequence (0: none)
  var listedLock: str           // lock the accepted feed listed ("" none)
  var installs: int
  var lastInstalls: int         // ghost: installs before the last step (F5)
  var badFeed: bool             // ghost: a feed accepted against F1-F3
  var badInstall: bool          // ghost: an install against F4
  var offline: bool             // the peer stopped answering

  val Locks = Set("a", "b")

  action init = all {
    followed' = false, seq' = 0, listedLock' = "", installs' = 0,
    lastInstalls' = 0, badFeed' = false, badInstall' = false, offline' = false,
  }

  action unchangedBut(f: bool, s: int, l: str, i: int, bf: bool, bi: bool, o: bool): bool = all {
    followed' = f, seq' = s, listedLock' = l, installs' = i,
    lastInstalls' = installs, badFeed' = bf, badInstall' = bi, offline' = o,
  }

  // F1: following pins the key (out of band, by fingerprint).
  action follow = all { not(followed), unchangedBut(true, seq, listedLock, installs, badFeed, badInstall, offline) }

  // A feed arrives: its signature verdict, its sequence, its listing's lock.
  action ingest = all {
    not(offline),
    nondet signed = Set(true, false).oneOf()
    nondet s = 0.to(4).oneOf()
    nondet l = Locks.oneOf()
    val lawful = followed and signed and s > seq
    val accepts = if (GUARDED) lawful else true
    if (accepts)
      unchangedBut(followed, s, l, installs, badFeed or not(lawful), badInstall, offline)
    else
      unchangedBut(followed, seq, listedLock, installs, badFeed, badInstall, offline)
  }

  // A purchase delivers an entitlement: its signature verdict and its lock.
  action buy = all {
    not(offline),
    nondet signed = Set(true, false).oneOf()
    nondet l = Locks.oneOf()
    val lawful = followed and signed and listedLock != "" and l == listedLock
    val accepts = if (GUARDED) lawful else true
    if (accepts)
      unchangedBut(followed, seq, listedLock, installs + 1, badFeed, badInstall or not(lawful), offline)
    else
      unchangedBut(followed, seq, listedLock, installs, badFeed, badInstall, offline)
  }

  // F5: the peer goes away, or is unfollowed; installs stay.
  action goOffline = unchangedBut(followed, seq, listedLock, installs, badFeed, badInstall, true)
  action unfollow = all { followed, unchangedBut(false, seq, listedLock, installs, badFeed, badInstall, offline) }

  action step = any { follow, ingest, buy, goOffline, unfollow }

  val obligation = and {
    not(badFeed),
    not(badInstall),
    installs >= lastInstalls,
  }

  // A state worth reaching (C4): a release installed from a peer that has
  // since gone offline and been unfollowed.
  val obligationWitness = not(installs >= 1 and offline and not(followed))
}
module storefront_host_federation { import storefront_host_federation_spec(GUARDED = true).* }
module storefront_host_federation_control { import storefront_host_federation_spec(GUARDED = false).* }
