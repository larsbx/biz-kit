// storefront_host.marketplace: "A selling home publishes and packages only
// while its membership is active; a lapse withdraws its listings from the
// seller and the storefront together, and nothing earlier, so the shown pages
// always equal the published listings; no step removes a sale or an install."
//
// Rules modelled (ADR 2026-12-09 owned software M2, P1, S4;
// apps/storefront_host/lib/storefront_host/marketplace.ex):
//   H1 publish and package need status active; a listing the storefront
//      refuses (already shown) is not recorded as published
//   H2 sweep withdraws every published listing from both sides only once the
//      seller has lapsed; grace withdraws nothing
//   H3 buying needs a shown page; nothing removes a sale or an install
// Tested by: apps/storefront_host/test/storefront_host/marketplace_test.exs
// (including a randomized agreement check of shown and published) and
// apps/storefront_host/test/phases/c2_c3_test.exs.
// Abstracted: days as the status they give (active, grace, lapsed); a sale
// and an install as the release they are of.
module storefront_host_marketplace_spec {
  const GUARDED: bool

  val Releases = Set("school", "clinic")

  var status: str               // "active" | "grace" | "lapsed"
  var published: Set[str]       // the seller's published listings
  var shown: Set[str]           // the storefront's shown pages
  var sold: Set[str]
  var installs: Set[str]
  var swept: bool               // ghost: a sweep withdrew listings
  var badPublish: bool          // ghost: published while not active
  var badPackage: bool          // ghost: packaged while not active

  action init = all {
    status' = "active", published' = Set(), shown' = Set(), sold' = Set(),
    installs' = Set(), swept' = false, badPublish' = false, badPackage' = false,
  }

  // H1. The control publishes whatever the membership.
  action publish(r: str): bool = all {
    (not(GUARDED) or status == "active"),
    not(shown.contains(r)),
    status' = status,
    published' = published.union(Set(r)),
    shown' = shown.union(Set(r)),
    sold' = sold, installs' = installs, swept' = swept,
    badPublish' = (badPublish or status != "active"),
    badPackage' = badPackage,
  }

  // H1. Packaging changes no listing; only whether it was allowed matters.
  action package = all {
    (not(GUARDED) or status == "active"),
    status' = status, published' = published, shown' = shown, sold' = sold,
    installs' = installs, swept' = swept, badPublish' = badPublish,
    badPackage' = (badPackage or status != "active"),
  }

  // H3.
  action buy(r: str): bool = all {
    shown.contains(r),
    status' = status, published' = published, shown' = shown,
    sold' = sold.union(Set(r)),
    installs' = installs, swept' = swept, badPublish' = badPublish, badPackage' = badPackage,
  }

  action install(r: str): bool = all {
    sold.contains(r),
    status' = status, published' = published, shown' = shown, sold' = sold,
    installs' = installs.union(Set(r)),
    swept' = swept, badPublish' = badPublish, badPackage' = badPackage,
  }

  // Days pass: active, then grace, then lapsed.
  action tick = all {
    status' = (if (status == "active") "grace" else "lapsed"),
    published' = published, shown' = shown, sold' = sold, installs' = installs,
    swept' = swept, badPublish' = badPublish, badPackage' = badPackage,
  }

  action renew = all {
    status' = "active",
    published' = published, shown' = shown, sold' = sold, installs' = installs,
    swept' = swept, badPublish' = badPublish, badPackage' = badPackage,
  }

  // H2. Both sides together, and only once lapsed.
  action sweep = all {
    status' = status,
    published' = (if (status == "lapsed") Set() else published),
    shown' = (if (status == "lapsed") Set() else shown),
    sold' = sold, installs' = installs,
    swept' = (swept or (status == "lapsed" and published != Set())),
    badPublish' = badPublish, badPackage' = badPackage,
  }

  action step = {
    nondet r = Releases.oneOf()
    any { publish(r), package, buy(r), install(r), tick, renew, sweep }
  }

  val obligation = and {
    shown == published,
    not(badPublish),
    not(badPackage),
  }

  // A state worth reaching (H3): an install that outlived its seller's lapse
  // and the withdrawal of its listing.
  val obligationWitness = not(swept and status == "lapsed" and installs != Set() and shown == Set())
}
module storefront_host_marketplace { import storefront_host_marketplace_spec(GUARDED = true).* }
module storefront_host_marketplace_control { import storefront_host_marketplace_spec(GUARDED = false).* }
