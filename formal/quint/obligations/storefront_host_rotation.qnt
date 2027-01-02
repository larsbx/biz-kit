// storefront_host.rotation, K1/K2. All three epochs may occur on one day.
// One buyer and actor. Epoch numbers index distinct seller keys. "issued"
// is an environment variable, never a trusted freshness input to the buyer.
// A delivered prefix may end before issued. Faults abstract failed validation
// of a signature, an omitted row, a prefix fork or an id/fingerprint reuse.
// Receipts distinguish two exact signed documents per key, even with equal
// seller-asserted dates. A claimed date carries no proof of observation.
module storefront_host_rotation_spec {
  const GUARDED: bool
  var issued: int
  var pinned: int
  var known: Set[int]
  var evidence: Set[(int, int)]
  var installs: Set[(int, int)]
  var previous: Set[(int, int)]
  var high: int
  var bad: bool
  var skipped: bool
  var replayed: bool
  var lagging: bool

  action init = all {
    issued' = 1, pinned' = 1, known' = Set(1), evidence' = Set(),
    installs' = Set(), previous' = Set(), high' = 1, bad' = false,
    skipped' = false, replayed' = false, lagging' = false,
  }

  // The vendor can rotate repeatedly before delivery.
  action rotate = all {
    issued < 3, issued' = issued + 1,
    pinned' = pinned, high' = high, known' = known, evidence' = evidence,
    installs' = installs, previous' = installs, bad' = bad,
    skipped' = skipped, replayed' = replayed, lagging' = lagging,
  }

  pure def through(n: int): Set[int] = Set(1, 2, 3).filter(i => i <= n)

  // 0 intact, 1 missing row, 2 conflict at a known row, 3 reused
  // identity, 4 untrusted signature. 1..3 may be vendor-signed.
  action deliver(endEpoch: int, fault: int): bool = {
    // Parenthesize boolean RHSs so disjunction stays inside each assignment.
    val complete = through(endEpoch)
    val rows = if (fault == 1) complete.exclude(Set(endEpoch)) else complete
    val signed = fault != 4
    val extendsKnown = known.subseteq(rows) and fault != 2
    val valid = signed and rows == complete and extendsKnown and fault != 3
    val move = if (GUARDED) valid and endEpoch > pinned else signed and endEpoch != pinned
    all {
      issued' = issued,
      pinned' = if (move) endEpoch else pinned,
      known' = if (move) rows else known,
      high' = if (move and endEpoch > high) endEpoch else high,
      evidence' = evidence, installs' = installs, previous' = installs,
      bad' = (bad or (move and (fault != 0 or endEpoch <= high))),
      skipped' = (skipped or (move and endEpoch > pinned + 1)),
      lagging' = (lagging or (move and endEpoch < issued)),
      replayed' = replayed,
    }
  }

  action receiveHistory = {
    nondet endEpoch = through(issued).oneOf()
    nondet fault = 0.to(4).oneOf()
    deliver(endEpoch, fault)
  }

  // Observation can be delayed until installation, but a retired key
  // cannot supply new evidence then. Key 4 was never certified.
  action present(k: int, order: int, now: bool): bool = {
    val r = (k, order)
    val current = k == pinned
    val prior = evidence.contains(r)
    val accepts = current or prior or (not(GUARDED) and known.contains(k))
    all {
      issued' = issued, pinned' = pinned, high' = high, known' = known,
      evidence' = if (current) evidence.union(Set(r)) else evidence,
      installs' = if (now and accepts) installs.union(Set(r)) else installs,
      previous' = installs,
      bad' = (bad or (accepts and k != pinned and not(prior)) or (prior and not(accepts))),
      skipped' = skipped, lagging' = lagging,
      replayed' = (replayed or (now and prior and k < pinned and not(installs.contains(r)))),
    }
  }

  action purchase = {
    nondet k = through(issued).union(Set(4)).oneOf()
    nondet order = Set(0, 1).oneOf()
    nondet now = Set(false, true).oneOf()
    present(k, order, now)
  }

  // Also exercise successful catch-up and deferred installation often
  // enough for the registry's seeded sampled witness check.
  action catchUp = deliver(issued, 0)
  action partialSync = all { issued == 3, deliver(2, 0) }

  action step = any {
    rotate, receiveHistory, purchase, catchUp, partialSync, present(1, 0, false), present(1, 0, true),
  }

  val obligation = and {
    not(bad), pinned == high, pinned <= issued, known == through(pinned),
    previous.subseteq(installs), installs.subseteq(evidence),
  }

  val obligationWitness = not(skipped and replayed)
  val partitionWitness = not(lagging)
}
module storefront_host_rotation { import storefront_host_rotation_spec(GUARDED = true).* }
module storefront_host_rotation_control { import storefront_host_rotation_spec(GUARDED = false).* }
