import BizKitUIValues

namespace BizKitUI.Quantities

structure Quantity where
  numerator : Int
  denominator : Nat
  unit : String
  deriving DecidableEq, Repr

def canonical (q : Quantity) : Prop :=
  0 < q.denominator ∧ Nat.gcd q.numerator.natAbs q.denominator = 1

def integral (q : Quantity) (unit : String) : Option Int :=
  if q.denominator = 1 ∧ q.unit = unit then some q.numerator else none

theorem integral_sound (q : Quantity) (u : String) (n : Int)
    (h : integral q u = some n) :
    q.denominator = 1 ∧ q.unit = u ∧ q.numerator = n := by
  unfold integral at h
  split at h
  · rename_i hc
    exact ⟨hc.1, hc.2, Option.some.inj h⟩
  · simp at h

theorem integral_complete (q : Quantity) (u : String)
    (h : q.denominator = 1 ∧ q.unit = u) :
    integral q u = some q.numerator := by simp [integral, h]

theorem fractional_refused (q : Quantity) (u : String)
    (h : q.denominator ≠ 1) : integral q u = none := by simp [integral, h]

theorem unit_substitution_refused (q : Quantity) (u : String)
    (h : q.unit ≠ u) : integral q u = none := by simp [integral, h]

theorem canonical_zero_denominator_one (q : Quantity)
    (h : canonical q) (z : q.numerator = 0) : q.denominator = 1 := by
  have g := h.2
  simpa [z] using g

end BizKitUI.Quantities
