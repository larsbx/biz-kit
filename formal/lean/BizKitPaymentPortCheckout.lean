import Init

/-!
# payment_port.checkout: the Lean twin of formal/quint/obligations/payment_port_checkout.qnt

The same orders, outcomes, actions, guards and updates, and the same
obligation: an order is paid only on a capture of exactly its quoted total
(Q4); a retried charge answers the provider's first outcome for its key
(Q3); a pending charge is reconciled, never taken as paid (Q5); and an
entitlement is issued only for a paid order, at most once (Q6).

Each order's slot (its checkout status, the provider's answer for its key and
the entitlements issued) changes only under an action on that order, by
`move`, so the obligation reduces to `move_good`, one order's step, decided
over every slot. `reachable_obligation` proves it for every reachable state of
the guarded system, for histories of any length. `Instances` proves the Quint
witness reachable (a pending order paid on reconciliation) and the control
broken two ways. `formal/link/lean/PaymentPortCheckoutAgreement.lean` replays
the committed Quint traces through `enabled` and `next` (formal/link stage
I6).
-/

namespace BizKitPaymentPortCheckout

inductive Order | o1 | o2
  deriving DecidableEq, Repr

inductive Status | none | quoted | pending | paid | declined | mismatch
  deriving DecidableEq, Repr

/-- The provider's answer for an order's key: none yet, or an outcome. -/
inductive Prov | none | captured | capturedWrong | pending | declined
  deriving DecidableEq, Repr

structure Slot where
  st : Status
  pv : Prov
  en : Nat
  deriving DecidableEq, Repr

structure State where
  slot : Order → Slot
  paidAfterPending : Bool
  violated : Bool

def init : State :=
  { slot := fun _ => ⟨.none, .none, 0⟩, paidAfterPending := false, violated := false }

inductive Move
  | quote
  | pay (first : Prov)
  | settle (late : Prov)
  | reconcile
  | entitle

abbrev Action := Order × Move

/-- Quint's nondeterministic choices: `first` is an outcome; a provider settles only a
pending charge, and not as pending. -/
def enabled (s : State) : Action → Bool
  | (_, .pay first) => first != .none
  | (o, .settle late) =>
    (s.slot o).pv == .pending && (late == .captured || late == .capturedWrong || late == .declined)
  | _ => true

/-- How the checkout takes a provider outcome. The control trusts any capture. -/
def take (guarded : Bool) : Prov → Status
  | .captured => .paid
  | .capturedWrong => if guarded then .mismatch else .paid
  | .pending => .pending
  | .declined => .declined
  | .none => .none

/-- One order's step: its new slot, whether a rule broke, and whether a pending
order was paid on reconciliation. -/
def move (guarded : Bool) (x : Slot) : Move → Slot × Bool × Bool
  | .quote => ({ x with st := if x.st == .none then .quoted else x.st }, false, false)
  | .pay first =>
    let answer := if x.pv == .none then first else x.pv
    let calls := x.st == .quoted || x.st == .pending
    let after := if calls then take guarded answer else x.st
    (⟨after, if calls then answer else x.pv, x.en⟩, after == .paid && answer != .captured, false)
  | .settle late => ({ x with pv := late }, false, false)
  | .reconcile =>
    let after := if x.st == .pending then take guarded x.pv else x.st
    ({ x with st := after },
      x.st == .pending && after == .paid && x.pv != .captured,
      x.st == .pending && after == .paid)
  | .entitle =>
    let may := x.st == .paid || (!guarded && x.st == .pending)
    let issue := may && x.en == 0
    ({ x with en := if issue then x.en + 1 else x.en }, issue && x.st != .paid, false)

def next (guarded : Bool) (s : State) : Action → State
  | (o, m) =>
    let r := move guarded (s.slot o) m
    { slot := fun o' => if o' = o then r.1 else s.slot o',
      paidAfterPending := s.paidAfterPending || r.2.2,
      violated := s.violated || r.2.1 }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- One order is well: entitled at most once, only if paid, and paid only on an exact capture. -/
def Good (x : Slot) : Prop :=
  x.en ≤ 1 ∧ (x.en = 0 ∨ x.st = .paid) ∧ (x.st ≠ .paid ∨ x.pv = .captured)

/-- Quint `obligation`: no rule broken, and every order is well. -/
def Obligation (s : State) : Prop :=
  s.violated = false ∧ ∀ o, Good (s.slot o)

/-- `enabled`, for one order's slot. -/
def moveEnabled (x : Slot) : Move → Bool
  | .pay first => first != .none
  | .settle late =>
    x.pv == .pending && (late == .captured || late == .capturedWrong || late == .declined)
  | _ => true

theorem enabled_move {s : State} {o : Order} {m : Move} (h : enabled s (o, m) = true) :
    moveEnabled (s.slot o) m = true := by
  cases m <;> simp_all [enabled, moveEnabled]

/-- One guarded step of a well order keeps it well and breaks no rule, decided over every
status, provider answer, entitlement count (0 or 1) and move. -/
theorem move_good (x : Slot) (m : Move) (he : moveEnabled x m = true) (h : Good x) :
    Good (move true x m).1 ∧ (move true x m).2.1 = false := by
  obtain ⟨st, pv, en⟩ := x
  have hle : en ≤ 1 := h.1
  have hen : en = 0 ∨ en = 1 := by omega
  rcases hen with rfl | rfl <;> cases st <;> cases pv <;> cases m with
    | pay first => cases first <;> simp_all [move, moveEnabled, take, Good]
    | settle late => cases late <;> simp_all [move, moveEnabled, Good]
    | reconcile => simp_all [move, take, Good]
    | quote | entitle => simp_all [move, Good]

theorem step_preserves {s : State} (a : Action) (he : enabled s a = true) (h : Obligation s) :
    Obligation (next true s a) := by
  obtain ⟨o, m⟩ := a
  obtain ⟨hv, hg⟩ := h
  obtain ⟨hgood, hbroke⟩ := move_good (s.slot o) m (enabled_move he) (hg o)
  refine ⟨by simp [next, hv, hbroke], fun o' => ?_⟩
  by_cases ho : o' = o
  · subst ho; simpa [next] using hgood
  · simpa [next, ho] using hg o'

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => exact ⟨rfl, fun _ => by simp [Good, init]⟩
  | step a _ he ih => exact step_preserves a he ih

/-- Q4: in every reachable state, a paid order's provider captured exactly its quoted total. -/
theorem paid_only_exact {s : State} (h : Reachable true s) (o : Order)
    (hp : (s.slot o).st = .paid) : (s.slot o).pv = .captured :=
  ((reachable_obligation h).2 o).2.2.resolve_left (· hp)

/-- Q6: in every reachable state, an order is entitled at most once, and only if paid. -/
theorem entitled_once_paid {s : State} (h : Reachable true s) (o : Order) :
    (s.slot o).en ≤ 1 ∧ ((s.slot o).en = 0 ∨ (s.slot o).st = .paid) :=
  ⟨((reachable_obligation h).2 o).1, ((reachable_obligation h).2 o).2.1⟩

/-- Q5: the guarded checkout takes no outcome but an exact capture as payment. -/
theorem take_paid (p : Prov) (h : take true p = .paid) : p = .captured := by
  cases p <;> simp_all [take]

namespace Instances

/-- Quint `obligationWitness` is violated: o1 is quoted, its charge is pending, the provider
settles it as captured, and reconciliation pays it. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.paidAfterPending = true :=
  ⟨_, .step (.o1, .reconcile) (.step (.o1, .settle .captured) (.step (.o1, .pay .pending)
      (.step (.o1, .quote) .init rfl) rfl) rfl) rfl, by decide⟩

/-- The control takes a capture of another amount as payment. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.o1, .pay .capturedWrong) (.step (.o1, .quote) .init rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

/-- The control entitles a pending order. -/
theorem control_entitles_pending : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.o1, .entitle) (.step (.o1, .pay .pending) (.step (.o1, .quote) .init rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

end Instances

end BizKitPaymentPortCheckout
