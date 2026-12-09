// licence_core.verification: "A home installs a release only on a certificate
// signed by a pinned Biz-kit key, unaltered, naming that home and that release
// line and not on a revocation list it accepted; it accepts revocation lists
// signed by a pinned key only; and once installed, revocation, membership and
// the network never decide whether its local commands are admitted."
//
// Rules modelled (ADR 2026-12-09 owned software, O1, O2, M1; decision
// 2026-12-09-licence-core-verification):
//   R1 signer   an install needs a certificate signed by a pinned key
//   R2 intact   any altered field invalidates the signature
//   R3 holder   the certificate names the installing home
//   R4 line     the certificate names the installed release line
//   R5 revoked  an install is refused on a certificate the home knows revoked
//   R6 lists    a revocation list counts only when a pinned key signed it
//   R7 offline  installing needs no network (O2)
//   R8 no kill  revocation, lapse and the network never stop a running home (O1)
//   R9 local    a local command is admitted iff the home is installed (M1)
// Tested by: apps/licence_core/test/licence_core_test.exs (contract, R1-R9), and
// linked by apps/licence_core/test/licence_core/formal/verification_replay_test.exs,
// which drives LicenceCore.Home through this model's committed traces.
// Abstracted: two homes, two release lines, one pinned and one rogue key and
// four certificates, one per way a certificate can be wrong, are enough to
// exhibit each rule. A signature is abstracted to (signer, tampered): the
// model assumes the signature scheme is unforgeable and binds every field.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module licence_core_verification_spec {
  const GUARDED: bool

  type Cert = { id: str, holder: str, line: int, signer: str, tampered: bool }

  val Homes = Set("acme", "beta")
  val Lines = Set(1, 2)
  val Ids = Set("c1", "c2", "f1")
  val Pinned = Set("vendor")
  // One valid certificate per home, then one per way a certificate is wrong.
  val CertNames = Set("acme_l1", "beta_l2", "forged", "tampered")
  val Certs: str -> Cert = Map(
    "acme_l1" -> { id: "c1", holder: "acme", line: 1, signer: "vendor", tampered: false },
    "beta_l2" -> { id: "c2", holder: "beta", line: 2, signer: "vendor", tampered: false },
    "forged" -> { id: "f1", holder: "beta", line: 1, signer: "rogue", tampered: false },
    // c1 with its holder rewritten to beta: the vendor's signature no longer verifies.
    "tampered" -> { id: "c1", holder: "beta", line: 1, signer: "vendor", tampered: true },
  )

  var running: Set[str]          // homes with an installed release
  var licence: str -> str        // the certificate id each home installed on ("" none)
  var revoked: Set[str]          // ids the vendor has revoked, in lists it signed
  var known: str -> Set[str]     // the revocation list each home accepted
  var member: str -> bool        // membership: network services only (M1)
  var online: bool
  var cutServed: Set[str]        // ghost: served while revoked, lapsed and offline
  var violated: bool             // ghost: set by the step that breaks the obligation
  var label: str                 // link label: the behaviour the last step exercised

  // licence_core's verify/4, as the label of its outcome: a pure function of the certificate, the pinned
  // keys, the release line and the home's accepted revocation list.
  pure def why(c: Cert, h: str, l: int, k: Set[str]): str =
    if (not(Pinned.contains(c.signer))) "install_forged"
    else if (c.tampered) "install_tampered"
    else if (c.holder != h) "install_wrong_holder"
    else if (c.line != l) "install_wrong_line"
    else if (k.contains(c.id)) "install_revoked"
    else "install_ok"

  action init = all {
    running' = Set(),
    licence' = Homes.mapBy(_ => ""),
    revoked' = Set(),
    known' = Homes.mapBy(_ => Set()),
    member' = Homes.mapBy(_ => true),
    online' = true,
    cutServed' = Set(),
    violated' = false,
    label' = "init",
  }

  // R1-R5, R7. The control installs whatever the vendor's server allows: it
  // phones home and ignores the certificate.
  action install(h: str, k: str, l: int): bool = {
    val reason = why(Certs.get(k), h, l, known.get(h))
    val admitted = if (GUARDED) reason == "install_ok" else online
    all {
      running' = if (admitted) running.union(Set(h)) else running,
      licence' = if (admitted) licence.set(h, Certs.get(k).id) else licence,
      revoked' = revoked, known' = known, member' = member, online' = online,
      cutServed' = cutServed,
      violated' = (violated or admitted != (reason == "install_ok")),
      label' = reason,
    }
  }

  action revoke(i: str): bool = all {
    running' = running, licence' = licence,
    revoked' = revoked.union(Set(i)),
    known' = known, member' = member, online' = online, cutServed' = cutServed,
    violated' = violated, label' = "revoke",
  }

  // The vendor's signed list reaches a home; it needs the network. R8: the
  // control treats it as a kill switch for homes whose licence it names.
  action deliver(h: str): bool =
    if (online) {
      val killed = if (not(GUARDED) and revoked.contains(licence.get(h))) running.intersect(Set(h)) else Set()
      all {
        running' = running.exclude(killed), licence' = licence, revoked' = revoked,
        known' = known.set(h, revoked),
        member' = member, online' = online, cutServed' = cutServed,
        violated' = (violated or killed != Set()),
        // R8 at its sharpest: the list revokes the licence the home runs on.
        label' = if (running.contains(h) and revoked.contains(licence.get(h))) "deliver_revoking" else "deliver",
      }
    } else all {
      running' = running, licence' = licence, revoked' = revoked, known' = known,
      member' = member, online' = online, cutServed' = cutServed,
      violated' = violated, label' = "deliver_offline",
    }

  // R6: a list signed by the rogue key claims `i` is revoked.
  action forgeList(h: str, i: str): bool = all {
    running' = running, licence' = licence, revoked' = revoked,
    known' = if (GUARDED) known else known.set(h, known.get(h).union(Set(i))),
    member' = member, online' = online, cutServed' = cutServed,
    violated' = (violated or not(GUARDED or revoked.contains(i) or known.get(h).contains(i))),
    label' = "forged_list",
  }

  // M1, R8: membership lapses; the control stops the home with it.
  action lapse(h: str): bool = {
    val killed = if (GUARDED) Set() else running.intersect(Set(h))
    all {
      running' = running.exclude(killed), licence' = licence, revoked' = revoked, known' = known,
      member' = member.set(h, false), online' = online, cutServed' = cutServed,
      violated' = (violated or killed != Set()), label' = "lapse",
    }
  }

  action join(h: str): bool = all {
    running' = running, licence' = licence, revoked' = revoked, known' = known,
    member' = member.set(h, true), online' = online, cutServed' = cutServed,
    violated' = violated, label' = "join",
  }

  action setOnline(b: bool): bool = all {
    running' = running, licence' = licence, revoked' = revoked, known' = known,
    member' = member, online' = b, cutServed' = cutServed,
    violated' = violated, label' = if (b) "online" else "offline",
  }

  // R9. The control admits a command only for a member that is online.
  action command(h: str): bool = {
    val installed = running.contains(h)
    val admitted = if (GUARDED) installed else installed and member.get(h) and online
    val cut = known.get(h).contains(licence.get(h)) and not(member.get(h)) and not(online)
    all {
      running' = running, licence' = licence, revoked' = revoked, known' = known,
      member' = member, online' = online,
      cutServed' = if (admitted and cut) cutServed.union(Set(h)) else cutServed,
      violated' = (violated or admitted != installed),
      label' = if (admitted) "command" else if (installed) "command_refused" else "command_not_installed",
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet h = Homes.oneOf()
    nondet k = CertNames.oneOf()
    nondet l = Lines.oneOf()
    nondet i = Ids.oneOf()
    nondet b = Set(true, false).oneOf()
    any {
      install(h, k, l), revoke(i), deliver(h), forgeList(h, i),
      lapse(h), join(h), setOnline(b), command(h),
    }
  }

  // Every accepted list is the vendor's: no home believes a revocation the
  // vendor never signed. With the ghost, the conjunction of R1-R9.
  val obligation = not(violated) and Homes.forall(h => known.get(h).subseteq(revoked))
  // A state worth reaching (O1 at its sharpest): a home whose licence it knows
  // is revoked, with its membership lapsed and no network, still served.
  val obligationWitness = cutServed == Set()
}
module licence_core_verification { import licence_core_verification_spec(GUARDED = true).* }
module licence_core_verification_control { import licence_core_verification_spec(GUARDED = false).* }
