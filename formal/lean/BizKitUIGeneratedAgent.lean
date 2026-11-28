import BizKitUIComposition

namespace BizKitUI.GeneratedAgent

structure Definition where
  scope : Nat
  digest : Nat
  deriving DecidableEq, Repr

structure Review where
  scope : Nat
  digest : Nat
  active : Bool
  presentationOnly : Bool
  deriving DecidableEq, Repr

def eligible (d : Definition) (r : Review) (scope : Nat) : Bool :=
  decide (d.scope = scope ∧ r.scope = scope ∧ d.digest = r.digest ∧
    r.active = true ∧ r.presentationOnly = true)

theorem eligible_sound (d : Definition) (r : Review) (scope : Nat)
    (h : eligible d r scope = true) :
    d.scope = scope ∧ r.scope = scope ∧ d.digest = r.digest ∧
    r.active = true ∧ r.presentationOnly = true := by
  simpa [eligible] using h

theorem substituted_definition_refused (d : Definition) (r : Review) (scope : Nat)
    (h : d.digest ≠ r.digest) : eligible d r scope = false := by
  simp [eligible, h]

theorem revoked_review_refused (d : Definition) (r : Review) (scope : Nat)
    (h : r.active = false) : eligible d r scope = false := by simp [eligible, h]

theorem wrong_scope_refused (d : Definition) (r : Review) (scope : Nat)
    (h : d.scope ≠ scope) : eligible d r scope = false := by simp [eligible, h]

-- Independent run authorization is intentionally not synthesized by review.
structure Authority where
  read : Bool
  execute : Bool
  toolWrite : Bool
  deriving DecidableEq, Repr

def admitPresentation (a : Authority) (_d : Definition) (_r : Review) : Authority := a

theorem presentation_preserves_authority (a : Authority) (d : Definition) (r : Review) :
    admitPresentation a d r = a := rfl

end BizKitUI.GeneratedAgent
