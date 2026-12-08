import BizKitOperationsChatCorrespondence

namespace BizKitOperationsChatReturns
open BizKitOperationsChat
open BizKitRestrictedSemantics
open BizKitOperationsChatCorrespondence
variable {P : Type} [DecidableEq P]

def Waiting (p : P) (s : State P) : Prop :=
  s.chatAt = some p ∧ s.expanded p = true ∧ s.snapshot = false

def Returned (p : P) (s : State P) : Prop :=
  s.parent = .panel p ∨ s.chatAt ≠ some p ∨ s.expanded p ≠ true

def Returns (σ : Behavior (State P)) : Prop :=
  ∀ p : P, LeadsTo (Waiting p) (Returned p) σ

def Refresh (s t : State P) : Prop := t = sourceNext fixed s .refreshWith

def Spec (σ : Behavior (State P)) : Prop :=
  IsBehavior (source fixed) σ ∧ WeakFair Refresh σ

theorem refresh_places (s : State P) (p : P)
    (ha : s.chatAt = some p) (he : s.expanded p = true) :
    (sourceNext fixed s .refreshWith).parent = .panel p := by
  rw [next_eq]
  change (render fixed s s.chatAt s.expanded true).parent = _
  rw [render_fixed]
  simp [placed, ha, he]

theorem pending_refresh (p : P) (s : State P) (h : ¬ Returned p s) :
    (sourceNext fixed s .refreshWith).parent = .panel p := by
  classical
  apply refresh_places
  · apply Classical.byContradiction
    intro hn; exact h (Or.inr (Or.inl hn))
  · apply Classical.byContradiction
    intro hn; exact h (Or.inr (Or.inr hn))

theorem pending_enabled (p : P) (s : State P) (h : ¬ Returned p s) : Enabled Refresh s := by
  refine ⟨sourceNext fixed s .refreshWith, rfl, ?_⟩
  intro he
  have hp := pending_refresh p s h
  rw [he] at hp
  exact h (Or.inl hp)

theorem refresh_establishes (p : P) (s t : State P)
    (h : ¬ Returned p s) (ha : Refresh s t) : Returned p t := by
  change t = sourceNext fixed s .refreshWith at ha
  rw [ha]
  exact Or.inl (pending_refresh p s h)

/-- Returns holds on every weakly fair behavior of the restricted source,
    for any place type, not only the two-place TLC configuration. -/
theorem returns_of_fair (σ : Behavior (State P)) (fair : WeakFair Refresh σ) : Returns σ := by
  intro p
  exact leadsTo_of_progress Refresh σ (Waiting p) (Returned p) fair
    (pending_enabled p) (refresh_establishes p)

theorem spec_returns (σ : Behavior (State P)) (h : Spec σ) : Returns σ :=
  returns_of_fair σ h.2

/-- Fairness uses the actual state-changing action on both sides. -/
theorem refresh_corresponds (s t : State P) :
    NonStutter Refresh s t ↔ NonStutter (fun x y => y = next fixed x .refreshWith) s t := by
  unfold NonStutter Refresh
  rw [next_eq]

theorem fair_corresponds (σ : Behavior (State P)) :
    WeakFair Refresh σ ↔ WeakFair (fun x y => y = next fixed x .refreshWith) σ := by
  have h : Refresh (P := P) = (fun x y => y = next fixed x .refreshWith) := by
    funext s t
    apply propext
    unfold Refresh
    rw [next_eq]
  rw [h]

/-- The entire step relation, including stuttering, corresponds on the
    identical typed carrier. The action-specific fairness theorem is separate. -/
theorem step_corresponds (s t : State P) :
    StutterStep (source fixed).step s t ↔ StutterStep (twin fixed).step s t := by
  constructor
  · intro h
    rcases h with hs | he
    · exact Or.inl ((certificate fixed).step_forward s t hs)
    · exact Or.inr he
  · intro h
    rcases h with hs | he
    · obtain ⟨u, hu, he⟩ := (certificate fixed).step_lift s t hs
      change u = t at he
      rw [he] at hu
      exact Or.inl hu
    · exact Or.inr he

theorem behavior_corresponds (σ : Behavior (State P)) :
    IsBehavior (source fixed) σ ↔ IsBehavior (twin fixed) σ := by
  constructor
  · intro h
    exact ⟨h.1, fun n => (step_corresponds _ _).mp (h.2 n)⟩
  · intro h
    exact ⟨h.1, fun n => (step_corresponds _ _).mpr (h.2 n)⟩

theorem spec_corresponds (σ : Behavior (State P)) : Spec σ ↔
    IsBehavior (twin fixed) σ ∧ WeakFair (fun x y => y = next fixed x .refreshWith) σ := by
  unfold Spec
  rw [behavior_corresponds, fair_corresponds]

theorem safety_along_behavior (σ : Behavior (State P))
    (h : IsBehavior (source fixed) σ) (n : Nat) : SourceInvariant (σ n) :=
  source_safe (behavior_reachable h n)

namespace Controls
abbrev S := State Bool

def expanded : S := sourceNext fixed sourceInit (.expand true)
def asked : S := sourceNext fixed expanded (.ask true)
def waiting : S := sourceNext fixed asked .refreshWithout

def unfair : Behavior S
  | 0 => sourceInit
  | 1 => expanded
  | 2 => asked
  | _ => waiting

theorem unfair_tail (n : Nat) (h : 3 ≤ n) : unfair n = waiting := by
  cases n with
  | zero => omega
  | succ n =>
    cases n with
    | zero => omega
    | succ n =>
      cases n with
      | zero => omega
      | succ n => rfl

theorem unfair_behavior : IsBehavior (source fixed) unfair := by
  refine ⟨rfl, ?_⟩
  intro n
  cases n with
  | zero => exact Or.inl ⟨.expand true, rfl, rfl⟩
  | succ n =>
    cases n with
    | zero => exact Or.inl ⟨.ask true, rfl, rfl⟩
    | succ n =>
      cases n with
      | zero => exact Or.inl ⟨.refreshWithout, rfl, rfl⟩
      | succ n => exact Or.inr rfl

theorem waiting_trigger : Waiting true waiting := ⟨rfl, rfl, rfl⟩
theorem waiting_not_returned : ¬ Returned true waiting := by
  intro h
  rcases h with hp | ha | he
  · cases hp
  · exact ha rfl
  · exact he rfl

theorem unfair_not_returns : ¬ Returns unfair := by
  intro h
  obtain ⟨m, hm, hr⟩ := h true 3 waiting_trigger
  rw [unfair_tail m hm] at hr
  exact waiting_not_returned hr

theorem unfair_not_fair : ¬ WeakFair Refresh unfair := by
  intro h
  exact unfair_not_returns (returns_of_fair unfair h)

/-- Infinite stuttering at an already healthy page IS weakly fair. -/
theorem healthy_stutter_fair : WeakFair Refresh (fun _ => (sourceInit : S)) := by
  apply (constant_fair_iff Refresh sourceInit).mpr
  intro he
  obtain ⟨t, ht, hn⟩ := he
  change t = sourceNext fixed sourceInit .refreshWith at ht
  apply hn
  rw [ht]
  -- The render computes an extensionally empty slot set.
  rw [next_eq]
  change render fixed init none (fun _ : Bool => false) true = sourceInit
  rw [render_fixed]
  rfl

theorem healthy_stutter_behavior : IsBehavior (source fixed) (fun _ => (sourceInit : S)) :=
  ⟨rfl, fun _ => Or.inr rfl⟩

end Controls
end BizKitOperationsChatReturns
