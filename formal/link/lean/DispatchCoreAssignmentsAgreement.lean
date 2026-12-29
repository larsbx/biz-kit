import Lean.Data.Json
import BizKitDispatchCoreAssignments

/-!
# Quint and Lean agree on the committed traces (dispatch_core.assignments)

Every step of the committed Quint traces is a request to the Lean domain, whose `next` must
reach the state Quint reached (rendered in Quint's terms, the link label dropped). The step is
also given to `indexed`, the machine with an index, which must give the domain's verdict and
reach the same assignments: `indexed_satisfies` proves it, and here it is run.
Run: `python3 -I formal/link/link.py agree dispatch_core.assignments`.
-/

open Lean BizKitDomainSpec BizKitDispatchCoreAssignments

namespace DispatchCoreAssignmentsAgreement

def number (all : List String) (s : String) : Except String Nat :=
  match all.idxOf? s with
  | some n => pure n
  | none => throw s!"unknown name {s}"

def tenants := ["t1", "t2"]
def ids := ["a1", "a2"]
def things := ["x", "y"]

def optional (s : String) : Except String (Option Nat) :=
  if s == "none" then pure none else some <$> number things s

/-- The dispatcher's key, and the same key id with another public key. -/
def disp : Actor := .key 1 1
def impostor : Actor := .key 1 2
/-- Governance's key id with another public key: not declared, so any other signer. -/
def govImpostor : Actor := .key 0 2

def nameOf (all : List String) (n : Nat) : Json := Json.str (all.getD n "?")

def statusName : Status → String
  | .planned => "PLANNED" | .active => "ACTIVE" | .completed => "COMPLETED"
  | .cancelled => "CANCELLED"

def renderRow : Option Row → Json
  | none => Json.mkObj [("status", "NONE"), ("version", toJson 0), ("operator", "none"),
      ("vehicle", "none"), ("trailer", "none")]
  | some r => Json.mkObj [("status", statusName r.status), ("version", toJson r.version),
      ("operator", nameOf things r.holds.operator),
      ("vehicle", (r.holds.vehicle.map (nameOf things)).getD "none"),
      ("trailer", (r.holds.trailer.map (nameOf things)).getD "none")]

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("granted", Json.arr (tenants.zipIdx.filterMap fun (t, n) =>
      if s.grants.contains ⟨n, 1, 1⟩ then some (Json.str t) else none).toArray),
    ("rows", Json.mkObj (tenants.zipIdx.map fun (t, n) =>
      (t, Json.mkObj (ids.zipIdx.map fun (a, m) => (a, renderRow (s.row? n m))))))]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def act : String → Except String Act
  | "activate" => pure .activate | "complete" => pure .complete | "cancel" => pure .cancel
  | s => throw s!"unknown move {s}"

/-- The request a Quint step makes; a move is made at the version the state shows. -/
def request (s : State) (step : Json) : Except String Req := do
  let args ← step.getObjVal? "args"
  let t ← number tenants (← str args "t")
  let grant (who : Actor) : Req := ⟨who, .dispatcher, .grant, .grant t 1 1⟩
  let kind ← (← step.getObjVal? "action").getStr?
  if kind == "grant" then return grant .governance
  let a ← number ids (← str args "a")
  let plan (who : Actor) (h : Holds) : Req := ⟨who, .assignment, .plan, .plan t a a h⟩
  if kind == "plan" then
    return plan disp ⟨← number things (← str args "o"), ← optional (← str args "v"),
      ← optional (← str args "r")⟩
  let m ← act (← str args "m")
  let v := ((s.row? t a).map (·.version)).getD 0
  let move (who : Actor) (m : Act) (v : Nat) : Req := ⟨who, .assignment, m, .move t a v⟩
  if kind == "move" then return move disp m v
  unless kind == "fault" do throw s!"unknown action {kind}"
  match ← str args "f" with
  | "grant_undeclared" => pure (grant disp)
  | "grant_impostor" => pure (grant govImpostor)
  | "plan_governance" => pure (plan .governance ⟨0, none, none⟩)
  | "plan_impostor" => pure (plan impostor ⟨0, none, none⟩)
  | "move_governance" => pure (move .governance m v)
  | "move_impostor" => pure (move impostor m v)
  | "move_stale" => pure (move disp m (if v == 0 then 1 else v - 1))
  | "move_unknown_action" => pure (move disp .unknown v)
  | f => throw s!"unknown fault {f}"

def checkTrace (i : Nat) (trace : Json) : Except String Nat := do
  unless render (domain true).init == (← quintState (← trace.getObjVal? "init")) do
    throw s!"trace {i}: Lean's init is not Quint's"
  let steps := (← (← trace.getObjVal? "steps").getArr?).toList
  let start : State × indexed.State × Nat := ((domain true).init, indexed.init, 0)
  let (_, _, n) ← steps.foldlM (init := start) fun (s, m, n) step => do
    let r ← request s step
    unless indexed.check m r == (domain true).admits s r do
      throw s!"trace {i} step {n}: the indexed machine's verdict is not the domain's"
    let (s', m') := ((domain true).next s r, indexed.next m r)
    unless m'.1 == s' do throw s!"trace {i} step {n}: the indexed machine's state is not the domain's"
    let want ← quintState (← step.getObjVal? "state")
    unless render s' == want do
      throw s!"trace {i} step {n}: Lean {(render s').compress} but Quint {want.compress}"
    pure (s', m', n + 1)
  pure n

def checkAll (doc : Json) : Except String (Nat × Nat) := do
  let traces := (← (← doc.getObjVal? "traces").getArr?).toList
  let mut total := 0
  for (trace, i) in traces.zipIdx do
    total := total + (← checkTrace i trace)
  pure (traces.length, total)

end DispatchCoreAssignmentsAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: DispatchCoreAssignmentsAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match DispatchCoreAssignmentsAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
