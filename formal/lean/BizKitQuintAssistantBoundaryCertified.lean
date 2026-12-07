import BizKitQuintAssistantSourceText

namespace BizKitQuintAssistantBoundaryCertified
open BizKitQuintAssistantBoundary
open BizKitAssistantEffectsCorrespondence
open BizKitRestrictedSemantics

def accepted (rows : List String) : Bool := ok (checkRows rows)

theorem pinned_boundary :
    checkInput BizKitQuintAssistantSourceText.input = true :=
  BizKitQuintAssistantSourceText.input_checked

/-- Explicitly scoped receipt: the source-selected action family and
    predicates are certified; the body semantics come from #500. -/
structure CertifiedBoundary (i : Input) : Type where
  checked : checkInput i = true

def bind (i : Input) : Option (CertifiedBoundary i) :=
  if h : checkInput i = true then some ⟨h⟩ else none

theorem pinned_bound : bind BizKitQuintAssistantSourceText.input =
    some ⟨pinned_boundary⟩ := by simp [bind, pinned_boundary]

theorem certified_safety {i : Input} (_ : CertifiedBoundary i)
    {s : QState} (h : Reachable (selectedSystem true) s) :
    boundaryObligation s := selected_safe h

theorem certified_witness {i : Input} (_ : CertifiedBoundary i) :
    ∃ s, Reachable (selectedSystem true) s ∧ ¬ boundaryWitness s := selected_witness

theorem certified_control {i : Input} (_ : CertifiedBoundary i) :
    ∃ s, Reachable (selectedSystem false) s ∧ ¬ boundaryObligation s := selected_control

end BizKitQuintAssistantBoundaryCertified
