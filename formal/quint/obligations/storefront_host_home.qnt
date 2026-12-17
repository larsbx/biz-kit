// storefront_host.home: "A home's local commands (granting, revoking and
// on-site reads of its guidance ledger among them) are admitted whatever its
// membership; the relay read, the one network command, reaches the ledger
// only while the membership is active, and a refused relay read records
// nothing."
//
// Rules modelled (ADR 2026-12-09 owned software M1, G1; ADR 2026-12-14
// guidance A4, A5; apps/storefront_host/lib/storefront_host/home.ex):
//   H4 a local command never reads the membership: it is admitted, with the
//      member's result, on every status
//   H5 a relay read is admitted only while active; refused, the ledger and
//      the grants are unchanged
//   H6 grant, revoke and on-site reads are local and recorded (A5)
// Tested by: apps/storefront_host/test/phases/c1_test.exs (the same local
// suite on a member and a lapsed home, and over 200 random memberships).
// Abstracted: days as the status they give; a grant as the advisor it names,
// without scope or term (covered by guidance_core.grant); the ledger as the
// number of entries, with the number of admitted reads.
// The control violates both conjuncts: it refuses local work when not
// active (badLocal) and admits a relay read when not active (badRelay).
module storefront_host_home_spec {
  // GUARDED: the gate admits local commands on every status and the relay
  // read only while active. The control inverts it: local work locked behind
  // an active membership, and the relay open to every status.
  const GUARDED: bool

  val Advisors = Set("bea", "cy")

  var status: str               // "active" | "grace" | "lapsed"
  var grants: Set[str]
  var entries: int              // the ledger's length (A5)
  var readsOk: int              // admitted reads, on site or relayed
  var badLocal: bool            // ghost: a local command refused (H4)
  var badRelay: bool            // ghost: a relay read admitted while not active (H5)
  var refusedRelay: bool        // ghost: a relay read refused for want of membership
  var relayAfterRenewal: bool   // ghost: a granted relay read admitted after such a refusal

  def admitLocal(s: str): bool = GUARDED or s == "active"
  def admitRelay(s: str): bool = not(GUARDED) or s == "active"

  action init = all {
    status' = "active", grants' = Set(), entries' = 0, readsOk' = 0,
    badLocal' = false, badRelay' = false, refusedRelay' = false, relayAfterRenewal' = false,
  }

  // H4, H6. One local command: admitted (recorded) or refused (unchanged).
  action local(g: Set[str], recorded: bool, ok: bool): bool = all {
    status' = status,
    grants' = (if (admitLocal(status)) g else grants),
    entries' = (if (admitLocal(status) and recorded) entries + 1 else entries),
    readsOk' = (if (admitLocal(status) and ok) readsOk + 1 else readsOk),
    badLocal' = (badLocal or not(admitLocal(status))),
    badRelay' = badRelay, refusedRelay' = refusedRelay, relayAfterRenewal' = relayAfterRenewal,
  }

  action grant(a: str): bool = local(grants.union(Set(a)), true, false)
  action revoke(a: str): bool = local(grants.exclude(Set(a)), true, false)
  action read(a: str): bool = local(grants, true, grants.contains(a))
  action exportLedger = local(grants, false, false)

  // H5. The relay read reaches the ledger only while active.
  action relay(a: str): bool = all {
    status' = status,
    grants' = grants,
    entries' = (if (admitRelay(status)) entries + 1 else entries),
    readsOk' = (if (admitRelay(status) and grants.contains(a)) readsOk + 1 else readsOk),
    badLocal' = badLocal,
    badRelay' = (badRelay or (admitRelay(status) and status != "active")),
    refusedRelay' = (refusedRelay or (not(admitRelay(status)) and grants.contains(a))),
    relayAfterRenewal' = (relayAfterRenewal
      or (refusedRelay and admitRelay(status) and grants.contains(a))),
  }

  action unchangedLedger = all {
    grants' = grants, entries' = entries, readsOk' = readsOk,
    badLocal' = badLocal, badRelay' = badRelay,
    refusedRelay' = refusedRelay, relayAfterRenewal' = relayAfterRenewal,
  }

  // Days pass: active, then grace, then lapsed.
  action tick = all {
    status' = (if (status == "active") "grace" else "lapsed"),
    unchangedLedger,
  }

  action renew = all { status' = "active", unchangedLedger }

  action step = {
    nondet a = Advisors.oneOf()
    any { grant(a), revoke(a), read(a), exportLedger, relay(a), tick, renew }
  }

  val obligation = and {
    not(badLocal),
    not(badRelay),
  }

  // A state worth reaching (H5, H6): a granted advisor's relay read refused
  // while the home was not a member, then admitted after renewal, with the
  // grant kept throughout.
  val obligationWitness = not(relayAfterRenewal)
}
module storefront_host_home { import storefront_host_home_spec(GUARDED = true).* }
module storefront_host_home_control { import storefront_host_home_spec(GUARDED = false).* }
