// group_buy_core: "Pledges bind exactly once on threshold, distinct from stock
// and money movement."
//
// Models GroupBuyCore.BindingRound.apply/4 and transition/4 (apps/group_buy_core/
// lib/group_buy_core/binding_round.ex):
// - `activated` is set in the same transition that first brings the active
//   quantity to the first tier's min_quantity, and is never replaced.
// - After activation a withdraw returns :binding_pledge_cannot_be_withdrawn,
//   and a later valid pledge joins as immediately binding.
// - The module never reserves stock or moves money ("does not charge, take
//   custody, reserve stock").
// Abstracted: unit pledges from buyers a/b/c, threshold 2, no prices, no
// expiry, no versions. Not modelled: before activation a pledge step drops
// the pledges that have expired (transition/4's `current`).
//
// Form: every action is one all { … } of guard conjuncts and one assignment
// to each var, the form formal/sameness/shape.py's reachable reading
// (`--method reachable`) takes. A pledge is pledgeCross when it brings the
// pledges to THRESHOLD and activates the round, else pledgeJoin. GUARDED
// switches off both rules: the control drops the two fence conjuncts, the
// round not yet activated, in pledgeCross (keep the first activation) and in
// withdraw (refuse withdrawal after it). `activations`, a ghost, counts the
// transitions that set `activated` and saturates at 2, so the control's
// reachable states are finite.
module group_buy_core_spec {
  const GUARDED: bool

  pure val BUYERS = Set("a", "b", "c")
  pure val THRESHOLD = 2

  var pledged: Set[str]
  var activated: bool
  var activations: int         // ghost: transitions that set `activated`, at most 2
  var boundAtActivation: Set[str]
  var stockMoved: int
  var moneyMoved: int

  action init = all {
    pledged' = Set(), activated' = false, activations' = 0,
    boundAtActivation' = Set(), stockMoved' = 0, moneyMoved' = 0,
  }

  action pledgeCross(b: str): bool = all {
    not(pledged.contains(b)),
    pledged.union(Set(b)).size() >= THRESHOLD,
    not(GUARDED) or not(activated),
    pledged' = pledged.union(Set(b)), activated' = true,
    activations' = if (activations < 2) activations + 1 else 2,
    boundAtActivation' = pledged.union(Set(b)), stockMoved' = stockMoved, moneyMoved' = moneyMoved,
  }

  action pledgeJoin(b: str): bool = all {
    not(pledged.contains(b)),
    activated or pledged.union(Set(b)).size() < THRESHOLD,
    pledged' = pledged.union(Set(b)), activated' = activated, activations' = activations,
    boundAtActivation' = boundAtActivation, stockMoved' = stockMoved, moneyMoved' = moneyMoved,
  }

  action withdraw(b: str): bool = all {
    pledged.contains(b),
    not(GUARDED) or not(activated),
    pledged' = pledged.exclude(Set(b)), activated' = activated, activations' = activations,
    boundAtActivation' = boundAtActivation, stockMoved' = stockMoved, moneyMoved' = moneyMoved,
  }

  action step = nondet b = BUYERS.oneOf()
    any { pledgeCross(b), pledgeJoin(b), withdraw(b) }

  val obligation = all {
    activations == (if (activated) 1 else 0),
    activated implies boundAtActivation.size() >= THRESHOLD,
    activated implies boundAtActivation.subseteq(pledged),
    stockMoved == 0,
    moneyMoved == 0,
  }

  // The round bound and a later pledge joined it.
  val obligationWitness = not(activated and pledged.size() == 3)
}

module group_buy_core {
  import group_buy_core_spec(GUARDED = true).*
}

module group_buy_core_control {
  import group_buy_core_spec(GUARDED = false).*
}
