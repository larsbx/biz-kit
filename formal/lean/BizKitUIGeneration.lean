import BizKitUIGeneratedAgent

namespace BizKitUI.Generation

structure Receipt where
  candidate : Nat
  obligation : Nat
  checker : Nat
  passed : Bool
  deriving DecidableEq, Repr

def receiptMatches (candidate producer checker obligation : Nat) (r : Receipt) : Bool :=
  decide (r.candidate = candidate ∧ r.obligation = obligation ∧
    r.checker = checker ∧ checker ≠ producer ∧ r.passed = true)

def covered (candidate producer checker : Nat) (obligations : List Nat)
    (receipts : List Receipt) : Prop :=
  ∀ o ∈ obligations, ∃ r ∈ receipts, receiptMatches candidate producer checker o r = true

theorem matched_receipt_sound (candidate producer checker obligation : Nat)
    (r : Receipt) (h : receiptMatches candidate producer checker obligation r = true) :
    r.candidate = candidate ∧ r.obligation = obligation ∧ r.checker = checker ∧
      checker ≠ producer ∧ r.passed = true := by
  simpa [receiptMatches] using h

theorem covered_obligation_has_independent_receipt
    (candidate producer checker : Nat) (obligations : List Nat) (receipts : List Receipt)
    (h : covered candidate producer checker obligations receipts) (o : Nat) (ho : o ∈ obligations) :
    ∃ r ∈ receipts, r.candidate = candidate ∧ r.obligation = o ∧ r.checker ≠ producer := by
  obtain ⟨r, hr, hm⟩ := h o ho
  have hs := matched_receipt_sound candidate producer checker o r hm
  exact ⟨r, hr, hs.1, hs.2.1, by rw [hs.2.2.1]; exact hs.2.2.2.1⟩

theorem missing_receipt_refuses (candidate producer checker : Nat) (obligations : List Nat)
    (receipts : List Receipt) (o : Nat) (ho : o ∈ obligations)
    (missing : ∀ r ∈ receipts, receiptMatches candidate producer checker o r = false) :
    ¬ covered candidate producer checker obligations receipts := by
  intro h
  obtain ⟨r, hr, hm⟩ := h o ho
  rw [missing r hr] at hm
  contradiction

end BizKitUI.Generation
