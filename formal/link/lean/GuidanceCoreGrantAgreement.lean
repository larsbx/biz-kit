import Lean.Data.Json
import BizKitGuidanceCoreGrant

/-!
# Quint and Lean agree on the committed traces (guidance_core.grant)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree guidance_core.grant`.
-/

open Lean BizKitGuidanceCoreGrant

namespace GuidanceCoreGrantAgreement

def advisors : Array Advisor := #[.ada, .bob]

def principalName : Principal → String | .acme => "acme" | .ada => "ada" | .bob => "bob"
def advisorName : Advisor → String | .ada => "ada" | .bob => "bob"
def scopeName : Option Scope → String | some .books => "books" | some .payroll => "payroll" | none => ""
def kindName : Kind → String | .grant => "grant" | .revoke => "revoke" | .read => "read"

def principal? : String → Except String Principal
  | "acme" => pure .acme | "ada" => pure .ada | "bob" => pure .bob | s => throw s!"unknown principal {s}"
def advisor? : String → Except String Advisor
  | "ada" => pure .ada | "bob" => pure .bob | s => throw s!"unknown advisor {s}"
def scope? : String → Except String Scope
  | "books" => pure .books | "payroll" => pure .payroll | s => throw s!"unknown scope {s}"

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def set (mem : Advisor → Bool) : Json :=
  Json.arr ((advisors.filter mem).map (Json.str ∘ advisorName))

def perAdvisor (f : Advisor → Json) : Json :=
  Json.mkObj (advisors.toList.map fun a => (advisorName a, f a))

def entry (e : Entry) : Json :=
  Json.mkObj [("kind", Json.str (kindName e.kind)), ("by", Json.str (principalName e.by_)),
    ("advisor", Json.str (advisorName e.advisor)), ("scope", Json.str (scopeName e.scope)),
    ("ok", toJson e.ok)]

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("now", toJson s.now),
    ("scope", perAdvisor fun a => Json.str (scopeName (s.scope a))),
    ("until", perAdvisor fun a => toJson (s.untilDay a)),
    ("ledger", Json.arr (s.ledger.toArray.map entry)),
    ("hadRead", set s.hadRead),
    ("refusedAfterRead", set s.refusedAfterRead),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "tick" => pure .tick
  | "grant" => pure (.grant (← principal? (← str args "p")) (← advisor? (← str args "a")) (← scope? (← str args "s")))
  | "revoke" => pure (.revoke (← advisor? (← str args "a")))
  | "read" => pure (.read (← advisor? (← str args "a")) (← scope? (← str args "s")))
  | a => throw s!"unknown action {a}"

def checkTrace (i : Nat) (trace : Json) : Except String Nat := do
  unless render init == (← quintState (← trace.getObjVal? "init")) do
    throw s!"trace {i}: Lean's init is not Quint's"
  let steps := (← (← trace.getObjVal? "steps").getArr?).toList
  let (_, n) ← steps.foldlM (init := (init, 0)) fun (s, n) step => do
    let a ← action step
    unless enabled s a do throw s!"trace {i} step {n}: Lean's guard refuses Quint's step"
    let s' := next true s a
    let want ← quintState (← step.getObjVal? "state")
    unless render s' == want do
      throw s!"trace {i} step {n}: Lean {(render s').compress} but Quint {want.compress}"
    pure (s', n + 1)
  pure n

def checkAll (doc : Json) : Except String (Nat × Nat) := do
  let traces := (← (← doc.getObjVal? "traces").getArr?).toList
  let mut total := 0
  for (trace, i) in traces.zipIdx do
    total := total + (← checkTrace i trace)
  pure (traces.length, total)

end GuidanceCoreGrantAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: GuidanceCoreGrantAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match GuidanceCoreGrantAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
