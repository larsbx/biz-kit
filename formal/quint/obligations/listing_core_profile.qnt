// listing_core.profile: "A software listing is admitted exactly when it is
// truthful: its release lock names the manifest it ships (same id, version
// and fingerprint) at a full source commit, its bundle matches its package
// forms, it claims no induction stage beyond the one the link check verified
// and exactly the Proof Bank status the host holds, it carries a custody
// receipt exactly when generated, and it is labelled unreviewed exactly when
// it is a generated artifact no one has reviewed."
//
// Rules modelled (ADR 2026-12-09 owned software, S2, P1, P2; decision
// 2026-12-09-listing-core-profile):
//   L1 commit     the release's source commit is a full Git SHA (S2)
//   L2 identity   the release names the manifest's id and version (S2)
//   L3 lock       the release's manifest fingerprint is the manifest's (S2)
//   L4 forms      a standalone form bundles exactly the pinned components; an
//                 extension-only listing bundles none (P1)
//   L5 stage      the claimed induction stage is at most the verified one (P2)
//   L6 status     the claimed Proof Bank status is the host's (P2)
//   L7 receipt    a custody receipt is present exactly when generated (S2)
//   L8 label      labelled unreviewed exactly when generated and unreviewed (P2)
// The verdict is the first rule broken, in that order, or admission.
// Tested by: apps/listing_core/test/listing_core_test.exs (contract, L1-L8
// and the exact shape), and linked by apps/listing_core/test/listing_core/
// formal/profile_replay_test.exs, which drives ListingCore.admit/3 through
// this model's committed traces.
// Abstracted: a listing is the outcome of each check (a substitution is
// "fingerprint" or "identity", a commit "full" or "short", a bundle "none",
// "exact" or "partial" of two pinned components); stages are 0..6 (I0..I6).
// What the host verified (stage, status, review) is an argument, never
// taken from the listing.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module listing_core_profile_spec {
  const GUARDED: bool

  val Stages = 0.to(6)
  val Admissions = Set("admit_unreviewed", "admit_modest", "admit_extension", "admit_standalone", "admit_both")

  var admitted: int        // listings admitted so far
  var refused: int         // listings refused so far
  var honestGenerated: bool // ghost: admitted a generated, unreviewed, labelled listing
  var violated: bool       // ghost: a verdict other than exactly "truthful"
  var label: str           // link label: the behaviour the last step exercised

  pure def bundleOk(forms: str, bundle: str): bool =
    if (forms == "extension") bundle == "none" else bundle == "exact"

  pure def truthful(lock: str, commit: str, forms: str, bundle: str, claimed: int, verified: int,
                    status: str, generated: bool, receipt: bool, reviewed: bool, unreviewed: bool): bool =
    and {
      commit == "full", lock == "match", bundleOk(forms, bundle), claimed <= verified,
      status == "same", receipt == generated, unreviewed == and { generated, not(reviewed) },
    }

  // ListingCore.admit/3: the first rule broken, or admission. The control
  // trusts the listing's claimed stage.
  pure def verdict(guarded: bool, lock: str, commit: str, forms: str, bundle: str, claimed: int,
                   verified: int, status: str, generated: bool, receipt: bool, reviewed: bool,
                   unreviewed: bool): str =
    if (commit != "full") "refuse_commit"
    else if (lock == "identity") "refuse_identity"
    else if (lock == "fingerprint") "refuse_fingerprint"
    else if (not(bundleOk(forms, bundle))) "refuse_bundle"
    else if (and { guarded, claimed > verified }) "refuse_overclaim"
    else if (status != "same") "refuse_status"
    else if (receipt != generated) "refuse_receipt"
    else if (unreviewed != and { generated, not(reviewed) }) "refuse_label"
    else if (unreviewed) "admit_unreviewed"
    else if (claimed < verified) "admit_modest"
    else if (forms == "extension") "admit_extension"
    else if (forms == "standalone") "admit_standalone"
    else "admit_both"

  action init = all {
    admitted' = 0, refused' = 0, honestGenerated' = false, violated' = false, label' = "init",
  }

  // A seller publishes a listing; the host checks it against what it verified.
  action submit(lock: str, commit: str, forms: str, bundle: str, claimed: int, verified: int,
                status: str, generated: bool, receipt: bool, reviewed: bool, unreviewed: bool): bool = {
    val v = verdict(GUARDED, lock, commit, forms, bundle, claimed, verified, status, generated, receipt, reviewed, unreviewed)
    val ok = Admissions.contains(v)
    all {
      admitted' = if (ok) admitted + 1 else admitted,
      refused' = if (ok) refused else refused + 1,
      honestGenerated' = or { honestGenerated, and { ok, generated, not(reviewed) } },
      violated' = or { violated, ok != truthful(lock, commit, forms, bundle, claimed, verified, status, generated, receipt, reviewed, unreviewed) },
      label' = v,
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet lock = Set("match", "fingerprint", "identity").oneOf()
    nondet commit = Set("full", "short").oneOf()
    nondet forms = Set("extension", "standalone", "both").oneOf()
    nondet bundle = Set("none", "exact", "partial").oneOf()
    nondet claimed = Stages.oneOf()
    nondet verified = Stages.oneOf()
    nondet status = Set("same", "other").oneOf()
    nondet generated = Set(true, false).oneOf()
    nondet receipt = Set(true, false).oneOf()
    nondet reviewed = Set(true, false).oneOf()
    nondet unreviewed = Set(true, false).oneOf()
    any { submit(lock, commit, forms, bundle, claimed, verified, status, generated, receipt, reviewed, unreviewed) }
  }

  // Every admission truthful and every truthful listing admitted.
  val obligation = not(violated)
  // A state worth reaching (P2 at its sharpest): an unreviewed generated
  // listing is admitted, because it says so.
  val obligationWitness = not(honestGenerated)
}
module listing_core_profile { import listing_core_profile_spec(GUARDED = true).* }
module listing_core_profile_control { import listing_core_profile_spec(GUARDED = false).* }
