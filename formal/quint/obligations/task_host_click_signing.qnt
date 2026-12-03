// Candidate model: one click episode, a command group represented by a complete
// semantic identifier. Ledger admission is an independent nondeterministic act.
module click_signing_spec {
  const GUARDED: bool
  type State = { clicked: bool, expected: int, governance: bool,
    prepared: bool, actual: int, fresh: bool, confirmed: bool,
    signed: int, bad: bool, appended: int, settled: bool }
  var s: State
  var label: str
  pure def eligible(x: State): bool = x.clicked and x.prepared and
    x.expected == x.actual and x.fresh and (not(x.governance) or x.confirmed)
    and x.signed == 0 and not(x.settled)
  action init = all {
    s' = { clicked: false, expected: 0, governance: false, prepared: false,
      actual: 0, fresh: true, confirmed: false, signed: 0, bad: false,
      appended: 0, settled: false }, label' = "init"
  }
  action prefill = all { s' = s, label' = "prefill" }
  action duplicate = all { s' = s, label' = "duplicate" }
  action click(c: int, g: bool) = all {
    s' = if (not(s.clicked) and not(s.settled)) s.with("clicked", true).with("expected", c).with("governance", g) else s,
    label' = "click"
  }
  action prepare(c: int) = all {
    s' = if (not(s.prepared) and not(s.settled) and s.signed == 0) s.with("prepared", true).with("actual", c) else s,
    label' = "prepare"
  }
  action invalidate = all { s' = s.with("fresh", false), label' = "invalidate" }
  action confirm = all {
    s' = if (s.clicked and s.prepared and s.governance and not(s.settled)) s.with("confirmed", true) else s,
    label' = "confirm"
  }
  action cancel = all { s' = s.with("settled", true), label' = "cancel" }
  action sign = all {
    s' = if (eligible(s) or (not(GUARDED) and s.prepared and not(s.settled)))
      s.with("signed", s.signed + 1).with("bad", s.bad or not(eligible(s))) else s,
    label' = if (eligible(s)) "signed" else "sign_refused"
  }
  action admit = all {
    s' = if (s.signed == 1 and not(s.settled)) s.with("appended", 1).with("settled", true) else s,
    label' = "ledger_admit"
  }
  action refuse = all {
    s' = if (s.signed == 1 and not(s.settled)) s.with("settled", true) else s,
    label' = "ledger_refuse"
  }
  action step = {
    nondet c = Set(0, 1).oneOf()
    nondet g = Set(false, true).oneOf()
    any { prefill, duplicate, click(c, g), prepare(c), invalidate, confirm, cancel, sign, admit, refuse }
  }
  val obligation = s.signed <= 1 and not(s.bad) and s.appended <= s.signed
  val obligationWitness = s.appended != 1
}
module task_host_click_signing { import click_signing_spec(GUARDED = true).* }
module task_host_click_signing_control { import click_signing_spec(GUARDED = false).* }
