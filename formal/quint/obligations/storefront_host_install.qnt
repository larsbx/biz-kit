// storefront_host.install: "The home release's installer saves a home only
// after its licence, its entitlement and the package's lock all verify from
// the install directory; a run needs a saved home and restores it, so every
// run sees what the runs before it wrote; nothing it does consults the
// membership."
//
// Rules modelled (ADR 2026-12-09 owned software O1, O2, S3, M1, phase C0;
// apps/storefront_host/lib/storefront_host/install.ex):
//   I1 install saves only if the licence verifies, the entitlement verifies
//      and its lock is the package's
//   I2 a refused install saves nothing
//   I3 run needs a saved home, restores it and saves what it wrote
//   I4 the membership's status changes no install or run outcome
// Tested by: apps/storefront_host/test/storefront_host/install_test.exs and,
// on the packaged release with networking disabled,
// scripts/home-release-offline.sh.
// Abstracted: the install directory as three verdicts; the ledger as its
// number of entries; days as the membership status they give. I3 holds by
// construction here (a run needs a saved home and adds to it); the tests and
// the release gate check that a restored home keeps its entries.
module storefront_host_install_spec {
  // GUARDED: the installer checks before it saves. The control saves first
  // and checks afterwards, as an installer that writes before verifying would.
  const GUARDED: bool

  var licenceOk: bool
  var entitlementOk: bool
  var lockOk: bool
  var status: str               // "active" | "grace" | "lapsed": carried, never read
  var saved: bool
  var entries: int              // ledger entries in the saved home
  var runs: int
  var badSave: bool             // ghost: a home saved though a check failed (I1, I2)

  def valid: bool = licenceOk and entitlementOk and lockOk

  action init = all {
    nondet l = Set(true, false).oneOf()
    nondet e = Set(true, false).oneOf()
    nondet k = Set(true, false).oneOf()
    nondet s = Set("active", "grace", "lapsed").oneOf()
    all {
      licenceOk' = l, entitlementOk' = e, lockOk' = k, status' = s,
      saved' = false, entries' = 0, runs' = 0, badSave' = false,
    }
  }

  // I1, I2, I4: the outcome depends on the three verdicts, never on status.
  action install = {
    val saves = (not(GUARDED) or valid)
    all {
      not(saved),
      saved' = saves,
      badSave' = (badSave or (saves and not(valid))),
      licenceOk' = licenceOk, entitlementOk' = entitlementOk, lockOk' = lockOk,
      status' = status, entries' = entries, runs' = runs,
    }
  }

  // I3: restore, run, write a grant and a read, save.
  action runHome = all {
    saved,
    entries' = entries + 2,
    runs' = runs + 1,
    licenceOk' = licenceOk, entitlementOk' = entitlementOk, lockOk' = lockOk,
    status' = status, saved' = saved, badSave' = badSave,
  }

  // Days pass and the membership lapses; nothing reads it (I4).
  action lapse = all {
    status' = (if (status == "active") "grace" else "lapsed"),
    licenceOk' = licenceOk, entitlementOk' = entitlementOk, lockOk' = lockOk,
    saved' = saved, entries' = entries, runs' = runs, badSave' = badSave,
  }

  action step = any { install, runHome, lapse }

  val obligation = and {
    not(badSave),
    saved implies valid,
  }

  // A state worth reaching (C0): a lapsed home, installed and run twice, its
  // second run seeing the first run's entries.
  val obligationWitness = not(status == "lapsed" and runs >= 2 and entries == 4)
}
module storefront_host_install { import storefront_host_install_spec(GUARDED = true).* }
module storefront_host_install_control { import storefront_host_install_spec(GUARDED = false).* }
