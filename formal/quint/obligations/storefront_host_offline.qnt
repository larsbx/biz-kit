// storefront_host.offline: "A buyer's offline check passes an entitlement
// only if the seller issued exactly that holder that release lock, whether or
// not the storefront is still running; a tampered or misattributed document
// fails."
//
// Rules modelled (ADR 2026-12-09 owned software, B1, S3; storefront_core W6;
// apps/storefront_host):
//   V1 issue     the running storefront issues a buyer one document signed
//                over (holder, lock), for the lock the shop sells
//   V2 offline   verification uses only the document, the published key and
//                the buyer's claim (holder, lock): it never needs the server
//   V3 genuine   a document passes only if its signed (holder, lock) is the
//                claimed one and the seller issued that pair
//   V4 tamper    changing a document's holder or lock keeps the old
//                signature, so it fails
// Tested by: apps/storefront_host/test/storefront_host_test.exs (a purchase
// over HTTP, offline verification, a tampered and a misattributed document).
// Abstracted: a signature is the (holder, lock) pair it was made over; the
// seller's key cannot be forged (Ed25519, assumed).
module storefront_host_offline_spec {
  const GUARDED: bool

  val Holders = Set("ada", "eve")
  val Locks = Set("L1", "L2")
  val Sold = "L1"

  type Doc = { holder: str, lock: str, signedHolder: str, signedLock: str }

  var up: bool                     // the storefront is running
  var issued: Set[(str, str)]      // (holder, lock) the seller signed
  var docs: Set[Doc]               // documents buyers hold, genuine or altered
  var passedOffline: bool          // ghost: a check passed with the server down
  var violated: bool               // ghost: a check passed what was not issued

  action init = all {
    up' = true, issued' = Set(), docs' = Set(), passedOffline' = false, violated' = false,
  }

  // V1. Only while running, only the lock the shop sells.
  action buy(h: str): bool = all {
    up,
    up' = up,
    issued' = issued.union(Set((h, Sold))),
    docs' = docs.union(Set({ holder: h, lock: Sold, signedHolder: h, signedLock: Sold })),
    passedOffline' = passedOffline, violated' = violated,
  }

  action stop = all {
    up' = false, issued' = issued, docs' = docs, passedOffline' = passedOffline, violated' = violated,
  }

  // V4. A buyer rewrites a document's holder and lock; the signature stays.
  action tamper(d: Doc, h: str, l: str): bool = all {
    docs.contains(d),
    up' = up, issued' = issued,
    docs' = docs.union(Set({ ...d, holder: h, lock: l })),
    passedOffline' = passedOffline, violated' = violated,
  }

  // V2, V3. The control trusts the document's own fields.
  action verify(d: Doc, h: str, l: str): bool = {
    val claimed = (d.holder == h) and (d.lock == l)
    val signed = (d.signedHolder == h) and (d.signedLock == l) and issued.contains((h, l))
    val passed = if (GUARDED) claimed and signed else claimed
    all {
      docs.contains(d),
      up' = up, issued' = issued, docs' = docs,
      passedOffline' = (passedOffline or (passed and not(up))),
      violated' = (violated or (passed and not(issued.contains((h, l))))),
    }
  }

  action step = {
    nondet h = Holders.oneOf()
    nondet l = Locks.oneOf()
    any {
      buy(h),
      stop,
      nondet sh = Holders.oneOf()
      nondet sl = Locks.oneOf()
      nondet dh = Holders.oneOf()
      nondet dl = Locks.oneOf()
      val d = { holder: dh, lock: dl, signedHolder: sh, signedLock: sl }
      any { tamper(d, h, l), verify(d, h, l) },
    }
  }

  // No check passes what the seller did not issue (V3, V4).
  val obligation = not(violated)
  // A state worth reaching (V2): a genuine entitlement passes with the server down.
  val obligationWitness = not(passedOffline)
}
module storefront_host_offline { import storefront_host_offline_spec(GUARDED = true).* }
module storefront_host_offline_control { import storefront_host_offline_spec(GUARDED = false).* }
