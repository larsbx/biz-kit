// Obligation (dispatch_core): cancellation cannot fabricate or erase
// confirmed physical transport facts.
//
// Rule in code: DispatchCore.LastMile.transition/3. Commerce :cancel only sets
// cancel_requested?; dispatch :cancel_confirmed is admitted only in phases
// :awaiting_ready and :ready_for_pickup, i.e. before a pickup is recorded.
// pickup_ref and delivery_proof_ref are never cleared, and :delivered and
// :cancelled are terminal. Abstracted: refs are booleans; idempotency,
// versions and producer authentication are the host's (see apply/4). Not
// modelled: the exception phase (:exception, :resolved) and the held? flag
// (:uncertain).
//
// Form: every action is one all { … } of guard conjuncts and one assignment
// to each var, with no helper action: the form formal/sameness/shape.py's
// reachable reading (`--method reachable`) takes. The control
// (GUARDED = false) replaces confirmCancel's phase check, the one fence
// conjunct, with `open`.
module dispatch_core_spec {
  const GUARDED: bool
  var phase: str
  var cancelRequested: bool
  var pickupRef: bool
  var proofRef: bool
  var pickedUp: bool   // ghost: a dispatch :picked_up was admitted
  var delivered: bool  // ghost: a dispatch :delivered was admitted

  action init = all {
    phase' = "awaiting_ready", cancelRequested' = false, pickupRef' = false,
    proofRef' = false, pickedUp' = false, delivered' = false,
  }
  def open = not(phase.in(Set("delivered", "cancelled")))

  action ready = all { phase == "awaiting_ready", phase' = "ready_for_pickup",
    cancelRequested' = cancelRequested, pickupRef' = pickupRef, proofRef' = proofRef,
    pickedUp' = pickedUp, delivered' = delivered }
  action pickUp = all { phase == "ready_for_pickup", phase' = "in_transit", pickupRef' = true,
    pickedUp' = true, cancelRequested' = cancelRequested, proofRef' = proofRef, delivered' = delivered }
  action deliver = all { phase == "in_transit", phase' = "delivered", proofRef' = true,
    delivered' = true, cancelRequested' = cancelRequested, pickupRef' = pickupRef, pickedUp' = pickedUp }
  action cancel = all { open, not(cancelRequested), cancelRequested' = true, phase' = phase,
    pickupRef' = pickupRef, proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered }
  action confirmCancel = all {
    cancelRequested,
    if (GUARDED) phase.in(Set("awaiting_ready", "ready_for_pickup")) else open,
    phase' = "cancelled", cancelRequested' = cancelRequested, pickupRef' = pickupRef,
    proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered,
  }
  action stutter = all { phase' = phase, cancelRequested' = cancelRequested, pickupRef' = pickupRef,
    proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered }
  action step = any { ready, pickUp, deliver, cancel, confirmCancel, stutter }

  // No erasure: a pickup or delivery that happened stays recorded and is never
  // overwritten by a cancellation. No fabrication: refs exist only if it happened.
  val obligation = all {
    pickedUp iff pickupRef, delivered iff proofRef,
    phase == "cancelled" implies not(pickedUp),
    delivered implies phase == "delivered",
  }
  val obligationWitness = not(cancelRequested and pickedUp)
}
module dispatch_core { import dispatch_core_spec(GUARDED = true).* }
module dispatch_core_control { import dispatch_core_spec(GUARDED = false).* }
