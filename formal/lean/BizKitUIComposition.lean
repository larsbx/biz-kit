import BizKitUI

namespace BizKitUI.Composition

-- Abstract admitted component catalog; the host must establish this input.
structure Component where
  id : Nat
  scope : Nat
  deriving DecidableEq, Repr

def resolve (catalog : List Component) (scope id : Nat) : List Component :=
  catalog.filter (fun c => decide (c.scope = scope ∧ c.id = id))

def assemble (catalog : List Component) (scope : Nat) (ids : List Nat) : List Component :=
  ids.flatMap (resolve catalog scope)

theorem resolve_sound (catalog : List Component) (scope id : Nat) (c : Component)
    (h : c ∈ resolve catalog scope id) :
    c ∈ catalog ∧ c.scope = scope ∧ c.id = id := by
  simpa [resolve, List.mem_filter] using h

theorem assemble_no_new_component (catalog : List Component) (scope : Nat) (ids : List Nat)
    (c : Component) (h : c ∈ assemble catalog scope ids) :
    c ∈ catalog ∧ c.scope = scope := by
  simp only [assemble, List.mem_flatMap] at h
  obtain ⟨id, _, hc⟩ := h
  exact ⟨(resolve_sound catalog scope id c hc).1, (resolve_sound catalog scope id c hc).2.1⟩

theorem assemble_scope_preserved (catalog : List Component) (scope : Nat) (ids : List Nat)
    (c : Component) (h : c ∈ assemble catalog scope ids) : c.scope = scope :=
  (assemble_no_new_component catalog scope ids c h).2

end BizKitUI.Composition
