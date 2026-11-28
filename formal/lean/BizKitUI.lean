import Std

namespace BizKitUI

inductive Mode where
  | context | input | internal
  deriving DecidableEq, Repr

inductive Kind where
  | text | integer | positiveInteger | hash | pubkey | bool | bytes | opaque
  deriving DecidableEq, Repr

structure Field where
  name : String
  kind : Kind
  required : Bool
  mode : Mode
  deriving DecidableEq, Repr

def wellFormed (f : Field) : Bool :=
  decide (f.name ≠ "") && !(f.required && decide (f.mode = .internal))

-- Rows are normalized by name by the host adapter. The trusted policy is a
-- separate input, not a claim supplied by a descriptor.
def check : List Field → List Field → Bool
  | [], [] => true
  | d :: ds, r :: rs => (wellFormed d && decide (d = r)) && check ds rs
  | _, _ => false

theorem check_sound (ds rs : List Field) (h : check ds rs = true) :
    ds = rs := by
  induction ds generalizing rs with
  | nil =>
    cases rs with
    | nil => rfl
    | cons r rs => simp [check] at h
  | cons d ds ih =>
    cases rs with
    | nil => simp [check] at h
    | cons r rs =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at h
      have head : d = r := h.1.2
      have tail : ds = rs := ih rs h.2
      rw [head, tail]

theorem check_complete (rs : List Field)
    (h : ∀ f ∈ rs, wellFormed f = true) : check rs rs = true := by
  induction rs with
  | nil => rfl
  | cons r rs ih =>
    have hr := h r (by simp)
    have ht : ∀ f ∈ rs, wellFormed f = true := by
      intro f hf
      exact h f (by simp [hf])
    simp [check, hr, ih ht]

theorem accepted_field_wellFormed (ds rs : List Field)
    (h : check ds rs = true) (f : Field) (hf : f ∈ ds) :
    wellFormed f = true := by
  induction ds generalizing rs with
  | nil => simp at hf
  | cons d ds ih =>
    cases rs with
    | nil => simp [check] at h
    | cons r rs =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at h
      rcases List.mem_cons.mp hf with heq | ht
      · rw [heq]
        exact h.1.1
      · exact ih rs h.2 ht

def inputFields (fs : List Field) : List Field :=
  fs.filter (fun f => decide (f.mode = .input))

theorem input_policy_exact (ds rs : List Field) (h : check ds rs = true) :
    inputFields ds = inputFields rs := by rw [check_sound ds rs h]

theorem coverage_exact (ds rs : List Field) (h : check ds rs = true) :
    ds.map Field.name = rs.map Field.name := by rw [check_sound ds rs h]

theorem unique_names_preserved (ds rs : List Field) (h : check ds rs = true)
    (unique : (rs.map Field.name).Nodup) : (ds.map Field.name).Nodup := by
  rw [coverage_exact ds rs h]
  exact unique

theorem changed_mapping_refused (ds rs : List Field) (h : ds ≠ rs) :
    check ds rs = false := by
  cases hc : check ds rs with
  | false => rfl
  | true => exact False.elim (h (check_sound ds rs hc))

theorem context_cannot_be_input (ds rs : List Field) (h : check ds rs = true)
    (f : Field) (hf : f ∈ ds) (hc : f.mode = .context) :
    f ∉ inputFields rs := by
  rw [← check_sound ds rs h]
  simp [inputFields, hc]

end BizKitUI
