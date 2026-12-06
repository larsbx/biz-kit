import BizKitOperationsChat
import BizKitRestrictedSemantics

/-! Reviewed typed transcription of OperationsChat.tla, not a TLA+ parser.
    Place values must be distinct from none/tile/detached. -/
namespace BizKitOperationsChatCorrespondence
open BizKitOperationsChat
open BizKitRestrictedSemantics
variable {P : Type} [DecidableEq P]

def sourceInit : State P :=
  { chatAt := none, expanded := fun _ => false, snapshot := true,
    slots := fun _ => false, parent := .tile, lost := false }

def sourceGuard (s : State P) : Action P → Bool
  | .expand p => s.snapshot && !s.expanded p
  | .collapse p => s.snapshot && s.expanded p
  | .ask p => s.snapshot && s.expanded p
  | .dock => match s.parent with | .panel _ => true | _ => false
  | .refreshWithout | .refreshWith => true

def sourceRender (b : Bugs) (s : State P) (target : Option P)
    (exp : P → Bool) (snap : Bool) : State P :=
  let rebuilt := snap || !b.earlyReturn
  let detached := if rebuilt && (match s.parent with | .panel _ => true | _ => false)
    then Parent.detached else s.parent
  let newSlots := if !rebuilt then s.slots
    else fun q => snap && decide (target = some q) && exp q
  let home := match target with
    | some p => if newSlots p then Parent.panel p else .tile
    | none => .tile
  let found := !(b.lookup && decide (detached = .detached))
  { chatAt := target, expanded := exp, snapshot := snap, slots := newSlots,
    parent := if found then home else detached, lost := s.lost || !found }

def sourceNext (b : Bugs) (s : State P) : Action P → State P
  | .expand p => sourceRender b s s.chatAt (fun q => s.expanded q || decide (q = p)) s.snapshot
  | .collapse p => sourceRender b s (if s.chatAt = some p then none else s.chatAt)
      (fun q => s.expanded q && !decide (q = p)) s.snapshot
  | .ask p => sourceRender b s (some p) s.expanded s.snapshot
  | .dock => sourceRender b s none s.expanded s.snapshot
  | .refreshWithout => sourceRender b s s.chatAt s.expanded false
  | .refreshWith => sourceRender b s s.chatAt s.expanded true

theorem initial_eq : (sourceInit : State P) = init := rfl

theorem guard_eq (s : State P) (a : Action P) : sourceGuard s a = enabled s a := by
  cases a <;> rfl

theorem next_eq (b : Bugs) (s : State P) (a : Action P) : sourceNext b s a = next b s a := by
  cases a <;> rfl

def source (b : Bugs) : System (State P) where
  initial s := s = sourceInit
  step s t := ∃ a, sourceGuard s a = true ∧ t = sourceNext b s a

def twin (b : Bugs) : System (State P) where
  initial s := s = init
  step s t := ∃ a, enabled s a = true ∧ t = next b s a

theorem certificate (b : Bugs) : Certificate (source (P := P) b) (twin b) id := by
  constructor
  · intro s h; exact h
  · intro t h; exact ⟨t, h, rfl⟩
  · intro s t h
    obtain ⟨a, hg, hn⟩ := h
    exact ⟨a, (guard_eq s a) ▸ hg, hn.trans (next_eq b s a)⟩
  · intro s t h
    obtain ⟨a, hg, hn⟩ := h
    exact ⟨t, ⟨a, (guard_eq s a).symm ▸ hg, hn.trans (next_eq b s a).symm⟩, rfl⟩

theorem twin_reachable (b : Bugs) {s : State P}
    (h : BizKitRestrictedSemantics.Reachable (twin b) s) : BizKitOperationsChat.Reachable b s := by
  induction h with
  | initial hi =>
    change _ = init at hi
    rw [hi]; exact .init
  | step _ hs ih =>
    obtain ⟨a, hg, hn⟩ := hs
    rw [hn]; exact .step a ih hg

/-- Source invariant on the typed carrier: TypeOK is built into the types. -/
def SourceInvariant (s : State P) : Prop :=
  s.lost = false ∧ s.parent ≠ .detached ∧
  (∀ p, s.slots p = true → s.chatAt = some p) ∧
  (∀ p, s.chatAt = some p → s.slots p = true → s.parent = .panel p) ∧
  ((∀ p, s.chatAt = some p → s.slots p = false) → s.parent = .tile)

theorem invariant_eq (s : State P) : SourceInvariant s ↔ Placed s := Iff.rfl

theorem source_safe {s : State P}
    (h : BizKitRestrictedSemantics.Reachable (source fixed) s) : SourceInvariant s :=
  (invariant_eq s).mpr (reachable_placed (twin_reachable fixed (forward (certificate fixed) h)))

/-- A substituted translation that maps RefreshWith to RefreshWithout cannot
    satisfy the all-state action certificate. -/
theorem substitution_rejected :
    sourceNext fixed (sourceInit : State Bool) .refreshWith ≠
      next fixed (sourceInit : State Bool) .refreshWithout := by
  intro h
  have e := congrArg State.snapshot h
  exact Bool.noConfusion e

end BizKitOperationsChatCorrespondence
