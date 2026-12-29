// dispatch_core.assignments: "Within a tenant an operator, a vehicle and a
// trailer are each on at most one ACTIVE assignment; only a dispatcher the
// tenant was granted plans or moves its assignments, and only declared
// governance grants one; each assignment moves only PLANNED to ACTIVE to
// COMPLETED, or to CANCELLED from either, once per version."
//
// Rules modelled (docs/architecture/2026-12-22-dispatch-assignments-specification.md):
//   D1 grant      only declared governance grants a dispatcher key, once per
//                 tenant and key id
//   D2 authority  only a key granted for the tenant, with the public key it was
//                 granted with, plans or moves that tenant's assignments
//   D3 identity   an assignment id is planned once per tenant
//   D4 moves      the only moves are activate, complete and cancel, each from
//                 the statuses it allows, at the expected version
//   D5 exclusive  activation needs its operator, vehicle and trailer free: none
//                 on another ACTIVE assignment of the tenant
//   D6 release    completing or cancelling frees what the assignment held
//   D7 apart      kinds and tenants do not mix: vehicle "x" is not operator "x"
// Tested by: apps/dispatch_core/test/admission_test.exs (contract), and linked by
// apps/dispatch_core/test/dispatch_core/formal/assignments_replay_test.exs,
// which drives DispatchCore.Admission through this model's committed traces.
// Abstracted: one chapter, one dispatcher key, two tenants with two assignments
// each. `load_id` is carried, never read, so it is left out. Whether anything is
// busy is read from the assignments: the index the code keeps is its own business.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module dispatch_core_assignments_spec {
  const GUARDED: bool

  type Row = { status: str, version: int, operator: str, vehicle: str, trailer: str }

  val Tenants = Set("t1", "t2")
  val Ids = Set("a1", "a2")
  val Moves = Set("activate", "complete", "cancel")
  // Signers: "gov" declared governance, "disp" the dispatcher with the key that is
  // granted, "impostor" the same key id with another public key.
  // Each fault spoils one thing of a request that is otherwise in order.
  val Faults = Set("grant_undeclared", "grant_impostor", "plan_governance", "plan_impostor",
                   "move_governance", "move_impostor", "move_stale", "move_unknown_action")

  var granted: Set[str]            // the tenants that were granted the dispatcher's key
  var rows: str -> str -> Row      // each tenant's assignments; status "NONE" before it is planned
  var label: str                   // link label: the behaviour the last step exercised

  pure val Unplanned: Row = { status: "NONE", version: 0, operator: "none", vehicle: "none", trailer: "none" }

  // The kinds two assignments share, never one's operator with the other's vehicle.
  pure def share(a: Row, b: Row): bool = or {
    a.operator == b.operator,
    a.vehicle != "none" and a.vehicle == b.vehicle,
    a.trailer != "none" and a.trailer == b.trailer,
  }

  pure def ids(r: Row): Set[str] = Set(r.operator, r.vehicle, r.trailer).exclude(Set("none"))

  def row(t: str, a: str): Row = rows.get(t).get(a)
  def onActive(t: str, a: str, held: Row => bool): bool =
    Ids.exists(b => b != a and row(t, b).status == "ACTIVE" and held(row(t, b)))

  // D2. The control admits anyone.
  def dispatches(s: str, t: str): bool = not(GUARDED) or (s == "disp" and granted.contains(t))

  action init = all {
    granted' = Set(),
    rows' = Tenants.mapBy(_ => Ids.mapBy(_ => Unplanned)),
    label' = "init",
  }
  action become(g: Set[str], rs: str -> str -> Row, l: str): bool = all { granted' = g, rows' = rs, label' = l }

  // D1: what a grant for `t` signed by `s` comes to.
  def granting(s: str, t: str): str =
    if (s != "gov") "grant_undeclared" else if (granted.contains(t)) "grant_again" else "grant"

  // D2, D3.
  def planning(s: str, t: str, a: str): str =
    if (not(dispatches(s, t))) "plan_forbidden" else if (row(t, a).status != "NONE") "plan_exists" else "plan"

  // D5. The label says why it was refused, or what an admission shows.
  def activation(t: str, a: str): str = {
    val me = row(t, a)
    if (GUARDED and onActive(t, a, b => b.operator == me.operator)) "activate_operator_busy"
    else if (GUARDED and me.vehicle != "none" and onActive(t, a, b => b.vehicle == me.vehicle)) "activate_vehicle_busy"
    else if (GUARDED and me.trailer != "none" and onActive(t, a, b => b.trailer == me.trailer)) "activate_trailer_busy"
    else if (Ids.exists(b => row(t, b).status == "COMPLETED" and share(row(t, b), me))) "activate_after_complete"
    else if (Ids.exists(b => b != a and row(t, b).status == "CANCELLED" and row(t, b).version == 2 and share(row(t, b), me))) "activate_after_cancel"
    else if (onActive(t, a, b => ids(b).intersect(ids(me)) != Set())) "activate_other_kind"
    else if (Tenants.exists(u => u != t and Ids.exists(b => row(u, b).status == "ACTIVE" and share(row(u, b), me)))) "activate_other_tenant"
    else "activate"
  }

  // D2, D4.
  def moving(s: str, t: str, a: str, m: str, n: int): str = {
    val me = row(t, a)
    val leaves = if (m == "activate") Set("PLANNED") else if (m == "complete") Set("ACTIVE") else Set("PLANNED", "ACTIVE")
    if (not(dispatches(s, t))) "move_forbidden"
    else if (not(Moves.contains(m))) "move_unknown_action"
    else if (me.status == "NONE") "move_unknown_assignment"
    else if (me.version != n) "move_stale"
    else if (not(leaves.contains(me.status))) "move_illegal"
    else if (m == "activate") activation(t, a)
    else if (m == "complete") "complete"
    else if (me.status == "ACTIVE") "cancel_active" else "cancel_planned"
  }
  val Admitted = Set("grant", "plan", "activate", "activate_after_complete", "activate_after_cancel",
                     "activate_other_kind", "activate_other_tenant", "complete", "cancel_planned", "cancel_active")

  // D4, D6: nothing but the status and version changes, so what it held is free.
  def moved(t: str, a: str, m: str): str -> str -> Row = {
    val reached = if (m == "activate") "ACTIVE" else if (m == "complete") "COMPLETED" else "CANCELLED"
    rows.set(t, rows.get(t).set(a, { ...row(t, a), status: reached, version: row(t, a).version + 1 }))
  }
  def planned(t: str, a: str, o: str, v: str, r: str): str -> str -> Row =
    rows.set(t, rows.get(t).set(a, { status: "PLANNED", version: 0, operator: o, vehicle: v, trailer: r }))

  // Requests in order: governance grants, and the dispatcher plans, and moves at the version it reads.
  action grant(t: str): bool = {
    val outcome = granting("gov", t)
    become(if (outcome == "grant") granted.union(Set(t)) else granted, rows, outcome)
  }
  action plan(t: str, a: str, o: str, v: str, r: str): bool = {
    val outcome = planning("disp", t, a)
    become(granted, if (outcome == "plan") planned(t, a, o, v, r) else rows, outcome)
  }
  action move(t: str, a: str, m: str): bool = {
    val outcome = moving("disp", t, a, m, row(t, a).version)
    become(granted, if (Admitted.contains(outcome)) moved(t, a, m) else rows, outcome)
  }

  // The same request with one fault. Its label is the fault if the request was
  // admitted without it, else "fault_moot": coverage counts faults that matter.
  action fault(f: str, t: str, a: str, m: str): bool = {
    val at = row(t, a).version
    val grants = f.in(Set("grant_undeclared", "grant_impostor"))
    val plans = f.in(Set("plan_governance", "plan_impostor"))
    val signer = if (f.in(Set("plan_governance", "move_governance"))) "gov"
                 else if (f.in(Set("grant_impostor", "plan_impostor", "move_impostor"))) "impostor" else "disp"
    val sound = if (grants) granting("gov", t) else if (plans) planning("disp", t, a) else moving("disp", t, a, m, at)
    val outcome = if (grants) granting(signer, t) else if (plans) planning(signer, t, a)
                  else moving(signer, t, a, if (f == "move_unknown_action") "reopen" else m,
                              if (f != "move_stale") at else if (at == 0) 1 else at - 1)
    val label_ = if (Admitted.contains(sound)) f else "fault_moot"
    if (not(Admitted.contains(outcome))) become(granted, rows, label_)
    else if (plans) become(granted, planned(t, a, "x", "none", "none"), label_)
    else become(granted, moved(t, a, m), label_)
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet t = Tenants.oneOf()
    nondet a = Ids.oneOf()
    nondet o = Set("x", "y").oneOf()
    nondet v = Set("none", "x").oneOf()
    nondet r = Set("none", "x").oneOf()
    nondet m = Moves.oneOf()
    nondet f = Faults.oneOf()
    any { grant(t), plan(t, a, o, v, r), move(t, a, m), fault(f, t, a, m) }
  }

  // D5.
  def exclusive(t: str): bool = Ids.forall(a => row(t, a).status == "ACTIVE" implies
    not(onActive(t, a, b => share(b, row(t, a)))))
  // D2: nothing is planned for a tenant that was granted no dispatcher.
  def authorized(t: str): bool = not(granted.contains(t)) implies Ids.forall(a => row(t, a).status == "NONE")
  // D4: the version counts the moves the status took.
  def counted(r: Row): bool = or {
    r.status.in(Set("NONE", "PLANNED")) and r.version == 0,
    r.status == "ACTIVE" and r.version == 1,
    r.status == "COMPLETED" and r.version == 2,
    r.status == "CANCELLED" and r.version.in(Set(1, 2)),
  }

  val obligation = Tenants.forall(t => all {
    exclusive(t), authorized(t), Ids.forall(a => counted(row(t, a))),
  })
  // A state worth reaching: what one assignment completed with is ACTIVE on another.
  val obligationWitness = Tenants.forall(t => Ids.forall(a => Ids.forall(b =>
    not(row(t, a).status == "COMPLETED" and row(t, b).status == "ACTIVE" and share(row(t, a), row(t, b))))))
}
module dispatch_core_assignments { import dispatch_core_assignments_spec(GUARDED = true).* }
module dispatch_core_assignments_control { import dispatch_core_assignments_spec(GUARDED = false).* }
