// Obligation (fulfillment_core): a cancellation race cannot invent a completed
// cancellation or erase a delivery or a failure fact.
//
// Rule in code: FulfillmentCore transition/3 with phase/2. Commerce :cancel only
// moves :requested | :accepted | :in_transit to :cancel_requested; only dispatch
// :cancel_confirmed from :cancel_requested reaches :cancelled; dispatch may still
// deliver from :cancel_requested (delivery wins the race), and its :failed moves
// :accepted | :in_transit | :cancel_requested to :failed; phase/2 refuses every
// event once :rejected | :cancelled | :delivered | :failed. `started` is
// transport_started, set only by :in_transit. Abstracted: versions, idempotency
// and actor authentication (the host's) are dropped, and so are the transport
// and proof refs: accept and reject here do not read whether a transport ref is
// set (no_transport_ref/1), nor do transit and failTransport (has_transport_ref/1).
//
// Form: every action is one all { … } of guard conjuncts and one assignment
// to each var, with no helper action: the form formal/sameness/shape.py's
// reachable reading (`--method reachable`) takes. failTransport is dispatch's
// :failed (Quint reserves `fail`). The control (GUARDED = false) replaces
// cancel's guard, its two fence conjuncts (the phase is not terminal, and it is
// requested, accepted or in_transit), with `phase != "cancel_requested"`.
module fulfillment_core_spec {
  const GUARDED: bool
  val TERMINAL = Set("rejected", "cancelled", "delivered", "failed")
  var phase: str
  var started: bool
  var confirmed: bool       // ghost: dispatch confirmed the cancellation
  var everDelivered: bool   // ghost: a delivery was admitted
  var cancelAsked: bool     // ghost: commerce requested cancellation
  var everFailed: bool      // ghost: a transport failure was admitted

  action init = all {
    phase' = "requested", started' = false, confirmed' = false, everDelivered' = false,
    cancelAsked' = false, everFailed' = false,
  }
  def allowed(from) = not(phase.in(TERMINAL)) and phase.in(from)

  action accept = all { allowed(Set("requested", "cancel_requested")),
    phase' = if (phase == "cancel_requested") phase else "accepted", started' = started,
    confirmed' = confirmed, everDelivered' = everDelivered, cancelAsked' = cancelAsked, everFailed' = everFailed }
  action reject = all { allowed(Set("requested", "cancel_requested")), phase' = "rejected",
    started' = started, confirmed' = confirmed, everDelivered' = everDelivered, cancelAsked' = cancelAsked,
    everFailed' = everFailed }
  action transit = all { allowed(Set("accepted", "cancel_requested")),
    phase' = if (phase == "cancel_requested") phase else "in_transit", started' = true,
    confirmed' = confirmed, everDelivered' = everDelivered, cancelAsked' = cancelAsked, everFailed' = everFailed }
  action deliver = all { allowed(Set("in_transit", "cancel_requested")), started,
    phase' = "delivered", started' = started, confirmed' = confirmed, everDelivered' = true, cancelAsked' = cancelAsked,
    everFailed' = everFailed }
  action cancel = all {
    if (GUARDED) allowed(Set("requested", "accepted", "in_transit"))
    else phase != "cancel_requested",
    phase' = "cancel_requested", started' = started, confirmed' = confirmed,
    everDelivered' = everDelivered, cancelAsked' = true, everFailed' = everFailed,
  }
  action confirmCancel = all { allowed(Set("cancel_requested")), phase' = "cancelled",
    started' = started, confirmed' = true, everDelivered' = everDelivered, cancelAsked' = cancelAsked,
    everFailed' = everFailed }
  action failTransport = all { allowed(Set("accepted", "in_transit", "cancel_requested")),
    phase' = "failed", started' = started, confirmed' = confirmed, everDelivered' = everDelivered,
    cancelAsked' = cancelAsked, everFailed' = true }
  action stutter = all { phase' = phase, started' = started, confirmed' = confirmed,
    everDelivered' = everDelivered, cancelAsked' = cancelAsked, everFailed' = everFailed }
  action step = any { accept, reject, transit, deliver, cancel, confirmCancel, failTransport, stutter }

  val obligation = all {
    phase == "cancelled" implies confirmed,
    everDelivered implies phase == "delivered",
    everFailed implies phase == "failed",
  }
  // Reachable race: commerce asked to cancel, then dispatch delivered anyway.
  val obligationWitness = not(cancelAsked and everDelivered)
  // Reachable race: commerce asked to cancel, then dispatch reported a transport
  // failure, as :failed admits from :cancel_requested.
  val failureWitness = not(cancelAsked and everFailed)
}
module fulfillment_core { import fulfillment_core_spec(GUARDED = true).* }
module fulfillment_core_control { import fulfillment_core_spec(GUARDED = false).* }
