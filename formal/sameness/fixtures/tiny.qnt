// The spec behind the ITF fixtures beside it (regenerate them as test_itf.py says).
module tiny_spec {
  const GUARDED: bool
  type Grant = { chapter: str, tenant: str, n: int }
  type Seen = Never | Once(str)
  var grants: Set[Grant]
  var pairs: Set[(str, int)]
  var last: str -> Seen
  action init = all { grants' = Set(), pairs' = Set(), last' = Map() }
  action grant(c: str, t: str): bool = all {
    not(GUARDED) or grants.forall(g => g.chapter != c),
    grants' = grants.union(Set({ chapter: c, tenant: t, n: grants.size() })),
    pairs' = pairs.union(Set((c, grants.size()))),
    last' = last.put(c, Once(t)),
  }
  action step = nondet c = Set("a", "b").oneOf()
    nondet t = Set("", "t1").oneOf()
    grant(c, t)
  val obligation = grants.forall(g => grants.forall(h => g.chapter == h.chapter implies g == h))
  val pairWitness = pairs.size() < 2
}
module tiny { import tiny_spec(GUARDED = true).* }
