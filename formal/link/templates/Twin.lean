import Init

/-!
# {{ID}}: the Lean twin of formal/quint/obligations/{{APP}}_{{NAME}}.qnt

The same items, the same action with the same guard and update, and the same
obligation. `reachable_obligation` proves it for every reachable state of the
guarded system, for histories of any length; `Instances` proves the Quint
witness reachable and the unguarded control broken.
`formal/link/lean/{{LEANAGREE}}.lean` replays the committed Quint traces
through `enabled` and `next` (formal/link stage I6).
-/

namespace {{LEANMOD}}

inductive Item | a | b
  deriving DecidableEq, Repr

structure State where
  done : Item → Bool
  violated : Bool

def init : State := { done := fun _ => false, violated := false }

inductive Action | act (x : Item)

/-- Quint: `act` is always enabled; a refused request changes nothing. -/
def enabled (_s : State) : Action → Bool
  | .act _ => true

def next (guarded : Bool) (s : State) : Action → State
  | .act x =>
    if !s.done x || !guarded then
      { done := fun y => s.done y || decide (y = x), violated := s.violated || s.done x }
    else s

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true → Reachable guarded (next guarded s a)

/-- Quint `obligation`. -/
def Obligation (s : State) : Prop := s.violated = false

theorem step_preserves {s : State} (a : Action) (h : Obligation s) : Obligation (next true s a) := by
  cases a with
  | act x =>
    unfold Obligation at h ⊢
    cases hx : s.done x <;> simp [next, hx, h]

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => rfl
  | step a _ _ ih => exact step_preserves a ih

namespace Instances

/-- Quint `obligationWitness` is violated: every item is done. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.done .a = true ∧ s.done .b = true :=
  ⟨_, .step (.act .b) (.step (.act .a) .init rfl) rfl, rfl, rfl⟩

/-- The unguarded control breaks the obligation: acting twice on one item. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.act .a) (.step (.act .a) .init rfl) rfl, by simp [Obligation, next, init]⟩

end Instances

end {{LEANMOD}}
