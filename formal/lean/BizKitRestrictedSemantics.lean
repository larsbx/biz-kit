import Init

/- Restricted transition semantics. No claim about parsing either source language. -/
namespace BizKitRestrictedSemantics

structure System (S : Type) where
  initial : S → Prop
  step : S → S → Prop

inductive Reachable {S : Type} (M : System S) : S → Prop
  | initial {s : S} : M.initial s → Reachable M s
  | step {s t : S} : Reachable M s → M.step s t → Reachable M t

/-- Both directions are required. The backward step must lift from the actual
    source state, not just some source state with the same projection. -/
structure Certificate {S T : Type} (M : System S) (N : System T)
    (project : S → T) : Prop where
  initial_forward : ∀ s, M.initial s → N.initial (project s)
  initial_lift : ∀ t, N.initial t → ∃ s, M.initial s ∧ project s = t
  step_forward : ∀ s t, M.step s t → N.step (project s) (project t)
  step_lift : ∀ s t, N.step (project s) t → ∃ u, M.step s u ∧ project u = t

theorem forward {S T : Type} {M : System S} {N : System T} {project : S → T}
    (c : Certificate M N project) {s : S} (h : Reachable M s) :
    Reachable N (project s) := by
  induction h with
  | initial hi => exact .initial (c.initial_forward _ hi)
  | step _ hs ih => exact .step ih (c.step_forward _ _ hs)

theorem backward {S T : Type} {M : System S} {N : System T} {project : S → T}
    (c : Certificate M N project) {t : T} (h : Reachable N t) :
    ∃ s, Reachable M s ∧ project s = t := by
  induction h with
  | initial hi =>
    obtain ⟨s, hs, he⟩ := c.initial_lift _ hi
    exact ⟨s, .initial hs, he⟩
  | step _ ht ih =>
    obtain ⟨s, hs, he⟩ := ih
    rw [← he] at ht
    obtain ⟨u, hu, he'⟩ := c.step_lift _ _ ht
    exact ⟨u, .step hs hu, he'⟩

theorem invariant_transfer {S T : Type} {M : System S} {N : System T}
    {project : S → T} (c : Certificate M N project) (I : T → Prop)
    (safe : ∀ t, Reachable N t → I t) {s : S} (h : Reachable M s) : I (project s) :=
  safe _ (forward c h)

abbrev Behavior (S : Type) := Nat → S

def StutterStep {S : Type} (A : S → S → Prop) (s t : S) : Prop := A s t ∨ t = s

def NonStutter {S : Type} (A : S → S → Prop) (s t : S) : Prop := A s t ∧ t ≠ s

def Enabled {S : Type} (A : S → S → Prop) (s : S) : Prop := ∃ t, NonStutter A s t

def IsBehavior {S : Type} (M : System S) (σ : Behavior S) : Prop :=
  M.initial (σ 0) ∧ ∀ n, StutterStep M.step (σ n) (σ (n+1))

/-- Equivalent suffix formulation of TLA+ WF_vars(A) when vars covers the
    entire state. Eventual continuous nonstuttering enablement requires an
    occurrence on that suffix. Not strong fairness and not a bounded timeout. -/
def WeakFair {S : Type} (A : S → S → Prop) (σ : Behavior S) : Prop :=
  ∀ n, (∀ m, n ≤ m → Enabled A (σ m)) →
    ∃ m, n ≤ m ∧ NonStutter A (σ m) (σ (m+1))

def LeadsTo {S : Type} (P Q : S → Prop) (σ : Behavior S) : Prop :=
  ∀ n, P (σ n) → ∃ m, n ≤ m ∧ Q (σ m)

theorem behavior_reachable {S : Type} {M : System S} {σ : Behavior S}
    (h : IsBehavior M σ) (n : Nat) : Reachable M (σ n) := by
  induction n with
  | zero => exact .initial h.1
  | succ n ih =>
    rcases h.2 n with hs | he
    · exact .step ih hs
    · rw [he]; exact ih

/-- State-preserving refresh calls do not count as fair occurrences. -/
theorem stutter_not_occurrence {S : Type} (A : S → S → Prop) (s : S) :
    ¬ NonStutter A s s := fun h => h.2 rfl

/-- A permanent stutter is fair exactly when the nonstuttering action is disabled. -/
theorem constant_fair_iff {S : Type} (A : S → S → Prop) (s : S) :
    WeakFair A (fun _ => s) ↔ ¬ Enabled A s := by
  constructor
  · intro hf he
    obtain ⟨_, _, ho⟩ := hf 0 (fun _ _ => he)
    exact ho.2 rfl
  · intro hd n he
    exact False.elim (hd (he n (Nat.le_refl n)))

/-- Fairness-driven progress. No finite-state bound, rank, or trace sample. -/
theorem leadsTo_of_progress {S : Type} (A : S → S → Prop) (σ : Behavior S)
    (P Q : S → Prop) (fair : WeakFair A σ)
    (enabledUnless : ∀ s, ¬ Q s → Enabled A s)
    (establishes : ∀ s t, ¬ Q s → A s t → Q t) : LeadsTo P Q σ := by
  classical
  intro n _
  apply Classical.byContradiction
  intro h
  have ng : ∀ m, n ≤ m → ¬ Q (σ m) := by
    intro m hm hq
    exact h ⟨m, hm, hq⟩
  obtain ⟨m, hm, ha⟩ := fair n (fun m hm => enabledUnless _ (ng m hm))
  exact ng (m+1) (Nat.le_trans hm (Nat.le_succ m))
    (establishes _ _ (ng m hm) ha.1)

end BizKitRestrictedSemantics
