// Candidate only; not registered or typechecked.
module assistant_scope_spec {
  const GUARDED: bool
  type Scope = { workspace: int, chapter: int, tenant: int, project: int }
  type Proposal = { task: int, command: int, text: int }
  type Receipt = { id: int, epoch: int, scope: Scope, proposal: Proposal }
  type Handoff = { scope: Scope, proposal: Proposal }
  val a = { workspace: 0, chapter: 0, tenant: 0, project: 0 }
  val b = { workspace: 1, chapter: 0, tenant: 0, project: 1 }
  val remapped = { workspace: 0, chapter: 0, tenant: 0, project: 1 }
  val p = { task: 0, command: 0, text: 0 }
  val proposals = Set(p, { task: 1, command: 0, text: 0 },
    { task: 0, command: 1, text: 0 }, { task: 0, command: 0, text: 1 })
  val scopes = Set(a, b, remapped)
  val dummy = { id: 0, epoch: 0, scope: a, proposal: p }
  var selected: Scope
  var epoch: int
  var pending: bool
  var requested: Scope
  var requestEpoch: int
  var ready: bool
  var receipt: Receipt
  var fresh: bool
  var effects: Set[Handoff]
  var signed: bool
  var submitted: bool
  var violation: bool
  action init = all {
    selected' = a, epoch' = 0, pending' = false, requested' = a,
    requestEpoch' = 0, ready' = false, receipt' = dummy, fresh' = false,
    effects' = Set(), signed' = false, submitted' = false, violation' = false
  }
  action switchScope = {
    nondet next = scopes.oneOf()
    all {
      epoch < 8, next != selected, selected' = next, epoch' = epoch + 1,
      pending' = false, ready' = false, fresh' = false,
      requested' = requested, requestEpoch' = requestEpoch, receipt' = receipt,
      effects' = effects, signed' = signed, submitted' = submitted, violation' = violation
    }
  }
  action begin = all {
    epoch < 8, selected' = selected, epoch' = epoch + 1, pending' = true,
    requested' = selected, requestEpoch' = epoch + 1,
    ready' = false, receipt' = receipt, fresh' = true,
    effects' = effects, signed' = signed, submitted' = submitted, violation' = violation
  }
  action complete = {
    nondet responseEpoch = Set(0, 1, 2, 3, 4, 5, 6, 7, 8).oneOf()
    nondet responseScope = scopes.oneOf()
    val matches = pending and responseEpoch == requestEpoch and responseEpoch == epoch
    val accepts = matches and fresh and responseScope == requested and responseScope == selected
    all {
      selected' = selected, epoch' = epoch,
      requested' = requested, requestEpoch' = requestEpoch,
      pending' = if (matches) false else pending,
      ready' = if (matches) accepts else ready,
      receipt' = if (accepts) { id: responseEpoch, epoch: responseEpoch, scope: responseScope, proposal: p } else receipt,
      fresh' = if (matches) accepts else fresh,
      effects' = effects, signed' = signed, submitted' = submitted, violation' = violation
    }
  }
  action expire = all {
    selected' = selected, epoch' = epoch, requested' = requested,
    requestEpoch' = requestEpoch, pending' = pending, ready' = ready,
    receipt' = receipt, fresh' = false, effects' = effects,
    signed' = signed, submitted' = submitted, violation' = violation
  }
  action click = {
    nondet cid = Set(0, 1, 2, 3, 4, 5, 6, 7, 8).oneOf()
    nondet proposal = proposals.oneOf()
    val exact = fresh and cid == receipt.id and receipt.epoch == epoch
      and receipt.scope == selected and proposal == receipt.proposal
    val accepts = ready and (not(GUARDED) or exact)
    val output = { scope: receipt.scope, proposal: proposal }
    all {
      selected' = selected, epoch' = epoch, requested' = requested,
      requestEpoch' = requestEpoch, pending' = pending, receipt' = receipt,
      ready' = if (accepts) false else ready, fresh' = fresh,
      effects' = if (accepts) effects.union(Set(output)) else effects,
      signed' = signed, submitted' = submitted,
      violation' = violation or (accepts and not(exact))
    }
  }
  action step = any { switchScope, begin, complete, expire, click }
  val safety = not(violation) and not(signed) and not(submitted)
  val readyScope = not(ready) or (receipt.scope == selected and receipt.epoch == epoch)
  val witness = effects == Set()
}
module assistant_scope { import assistant_scope_spec(GUARDED = true).* }
module assistant_scope_control { import assistant_scope_spec(GUARDED = false).* }
