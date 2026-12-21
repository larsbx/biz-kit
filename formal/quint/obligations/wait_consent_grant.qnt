// Two waits covered by one irrevocable consent grant. Wait phases stand for
// the durable receipts of the PostgreSQL wait decision, not provider sends.
module wait_consent_grant_spec {
  const GUARDED: bool
  type State = {
    revoked: bool, phase: int -> str, draft: int -> str,
    held: Set[int], bad: bool,
  }
  pure val waits = Set(1, 2)
  pure val absent = Map(1 -> "absent", 2 -> "absent")
  var s: State

  action init = s' = {
    revoked: false, phase: absent, draft: absent, held: Set(), bad: false,
  }

  pure def allowed(before: str, after: str): bool = or {
    before == "absent" and after == "pending",
    before == "pending" and after.in(Set("progress", "queued")),
    before == "queued" and after == "admitted",
  }

  action acquire = {
    nondet w = waits.oneOf()
    nondet out = Set("pending", "progress", "queued", "admitted").oneOf()
    all {
      not(s.revoked), not(w.in(s.held)), allowed(s.phase.get(w), out),
      s' = s.with("held", s.held.union(Set(w))).with("draft", s.draft.set(w, out)),
    }
  }

  action commit = {
    nondet w = waits.oneOf()
    all {
      w.in(s.held),
      s' = s.with("held", s.held.exclude(Set(w))).with("phase", s.phase.set(w, s.draft.get(w)))
        .with("bad", s.bad or s.revoked),
    }
  }

  action rollback = {
    nondet w = waits.oneOf()
    all { w.in(s.held), s' = s.with("held", s.held.exclude(Set(w))) }
  }

  action withdraw = all {
    not(s.revoked), s.held == Set() or not(GUARDED),
    s' = s.with("revoked", true),
  }

  action step = any { acquire, commit, rollback, withdraw }

  val obligation = not(s.bad) and (s.revoked implies s.held == Set())
  val parallelWitness = not(s.held == waits and waits.forall(w => s.phase.get(w) != "absent"))
  val siblingFenceWitness = not(s.revoked and waits.forall(w => s.phase.get(w) == "pending"))
}

module wait_consent_grant { import wait_consent_grant_spec(GUARDED = true).* }
module wait_consent_grant_control { import wait_consent_grant_spec(GUARDED = false).* }
