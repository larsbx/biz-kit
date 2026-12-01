import BizKitUI

namespace BizKitUI.Values

def maxSafe : Int := 9007199254740991

def safeWire (lo hi n : Int) : Bool :=
  decide (lo ≤ n ∧ n ≤ hi ∧ -maxSafe ≤ n ∧ n ≤ maxSafe)

theorem safeWire_sound (lo hi n : Int) (h : safeWire lo hi n = true) :
    lo ≤ n ∧ n ≤ hi ∧ -maxSafe ≤ n ∧ n ≤ maxSafe := by
  simpa [safeWire] using h

theorem safeWire_complete (lo hi n : Int)
    (h : lo ≤ n ∧ n ≤ hi ∧ -maxSafe ≤ n ∧ n ≤ maxSafe) :
    safeWire lo hi n = true := by simp [safeWire, h]

theorem unsafe_positive_refused (lo hi n : Int) (h : maxSafe < n) :
    safeWire lo hi n = false := by
  have hn : ¬ n ≤ maxSafe := Int.not_le.mpr h
  simp [safeWire, hn]

theorem unsafe_negative_refused (lo hi n : Int) (h : n < -maxSafe) :
    safeWire lo hi n = false := by
  have hn : ¬ -maxSafe ≤ n := Int.not_le.mpr h
  simp [safeWire, hn]

inductive Presence where
  | absent | null | value
  deriving DecidableEq, Repr

def allowed (required nullable : Bool) (p : Presence) : Bool :=
  match p with
  | .absent => !required
  | .null => nullable
  | .value => true

theorem required_not_absent (nullable : Bool) :
    allowed true nullable .absent = false := rfl

theorem nonnullable_not_null (required : Bool) :
    allowed required false .null = false := rfl

theorem nullable_required_distinguishes_absence :
    allowed true true .null = true ∧ allowed true true .absent = false := by decide

theorem optional_nonnullable_distinguishes_null :
    allowed false false .absent = true ∧ allowed false false .null = false := by decide

end BizKitUI.Values
