import Init

namespace BizKitWaitPostgres

structure Definition where
  opened : Nat
  deadline : Nat
  revision : Nat
  deriving DecidableEq, Repr

inductive Receipt where
  | signal (id time body : Nat)
  | timeout (id time : Nat)
  | cancel (id time : Nat)
  deriving DecidableEq, Repr

def Receipt.id : Receipt → Nat
  | .signal i _ _ | .timeout i _ | .cancel i _ => i

def IsTimeout : Option Receipt → Prop
  | some (.timeout _ _) => True
  | _ => False

structure Row where
  definition : Definition
  receipt : Option Receipt := none
  withdrawn : Option Nat := none
  dispatched : Option Nat := none
  deriving DecidableEq, Repr

inductive Input where
  | signal (id : Nat) (correlated : Bool) (body : Nat)
  | timeout (id : Nat)
  | withdraw (id : Nat)
  | dispatch (id : Nat)
  deriving DecidableEq, Repr

abbrev Result := Row × String

def signal (r : Row) (id : Nat) (correlated : Bool) (body clock : Nat) : Result :=
  if !correlated then (r, "correlation_mismatch")
  else match r.receipt with
  | some receipt =>
    if receipt.id ≠ id then (r, "already_resolved")
    else match receipt with
      | .signal _ _ oldBody =>
        (r, if oldBody = body then "existing" else "input_conflict")
      | _ => (r, "input_conflict")
  | none =>
    if clock < r.definition.opened then (r, "not_open")
    else if r.definition.deadline ≤ clock then (r, "signal_late")
    else ({r with receipt := some (.signal id clock body)}, "resolved")

def timeout (r : Row) (id clock : Nat) : Result :=
  match r.receipt with
  | some receipt =>
    if receipt.id ≠ id then (r, "already_resolved")
    else match receipt with
      | .timeout _ _ => (r, "existing")
      | _ => (r, "input_conflict")
  | none =>
    if clock < r.definition.opened then (r, "not_open")
    else if clock < r.definition.deadline then (r, "not_due")
    else ({r with receipt := some (.timeout id clock)}, "resolved")

def withdraw (r : Row) (id clock : Nat) : Result :=
  match r.receipt with
  | none =>
    if clock < r.definition.opened then (r, "not_open")
    else ({r with receipt := some (.cancel id clock), withdrawn := some id}, "withdrawn")
  | some _ => ({r with withdrawn := some id}, "withdrawn")

def dispatch (r : Row) (id : Nat) : Result :=
  match r.dispatched with
  | some existing =>
    (r, if id = existing then "existing" else "already_dispatched")
  | none =>
    match r.receipt with
    | some (.timeout _ _) => ({r with dispatched := some id}, "dispatch_admitted")
    | _ => (r, "no_pending_reminder")

def decide (r : Row) (input : Input) (clock : Nat) : Result :=
  match r.withdrawn with
  | some id =>
    (r, if input = .withdraw id then "existing" else "consent_withdrawn")
  | none =>
    match input with
    | .signal id correlated body => signal r id correlated body clock
    | .timeout id => timeout r id clock
    | .withdraw id => withdraw r id clock
    | .dispatch id => dispatch r id

def Eligible (d : Definition) : Option Receipt → Prop
  | none => True
  | some (.signal _ atTime _) => d.opened ≤ atTime ∧ atTime < d.deadline
  | some (.timeout _ atTime) => d.opened ≤ atTime ∧ d.deadline ≤ atTime
  | some (.cancel _ atTime) => d.opened ≤ atTime

def CancelBound (r : Row) : Prop :=
  match r.receipt with
  | some (.cancel id _) => r.withdrawn = some id
  | _ => True

def Safe (r : Row) : Prop :=
  Eligible r.definition r.receipt ∧
  (r.withdrawn ≠ none → r.receipt ≠ none) ∧
  (r.dispatched ≠ none → IsTimeout r.receipt) ∧ CancelBound r

def Frame (before after : Row) : Prop :=
  after.definition = before.definition ∧
  (before.receipt ≠ none → after.receipt = before.receipt) ∧
  (before.withdrawn ≠ none → after = before) ∧
  (before.dispatched ≠ none → after.dispatched = before.dispatched) ∧
  (after.dispatched ≠ before.dispatched → before.withdrawn = none ∧ IsTimeout before.receipt)

theorem decision_preserves (r : Row) (i : Input) (clock : Nat) (safe : Safe r) :
    Safe (decide r i clock).1 ∧ Frame r (decide r i clock).1 := by
  cases r with
  | mk d receipt withdrawn dispatched =>
    cases withdrawn with
    | some id =>
      simpa [decide, Frame] using safe
    | none =>
      cases i <;> cases receipt <;>
        simp_all [decide, signal, timeout, withdraw, dispatch, Safe, Frame, Eligible, IsTimeout, CancelBound,
          Receipt.id] <;>
        split <;> simp_all <;>
        grind [Safe, Frame, Eligible, IsTimeout, CancelBound, Receipt.id]

/-- A transaction privately stages a decision over the row it acquired.
Only the owner can publish it. Acquire and rollback leave the projection alone. -/
structure Proposal where
  worker : Nat
  snapshot : Row
  input : Input
  clock : Nat

structure Store where
  committed : Row
  owner : Option Proposal

def LockedSnapshot (s : Store) : Prop :=
  ∀ p, s.owner = some p → p.snapshot = s.committed

inductive TxStep : Store → Store → Prop where
  | acquire (r : Row) (worker : Nat) (i : Input) (clock : Nat) :
      TxStep ⟨r, none⟩ ⟨r, some ⟨worker, r, i, clock⟩⟩
  | commit (r : Row) (p : Proposal) :
      TxStep ⟨r, some p⟩ ⟨(decide p.snapshot p.input p.clock).1, none⟩
  | rollback (r : Row) (p : Proposal) : TxStep ⟨r, some p⟩ ⟨r, none⟩
  | unavailable (s : Store) : TxStep s s

theorem transaction_refines {s t : Store} (lock : LockedSnapshot s) (edge : TxStep s t) :
    LockedSnapshot t ∧
      (t.committed = s.committed ∨
        ∃ i clock, t.committed = (decide s.committed i clock).1) := by
  cases edge with
  | acquire r worker i clock =>
    constructor
    · intro p h
      have equal : Proposal.mk worker r i clock = p := Option.some.inj h
      subst p
      rfl
    · exact Or.inl rfl
  | commit r p =>
    have fresh : p.snapshot = r := lock p rfl
    refine ⟨by simp [LockedSnapshot], Or.inr ⟨p.input, p.clock, ?_⟩⟩
    rw [fresh]
  | rollback r p => exact ⟨by simp [LockedSnapshot], Or.inl rfl⟩
  | unavailable s => exact ⟨lock, Or.inl rfl⟩

theorem transaction_preserves {s t : Store} (lock : LockedSnapshot s)
    (safe : Safe s.committed) (edge : TxStep s t) :
    LockedSnapshot t ∧ Safe t.committed ∧ Frame s.committed t.committed := by
  obtain ⟨nextLock, unchanged | ⟨i, clock, advanced⟩⟩ := transaction_refines lock edge
  · exact ⟨nextLock, unchanged ▸ safe, by rw [unchanged]; simp [Frame]⟩
  · exact ⟨nextLock, advanced ▸ (decision_preserves _ i clock safe).1,
      advanced ▸ (decision_preserves _ i clock safe).2⟩

inductive Reachable (d : Definition) : Store → Prop where
  | init : Reachable d ⟨⟨d, none, none, none⟩, none⟩
  | step : Reachable d s → TxStep s t → Reachable d t

theorem reachable_safety {d : Definition} {s : Store} (h : Reachable d s) :
    LockedSnapshot s ∧ Safe s.committed := by
  induction h with
  | init => simp [LockedSnapshot, Safe, Eligible, CancelBound]
  | step _ edge ih =>
    have h := transaction_preserves ih.1 ih.2 edge
    exact ⟨h.1, h.2.1⟩

def exampleRow : Row := ⟨⟨1, 3, 1⟩, none, none, none⟩

theorem withdrawn_retry_witness :
    let r := (decide exampleRow (.timeout 2) 3).1
    let cancelled := (decide r (.withdraw 3) 4).1
    (decide cancelled (.dispatch 4) 4).2 = "consent_withdrawn" ∧
    (decide cancelled (.dispatch 4) 4).1 = cancelled := by
  exact ⟨rfl, rfl⟩

theorem rollback_witness :
    let p : Proposal := ⟨1, exampleRow, .signal 1 true 1, 2⟩
    let locked : Store := ⟨exampleRow, some p⟩
    Reachable exampleRow.definition locked ∧
      TxStep locked ⟨exampleRow, none⟩ ∧
      (decide p.snapshot p.input p.clock).1.receipt ≠ exampleRow.receipt := by
  exact ⟨Reachable.step Reachable.init (TxStep.acquire _ _ _ _),
    TxStep.rollback _ _, by simp [decide, signal, exampleRow]⟩

theorem stale_write_violates :
    let r := (decide exampleRow (.timeout 2) 3).1
    let cancelled := (decide r (.withdraw 3) 4).1
    let stale := (decide r (.dispatch 4) 4).1
    ¬ Frame cancelled stale := by
  simp [Frame, decide, exampleRow, timeout, withdraw, dispatch, IsTimeout]

def receiptLabel : Option Receipt → List String
  | none => ["-", "-", "-", "-"]
  | some (.signal i t b) => ["signal", toString i, toString t, toString b]
  | some (.timeout i t) => ["timeout", toString i, toString t, "-"]
  | some (.cancel i t) => ["cancel", toString i, toString t, "-"]

def optLabel (o : Option Nat) : String := (o.map toString).getD "-"

def inputLabel : Input → List String
  | .signal i m b => ["signal", toString i, if m then "corr" else "wrong", toString b]
  | .timeout i => ["timeout", toString i, "-", "-"]
  | .withdraw i => ["withdraw", toString i, "-", "-"]
  | .dispatch i => ["dispatch", toString i, "-", "-"]

def rowLabel (r : Row) : List String :=
  receiptLabel r.receipt ++ [optLabel r.withdrawn, optLabel r.dispatched]

def exportCases : IO Unit := do
  let r := exampleRow
  let signaled := (decide r (.signal 1 true 1) 2).1
  let timed := (decide r (.timeout 2) 3).1
  let dispatched := (decide timed (.dispatch 4) 3).1
  let rows := [r, signaled, timed, dispatched,
    (decide r (.withdraw 3) 1).1, (decide signaled (.withdraw 3) 2).1,
    (decide timed (.withdraw 3) 3).1, (decide dispatched (.withdraw 3) 4).1]
  let inputs := [Input.signal 1 true 1, .signal 1 true 2, .signal 1 false 1, .signal 2 true 1,
    .timeout 2, .timeout 1, .withdraw 3, .withdraw 4, .dispatch 4, .dispatch 5]
  for row in rows do
    for input in inputs do
      for clock in [0, 1, 2, 3, 4] do
        let (next, verdict) := decide row input clock
        IO.println (String.intercalate "\t" (rowLabel row ++ inputLabel input ++
          [toString clock, verdict, toString next.definition.revision] ++ rowLabel next))

end BizKitWaitPostgres

def main : IO Unit := BizKitWaitPostgres.exportCases
