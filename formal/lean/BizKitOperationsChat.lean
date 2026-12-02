import Init

/-!
# Where the Operations assistant's chat is (task_host.chat_placement)

The Lean twin of `formal/tla/OperationsChat.tla`: the same six actions, the
same render (rebuild the panels, then place the chat), and the same two bug
constants. TLC checks the model exhaustively for two places; here the places
are any type with decidable equality, so `reachable_placed` holds for any
number of panels and histories of any length. `Instances` re-proves TLC's
witness and shows each bug constant breaks its invariant.
`formal/link/lean/OperationsChatAgreement.lean` replays the committed TLC
paths through `enabled` and `next` (formal/link).

Not established: the liveness property `Returns` (TLC checks it under
fairness), or that operations.js implements these functions (the browser
replay links them, finitely).
-/

namespace BizKitOperationsChat

/-- Where the chat's root node is. -/
inductive Parent (P : Type) | tile | detached | panel (p : P)
  deriving DecidableEq, Repr

structure State (P : Type) where
  chatAt : Option P
  expanded : P → Bool
  snapshot : Bool
  slots : P → Bool
  parent : Parent P
  lost : Bool

/-- The two faults TLC's bug configurations re-introduce. -/
structure Bugs where
  lookup : Bool
  earlyReturn : Bool

def fixed : Bugs := { lookup := false, earlyReturn := false }

variable {P : Type} [DecidableEq P]

def init : State P :=
  { chatAt := none, expanded := fun _ => false, snapshot := true, slots := fun _ => false,
    parent := .tile, lost := false }

def isPlace : Parent P → Bool
  | .panel _ => true
  | _ => false

/-- One render with the state it is given: rebuild the panels, then placeChat. -/
def render (b : Bugs) (s : State P) (target : Option P) (exp : P → Bool) (snap : Bool) : State P :=
  let rebuilt := snap || !b.earlyReturn
  let torn := if rebuilt && isPlace s.parent then Parent.detached else s.parent
  let slots : P → Bool :=
    if !rebuilt then s.slots
    else fun q => snap && decide (target = some q) && exp q
  let home := match target with
    | some p => if slots p then Parent.panel p else .tile
    | none => .tile
  let found := !(b.lookup && decide (torn = .detached))
  { chatAt := target, expanded := exp, snapshot := snap, slots := slots,
    parent := if found then home else torn, lost := s.lost || !found }

inductive Action (P : Type)
  | expand (p : P) | collapse (p : P) | ask (p : P) | dock | refreshWithout | refreshWith

def enabled (s : State P) : Action P → Bool
  | .expand p => s.snapshot && !s.expanded p
  | .collapse p => s.snapshot && s.expanded p
  | .ask p => s.snapshot && s.expanded p
  | .dock => isPlace s.parent
  | .refreshWithout => true
  | .refreshWith => true

def next (b : Bugs) (s : State P) : Action P → State P
  | .expand p => render b s s.chatAt (fun q => s.expanded q || decide (q = p)) s.snapshot
  | .collapse p =>
    render b s (if s.chatAt = some p then none else s.chatAt)
      (fun q => s.expanded q && !decide (q = p)) s.snapshot
  | .ask p => render b s (some p) s.expanded s.snapshot
  | .dock => render b s none s.expanded s.snapshot
  | .refreshWithout => render b s s.chatAt s.expanded false
  | .refreshWith => render b s s.chatAt s.expanded true

inductive Reachable (b : Bugs) : State P → Prop
  | init : Reachable b init
  | step {s : State P} (a : Action P) : Reachable b s → enabled s a = true → Reachable b (next b s a)

/-- TLC's ChatAttached, ChatWhereAsked and NoOrphanSlot together. -/
def Placed (s : State P) : Prop :=
  s.lost = false ∧ s.parent ≠ .detached ∧
  (∀ q, s.slots q = true → s.chatAt = some q) ∧
  (∀ p, s.chatAt = some p → s.slots p = true → s.parent = .panel p) ∧
  ((∀ p, s.chatAt = some p → s.slots p = false) → s.parent = .tile)

/-- Where a bug-free render puts the chat. -/
def placed (target : Option P) (exp : P → Bool) (snap : Bool) : Parent P :=
  match target with
  | some p => if snap && exp p then .panel p else .tile
  | none => .tile

/-- A bug-free render, in closed form: slots only under the target, the chat placed, nothing lost. -/
theorem render_fixed (s : State P) (target : Option P) (exp : P → Bool) (snap : Bool) :
    render fixed s target exp snap =
      { chatAt := target, expanded := exp, snapshot := snap,
        slots := fun q => snap && decide (target = some q) && exp q,
        parent := placed target exp snap, lost := s.lost } := by
  cases target with
  | none => simp [render, fixed, placed]
  | some p =>
    simp only [render, fixed, placed, Bool.not_false, Bool.or_true, Bool.not_true,
      Bool.false_and, Bool.not_false, ite_true, Bool.false_eq_true, ite_false, Bool.or_false]
    cases snap <;> cases exp p <;> simp

/-- Without the bugs, every render leaves the chat placed (given it was not lost). -/
theorem render_placed (s : State P) (target : Option P) (exp : P → Bool) (snap : Bool)
    (h : s.lost = false) : Placed (render fixed s target exp snap) := by
  rw [render_fixed]
  refine ⟨h, ?_, ?_, ?_, ?_⟩
  · cases target with
    | none => simp [placed]
    | some p => simp only [placed]; split <;> simp
  · intro q hq
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hq
    exact hq.1.2
  · intro p hp hs
    simp only at hp hs
    subst hp
    simp only [decide_true, Bool.and_true, Bool.and_eq_true] at hs
    simp [placed, hs.1, hs.2]
  · intro hnone
    cases target with
    | none => rfl
    | some p =>
      have hp := hnone p rfl
      simp only [decide_true, Bool.and_true] at hp
      simp [placed, hp]

/-- The model theorem: every reachable state of the fixed page has its chat placed. -/
theorem reachable_placed {s : State P} (h : Reachable fixed s) : Placed s := by
  induction h with
  | init =>
    refine ⟨rfl, by simp [init], by simp [init], by simp [init], by simp [init]⟩
  | step a _ _ ih =>
    cases a <;> exact render_placed _ _ _ _ ih.1

namespace Instances

/-- TLC's NeverInline is violated: the chat does reach a task's panel. -/
theorem inline_reachable : ∃ s : State Bool, Reachable fixed s ∧ s.parent = .panel true :=
  ⟨_, .step (.ask true) (.step (.expand true) .init rfl) rfl, rfl⟩

/-- BugLookup: finding the chat by id loses it at the next render. -/
theorem lookup_loses_chat :
    ∃ s : State Bool, Reachable { lookup := true, earlyReturn := false } s ∧ s.lost = true :=
  ⟨_, .step .refreshWith (.step (.ask true) (.step (.expand true) .init rfl) rfl) rfl, rfl⟩

/-- BugEarlyReturn: docking during a snapshot-less page leaves an orphan slot. -/
theorem early_return_orphans :
    ∃ s : State Bool, Reachable { lookup := false, earlyReturn := true } s ∧
      ∃ q, s.slots q = true ∧ s.chatAt ≠ some q :=
  ⟨_, .step .dock (.step .refreshWithout (.step (.ask true) (.step (.expand true) .init rfl) rfl) rfl) rfl,
    true, rfl, by decide⟩

end Instances

end BizKitOperationsChat
