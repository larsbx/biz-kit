// One scoped row, two database sessions, explicit prefetch, lock, commit and abort.
module wait_postgres_spec {
  const GUARDED: bool
  type Row = { phase: str, withdrawn: bool, dispatched: bool }
  type State = {
    db: Row, prefetched: Row, hasPrefetch: bool, owner: int,
    snapshot: Row, draft: Row, clock: int, bad: bool, rolledBack: bool,
    freshAfterWithdraw: bool,
  }

  pure val blank: Row = { phase: "pending", withdrawn: false, dispatched: false }
  var s: State

  action init = s' = {
    db: blank, prefetched: blank, hasPrefetch: false, owner: 0,
    snapshot: blank, draft: blank, clock: 0, bad: false, rolledBack: false,
    freshAfterWithdraw: false,
  }

  pure def decide(r: Row, op: str, t: int): Row =
    if (r.withdrawn) r
    else if (op == "withdraw" and (r.phase != "pending" or t >= 1))
      r.with("withdrawn", true).with("phase", if (r.phase == "pending") "cancel" else r.phase)
    else if (op == "signal" and r.phase == "pending" and t >= 1 and t < 2)
      r.with("phase", "signal")
    else if (op == "timeout" and r.phase == "pending" and t >= 2)
      r.with("phase", "timeout")
    else if (op == "dispatch" and r.phase == "timeout") r.with("dispatched", true)
    else r

  action tick = all { s.clock < 3, s' = s.with("clock", s.clock + 1) }
  action prefetch = all {
    not(s.hasPrefetch), s' = s.with("prefetched", s.db).with("hasPrefetch", true),
  }

  action acquire = {
    nondet worker = Set(1, 2).oneOf()
    nondet input = Set("signal", "timeout", "withdraw", "dispatch").oneOf()
    val current = if (not(GUARDED) and worker == 2 and s.hasPrefetch) s.prefetched else s.db
    all {
      s.owner == 0,
      s' = s.with("owner", worker).with("snapshot", current)
        .with("draft", decide(current, input, s.clock)),
    }
  }

  action commit = all {
    s.owner != 0,
    s' = s.with("owner", 0).with("db", s.draft)
      .with("bad", s.bad or s.snapshot != s.db
        or (s.db.withdrawn and s.draft != s.db)
        or (s.db.phase != "pending" and s.draft.phase != s.db.phase)
        or (s.db.dispatched and not(s.draft.dispatched)))
      .with("freshAfterWithdraw", s.freshAfterWithdraw or
        (s.owner == 2 and s.hasPrefetch and not(s.prefetched.withdrawn)
          and s.db.withdrawn and s.draft == s.db)),
  }

  action rollback = all {
    s.owner != 0,
    s' = s.with("owner", 0).with("rolledBack", s.rolledBack or s.draft != s.db),
  }

  action step = any { tick, prefetch, acquire, commit, rollback }

  val obligation = and {
    not(s.bad),
    s.owner != 0 implies s.snapshot == s.db,
    s.db.dispatched implies s.db.phase == "timeout",
    s.db.withdrawn implies s.db.phase != "pending",
  }

  val freshWitness = not(s.freshAfterWithdraw)
  val rollbackWitness = not(s.rolledBack and s.db.phase == "pending")
}
module wait_postgres { import wait_postgres_spec(GUARDED = true).* }
module wait_postgres_control { import wait_postgres_spec(GUARDED = false).* }
