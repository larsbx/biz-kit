// One prepared order and one planned trip. The host and SQL stages can
// disagree between an append and a poll. A lost reply is not a rollback.
// This is the pre-custody kitchen fence. The separate delivery_candidate
// retains its physical-evidence semantics for cancellation requests.
module restaurant_handoff_spec {
  const LATE: bool
  const REPEAT: bool

  type Snapshot = {host: str, sql: str, key: int, accepts: int, pickups: int,
                   dropoffs: int, cancels: int, reply: str}
  var s: Snapshot

  action init = s' = {host: "ready", sql: "planned", key: 1, accepts: 0,
                      pickups: 0, dropoffs: 0, cancels: 0, reply: "none"}
  action restart = s' = s.with("reply", "none")
  action cancel = if (s.host == "ready")
    s' = { ...s, host: "cancelled", cancels: s.cancels + 1, reply: "ok" }
    else s' = s.with("reply", "refused")
  action accept = if (s.host == "ready" and s.sql == "planned")
    s' = { ...s, host: "accepted", accepts: s.accepts + 1, reply: "ok" }
    else s' = s.with("reply", "refused")
  action poll = {
    val target = if (s.host == "cancelled") "cancelled"
      else if (s.host == "accepted") "active"
      else if (s.host == "delivered") "completed"
      else s.sql
    s' = s.with("sql", target)
  }

  // key stands for the exact scoped trip and verified phase proof.
  action pickup(key, lost) =
    if (key == s.key and ((s.host == "accepted" and s.sql == "active")
          or (LATE and s.host == "cancelled") or (REPEAT and s.host == "moving")))
      s' = { ...s, host: "moving", pickups: s.pickups + 1, reply: if (lost) "lost" else "ok" }
    else s' = s.with("reply", if (key == s.key and s.pickups == 1) "duplicate" else "refused")
  action dropoff(key, lost) =
    if (key == s.key and s.host == "moving" and s.sql == "active")
      s' = { ...s, host: "delivered", dropoffs: s.dropoffs + 1, reply: if (lost) "lost" else "ok" }
    else s' = s.with("reply", if (key == s.key and s.dropoffs == 1) "duplicate" else "refused")
  action step = {
    nondet key = Set(1, 2).oneOf()
    nondet lost = Set(true, false).oneOf()
    any { restart, cancel, accept, poll, pickup(key, lost), dropoff(key, lost) }
  }
  val safety = all {
    s.key == 1,
    s.cancels == (if (s.host == "cancelled") 1 else 0),
    s.accepts == (if (s.host.in(Set("accepted", "moving", "delivered"))) 1 else 0),
    s.pickups == (if (s.host.in(Set("moving", "delivered"))) 1 else 0),
    s.dropoffs == (if (s.host == "delivered") 1 else 0),
    s.host == "ready" implies s.sql == "planned",
    s.host == "cancelled" implies s.sql.in(Set("planned", "cancelled")),
    s.host == "accepted" implies s.sql.in(Set("planned", "active")),
    s.host == "moving" implies s.sql == "active",
    s.host == "delivered" implies s.sql.in(Set("active", "completed")),
  }
}
module eatsbot_restaurant_handoff {
  import restaurant_handoff_spec(LATE = false, REPEAT = false).*

  run delayedTest = init.then(cancel).then(restart).then(pickup(1, false))
    .then(all { assert(s.reply == "refused" and s.sql == "planned" and safety), restart })
    .then(poll).then(pickup(1, false)).then(poll)
    .then(all { assert(s.reply == "refused" and s.sql == "cancelled" and s.pickups == 0 and safety), restart })

  run interruptedTest = init.then(accept).then(poll).then(dropoff(1, false))
    .then(all { assert(s.reply == "refused" and safety), restart }).then(poll)
    .then(pickup(1, true)).then(all { assert(s.reply == "lost" and s.pickups == 1), restart })
    .then(poll).then(pickup(1, false)).then(pickup(1, false))
    .then(all { assert(s.reply == "duplicate" and safety), dropoff(1, true) })
    .then(all { assert(s.reply == "lost" and s.sql == "active" and s.dropoffs == 1), restart })
    .then(poll).then(dropoff(1, false)).then(dropoff(1, false))
    .then(all { assert(s.reply == "duplicate" and s.sql == "completed" and safety), restart })

  run wrongTripTest = init.then(accept).then(poll).then(pickup(2, false))
    .then(all { assert(s.reply == "refused" and s.pickups == 0), pickup(1, false) })
    .then(dropoff(2, false)).then(all { assert(s.reply == "refused" and s.dropoffs == 0 and safety), restart })

  run custodyFenceTest = init.then(accept).then(cancel).then(poll)
    .then(all { assert(s.reply == "refused" and s.sql == "active" and safety), restart })
}
module eatsbot_late_pickup_bug { import restaurant_handoff_spec(LATE = true, REPEAT = false).* }
module eatsbot_repeat_pickup_bug { import restaurant_handoff_spec(LATE = false, REPEAT = true).* }
