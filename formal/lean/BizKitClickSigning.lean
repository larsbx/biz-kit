import Std

namespace BizKitClickSigning
-- One consent episode, abstracting the complete semantic command group to a
-- natural-number identifier. Freshness is monotone within this episode.
structure State where
  clicked : Bool := false
  expected : Nat := 0
  governance : Bool := false
  prepared : Bool := false
  actual : Nat := 0
  fresh : Bool := true
  confirmed : Bool := false
  signed : Nat := 0
  bad : Bool := false
  appended : Nat := 0
  settled : Bool := false
  deriving DecidableEq, Repr

inductive Act where
  | prefill | click (command : Nat) (governance : Bool)
  | prepare (command : Nat) | invalidate | confirm | cancel
  | sign | admit | refuse | duplicate
  deriving DecidableEq, Repr

def initial : State := {}

def eligible (s : State) : Bool :=
  s.clicked && s.prepared && s.expected == s.actual && s.fresh &&
    (!s.governance || s.confirmed) && s.signed == 0 && !s.settled

def next (s : State) (a : Act) (guarded : Bool := true) : State :=
  match a with
  | .prefill | .duplicate => s
  | .click c g => if !s.clicked && !s.settled then
      {s with clicked := true, expected := c, governance := g} else s
  | .prepare c => if !s.prepared && !s.settled && s.signed == 0 then
      {s with prepared := true, actual := c} else s
  | .invalidate => {s with fresh := false}
  | .confirm => if s.clicked && s.prepared && s.governance && !s.settled then
      {s with confirmed := true} else s
  | .cancel => {s with settled := true}
  | .sign => if eligible s || (!guarded && s.prepared && !s.settled) then
      {s with signed := s.signed + 1, bad := s.bad || !eligible s} else s
  | .admit => if s.signed == 1 && !s.settled then
      {s with appended := 1, settled := true} else s
  | .refuse => if s.signed == 1 && !s.settled then {s with settled := true} else s

def Safe (s : State) : Prop := s.signed ≤ 1 ∧ s.bad = false ∧ s.appended ≤ s.signed

theorem initial_safe : Safe initial := by simp [Safe, initial]

theorem step_safe (s : State) (a : Act) (h : Safe s) : Safe (next s a) := by
  obtain ⟨h₁, h₂, h₃⟩ := h
  cases a with
  | sign =>
    by_cases he : eligible s = true
    · have h0 : s.signed = 0 := by simp [eligible] at he; omega
      simp [next, he, Safe, h0, h₂]; omega
    · simp [next, he, Safe, h₁, h₂, h₃]
  | _ => simp only [next] <;> (try split) <;> simp_all [Safe] <;> omega

inductive Reachable : State → Prop where
  | init : Reachable initial
  | step {s : State} : Reachable s → (a : Act) → Reachable (next s a)

theorem reachable_obligation {s : State} (h : Reachable s) : Safe s := by
  induction h with
  | init => exact initial_safe
  | step _ a ih => exact step_safe _ a ih

def replay (xs : List Act) (guarded : Bool := true) : State :=
  xs.foldl (fun s a => next s a guarded) initial

theorem witness : (replay [.click 1 false, .prepare 1, .sign, .admit]).appended = 1 := by decide

theorem substitution_control : (replay [.click 0 false, .prepare 1, .sign] false).bad = true := by decide

theorem prefill_control : (replay [.prefill, .prepare 1, .sign] false).bad = true := by decide

theorem governance_control : (replay [.click 1 true, .prepare 1, .sign] false).bad = true := by decide

theorem stale_control : (replay [.click 1 false, .prepare 1, .invalidate, .sign] false).bad = true := by decide

theorem duplicate_control : (replay [.click 1 false, .prepare 1, .sign, .sign] false).signed = 2 := by decide
end BizKitClickSigning
