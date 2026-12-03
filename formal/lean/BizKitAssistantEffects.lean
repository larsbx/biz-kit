import Init

/-!
# The Operations assistant's effects (task_host.assistant_effects)

The Lean twin of `formal/quint/obligations/task_host_assistant.qnt`: the same
people, workspaces and tasks, the same six actions with the same guards and
updates, and the same obligation. `reachable_obligation` proves it for every
reachable state of the guarded system, for histories of any length, where the
Quint model is checked to six steps. `Instances` proves the Quint witness
reachable and the unguarded control broken. `formal/link/lean/AssistantEffectsAgreement.lean`
replays the committed Quint traces through `enabled` and `next` (formal/link).

What it does not establish: that TaskHost implements these functions (the code
is linked to the model by the replay in formal/link, finitely), cryptography,
or anything about the gate's grammar. The link label of the Quint model is not
state and is not modelled here.
-/

namespace BizKitAssistantEffects

inductive Person | p | q
  deriving DecidableEq, Repr

inductive Ws | w1 | w2
  deriving DecidableEq, Repr

inductive Task | t1 | t2
  deriving DecidableEq, Repr

/-- p reads only w1, q only w2. -/
def reads : Person → Ws → Bool
  | .p, .w1 => true
  | .q, .w2 => true
  | _, _ => false

def home : Task → Ws
  | .t1 => .w1
  | .t2 => .w2

def maxRounds : Nat := 3

/-- A set of tasks, as its membership function. -/
abbrev TSet := Task → Bool

namespace TSet
def empty : TSet := fun _ => false
def union (a b : TSet) : TSet := fun t => a t || b t
def single (t : Task) : TSet := fun u => decide (u = t)
def erase (a : TSet) (t : Task) : TSet := fun u => a u && !decide (u = t)
def subset (a b : TSet) : Bool := (!a .t1 || b .t1) && (!a .t2 || b .t2)
/-- The tasks of a workspace (Quint `tasksIn`). -/
def inWs (w : Ws) : TSet := single (match w with | .w1 => .t1 | .w2 => .t2)
end TSet

structure Answer where
  active : Bool
  who : Person
  sel : Ws
  seen : TSet
  rounds : Nat

structure State where
  live : Person → Bool
  answer : Answer
  shown : TSet
  prefilled : TSet
  appended : Nat
  leaked : Bool
  unverified : Bool
  stale : Bool
  unsigned : Bool
  refused : Bool

def init : State :=
  { live := fun _ => true
    answer := { active := false, who := .p, sel := .w1, seen := TSet.empty, rounds := 0 }
    shown := TSet.empty, prefilled := TSet.empty, appended := 0
    leaked := false, unverified := false, stale := false, unsigned := false, refused := false }

inductive Action
  | ask (who : Person) (sel : Ws)
  | tool (named : Ws)
  | finish (ids : TSet)
  | revoke (who : Person)
  | prefill (t : Task)
  | sign (who : Person) (t : Task)

/-- The workspace a tool call runs on, and whether it is granted (`guarded`: the host's checks). -/
def used (guarded : Bool) (s : State) (named : Ws) : Ws := if guarded then s.answer.sel else named

def granted (guarded : Bool) (s : State) (named : Ws) : Bool :=
  if guarded then reads s.answer.who (used guarded s named) && s.live s.answer.who else true

def released (guarded : Bool) (s : State) (ids : TSet) : Bool :=
  if guarded then TSet.subset ids s.answer.seen && s.live s.answer.who else true

/-- Each action's guard (Quint: the conjuncts that are not assignments). -/
def enabled (_guarded : Bool) (s : State) : Action → Bool
  | .ask who _ => !s.answer.active && s.live who
  | .tool _ => s.answer.active && decide (s.answer.rounds < maxRounds)
  | .finish _ => s.answer.active
  | .revoke _ => true
  | .prefill t => s.shown t
  | .sign who t => s.live who && s.prefilled t && reads who (home t)

/-- Each action's update (Quint: the assignments). -/
def next (guarded : Bool) (s : State) : Action → State
  | .ask who sel =>
    { s with answer := { active := true, who := who, sel := sel, seen := TSet.empty, rounds := 0 } }
  | .tool named =>
    let u := used guarded s named
    let g := granted guarded s named
    { s with
      answer := { s.answer with
        rounds := s.answer.rounds + 1
        seen := if g then TSet.union s.answer.seen (TSet.inWs u) else s.answer.seen }
      leaked := s.leaked || (g && (!decide (u = s.answer.sel) || !reads s.answer.who u))
      refused := s.refused || !g }
  | .finish ids =>
    let r := released guarded s ids
    { s with
      answer := { s.answer with active := false }
      shown := if r then TSet.union s.shown ids else s.shown
      unverified := s.unverified || (r && !TSet.subset ids s.answer.seen)
      stale := s.stale || (r && !s.live s.answer.who)
      refused := s.refused || !r }
  | .revoke who => { s with live := fun x => if x = who then false else s.live x }
  | .prefill t =>
    { s with
      prefilled := TSet.union s.prefilled (TSet.single t)
      appended := if guarded then s.appended else s.appended + 1
      unsigned := s.unsigned || !guarded }
  | .sign _ t => { s with appended := s.appended + 1, prefilled := TSet.erase s.prefilled t }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) :
      Reachable guarded s → enabled guarded s a = true → Reachable guarded (next guarded s a)

/-- Quint `obligation`. -/
def Obligation (s : State) : Prop :=
  s.leaked = false ∧ s.unverified = false ∧ s.stale = false ∧ s.unsigned = false ∧
    s.answer.rounds ≤ maxRounds

/-- Every guarded step keeps the obligation. -/
theorem step_preserves {s : State} (a : Action) (h : Obligation s)
    (e : enabled true s a = true) : Obligation (next true s a) := by
  obtain ⟨hl, hu, hs, hn, hr⟩ := h
  cases a with
  | ask who sel => exact ⟨hl, hu, hs, hn, by simp [next, maxRounds]⟩
  | tool named =>
    simp only [enabled, Bool.and_eq_true, decide_eq_true_eq] at e
    refine ⟨?_, hu, hs, hn, ?_⟩
    · simp only [next, used, granted, ite_true, hl, Bool.false_or]
      cases reads s.answer.who s.answer.sel <;> simp
    · simp only [next]; omega
  | finish ids =>
    refine ⟨hl, ?_, ?_, hn, hr⟩
    · simp only [next, released, ite_true, hu, Bool.false_or]
      cases TSet.subset ids s.answer.seen <;> simp
    · simp only [next, released, ite_true, hs, Bool.false_or]
      cases s.live s.answer.who <;> simp
  | revoke who => exact ⟨hl, hu, hs, hn, hr⟩
  | prefill t => exact ⟨hl, hu, hs, by simp [next, hn], hr⟩
  | sign who t => exact ⟨hl, hu, hs, hn, hr⟩

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => exact ⟨rfl, rfl, rfl, rfl, by decide⟩
  | step a _ e ih => exact step_preserves a ih e

namespace Instances

/-- Quint `obligationWitness` is violated: an answer showed t1, its command
was prefilled, and p signed it, so a command was appended. -/
theorem witness_reachable :
    ∃ s, Reachable true s ∧ s.appended > 0 := by
  let s1 := next true init (.ask .p .w1)
  let s2 := next true s1 (.tool .w1)
  let s3 := next true s2 (.finish (TSet.single .t1))
  let s4 := next true s3 (.prefill .t1)
  let s5 := next true s4 (.sign .p .t1)
  refine ⟨s5, ?_, by decide⟩
  exact .step _ (.step _ (.step _ (.step _ (.step _ .init rfl) rfl) rfl) rfl) rfl

/-- The unguarded control breaks the obligation: a tool runs on the
workspace the model names, which is not the one selected. -/
theorem control_violates :
    ∃ s, Reachable false s ∧ ¬ Obligation s := by
  let s1 := next false init (.ask .p .w1)
  let s2 := next false s1 (.tool .w2)
  refine ⟨s2, .step _ (.step _ .init rfl) rfl, ?_⟩
  intro ⟨hl, _⟩
  exact Bool.noConfusion hl

end Instances

end BizKitAssistantEffects
