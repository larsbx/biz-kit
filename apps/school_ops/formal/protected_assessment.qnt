// Two learners, one worker slot. A may open twice, on distinct forms.
// B is already sitting. Peer actions stay enabled while A waits.
module protected_assessment {
  type State = {
    phase: str, attempt: int, spent: Set[int], issued: Set[int],
    digest: int, used: Set[int], valid: bool, clock: int,
    cutoff: int, peer: str, saved: bool, bad: bool,
  }
  var s: State
  action init = s' = {
    phase: "assigned", attempt: 1, spent: Set(), issued: Set(),
    digest: 1, used: Set(1), valid: true, clock: 0,
    cutoff: 0, peer: "active", saved: false, bad: false,
  }

  action reserve = all {
    s.phase == "assigned", s.valid, s.clock < 4,
    s' = s.with("phase", "pending").with("spent", s.spent.union(Set(s.attempt)))
      .with("cutoff", s.clock + 2).with("bad", s.bad or s.attempt.in(s.spent)),
  }

  // A worker token is unique for each spent attempt. A queued result can
  // race a deadline or session revocation before their cleanup messages.
  action finish(token: int): bool = {
    val timely = s.clock < s.cutoff and s.clock < 4 and s.clock < 5
    if (s.phase != "pending" or token != s.attempt) s' = s
    else if (s.valid and timely)
      s' = s.with("phase", "active").with("issued", s.issued.union(Set(token)))
        .with("bad", s.bad or token.in(s.issued) or not(token.in(s.spent))
          or not(s.valid) or s.clock >= s.cutoff or s.clock >= 4)
    else s' = s.with("phase", "closed")
  }
  action revoke = s' = s.with("valid", false)
  action tick = all { s.clock < 5, s' = s.with("clock", s.clock + 1) }
  action expire = all {
    or {
      s.phase == "pending" and (s.clock >= s.cutoff or s.clock >= 4),
      s.phase == "active" and s.clock >= 5,
      s.phase == "assigned" and s.clock >= 4,
    },
    s' = s.with("phase", "closed"),
  }
  // Worker failure or owner loss.
  action abort = all {
    s.phase.in(Set("pending", "active")), s' = s.with("phase", "closed"),
  }
  action restart = {
    val a = if (s.phase.in(Set("pending", "active"))) "closed" else s.phase
    val b = if (s.peer == "active") "closed" else s.peer
    s' = s.with("phase", a).with("peer", b)
  }
  action submit(owner: bool): bool =
    if (s.phase == "active" and owner and s.valid and s.clock < 5)
      s' = s.with("phase", "submitted")
    else s' = s
  action reissue(teacher: bool, form: int): bool =
    if (s.phase.in(Set("closed", "submitted")) and s.attempt == 1
        and teacher and not(form.in(s.used)))
      s' = s.with("phase", "assigned").with("attempt", 2)
        .with("digest", form).with("used", s.used.union(Set(form)))
    else s' = s

  action savePeer = all {
    s.peer == "active", s.clock < 3, s' = s.with("saved", true),
  }
  action submitPeer = all {
    s.peer == "active", s.clock < 3, s' = s.with("peer", "submitted"),
  }
  action expirePeer = all {
    s.peer == "active", s.clock >= 3, s' = s.with("peer", "closed"),
  }
  action step = any {
    reserve, finish(1), finish(2), tick, expire, revoke, abort, restart,
    submit(true), submit(false), reissue(true, 2), reissue(false, 2),
    reissue(true, 1), savePeer, submitPeer, expirePeer,
  }
  val safety = and {
    not(s.bad), s.issued.subseteq(s.spent),
    s.phase == "assigned" implies not(s.attempt.in(s.spent)),
    s.phase == "pending" implies (s.attempt.in(s.spent) and not(s.attempt.in(s.issued))),
    s.phase.in(Set("active", "submitted")) implies s.attempt.in(s.issued),
    s.used.size() == s.attempt, s.digest == s.attempt,
  }

  action checkThat(condition: bool): bool = all { assert(condition), s' = s }

  run peerTest = init.then(reserve).then(savePeer).then(submitPeer)
    .then(checkThat(s.saved and s.peer == "submitted" and s.phase == "pending"))
  run expiryTest = init.then(reserve).then(tick).then(tick).then(finish(1))
    .then(tick).then(expirePeer)
    .then(checkThat(s.phase == "closed" and s.peer == "closed" and s.issued == Set()))
  run withdrawalTest = init.then(reserve).then(revoke).then(finish(1))
    .then(checkThat(s.phase == "closed" and s.issued == Set()))
  run restartTest = init.then(reserve).then(restart).then(finish(1))
    .then(checkThat(s.phase == "closed" and s.issued == Set()))
  run retestTest = init.then(reserve).then(abort).then(reissue(false, 2))
    .then(reissue(true, 1)).then(checkThat(s.attempt == 1 and s.phase == "closed"))
    .then(reissue(true, 2)).then(reserve).then(finish(1))
    .then(checkThat(s.phase == "pending" and s.issued == Set()))
    .then(finish(2)).then(submit(false)).then(checkThat(s.phase == "active"))
    .then(submit(true)).then(checkThat(s.phase == "submitted" and safety))
}
