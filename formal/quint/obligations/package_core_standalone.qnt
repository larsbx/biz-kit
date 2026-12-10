// package_core.standalone: "A standalone product is built only while its
// seller is a member and bundles exactly its pinned components; a buyer with
// no Biz-kit installs it only when the manifest matches its lock, every
// component its pinned digest, and the buyer holds the seller's entitlement
// and runtime licence for exactly that product; the installed product may
// only be run, never used to build; and nothing the seller later does,
// lapsing included, removes an install."
//
// Rules modelled (ADR 2026-12-09 owned software, P1, S2, S3, S4; decision
// 2026-12-09-package-core-standalone):
//   K1 build       built only while the seller is a member, bundle exact (P1)
//   K2 lock        the manifest's fingerprint is the release lock (S2)
//   K3 components  every bundled component matches its pinned digest (P1)
//   K4 entitlement the buyer's own entitlement, signed by the seller (S3)
//   K5 licence     the buyer's own runtime licence for this product (P1)
//   K6 scope       an install permits running that product only (P1)
//   K7 kept        nothing the seller does removes an install (S4)
// Tested by: apps/package_core/test/package_core_test.exs (contract, K1-K7),
// and linked by apps/package_core/test/package_core/formal/
// standalone_replay_test.exs, which drives PackageCore through this model's
// committed traces.
// Abstracted: what a buyer presents at install is the outcome of each check
// (a lock "match" or "other", components "genuine" or "swapped", an
// entitlement and a licence "own", "other_holder" or "forged", a licence also
// "other_product"). A buyer can present its own only once it was sold to it.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module package_core_standalone_spec {
  const GUARDED: bool

  val Buyers = Set("b1", "b2")
  val Products = Set("p1", "p2")

  var active: bool                     // the seller's membership
  var built: Set[str]                  // products the seller has packaged
  var sold: Set[(str, str)]            // (buyer, product) sales
  var installed: Set[(str, str)]       // (buyer, product) installs
  var ranAfterLapse: bool              // ghost: a buyer ran a product after the seller lapsed
  var violated: bool                   // ghost: a rule broken
  var label: str                       // link label: the behaviour the last step exercised

  action init = all {
    active' = true, built' = Set(), sold' = Set(), installed' = Set(),
    ranAfterLapse' = false, violated' = false, label' = "init",
  }

  // K1: the seller packages product p from its pinned components.
  action build(p: str, bundle: str): bool = all {
    built' = if (and { active, bundle == "exact" }) built.union(Set(p)) else built,
    label' = if (not(active)) "build_lapsed" else if (bundle != "exact") "build_partial" else "build",
    active' = active, sold' = sold, installed' = installed, ranAfterLapse' = ranAfterLapse,
    violated' = violated,
  }

  // A sale: the entitlement and the runtime licence, issued together.
  action sell(b: str, p: str): bool = all {
    sold' = if (and { active, built.contains(p) }) sold.union(Set((b, p))) else sold,
    label' = if (not(active)) "sell_lapsed" else if (not(built.contains(p))) "sell_unbuilt" else "sell",
    active' = active, built' = built, installed' = installed, ranAfterLapse' = ranAfterLapse,
    violated' = violated,
  }

  // The seller's membership lapses. The control uninstalls what it sold.
  action lapse: bool = {
    val after = if (GUARDED) installed else Set()
    all {
      active' = false,
      installed' = after,
      violated' = or { violated, after != installed },
      label' = "lapse",
      built' = built, sold' = sold, ranAfterLapse' = ranAfterLapse,
    }
  }

  // K2-K5: a buyer with no Biz-kit installs product p from what it presents.
  action install(b: str, p: str, lock: str, components: str, ent: str, lic: str): bool = {
    val v = if (lock != "match") "refuse_lock"
      else if (components != "genuine") "refuse_component"
      else if (ent != "own") "refuse_entitlement"
      else if (lic == "forged") "refuse_licence_forged"
      else if (lic == "other_holder") "refuse_licence_holder"
      else if (lic == "other_product") "refuse_licence_product"
      else "install"
    val ok = v == "install"
    all {
      // A buyer's own entitlement and licence exist only once sold to it.
      or { ent != "own", sold.contains((b, p)) },
      or { lic != "own", sold.contains((b, p)) },
      installed' = if (ok) installed.union(Set((b, p))) else installed,
      violated' = or { violated, and { ok, not(sold.contains((b, p))) } },
      label' = v,
      active' = active, built' = built, sold' = sold, ranAfterLapse' = ranAfterLapse,
    }
  }

  // K6: what an installed product permits. The control permits any use.
  action use(b: str, p: str, act: str): bool = {
    val here = installed.contains((b, p))
    val permitted = and { here, or { act == "run", not(GUARDED) } }
    all {
      ranAfterLapse' = or { ranAfterLapse, and { permitted, act == "run", not(active) } },
      violated' = or { violated, and { permitted, act != "run" } },
      label' = if (not(here)) "use_missing" else if (permitted) (if (act == "run") "run" else "build_allowed") else "refuse_scope",
      active' = active, built' = built, sold' = sold, installed' = installed,
    }
  }

  action step = {
    nondet b = Buyers.oneOf()
    nondet p = Products.oneOf()
    nondet bundle = Set("exact", "partial").oneOf()
    nondet lock = Set("match", "other").oneOf()
    nondet components = Set("genuine", "swapped").oneOf()
    nondet ent = Set("own", "other_holder", "forged").oneOf()
    nondet lic = Set("own", "other_holder", "other_product", "forged").oneOf()
    nondet act = Set("run", "build").oneOf()
    any {
      build(p, bundle),
      sell(b, p),
      lapse,
      install(b, p, lock, components, ent, lic),
      use(b, p, act),
    }
  }

  // No rule broken, and every install was sold to its buyer.
  val obligation = and { not(violated), installed.subseteq(sold) }
  // S4 at its sharpest: a buyer runs a product after its seller lapsed.
  val obligationWitness = not(ranAfterLapse)
}
module package_core_standalone { import package_core_standalone_spec(GUARDED = true).* }
module package_core_standalone_control { import package_core_standalone_spec(GUARDED = false).* }
