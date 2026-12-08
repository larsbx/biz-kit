// {{ID}}: "<the obligation, as it will read in formal/registry.json>"
//
// Rules modelled: <the functions of {{APP}} and what each guarantees>.
// Tested by <the contract tests (stage I1)>.
// Abstracted: <the instance, and why it is enough to exhibit each rule>.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module {{APP}}_{{NAME}}_spec {
  const GUARDED: bool
  val Items = Set("a", "b")

  var done: Set[str]
  var violated: bool  // ghost: set by the step that breaks the obligation
  var label: str      // link label: the behaviour the last step exercised

  action init = all { done' = Set(), violated' = false, label' = "init" }

  // One action per entry point. The guard is the rule (the control drops it);
  // a refused request changes nothing, so the model never deadlocks.
  action act(x: str): bool =
    if (not(done.contains(x)) or not(GUARDED)) all {
      done' = done.union(Set(x)),
      violated' = (violated or done.contains(x)),
      label' = if (done.contains(x)) "act_again" else "act",
    } else all {
      done' = done, violated' = violated, label' = "refused",
    }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = { nondet x = Items.oneOf() any { act(x) } }

  val obligation = not(violated)
  // A state worth reaching: the model is not vacuous.
  val obligationWitness = not(done == Items)
}
module {{APP}}_{{NAME}} { import {{APP}}_{{NAME}}_spec(GUARDED = true).* }
module {{APP}}_{{NAME}}_control { import {{APP}}_{{NAME}}_spec(GUARDED = false).* }
