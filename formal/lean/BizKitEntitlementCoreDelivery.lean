import Init

/-!
# entitlement_core.delivery: the Lean twin of formal/quint/obligations/entitlement_core_delivery.qnt

The same buyers, releases, ids, actions, guards and updates, and the same
obligation: no rule broken, every id a home holds was sold to it, and every
release it installed comes from an entitlement it holds (S3), with nothing
the seller does removing an install (S4).

`reachable_obligation` proves it for every reachable state of the guarded
system, for histories of any length, where Quint and Apalache check a bounded
depth. `installed_stays` is E6/S4 for any single step: no guarded step, a
withdrawal included, removes an install. `held_stays` is the same for what a
home holds. `Instances` proves the Quint witness reachable (a home runs a
release its seller has since withdrawn) and the unguarded control broken
three ways. `formal/link/lean/EntitlementCoreDeliveryAgreement.lean` replays
the committed Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitEntitlementCoreDelivery

inductive Buyer | b1 | b2
  deriving DecidableEq, Repr

inductive Rel | r1 | r2
  deriving DecidableEq, Repr

inductive Id | e1 | e2 | e3
  deriving DecidableEq, Repr

def ids : List Id := [.e1, .e2, .e3]

structure State where
  listed : Rel → Bool
  soldTo : Id → Option Buyer
  soldRel : Id → Option Rel
  held : Buyer → Id → Bool
  installed : Buyer → Rel → Bool
  keptAfterWithdraw : Buyer → Bool
  violated : Bool

def upd {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

@[simp] theorem upd_same {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) :
    upd f a b a = b := by simp [upd]

theorem upd_ne {α β : Type} [DecidableEq α] {f : α → β} {a x : α} (b : β) (h : x ≠ a) :
    upd f a b x = f x := by simp [upd, h]

theorem upd_keeps {α : Type} [DecidableEq α] {f : α → Bool} {a x : α} (h : f x = true) :
    upd f a true x = true := by unfold upd; split <;> simp_all

def init : State :=
  { listed := fun _ => true, soldTo := fun _ => none, soldRel := fun _ => none,
    held := fun _ _ => false, installed := fun _ _ => false,
    keptAfterWithdraw := fun _ => false, violated := false }

inductive Action
  | sell (b : Buyer) (r : Rel) (i : Id)
  | deliver (b : Buyer) (i : Id)
  | forge (b : Buyer) (r : Rel) (i : Id)
  | install (b : Buyer) (i : Id) (r : Rel)
  | withdraw (r : Rel)
  | use (b : Buyer) (r : Rel)
  | reconcile (b : Buyer)

/-- Quint: a delivery is of a sold entitlement; every other action is always enabled. -/
def enabled (s : State) : Action → Bool
  | .deliver _ i => (s.soldTo i).isSome
  | _ => true

/-- E7: an id b holds that was not sold to b. -/
def unknown (s : State) (b : Buyer) : Bool :=
  ids.any fun i => s.held b i && s.soldTo i != some b

def addHeld (s : State) (b : Buyer) (i : Id) : Buyer → Id → Bool :=
  upd s.held b (upd (s.held b) i true)

def next (guarded : Bool) (s : State) : Action → State
  | .sell b r i =>
    if s.listed r && (s.soldTo i).isNone then
      { s with soldTo := upd s.soldTo i (some b), soldRel := upd s.soldRel i (some r) }
    else s
  | .deliver b i =>
    let mine := s.soldTo i == some b
    let ok := if guarded then mine else true
    { s with held := if ok then addHeld s b i else s.held, violated := s.violated || ok != mine }
  | .forge b _ i =>
    if guarded then s else { s with held := addHeld s b i, violated := true }
  | .install b i r =>
    if s.held b i && s.soldRel i == some r then
      { s with installed := upd s.installed b (upd (s.installed b) r true) }
    else s
  | .withdraw r =>
    let lost := s.installed .b1 r || s.installed .b2 r
    { s with
      listed := upd s.listed r false,
      installed := if guarded then s.installed else fun b r' => s.installed b r' && r' != r,
      violated := s.violated || (!guarded && lost) }
  | .use b r =>
    if s.installed b r && !s.listed r then
      { s with keptAfterWithdraw := upd s.keptAfterWithdraw b true }
    else s
  | .reconcile b => { s with violated := s.violated || unknown s b }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`. -/
def Obligation (s : State) : Prop :=
  s.violated = false ∧
  (∀ b i, s.held b i = true → s.soldTo i = some b) ∧
  (∀ b r, s.installed b r = true → ∃ i, s.held b i = true ∧ s.soldRel i = some r)

theorem unknown_false {s : State} (hh : ∀ b i, s.held b i = true → s.soldTo i = some b)
    (b : Buyer) : unknown s b = false := by
  simp only [unknown, List.any_eq_false, Bool.and_eq_true, bne_iff_ne, ne_eq, not_and,
    Decidable.not_not]
  intro i _ hi
  exact hh b i hi

theorem step_preserves {s : State} (a : Action) (he : enabled s a = true) (h : Obligation s) :
    Obligation (next true s a) := by
  obtain ⟨hv, hh, hi⟩ := h
  cases a with
  | sell b r i =>
    simp only [next]
    split
    · rename_i hc
      simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hc
      refine ⟨hv, fun b' i' hb => ?_, fun b' r' hr => ?_⟩
      · have := hh b' i' hb
        simp only [upd]
        split
        · subst_vars; simp_all
        · exact this
      · obtain ⟨j, hj, hjr⟩ := hi b' r' hr
        refine ⟨j, hj, ?_⟩
        simp only [upd]
        split
        · subst_vars; have := hh b' _ hj; simp_all
        · exact hjr
    · exact ⟨hv, hh, hi⟩
  | deliver b i =>
    simp only [next, ite_true]
    by_cases hm : s.soldTo i = some b
    · have hmb : (s.soldTo i == some b) = true := by simp [hm]
      simp only [hmb, ite_true, bne_self_eq_false, Bool.or_false]
      refine ⟨hv, fun b' i' hb => ?_, fun b' r' hr => ?_⟩
      · change addHeld s b i b' i' = true at hb
        simp only [addHeld] at hb
        by_cases e1 : b' = b
        · subst e1
          by_cases e2 : i' = i
          · subst e2; exact hm
          · rw [upd_same, upd_ne _ e2] at hb; exact hh _ _ hb
        · rw [upd_ne _ e1] at hb; exact hh _ _ hb
      · obtain ⟨j, hj, hjr⟩ := hi b' r' hr
        refine ⟨j, ?_, hjr⟩
        show addHeld s b i b' j = true
        simp only [addHeld]
        by_cases e1 : b' = b
        · subst e1
          by_cases e2 : j = i
          · subst e2; simp
          · rw [upd_same, upd_ne _ e2]; exact hj
        · rw [upd_ne _ e1]; exact hj
    · have hmb : (s.soldTo i == some b) = false := by simp [hm]
      simp only [hmb, Bool.false_eq_true, ite_false, bne_self_eq_false, Bool.or_false]
      exact ⟨hv, hh, hi⟩
  | forge b r i => exact ⟨hv, hh, hi⟩
  | install b i r =>
    simp only [next]
    split
    · rename_i hc
      simp only [Bool.and_eq_true, beq_iff_eq] at hc
      refine ⟨hv, hh, fun b' r' hr => ?_⟩
      change upd s.installed b (upd (s.installed b) r true) b' r' = true at hr
      by_cases e1 : b' = b
      · subst e1
        by_cases e2 : r' = r
        · subst e2; exact ⟨i, hc.1, hc.2⟩
        · rw [upd_same, upd_ne _ e2] at hr; exact hi _ _ hr
      · rw [upd_ne _ e1] at hr; exact hi _ _ hr
    · exact ⟨hv, hh, hi⟩
  | withdraw r => exact ⟨by simp [next, hv], hh, hi⟩
  | use b r =>
    simp only [next]
    split <;> exact ⟨hv, hh, hi⟩
  | reconcile b => exact ⟨by simp [next, hv, unknown_false hh], hh, hi⟩

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => exact ⟨rfl, fun _ _ h => by simp [init] at h, fun _ _ h => by simp [init] at h⟩
  | step a _ he ih => exact step_preserves a he ih

/-- E6, S4: no guarded step, a withdrawal included, removes an install. -/
theorem installed_stays {s : State} (a : Action) (b : Buyer) (r : Rel)
    (hs : s.installed b r = true) : (next true s a).installed b r = true := by
  cases a with
  | sell => simp only [next]; split <;> exact hs
  | install b' i r' =>
    simp only [next]
    split
    · show upd s.installed b' (upd (s.installed b') r' true) b r = true
      by_cases e1 : b = b'
      · subst e1; rw [upd_same]; exact upd_keeps hs
      · rw [upd_ne _ e1]; exact hs
    · exact hs
  | use => simp only [next]; split <;> exact hs
  | _ => simp [next, hs, addHeld]

/-- E4, S3: no guarded step forgets an entitlement a home holds. -/
theorem held_stays {s : State} (a : Action) (b : Buyer) (i : Id)
    (hs : s.held b i = true) : (next true s a).held b i = true := by
  cases a with
  | sell => simp only [next]; split <;> exact hs
  | deliver b' i' =>
    simp only [next, ite_true]
    split
    · show addHeld s b' i' b i = true
      simp only [addHeld]
      by_cases e1 : b = b'
      · subst e1; rw [upd_same]; exact upd_keeps hs
      · rw [upd_ne _ e1]; exact hs
    · exact hs
  | install => simp only [next]; split <;> exact hs
  | use => simp only [next]; split <;> exact hs
  | _ => simp [next, hs]

namespace Instances

/-- Quint `obligationWitness` is violated: b1 buys r1, receives and installs it, the
seller withdraws r1, and b1 still runs it. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.keptAfterWithdraw .b1 = true :=
  ⟨_, .step (.use .b1 .r1) (.step (.withdraw .r1) (.step (.install .b1 .e1 .r1)
      (.step (.deliver .b1 .e1) (.step (.sell .b1 .r1 .e1) .init rfl) rfl) rfl) rfl) rfl, by decide⟩

/-- The control records a forgery. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.forge .b1 .r1 .e1) .init rfl, fun h => absurd h.1 (by decide)⟩

/-- The control records an entitlement sold to another home. -/
theorem control_records_other : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.deliver .b2 .e1) (.step (.sell .b1 .r1 .e1) .init rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

/-- The control's withdrawal uninstalls what a home bought. -/
theorem control_uninstalls : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.withdraw .r1) (.step (.install .b1 .e1 .r1)
      (.step (.deliver .b1 .e1) (.step (.sell .b1 .r1 .e1) .init rfl) rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

end Instances

end BizKitEntitlementCoreDelivery
