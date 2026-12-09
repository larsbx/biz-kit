import Init

/-!
# membership_core.gate: the Lean twin of formal/quint/obligations/membership_core_gate.qnt

The same homes, listings, days, actions, guards and updates, and the same
obligation: a local command is admitted whatever the membership (M1); a
network service and publishing need an active membership; listings stay up
and sellable through the grace period and a sweep withdraws them only once
the home has lapsed (M2); and nothing undoes a sale (S4).

`reachable_obligation` proves it for every reachable state of the guarded
system, for histories of any length and any number of days, where Quint and
Apalache check a bounded depth. `local_admitted` is M1 as the ADR states it:
for every state and every membership, a local command is admitted.
`sold_stays` and `sweep_only_lapsed` are G6 and G5 for any single step.
`Instances` proves the Quint witness reachable (a lapsed home with a sale
still runs local commands) and the unguarded control broken three ways.
`formal/link/lean/MembershipCoreGateAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitMembershipCoreGate

inductive Home | acme | beta
  deriving DecidableEq, Repr

inductive Lst | l1 | l2
  deriving DecidableEq, Repr

inductive LState | none | published | withdrawn
  deriving DecidableEq, Repr

inductive Status | active | grace | lapsed
  deriving DecidableEq, Repr

def period : Nat := 2
def graceDays : Nat := 1

/-- `MembershipCore.status/2`. -/
def status (today through : Nat) : Status :=
  if today < through then .active else if today < through + graceDays then .grace else .lapsed

structure State where
  now : Nat
  paid : Home → Nat
  listing : Home → Lst → LState
  sold : Home → Lst → Bool
  ownedAfterLapse : Home → Bool
  violated : Bool

def upd {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

def init : State :=
  { now := 0, paid := fun _ => period, listing := fun _ _ => .none, sold := fun _ _ => false,
    ownedAfterLapse := fun _ => false, violated := false }

inductive Action
  | tick
  | pay (h : Home)
  | publish (h : Home) (l : Lst)
  | buy (h : Home) (l : Lst)
  | sweep (h : Home)
  | local (h : Home)
  | service (h : Home)

/-- Quint: every action is always enabled; a refused request changes nothing. -/
def enabled (_s : State) : Action → Bool
  | _ => true

def st (s : State) (h : Home) : Status := status s.now (s.paid h)

/-- G1. Guarded: a local command is admitted, whatever the membership. -/
def admitsLocal (guarded : Bool) (s : State) (h : Home) : Bool :=
  if guarded then true else st s h == .active

/-- G2, G3. Guarded: active only; the control also admits a home in grace. -/
def admitsNetwork (guarded : Bool) (s : State) (h : Home) : Bool :=
  if guarded then st s h == .active else st s h != .lapsed

/-- G5. Guarded: a sweep withdraws once lapsed; the control as soon as not active. -/
def withdraws (guarded : Bool) (s : State) (h : Home) : Bool :=
  if guarded then st s h == .lapsed else st s h != .active

def gone (guarded : Bool) (s : State) (h : Home) (l : Lst) : Bool :=
  withdraws guarded s h && s.listing h l == .published

def anyGone (guarded : Bool) (s : State) (h : Home) : Bool :=
  gone guarded s h .l1 || gone guarded s h .l2

def next (guarded : Bool) (s : State) : Action → State
  | .tick => { s with now := s.now + 1 }
  | .pay h => { s with paid := upd s.paid h (max (s.paid h) s.now + period) }
  | .publish h l =>
    let ok := admitsNetwork guarded s h
    { s with
      listing := if ok then upd s.listing h (upd (s.listing h) l .published) else s.listing,
      violated := s.violated || ok != (st s h == .active) }
  | .buy h l =>
    if s.listing h l == .published then { s with sold := upd s.sold h (upd (s.sold h) l true) } else s
  | .sweep h =>
    let lost := !guarded && ((s.sold h .l1 && gone guarded s h .l1) || (s.sold h .l2 && gone guarded s h .l2))
    { s with
      listing := upd s.listing h (fun l => if gone guarded s h l then .withdrawn else s.listing h l),
      sold := if guarded then s.sold else upd s.sold h (fun l => s.sold h l && !gone guarded s h l),
      violated := s.violated || (anyGone guarded s h && st s h != .lapsed) || lost }
  | .local h =>
    let admitted := admitsLocal guarded s h
    let owned := admitted && st s h == .lapsed && (s.sold h .l1 || s.sold h .l2)
    { s with
      ownedAfterLapse := if owned then upd s.ownedAfterLapse h true else s.ownedAfterLapse,
      violated := s.violated || !admitted }
  | .service h =>
    let admitted := admitsNetwork guarded s h
    { s with violated := s.violated || admitted != (st s h == .active) }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken. -/
def Obligation (s : State) : Prop := s.violated = false

theorem step_preserves {s : State} (a : Action) (h : Obligation s) :
    Obligation (next true s a) := by
  unfold Obligation at h ⊢
  cases a with
  | tick => exact h
  | pay => exact h
  | publish h' l => simp [next, admitsNetwork, h]
  | buy h' l => simp only [next]; split <;> exact h
  | sweep h' =>
    simp only [next, Bool.not_true, Bool.false_and, Bool.or_false, h, Bool.false_or,
      Bool.and_eq_false_iff]
    by_cases hl : st s h' = .lapsed
    · exact Or.inr (by simp [hl])
    · left; simp [anyGone, gone, withdraws, hl]
  | «local» h' => simp [next, admitsLocal, h]
  | service h' => simp [next, admitsNetwork, h]

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => rfl
  | step a _ _ ih => exact step_preserves a ih

/-- M1, as the ADR states it: a guarded local command is admitted for every state, so its
admission is the same for a member and a lapsed home, on any day. -/
theorem local_admitted (s : State) (h : Home) (now : Nat) (paid : Home → Nat) :
    admitsLocal true { s with now := now, paid := paid } h = admitsLocal true s h := rfl

/-- G2, G3: a guarded network service or publish is admitted exactly when active. -/
theorem network_iff_active (s : State) (h : Home) :
    admitsNetwork true s h = true ↔ st s h = .active := by
  simp [admitsNetwork]

/-- G6, S4: no guarded step undoes a sale. -/
theorem sold_stays {s : State} (a : Action) (h : Home) (l : Lst) (hs : s.sold h l = true) :
    (next true s a).sold h l = true := by
  cases a with
  | buy h' l' =>
    simp only [next]
    split
    · simp only [upd]
      by_cases e1 : h = h' <;> by_cases e2 : l = l' <;> simp_all [upd]
    · exact hs
  | _ => simp [next, hs]

/-- G5, M2: a guarded sweep withdraws a listing only from a lapsed home. -/
theorem sweep_only_lapsed {s : State} (h : Home) (l : Lst)
    (hw : (next true s (.sweep h)).listing h l = .withdrawn) (hp : s.listing h l = .published) :
    st s h = .lapsed := by
  simp only [next, upd, ite_true] at hw
  by_cases hl : st s h = .lapsed
  · exact hl
  · simp [gone, withdraws, hl, hp] at hw

namespace Instances

/-- Quint `obligationWitness` is violated: acme publishes l1, someone buys it, three days
pass so acme lapses, and its local commands are still admitted. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.ownedAfterLapse .acme = true :=
  ⟨_, .step (.local .acme) (.step .tick (.step .tick (.step .tick (.step (.buy .acme .l1)
      (.step (.publish .acme .l1) .init rfl) rfl) rfl) rfl) rfl) rfl, by decide⟩

/-- The control gates local commands on membership: once lapsed, a local command is refused. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.local .acme) (.step .tick (.step .tick .init rfl) rfl) rfl, by unfold Obligation; decide⟩

/-- The control lets a home in grace publish. -/
theorem control_publishes_in_grace : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.publish .acme .l1) (.step .tick (.step .tick .init rfl) rfl) rfl, by unfold Obligation; decide⟩

/-- The control's sweep withdraws a home's sold listing during grace and forgets the sale. -/
theorem control_sweeps_in_grace : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.sweep .acme) (.step .tick (.step .tick (.step (.buy .acme .l1)
      (.step (.publish .acme .l1) .init rfl) rfl) rfl) rfl) rfl, by unfold Obligation; decide⟩

end Instances

end BizKitMembershipCoreGate
