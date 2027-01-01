import BizKitVectors

/-!
# BizKitDispatchCoreLastMile — the last-mile obligation, unbounded

* `M` transliterates Quint `dispatch_core_spec` (formal/quint/obligations/dispatch_core.qnt),
  every var included, the ghosts `pickedUp` and `delivered` too; `guarded` is `GUARDED`.
  `reachable_obligation`: every state the fenced model reaches satisfies Quint's `obligation`,
  after histories of any length.
* `P` is `DispatchCore.LastMile.apply/4` with `transition/3`
  (apps/dispatch_core/lib/dispatch_core/last_mile.ex), written the way the code is, its verdicts
  the code's atoms: the envelope's checks in the code's order, then the clause the op has, then
  the refusals no clause admits. Refs are of any type `R`; `none` stands for a value
  `reference/1` refuses. An event says of its merchant, its id and its version only what the
  checks read: the state's merchant or not, a reference or not, the state's version or not; a
  `resend` is the last admitted event again. `P`'s step does not go through `sproj` or `eproj`
  (F2 plan D3).
* `sproj` reads `P`'s state as `M`'s: `exception` is `in_transit`; `held?` and the exception ref
  are dropped; a ref is its presence; each ghost is whether `seen` holds an admitted
  `:picked_up` or `:delivered`. `eproj` names the `M` action an op is. `step_proj`: every `P`
  step either leaves the projection as it was or is the `M` step `eproj` names, in both modes.
  With `init_proj`, `BizKitVectors.Refinement.reachable_proj` (D5) gives `reachable_proj`: every
  state `P` reaches in a mode projects to one `M` reaches in that mode. Only the fenced mode, the
  code's, keeps the obligation, so the bridge (`reachable_last_mile`) is stated for it; the
  unfenced `M` breaks it (`Instances.control_violates`). `reachable_seen` states what the bridge
  says on `P`'s own fields, `sproj` unfolded: a pickup or proof ref is set exactly when `seen`
  holds its admitted event, a cancelled delivery admitted no `:picked_up`, and an admitted
  `:delivered` leaves the phase `delivered`.

`Instances` proves, at Quint's instance, that the fenced model reaches the witness and that the
control breaks the obligation, each by an action sequence checked by `decide`. `M.fence` lists
the guard conjunct only the fenced model has (`step_fence`). `Pins` pins `M.step` and `M`'s
predicates at every state of Quint's instance, the predicates against Quint's own values, and
`P.step`, by `decide`; restates every theorem the registry's lean block names; and pins whole,
by `rfl`, the definitions those statements read (`Init`, `Reachable`, `sproj`). No `sorry`, no
`native_decide`.
-/

set_option linter.unusedSectionVars false

namespace BizKitDispatchCoreLastMile

/-! ## M, Quint's model -/

namespace M

/-- Quint's vars, in its order: the phase, the cancel request, the two refs as booleans, and the
ghosts that record an admitted `:picked_up` and `:delivered`. -/
structure State where
  phase : String
  cancelRequested : Bool
  pickupRef : Bool
  proofRef : Bool
  pickedUp : Bool
  delivered : Bool
  deriving DecidableEq, Repr

/-- The actions of Quint's `step`. -/
inductive Action where
  | ready
  | pickUp
  | deliver
  | cancel
  | confirmCancel
  | stutter
  deriving DecidableEq, Repr

/-- Quint `init`, its one initial state:
```quint
action init = all {
  phase' = "awaiting_ready", cancelRequested' = false, pickupRef' = false,
  proofRef' = false, pickedUp' = false, delivered' = false,
}
``` -/
def initial : State := ⟨"awaiting_ready", false, false, false, false, false⟩

def Init (σ : State) : Prop := σ = initial

instance (σ : State) : Decidable (Init σ) := by unfold Init; infer_instance

/-- Quint `def open`:
```quint
def open = not(phase.in(Set("delivered", "cancelled")))
``` -/
def Open (σ : State) : Prop := ¬(σ.phase = "delivered" ∨ σ.phase = "cancelled")

instance (σ : State) : Decidable (Open σ) := by unfold Open; infer_instance

/-- `confirmCancel`'s fenced phase check: before a pickup. -/
def BeforePickup (σ : State) : Prop := σ.phase = "awaiting_ready" ∨ σ.phase = "ready_for_pickup"

instance (σ : State) : Decidable (BeforePickup σ) := by unfold BeforePickup; infer_instance

/-- One Quint action of `step`, `none` when its guard is false; `guarded` is `GUARDED`:
```quint
action ready = all { phase == "awaiting_ready", phase' = "ready_for_pickup",
  cancelRequested' = cancelRequested, pickupRef' = pickupRef, proofRef' = proofRef,
  pickedUp' = pickedUp, delivered' = delivered }
```
```quint
action pickUp = all { phase == "ready_for_pickup", phase' = "in_transit", pickupRef' = true,
  pickedUp' = true, cancelRequested' = cancelRequested, proofRef' = proofRef, delivered' = delivered }
```
```quint
action deliver = all { phase == "in_transit", phase' = "delivered", proofRef' = true,
  delivered' = true, cancelRequested' = cancelRequested, pickupRef' = pickupRef, pickedUp' = pickedUp }
```
```quint
action cancel = all { open, not(cancelRequested), cancelRequested' = true, phase' = phase,
  pickupRef' = pickupRef, proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered }
```
```quint
action confirmCancel = all {
  cancelRequested,
  if (GUARDED) phase.in(Set("awaiting_ready", "ready_for_pickup")) else open,
  phase' = "cancelled", cancelRequested' = cancelRequested, pickupRef' = pickupRef,
  proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered,
}
```
```quint
action stutter = all { phase' = phase, cancelRequested' = cancelRequested, pickupRef' = pickupRef,
  proofRef' = proofRef, pickedUp' = pickedUp, delivered' = delivered }
``` -/
def step (guarded : Bool) (σ : State) : Action → Option State
  | .ready => if σ.phase = "awaiting_ready" then some { σ with phase := "ready_for_pickup" } else none
  | .pickUp =>
    if σ.phase = "ready_for_pickup" then
      some { σ with phase := "in_transit", pickupRef := true, pickedUp := true }
    else none
  | .deliver =>
    if σ.phase = "in_transit" then
      some { σ with phase := "delivered", proofRef := true, delivered := true }
    else none
  | .cancel => if Open σ ∧ σ.cancelRequested = false then some { σ with cancelRequested := true } else none
  | .confirmCancel =>
    if σ.cancelRequested = true ∧ (if guarded then BeforePickup σ else Open σ) then
      some { σ with phase := "cancelled" }
    else none
  | .stutter => some σ

/-- Quint `val obligation`:
```quint
val obligation = all {
  pickedUp iff pickupRef, delivered iff proofRef,
  phase == "cancelled" implies not(pickedUp),
  delivered implies phase == "delivered",
}
``` -/
def Obligation (σ : State) : Prop :=
  (σ.pickedUp = true ↔ σ.pickupRef = true) ∧ (σ.delivered = true ↔ σ.proofRef = true) ∧
    (σ.phase = "cancelled" → σ.pickedUp = false) ∧ (σ.delivered = true → σ.phase = "delivered")

instance (σ : State) : Decidable (Obligation σ) := by unfold Obligation; infer_instance

/-- Quint `val obligationWitness`, which the witness check finds where it is false: a cancel
requested after a pickup.
```quint
val obligationWitness = not(cancelRequested and pickedUp)
``` -/
def Witness (σ : State) : Prop := ¬(σ.cancelRequested = true ∧ σ.pickedUp = true)

instance (σ : State) : Decidable (Witness σ) := by unfold Witness; infer_instance

/-- The states the model reaches in a mode: `BizKitVectors.Refinement.Reachable` of `Init` and
`step`. -/
abbrev Reachable (guarded : Bool) : State → Prop :=
  BizKitVectors.Refinement.Reachable Init (step guarded)

/-- The obligation, strengthened to be inductive: a pickup has happened only in transit or
delivered, so never before one. -/
def Inv (σ : State) : Prop :=
  Obligation σ ∧ (σ.pickedUp = true → σ.phase = "in_transit" ∨ σ.phase = "delivered")

instance (σ : State) : Decidable (Inv σ) := by unfold Inv; infer_instance

theorem init_inv {σ : State} (h : Init σ) : Inv σ := by
  subst h; decide

theorem step_inv {σ σ' : State} {a : Action} (h : Inv σ) (hs : step true σ a = some σ') : Inv σ' := by
  obtain ⟨⟨hp, hd, hc, hdp⟩, hpu⟩ := h
  cases a
  case confirmCancel =>
    simp only [step, ite_true] at hs
    split at hs
    · rename_i hg
      cases hs
      rcases hg with ⟨_, hb | hb⟩ <;> refine ⟨⟨?_, ?_, ?_, ?_⟩, ?_⟩ <;> simp_all
    · cases hs
  all_goals
    simp only [step] at hs
    (try split at hs) <;> cases hs <;> refine ⟨⟨?_, ?_, ?_, ?_⟩, ?_⟩ <;> simp_all

/-- **M's obligation, unbounded**: every state the fenced model reaches satisfies Quint's
`obligation`, after histories of any length. -/
theorem reachable_obligation {σ : State} (h : Reachable true σ) : Obligation σ := by
  have : Inv σ := by
    induction h with
    | init hi => exact init_inv hi
    | step _ hs ih => exact step_inv ih hs
  exact this.1

/-- The state after a sequence of actions, `none` once one is disabled. -/
def run (g : Bool) : State → List Action → Option State
  | σ, [] => some σ
  | σ, a :: as => (step g σ a).bind (run g · as)

theorem reachable_run {g : Bool} {as : List Action} :
    ∀ {σ τ}, Reachable g σ → run g σ as = some τ → Reachable g τ := by
  induction as with
  | nil => intro σ τ h hr; cases hr; exact h
  | cons a as ih =>
    intro σ τ h hr
    simp only [run, Option.bind_eq_some_iff] at hr
    obtain ⟨σ', hs, hr⟩ := hr
    exact ih (.step h hs) hr

/-- A predicate some run from an initial state ends in holds of a reachable state. -/
theorem exists_run {g : Bool} {p : State → Prop} [DecidablePred p] (σ : State) (as : List Action)
    (hi : Init σ) (hp : (run g σ as).any (fun τ => decide (p τ)) = true) :
    ∃ τ, Reachable g τ ∧ p τ := by
  cases hr : run g σ as with
  | none => simp [hr] at hp
  | some τ => exact ⟨τ, reachable_run (.init hi) hr, by simpa [hr] using hp⟩

/-- The guard conjunct only the fenced model has, `confirmCancel`'s phase check, `true` of the
actions it does not guard. -/
def fence : List (State → Action → Bool) :=
  [fun σ a => match a with | .confirmCancel => decide (BeforePickup σ) | _ => true]

/-- How many fence conjuncts `M` has. `Pins` fixes it at 1; RegistryPins checks the mutant file's
guards against it once a conformance block names that file. -/
def fenceConjuncts : Nat := fence.length

/-- The fenced step is the control step restricted by exactly the fence conjunct. -/
theorem step_fence (σ : State) (a : Action) :
    step true σ a = if fence.all (· σ a) then step false σ a else none := by
  cases a <;> simp only [step, fence, List.all_cons, List.all_nil, Bool.and_true, ite_true] <;> try rfl
  by_cases hb : BeforePickup σ
  · have ho : Open σ := by
      unfold BeforePickup at hb; unfold Open; rcases hb with h | h <;> simp [h]
    simp [hb, ho]
  · simp [hb]

end M

/-! ## P, the code -/

namespace P

/-- LastMile's phases. -/
inductive Phase where
  | awaitingReady
  | readyForPickup
  | inTransit
  | exception
  | delivered
  | cancelled
  deriving DecidableEq, Repr

/-- `@terminal [:delivered, :cancelled]`. -/
def Phase.terminal : Phase → Bool
  | .delivered | .cancelled => true
  | _ => false

/-- The producers a clause names. -/
inductive Producer where
  | commerce
  | dispatch
  | observer
  deriving DecidableEq, Repr

/-- Every producer, in `Producer`'s order. -/
def producers : List Producer := [.commerce, .dispatch, .observer]

/-- An event's `op`, with the ref field its clause reads: `some r` a reference, `none` a value
`reference/1` refuses. -/
inductive Op (R : Type) where
  | ready
  | pickedUp (pickupRef : Option R)
  | exception (reasonRef : Option R)
  | resolved (resolutionRef : Option R)
  | delivered (deliveryProofRef : Option R)
  | cancel
  | cancelConfirmed
  | uncertain
  deriving DecidableEq, Repr

/-- An event `apply/4` is given. -/
inductive Event (R : Type) where
  /-- An event with a fresh id: `own`, of the state's merchant; `idOk`, its id is a reference;
  `current`, its expected version is the state's. -/
  | send (own idOk current : Bool) (p : Producer) (op : Op R)
  /-- The last admitted event again, under its id, from producer `p`, of the state's merchant
  (`own`) or not. With none admitted, there is nothing to resend: an event without an id. -/
  | resend (own : Bool) (p : Producer)
  /-- A map without `id` or `expected_version`. -/
  | malformed
  deriving DecidableEq, Repr

/-- `apply/4`'s outcomes: `:accepted` and `:duplicate`, then its error atoms. `:invalid_state` is
left out: `scope/2` gives it only for a state without `:merchant`, and `new/2` always sets one. -/
inductive Verdict where
  | accepted
  | duplicate
  | wrongMerchant
  | invalidReference
  | idempotencyConflict
  | staleLastMileVersion
  | terminalDelivery
  | requiresTransportResolution
  | invalidTransitionOrAuthority
  | invalidLastMileEvent
  deriving DecidableEq, Repr

/-- LastMile's state, merchant and delivery id aside: the admitted events are `seen`, newest
first, with their producers; the code's `version` is how many there are. -/
structure State (R : Type) where
  phase : Phase
  pickupRef : Option R
  deliveryProofRef : Option R
  exceptionRef : Option R
  cancelRequested : Bool
  held : Bool
  seen : List (Producer × Op R)
  deriving DecidableEq, Repr

variable {R : Type}

/-- `new/2`. -/
def initial : State R := ⟨.awaitingReady, none, none, none, false, false, []⟩

def Init (σ : State R) : Prop := σ = initial

/-- `with :ok <- reference(proof)`: the clause's successor at a reference. -/
def withRef (r : Option R) (k : R → State R) : Except Verdict (State R) :=
  match r with
  | some x => .ok (k x)
  | none => .error .invalidReference

/-- The last three clauses of `transition/3`, which refuse what no earlier clause admits. -/
def refusal (σ : State R) (p : Producer) (op : Op R) : Verdict :=
  if σ.phase.terminal then .terminalDelivery
  else match σ.phase, p, op with
    | .inTransit, .dispatch, .cancelConfirmed => .requiresTransportResolution
    | _, _, _ => .invalidTransitionOrAuthority

/-- `transition/3`. Its first eight clauses each match one op, so this takes the op first: its
clause's successor where the clause matches (phase, producer, flags) and `reference/1` admits
its ref, else `refusal`. `g` false is the unfenced code, whose `:cancel_confirmed` clause admits
every phase that is not terminal. -/
def transition (g : Bool) (σ : State R) (p : Producer) (op : Op R) : Except Verdict (State R) :=
  let no := Except.error (refusal σ p op)
  match op with
  | .ready =>
    if σ.phase = .awaitingReady ∧ p = .commerce then .ok { σ with phase := .readyForPickup } else no
  | .pickedUp r =>
    if σ.phase = .readyForPickup ∧ p = .dispatch then
      withRef r fun x => { σ with phase := .inTransit, pickupRef := some x }
    else no
  | .exception r =>
    if σ.phase = .inTransit ∧ p = .dispatch then
      withRef r fun x => { σ with phase := .exception, exceptionRef := some x }
    else no
  | .resolved r =>
    if σ.phase = .exception ∧ p = .dispatch then
      withRef r fun x => { σ with phase := .inTransit, exceptionRef := some x }
    else no
  | .delivered r =>
    if σ.phase = .inTransit ∧ p = .dispatch then
      withRef r fun x => { σ with phase := .delivered, deliveryProofRef := some x }
    else no
  | .cancel =>
    if σ.phase.terminal = false ∧ σ.cancelRequested = false ∧ p = .commerce then
      .ok { σ with cancelRequested := true }
    else no
  | .cancelConfirmed =>
    if σ.cancelRequested = true ∧ p = .dispatch ∧
        (if g then σ.phase = .awaitingReady ∨ σ.phase = .readyForPickup else σ.phase.terminal = false) then
      .ok { σ with phase := .cancelled }
    else no
  | .uncertain => if σ.phase.terminal = false ∧ p = .observer then .ok { σ with held := true } else no

/-- `apply/4`: an event without an id and expected version is refused first, then the merchant,
the id, `seen` and the version are checked in this order, then `transition/3`. A refusal or a
duplicate leaves the state as it was; an admitted event is stored in `seen`. -/
def step (g : Bool) (σ : State R) : Event R → Verdict × State R
  | .malformed => (.invalidLastMileEvent, σ)
  | .resend own p =>
    match σ.seen with
    | [] => (.invalidLastMileEvent, σ)
    | (q, _) :: _ =>
      if own = false then (.wrongMerchant, σ)
      else if p = q then (.duplicate, σ)
      else (.idempotencyConflict, σ)
  | .send own idOk current p op =>
    if own = false then (.wrongMerchant, σ)
    else if idOk = false then (.invalidReference, σ)
    else if current = false then (.staleLastMileVersion, σ)
    else match transition g σ p op with
      | .ok τ => (.accepted, { τ with seen := (p, op) :: σ.seen })
      | .error v => (v, σ)

/-- The states the code reaches in a mode, every event allowed: `BizKitVectors.Refinement.Reachable`
of `Init` and `step`. -/
abbrev Reachable (g : Bool) : State R → Prop :=
  BizKitVectors.Refinement.Reachable Init (fun σ e => some (step g σ e).2)

/-- An event that is not admitted leaves the state as it was. -/
theorem refused_stutters (g : Bool) (σ : State R) (e : Event R) (h : (step g σ e).1 ≠ .accepted) :
    (step g σ e).2 = σ := by
  cases e with
  | malformed => rfl
  | resend own p =>
    simp only [step]
    split
    · rfl
    · split
      · rfl
      · split <;> rfl
  | send own idOk current p op =>
    cases own <;> cases idOk <;> cases current <;> simp only [step, ite_true] at h ⊢ <;>
      try rfl
    cases ht : transition g σ p op <;> simp only [ht] at h ⊢
    · rfl
    · exact absurd rfl h

/-! ### The projection -/

/-- A phase as Quint names it: `exception` is `in_transit`. -/
def phaseName : Phase → String
  | .awaitingReady => "awaiting_ready"
  | .readyForPickup => "ready_for_pickup"
  | .inTransit | .exception => "in_transit"
  | .delivered => "delivered"
  | .cancelled => "cancelled"

/-- Whether an op is `:picked_up`. -/
def Op.isPickedUp : Op R → Bool
  | .pickedUp _ => true
  | _ => false

/-- Whether an op is `:delivered`. -/
def Op.isDelivered : Op R → Bool
  | .delivered _ => true
  | _ => false

/-- `M`'s state of `P`'s: `held?` and the exception ref are dropped, a ref is its presence, and
each ghost is whether `seen` holds an admitted `:picked_up` (`pickedUp`) or `:delivered`
(`delivered`), as Quint's ghosts record those admitted actions. The ghosts do not read the refs,
so the obligation's two `iff`s say of `P` that a ref is set exactly when its event was admitted
(`reachable_seen`). -/
def sproj (σ : State R) : M.State :=
  ⟨phaseName σ.phase, σ.cancelRequested, σ.pickupRef.isSome, σ.deliveryProofRef.isSome,
    σ.seen.any (·.2.isPickedUp), σ.seen.any (·.2.isDelivered)⟩

/-- The `M` action an op is; `:exception`, `:resolved` and `:uncertain` are none. -/
def Op.act : Op R → Option M.Action
  | .ready => some .ready
  | .pickedUp _ => some .pickUp
  | .delivered _ => some .deliver
  | .cancel => some .cancel
  | .cancelConfirmed => some .confirmCancel
  | .exception _ | .resolved _ | .uncertain => none

/-- The `M` action an event is: its op's, for an event with a fresh id; none for the rest. -/
def eproj : Event R → Option M.Action
  | .send _ _ _ _ op => op.act
  | .resend .. | .malformed => none

theorem init_proj {σ : State R} (h : Init σ) : M.Init (sproj σ) := by
  subst h; rfl

/-- An admitted op, with its event stored in `seen` as `step` stores it, either leaves the
projection as it was or is the `M` step its op names. -/
theorem transition_proj (g : Bool) (σ τ : State R) (p : Producer) (op : Op R)
    (h : transition g σ p op = .ok τ) :
    sproj { τ with seen := (p, op) :: σ.seen } = sproj σ ∨
      ∃ a, op.act = some a ∧
        M.step g (sproj σ) a = some (sproj { τ with seen := (p, op) :: σ.seen }) := by
  cases op with
  | ready =>
    simp only [transition] at h; split at h <;> cases h
    rename_i hc
    right; refine ⟨.ready, rfl, ?_⟩
    simp [M.step, sproj, phaseName, hc.1, Op.isPickedUp, Op.isDelivered]
  | pickedUp r =>
    simp only [transition] at h; split at h
    · rename_i hc; cases r <;> simp only [withRef] at h <;> cases h
      right; refine ⟨.pickUp, rfl, ?_⟩
      simp [M.step, sproj, phaseName, hc.1, Op.isPickedUp, Op.isDelivered]
    · cases h
  | exception r =>
    simp only [transition] at h; split at h
    · rename_i hc; cases r <;> simp only [withRef] at h <;> cases h
      left; simp [sproj, phaseName, hc.1, Op.isPickedUp, Op.isDelivered]
    · cases h
  | resolved r =>
    simp only [transition] at h; split at h
    · rename_i hc; cases r <;> simp only [withRef] at h <;> cases h
      left; simp [sproj, phaseName, hc.1, Op.isPickedUp, Op.isDelivered]
    · cases h
  | delivered r =>
    simp only [transition] at h; split at h
    · rename_i hc; cases r <;> simp only [withRef] at h <;> cases h
      right; refine ⟨.deliver, rfl, ?_⟩
      simp [M.step, sproj, phaseName, hc.1, Op.isPickedUp, Op.isDelivered]
    · cases h
  | cancel =>
    simp only [transition] at h; split at h <;> cases h
    rename_i hc
    right; refine ⟨.cancel, rfl, ?_⟩
    have ho : M.Open (sproj σ) := by
      unfold M.Open; simp only [sproj]
      cases hp : σ.phase <;> simp_all [Phase.terminal, phaseName]
    simp only [M.step]
    split
    · rfl
    · rename_i hn; exact absurd ⟨ho, by simp [sproj, hc.2.1]⟩ hn
  | cancelConfirmed =>
    right; refine ⟨.confirmCancel, rfl, ?_⟩
    cases g
    · simp only [transition, Bool.false_eq_true, ite_false] at h
      split at h <;> cases h
      rename_i hc
      have ho : M.Open (sproj σ) := by
        unfold M.Open; simp only [sproj]
        cases hp : σ.phase <;> simp_all [Phase.terminal, phaseName]
      simp only [M.step, Bool.false_eq_true, ite_false]
      split
      · rfl
      · rename_i hn; exact absurd ⟨by simp [sproj, hc.1], ho⟩ hn
    · simp only [transition, ite_true] at h
      split at h <;> cases h
      rename_i hc
      have hb : M.BeforePickup (sproj σ) := by
        unfold M.BeforePickup; simp only [sproj]
        rcases hc.2.2 with hp | hp <;> simp [hp, phaseName]
      simp only [M.step, ite_true]
      split
      · rfl
      · rename_i hn; exact absurd ⟨by simp [sproj, hc.1], hb⟩ hn
  | uncertain =>
    simp only [transition] at h; split at h <;> cases h
    left; rfl

/-- **Each step of the code is `M`'s step or a stutter**, read through `sproj`, in both modes:
either it leaves the projection as it was, or `eproj` names the `M` action that takes the
projection before it to the projection after it. -/
theorem step_proj (g : Bool) (σ : State R) (e : Event R) :
    sproj (step g σ e).2 = sproj σ ∨
      ∃ a, eproj e = some a ∧ M.step g (sproj σ) a = some (sproj (step g σ e).2) := by
  by_cases hv : (step g σ e).1 = .accepted
  · cases e with
    | malformed => simp [step] at hv
    | resend own p =>
      simp only [step] at hv; split at hv
      · cases hv
      · split at hv
        · cases hv
        · split at hv <;> cases hv
    | send own idOk current p op =>
      simp only [step] at hv ⊢
      split at hv
      · cases hv
      · split at hv
        · cases hv
        · split at hv
          · cases hv
          · rename_i h1 h2 h3
            simp only [h1, h2, h3]
            cases ht : transition g σ p op with
            | error v => left; rfl
            | ok τ =>
              rcases transition_proj g σ τ p op ht with hs | ⟨a, ha, hm⟩
              · left; exact hs
              · right; exact ⟨a, ha, hm⟩
  · left; rw [refused_stutters g σ e hv]

/-- **Every state the code reaches projects to one `M` reaches**, in each mode the same mode:
D5's lemma at `init_proj` and `step_proj`. -/
theorem reachable_proj {g : Bool} {σ : State R} (h : Reachable g σ) : M.Reachable g (sproj σ) :=
  BizKitVectors.Refinement.reachable_proj sproj (fun _ => eproj) (fun _ hi => init_proj hi)
    (fun σ e σ' hs => by cases hs; exact step_proj g σ e) h

/-- **The bridge**: Quint's obligation holds of every state the fenced code (`g` true, the code's
`:cancel_confirmed` clause) reaches, read through `sproj`. `reachable_seen` states what it says of
`P`'s own fields. -/
theorem reachable_last_mile {σ : State R} (h : Reachable true σ) : M.Obligation (sproj σ) :=
  M.reachable_obligation (reachable_proj h)

/-- **The bridge on `P`'s own fields**, `sproj` unfolded, for every state the fenced code reaches:
a pickup ref is set exactly when `seen` holds an admitted `:picked_up`, and a proof ref exactly
when it holds an admitted `:delivered` (the obligation's `iff`s); a cancelled delivery admitted no
`:picked_up`; and an admitted `:delivered` leaves the phase `delivered`. Its statement reads
`P`'s fields, `Op.isPickedUp` and `Op.isDelivered` (`Pins` pins both at every op), and neither
`sproj` nor an `M` definition. -/
theorem reachable_seen {σ : State R} (h : Reachable true σ) :
    (σ.pickupRef.isSome = true ↔ σ.seen.any (·.2.isPickedUp) = true) ∧
      (σ.deliveryProofRef.isSome = true ↔ σ.seen.any (·.2.isDelivered) = true) ∧
      (σ.phase = .cancelled → σ.seen.any (·.2.isPickedUp) = false) ∧
      (σ.seen.any (·.2.isDelivered) = true → σ.phase = .delivered) := by
  obtain ⟨h1, h2, h3, h4⟩ := reachable_last_mile h
  refine ⟨h1.symm, h2.symm, fun hc => h3 (by simp only [sproj, hc]; rfl), fun hd => ?_⟩
  have hp : phaseName σ.phase = "delivered" := h4 hd
  cases hq : σ.phase <;> simp_all [phaseName]

end P

/-- `P`'s state with refs as tokens, as the pins below and BizKitDispatchCoreLastMileVectors take
it. -/
abbrev S := P.State String

/-! ## The Quint witness and the control, at Quint's instance -/

namespace Instances

/-- The fenced model reaches `obligationWitness` false: a cancel requested after a pickup. -/
theorem witness_reachable : ∃ σ, M.Reachable true σ ∧ ¬ M.Witness σ :=
  M.exists_run M.initial [.ready, .pickUp, .cancel] (by decide) (by decide)

/-- The control, which confirms a cancel in any open phase, breaks the obligation: a pickup
erased by a confirmed cancel. -/
theorem control_violates : ∃ σ, M.Reachable false σ ∧ ¬ M.Obligation σ :=
  M.exists_run M.initial [.ready, .pickUp, .cancel, .confirmCancel] (by decide) (by decide)

end Instances

/-! ## Pins

`M` over the whole instance and `P.step` on concrete states, by `decide`: each `M` action's
successor and where each mode enables it, at every one of the 160 states Quint's vars span; the
truth table there of each predicate `M` takes from Quint, as Quint evaluates it; for each conjunct
of Quint's `obligation` (each direction of an `iff` apart), a state where only that conjunct is
false; the fence's one conjunct; `P`'s envelope checks in the order `apply/4` makes them; every
cell of `transition/3` (phase, producer and op, with a reference and without) in both modes, from
start states that hold every field no clause guards on at both of its values, against the clauses
read off the code: the verdict, and for an admitted event the successor; the refusals the fence
adds; and the projection. What is pinned follows from the registry's lean block, not from
findings: each theorem it names (model, bridge, each `also`, witness, control) is restated here,
and each definition of this module that those statements read, transitively, is pinned whole,
by `rfl` on its body where the body is the definition (`M.Init`, `P.Init`, `M.Reachable`,
`P.Reachable`, `sproj`) and by a table at every constructor or instance state where the domain
is finite (`M.Obligation`, `M.Witness`, `M.step`, `P.step`, `phaseName`, `Op.isPickedUp`,
`Op.isDelivered`). -/

namespace Pins

/-! ### M -/

/-- The phases of Quint's states. -/
def phases : List String := ["awaiting_ready", "ready_for_pickup", "in_transit", "delivered", "cancelled"]

/-- Quint's actions. -/
def actions : List M.Action := [.ready, .pickUp, .deliver, .cancel, .confirmCancel, .stutter]

example : M.Init ⟨"awaiting_ready", false, false, false, false, false⟩ := by decide

-- Each action from its phase, in both modes: what Quint's action assigns, every other var kept
-- (at values that show it).
example : ∀ g, M.step g ⟨"awaiting_ready", true, true, true, true, true⟩ .ready =
    some ⟨"ready_for_pickup", true, true, true, true, true⟩ := by decide
example : ∀ g, M.step g ⟨"ready_for_pickup", true, false, true, false, true⟩ .pickUp =
    some ⟨"in_transit", true, true, true, true, true⟩ := by decide
example : ∀ g, M.step g ⟨"in_transit", true, true, false, true, false⟩ .deliver =
    some ⟨"delivered", true, true, true, true, true⟩ := by decide
example : ∀ g, M.step g ⟨"in_transit", false, true, true, true, true⟩ .cancel =
    some ⟨"in_transit", true, true, true, true, true⟩ := by decide
example : ∀ g, M.step g ⟨"ready_for_pickup", true, true, true, true, true⟩ .confirmCancel =
    some ⟨"cancelled", true, true, true, true, true⟩ := by decide
example : ∀ g, M.step g ⟨"delivered", false, true, false, true, false⟩ .stutter =
    some ⟨"delivered", false, true, false, true, false⟩ := by decide

-- The actions each mode enables at each phase, without and with a cancel request. The modes
-- differ in one cell: in transit, only the control confirms a requested cancel.
example : [true, false].map (fun g => phases.map fun ph => [false, true].map fun cr =>
      actions.filter fun a => (M.step g ⟨ph, cr, false, false, false, false⟩ a).isSome) =
    [[[[.ready, .cancel, .stutter], [.ready, .confirmCancel, .stutter]],
      [[.pickUp, .cancel, .stutter], [.pickUp, .confirmCancel, .stutter]],
      [[.deliver, .cancel, .stutter], [.deliver, .stutter]],
      [[.stutter], [.stutter]],
      [[.stutter], [.stutter]]],
     [[[.ready, .cancel, .stutter], [.ready, .confirmCancel, .stutter]],
      [[.pickUp, .cancel, .stutter], [.pickUp, .confirmCancel, .stutter]],
      [[.deliver, .cancel, .stutter], [.deliver, .confirmCancel, .stutter]],
      [[.stutter], [.stutter]],
      [[.stutter], [.stutter]]]] := by decide

/-- Every state of Quint's vars at the instance: each phase of `phases`, then each boolean var in
Quint's order (`cancelRequested`, `pickupRef`, `proofRef`, `pickedUp`, `delivered`) at `false`
and then `true`. 160 states. -/
def allM : List M.State :=
  phases.flatMap fun ph => [false, true].flatMap fun cr => [false, true].flatMap fun pr =>
    [false, true].flatMap fun pf => [false, true].flatMap fun pu => [false, true].map fun dl =>
      ⟨ph, cr, pr, pf, pu, dl⟩

/-- What each action assigns, read off Quint: its primed vars other than `x' = x`. -/
def mAssigns (σ : M.State) : M.Action → M.State
  | .ready => { σ with phase := "ready_for_pickup" }
  | .pickUp => { σ with phase := "in_transit", pickupRef := true, pickedUp := true }
  | .deliver => { σ with phase := "delivered", proofRef := true, delivered := true }
  | .cancel => { σ with cancelRequested := true }
  | .confirmCancel => { σ with phase := "cancelled" }
  | .stutter => σ

-- `M.step` at every state of `allM`, in both modes, for every action: 1920 cells. Each guard reads
-- only the phase and the cancel request, as Quint's do, so the table above says where each action
-- is enabled; an enabled action gives `mAssigns`.
example : [true, false].all fun g => allM.all fun σ => actions.all fun a =>
    M.step g σ a == (M.step g ⟨σ.phase, σ.cancelRequested, false, false, false, false⟩ a).map
      fun _ => mAssigns σ a := by decide

/-- A predicate's truth table over `allM`: a row per phase, in `phases`'s order, of 32 digits in
`allM`'s order (the first 16 without a cancel request; the last digit of each pair with
`delivered`), `1` where the predicate holds. -/
def table (p : M.State → Prop) [DecidablePred p] : List String :=
  phases.map fun ph =>
    String.ofList <| (allM.filter (·.phase == ph)).map fun σ => if p σ then '1' else '0'

-- Each predicate `M` takes from Quint, at every state of `allM`. The rows are Quint's own values:
-- its REPL on the committed model, put in each of the 160 states in turn, evaluated `open`,
-- `confirmCancel`'s fenced phase check (`BeforePickup`), `obligation` and `obligationWitness`;
-- `Init` holds only of the state `init` assigns. A change to one of these predicates that changes
-- its value at any state of `allM` fails here. They hold at 1, 96, 64, 22 and 120 states.
example : table M.Init =
    ["10000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000"] := by decide
example : table M.Open =
    ["11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "00000000000000000000000000000000",
     "00000000000000000000000000000000"] := by decide
example : table M.BeforePickup =
    ["11111111111111111111111111111111", "11111111111111111111111111111111",
     "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000"] := by decide
example : table M.Obligation =
    ["10000000001000001000000000100000", "10000000001000001000000000100000",
     "10000000001000001000000000100000", "10000100001000011000010000100001",
     "10000000000000001000000000000000"] := by decide
example : table M.Witness =
    ["11111111111111111100110011001100", "11111111111111111100110011001100",
     "11111111111111111100110011001100", "11111111111111111100110011001100",
     "11111111111111111100110011001100"] := by decide

/-- Quint's `obligation` split into its conjuncts, each direction of an `iff` apart: `pickedUp`
implies `pickupRef` and the converse, `delivered` implies `proofRef` and the converse, a cancelled
phase implies no pickup, and `delivered` implies the `delivered` phase. -/
def obligationParts : List (M.State → Bool) :=
  [fun σ => !σ.pickedUp || σ.pickupRef, fun σ => !σ.pickupRef || σ.pickedUp,
   fun σ => !σ.delivered || σ.proofRef, fun σ => !σ.proofRef || σ.delivered,
   fun σ => σ.phase != "cancelled" || !σ.pickedUp, fun σ => !σ.delivered || σ.phase == "delivered"]

/-- For each of `obligationParts`, in its order, a state where only it is false. -/
def onlyFalse : List M.State :=
  [⟨"in_transit", false, false, false, true, false⟩, ⟨"in_transit", false, true, false, false, false⟩,
   ⟨"delivered", false, false, false, false, true⟩, ⟨"in_transit", false, false, true, false, false⟩,
   ⟨"cancelled", false, true, false, true, false⟩, ⟨"in_transit", false, false, true, false, true⟩]

-- Quint's N2 table in Lean: each state of `onlyFalse` breaks its conjunct and no other, and
-- `M.Obligation` is false there, so no conjunct (or direction of an `iff`) follows from the
-- others. The truth table above pins `M.Obligation` itself at every state of `allM`.
example : onlyFalse.map (fun σ => obligationParts.map (· σ)) =
    [[false, true, true, true, true, true], [true, false, true, true, true, true],
     [true, true, false, true, true, true], [true, true, true, false, true, true],
     [true, true, true, true, false, true], [true, true, true, true, true, false]] := by decide
example : onlyFalse.all (fun σ => !decide (M.Obligation σ)) := by decide
example : M.Obligation M.initial ∧ M.Obligation ⟨"delivered", true, true, true, true, true⟩ ∧
    M.Obligation ⟨"cancelled", true, false, false, false, false⟩ := by decide

-- `obligationWitness`'s one conjunct, `not(cancelRequested and pickedUp)`: false where both
-- hold, true where either alone does.
example : ¬ M.Witness ⟨"in_transit", true, true, false, true, false⟩ ∧
    M.Witness ⟨"in_transit", false, true, false, true, false⟩ ∧
    M.Witness ⟨"in_transit", true, false, false, false, false⟩ := by decide

-- The fence has one conjunct, as `formal/mutants/dispatch_core.last_mile.json` has one guard.
-- RegistryPins compares the two only once a conformance block names that file (X4).
example : M.fenceConjuncts = 1 := by decide

/-! ### P -/

/-- An event of the state's merchant, with a fresh id that is a reference, at its version. -/
def ok (p : P.Producer) (op : P.Op String) : P.Event String := .send true true true p op

/-- The state the fenced code reaches by these events from `new/2`. -/
def after (es : List (P.Event String)) : S := es.foldl (fun σ e => (P.step true σ e).2) P.initial

/-- Ready for pickup, after commerce's `:ready`. -/
def ready : S := after [ok .commerce .ready]

example : P.initial = (⟨.awaitingReady, none, none, none, false, false, []⟩ : S) := by decide
example : ready = ⟨.readyForPickup, none, none, none, false, false, [(.commerce, .ready)]⟩ := by decide

-- The envelope, in `apply/4`'s order: an event without an id and expected version first, then
-- the merchant, the id, `seen` (a resend: the same producer's is a duplicate, another's a
-- conflict, at any version), the version, and only then `transition/3`. Each refusal and each
-- duplicate leaves the state as it was.
example : P.step true ready .malformed = (.invalidLastMileEvent, ready) := by decide
example : P.step true ready (.send false false false .dispatch (.pickedUp (some "p"))) =
    (.wrongMerchant, ready) := by decide
example : P.step true ready (.send true false false .dispatch (.pickedUp (some "p"))) =
    (.invalidReference, ready) := by decide
example : P.step true ready (.send true true false .dispatch (.pickedUp (some "p"))) =
    (.staleLastMileVersion, ready) := by decide
example : P.step true ready (.resend false .commerce) = (.wrongMerchant, ready) := by decide
example : P.step true ready (.resend true .commerce) = (.duplicate, ready) := by decide
example : P.step true ready (.resend true .dispatch) = (.idempotencyConflict, ready) := by decide
example : P.step true ready (.resend true .observer) = (.idempotencyConflict, ready) := by decide
-- With nothing admitted, a resend is an event without an id, refused before the merchant is.
example : [true, false].all fun own =>
    P.step true (P.initial : S) (.resend own .commerce) == (.invalidLastMileEvent, P.initial) := by decide
example : P.step true ready (ok .commerce (.pickedUp (some "p"))) =
    (.invalidTransitionOrAuthority, ready) := by decide

/-- A state at a phase, with a cancel request or not, holding refs and `held?`, which no clause
reads. -/
def at_ (ph : P.Phase) (cr : Bool) : S := ⟨ph, some "p", none, some "x", cr, true, [(.commerce, .ready)]⟩

def pPhases : List P.Phase := [.awaitingReady, .readyForPickup, .inTransit, .exception, .delivered, .cancelled]

/-- Every op: each op with a ref, with a reference and with a value `reference/1` refuses. -/
def ops : List (P.Op String) :=
  [.ready, .pickedUp (some "r"), .pickedUp none, .exception (some "r"), .exception none,
   .resolved (some "r"), .resolved none, .delivered (some "r"), .delivered none,
   .cancel, .cancelConfirmed, .uncertain]

/-- The phases `@terminal` leaves out. -/
def open_ : List P.Phase := [.awaitingReady, .readyForPickup, .inTransit, .exception]

/-- The cells `transition/3`'s first eight clauses match, read off the code, by mode and cancel
request; an op with a ref is listed with its reference. -/
def admitted (g cr : Bool) : List (P.Phase × P.Producer × P.Op String) :=
  [(.awaitingReady, .commerce, .ready), (.readyForPickup, .dispatch, .pickedUp (some "r")),
   (.inTransit, .dispatch, .exception (some "r")), (.exception, .dispatch, .resolved (some "r")),
   (.inTransit, .dispatch, .delivered (some "r"))] ++
  (if cr then [] else open_.map (·, .commerce, .cancel)) ++
  (if cr then (if g then [.awaitingReady, .readyForPickup] else open_).map (·, .dispatch, .cancelConfirmed)
   else []) ++
  open_.map (·, .observer, .uncertain)

/-- The ref a ref op carries, replaced by a reference. -/
def withReference : P.Op String → P.Op String
  | .pickedUp _ => .pickedUp (some "r")
  | .exception _ => .exception (some "r")
  | .resolved _ => .resolved (some "r")
  | .delivered _ => .delivered (some "r")
  | op => op

/-- The verdict of each cell: accepted where a clause matches and admits its ref,
`:invalid_reference` where it matches and refuses it, else the last three clauses' refusal. -/
def expected (g cr : Bool) (ph : P.Phase) (p : P.Producer) (op : P.Op String) : P.Verdict :=
  if (ph, p, op) ∈ admitted g cr then .accepted
  else if (ph, p, withReference op) ∈ admitted g cr then .invalidReference
  else if ph = .delivered ∨ ph = .cancelled then .terminalDelivery
  else if (ph, p, op) = (.inTransit, .dispatch, .cancelConfirmed) then .requiresTransportResolution
  else .invalidTransitionOrAuthority

/-- What each clause of `transition/3` assigns, read off the code; it keeps every field it does not
name. -/
def assigns (σ : S) : P.Op String → S
  | .ready => { σ with phase := .readyForPickup }
  | .pickedUp r => { σ with phase := .inTransit, pickupRef := r }
  | .exception r => { σ with phase := .exception, exceptionRef := r }
  | .resolved r => { σ with phase := .inTransit, exceptionRef := r }
  | .delivered r => { σ with phase := .delivered, deliveryProofRef := r }
  | .cancel => { σ with cancelRequested := true }
  | .cancelConfirmed => { σ with phase := .cancelled }
  | .uncertain => { σ with held := true }

/-- The start states of a cell of the table below, at its phase and cancel request: each field no
clause guards on at both of its values, the three refs absent and present, `held?` false and true,
and `seen` empty and not. 32 states. -/
def frames (ph : P.Phase) (cr : Bool) : List S :=
  [none, some "p"].flatMap fun pr => [none, some "d"].flatMap fun dr =>
    [none, some "x"].flatMap fun xr => [false, true].flatMap fun h =>
      [[], [(.commerce, .ready)]].map fun sn => (⟨ph, pr, dr, xr, cr, h, sn⟩ : S)

/-- `apply/4` on a fresh event from `σ`, against the cell's verdict `v`: a refusal leaves the state
as it was; an admitted event gives `σ` with exactly its clause's fields assigned, every other
field kept, and the event stored in `seen` (the version one more). -/
def cellHolds (g : Bool) (p : P.Producer) (op : P.Op String) (v : P.Verdict) (σ : S) : Bool :=
  P.step g σ (ok p op) ==
    match v with
    | .accepted => (.accepted, { assigns σ op with seen := (p, op) :: σ.seen })
    | v => (v, σ)

-- Every cell of `transition/3` through `apply/4`, in both modes, without and with a cancel
-- request: 864 cells, each from its 32 start states.
example : [true, false].all fun g => [false, true].all fun cr => pPhases.all fun ph =>
    P.producers.all fun p => ops.all fun op =>
      (fun v => (frames ph cr).all (cellHolds g p op v)) (expected g cr ph p op) := by
  decide +kernel

-- Each admitted op's successor in the fenced code at one start state: the fields its clause sets
-- and the event stored in `seen`. The table above shows every other field kept.
example : P.step true P.initial (ok .commerce .ready) = (.accepted, ready) := by decide
example : P.step true (at_ .readyForPickup false) (ok .dispatch (.pickedUp (some "p1"))) =
    (.accepted, ⟨.inTransit, some "p1", none, some "x", false, true,
      [(.dispatch, .pickedUp (some "p1")), (.commerce, .ready)]⟩) := by decide
example : P.step true (at_ .inTransit true) (ok .dispatch (.exception (some "x1"))) =
    (.accepted, ⟨.exception, some "p", none, some "x1", true, true,
      [(.dispatch, .exception (some "x1")), (.commerce, .ready)]⟩) := by decide
example : P.step true (at_ .exception false) (ok .dispatch (.resolved (some "x2"))) =
    (.accepted, ⟨.inTransit, some "p", none, some "x2", false, true,
      [(.dispatch, .resolved (some "x2")), (.commerce, .ready)]⟩) := by decide
example : P.step true (at_ .inTransit true) (ok .dispatch (.delivered (some "d1"))) =
    (.accepted, ⟨.delivered, some "p", some "d1", some "x", true, true,
      [(.dispatch, .delivered (some "d1")), (.commerce, .ready)]⟩) := by decide
example : P.step true (at_ .exception false) (ok .commerce .cancel) =
    (.accepted, ⟨.exception, some "p", none, some "x", true, true,
      [(.commerce, .cancel), (.commerce, .ready)]⟩) := by decide
example : P.step true (at_ .awaitingReady true) (ok .dispatch .cancelConfirmed) =
    (.accepted, ⟨.cancelled, some "p", none, some "x", true, true,
      [(.dispatch, .cancelConfirmed), (.commerce, .ready)]⟩) := by decide
example : P.step true ready (ok .observer .uncertain) =
    (.accepted, ⟨.readyForPickup, none, none, none, false, true,
      [(.observer, .uncertain), (.commerce, .ready)]⟩) := by decide

-- The refusals the fence adds: a requested cancel in transit, or in an exception, which the
-- unfenced code confirms.
example : P.step true (at_ .inTransit true) (ok .dispatch .cancelConfirmed) =
    (.requiresTransportResolution, at_ .inTransit true) := by decide
example : P.step true (at_ .exception true) (ok .dispatch .cancelConfirmed) =
    (.invalidTransitionOrAuthority, at_ .exception true) := by decide
example : (P.step false (at_ .inTransit true) (ok .dispatch .cancelConfirmed)).1 = .accepted := by decide
example : (P.step false (at_ .exception true) (ok .dispatch .cancelConfirmed)).1 = .accepted := by decide

-- The projection, whole: `sproj`'s body at every `σ`, for every ref type, so each field of `M`'s
-- state reads only its own source: the phase its name, the cancel request itself, each ref its
-- presence, and each ghost whether `seen` holds an admitted `:picked_up` or `:delivered`; `held?`
-- and the exception ref are read by none. Then each function it calls at every constructor:
-- `phaseName` (`exception` is `in_transit`), and `Op.isPickedUp` and `Op.isDelivered` at every op
-- of `ops`, with a reference and without.
example : ∀ {R : Type} (σ : P.State R), P.sproj σ = ⟨P.phaseName σ.phase, σ.cancelRequested,
    σ.pickupRef.isSome, σ.deliveryProofRef.isSome, σ.seen.any (·.2.isPickedUp),
    σ.seen.any (·.2.isDelivered)⟩ := fun _ => rfl
example : pPhases.map P.phaseName =
    ["awaiting_ready", "ready_for_pickup", "in_transit", "in_transit", "delivered", "cancelled"] := by
  decide
example : ops.map P.Op.isPickedUp =
      [false, true, true, false, false, false, false, false, false, false, false, false] ∧
    ops.map P.Op.isDelivered =
      [false, false, false, false, false, false, false, true, true, false, false, false] := by decide

-- `P.reachable_seen`, the bridge on `P`'s own fields, restated: a change to its statement fails
-- here. Its statement reads no `sproj`; the README's claim about the refs rests on it.
example : ∀ {R : Type} {σ : P.State R}, P.Reachable true σ →
    (σ.pickupRef.isSome = true ↔ σ.seen.any (·.2.isPickedUp) = true) ∧
      (σ.deliveryProofRef.isSome = true ↔ σ.seen.any (·.2.isDelivered) = true) ∧
      (σ.phase = .cancelled → σ.seen.any (·.2.isPickedUp) = false) ∧
      (σ.seen.any (·.2.isDelivered) = true → σ.phase = .delivered) := P.reachable_seen

-- The registry's lean block, restated: a change to any named statement fails here. The model
-- and bridge statements are also pinned by RegistryPins; `P.reachable_seen` is above.
example : ∀ {σ : M.State}, M.Reachable true σ → M.Obligation σ := M.reachable_obligation
example : ∀ {R : Type} {σ : P.State R}, P.Reachable true σ → M.Obligation (P.sproj σ) :=
  P.reachable_last_mile
example : ∀ {R : Type} (g : Bool) (σ : P.State R) (e : P.Event R),
    P.sproj (P.step g σ e).2 = P.sproj σ ∨
      ∃ a, P.eproj e = some a ∧ M.step g (P.sproj σ) a = some (P.sproj (P.step g σ e).2) :=
  P.step_proj
example : ∀ {R : Type} {g : Bool} {σ : P.State R}, P.Reachable g σ → M.Reachable g (P.sproj σ) :=
  P.reachable_proj
example : ∃ σ, M.Reachable true σ ∧ ¬ M.Witness σ := Instances.witness_reachable
example : ∃ σ, M.Reachable false σ ∧ ¬ M.Obligation σ := Instances.control_violates

-- The definitions those statements read, pinned whole by `rfl`: where each model starts, and
-- what it reaches. A start moved off `new/2` in a field `sproj` drops fails here.
example (σ : M.State) : M.Init σ = (σ = M.initial) := rfl
example {R : Type} (σ : P.State R) : P.Init σ = (σ = P.initial) := rfl
example (g : Bool) : M.Reachable g = BizKitVectors.Refinement.Reachable M.Init (M.step g) := rfl
example {R : Type} (g : Bool) :
    (P.Reachable g : P.State R → Prop) =
      BizKitVectors.Refinement.Reachable P.Init (fun σ e => some (P.step g σ e).2) := rfl

-- The projection at concrete states: the ghosts whatever the refs say, and `new/2` at Quint's
-- initial state.
example : P.sproj (at_ .exception true) = ⟨"in_transit", true, true, false, false, false⟩ := by decide
example : P.sproj (⟨.delivered, some "p", some "d", none, false, false,
      [(.dispatch, .delivered (some "d")), (.dispatch, .pickedUp (some "p")),
       (.commerce, .ready)]⟩ : S) =
    ⟨"delivered", false, true, true, true, true⟩ := by decide
example : P.sproj (⟨.delivered, some "p", some "d", none, false, false, []⟩ : S) =
    ⟨"delivered", false, true, true, false, false⟩ := by decide
example : P.sproj (⟨.inTransit, none, none, some "x", true, true,
      [(.observer, .uncertain), (.dispatch, .delivered (some "d")),
       (.dispatch, .exception (some "x"))]⟩ : S) =
    ⟨"in_transit", true, false, false, false, true⟩ := by decide
example : P.sproj (P.initial : S) = M.initial := by decide
example : (ops.map fun op => P.eproj (ok .dispatch op)) =
    [some .ready, some .pickUp, some .pickUp, none, none, none, none, some .deliver, some .deliver,
     some .cancel, some .confirmCancel, none] := by decide
example : P.eproj (.resend true .commerce : P.Event String) = none ∧
    P.eproj (.malformed : P.Event String) = none := by decide

end Pins

end BizKitDispatchCoreLastMile
