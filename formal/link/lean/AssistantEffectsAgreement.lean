import Lean.Data.Json
import BizKitAssistantEffects

/-!
# Quint and Lean agree on the committed traces (task_host.assistant_effects)

Reads the committed Quint traces (formal/link sequences file) and, for every
step, checks that Lean's `enabled` admits the action and that Lean's `next`
reaches exactly the state Quint reached, rendered in Quint's terms (sets as
sorted lists, the link label dropped). Agreement on these traces is finite
evidence that the two models are one transition system, not a proof.

Run: `python3 -I formal/link/link.py agree task_host.assistant_effects` (lake builds the twin,
then `lake env lean --run` this file on the committed sequences).
-/

open Lean BizKitAssistantEffects

namespace AssistantEffectsAgreement

def personName : Person → String | .p => "p" | .q => "q"
def wsName : Ws → String | .w1 => "w1" | .w2 => "w2"
def taskName : Task → String | .t1 => "t1" | .t2 => "t2"

def person? : String → Except String Person
  | "p" => pure .p | "q" => pure .q | s => throw s!"unknown person {s}"
def ws? : String → Except String Ws
  | "w1" => pure .w1 | "w2" => pure .w2 | s => throw s!"unknown workspace {s}"
def task? : String → Except String Task
  | "t1" => pure .t1 | "t2" => pure .t2 | s => throw s!"unknown task {s}"

def setJson (a : TSet) : Json :=
  Json.arr <| (#[Task.t1, Task.t2].filter a).map (Json.str ∘ taskName)

def setOf (j : Json) : Except String TSet := do
  let tasks ← (← j.getArr?).toList.mapM fun x => do task? (← x.getStr?)
  pure fun t => tasks.contains t

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("live", Json.mkObj [("p", toJson (s.live .p)), ("q", toJson (s.live .q))]),
    ("answer", Json.mkObj [
      ("active", toJson s.answer.active), ("who", Json.str (personName s.answer.who)),
      ("sel", Json.str (wsName s.answer.sel)), ("seen", setJson s.answer.seen),
      ("rounds", toJson s.answer.rounds)]),
    ("shown", setJson s.shown), ("prefilled", setJson s.prefilled),
    ("appended", toJson s.appended), ("leaked", toJson s.leaked),
    ("unverified", toJson s.unverified), ("stale", toJson s.stale),
    ("unsigned", toJson s.unsigned), ("refused", toJson s.refused)]

/-- The Quint state without its link label. -/
def quintState (j : Json) : Except String Json := do
  let fields ← j.getObj?
  pure <| Json.obj (fields.erase "label")

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  let str (k : String) : Except String String := do (← args.getObjVal? k).getStr?
  match ← (← step.getObjVal? "action").getStr? with
  | "ask" => pure (.ask (← person? (← str "who")) (← ws? (← str "w")))
  | "tool" => pure (.tool (← ws? (← str "w")))
  | "finish" => pure (.finish (← setOf (← args.getObjVal? "ids")))
  | "revoke" => pure (.revoke (← person? (← str "who")))
  | "prefill" => pure (.prefill (← task? (← str "t")))
  | "sign" => pure (.sign (← person? (← str "who")) (← task? (← str "t")))
  | a => throw s!"unknown action {a}"

/-- Checks one trace; returns the number of steps compared. -/
def checkTrace (i : Nat) (trace : Json) : Except String Nat := do
  unless render init == (← quintState (← trace.getObjVal? "init")) do
    throw s!"trace {i}: Lean's init is not Quint's"
  let steps := (← (← trace.getObjVal? "steps").getArr?).toList
  let (_, n) ← steps.foldlM (init := (init, 0)) fun (s, n) step => do
    let a ← action step
    unless enabled true s a do
      throw s!"trace {i} step {n}: Quint took {step.getObjValD "action"} where Lean's guard refuses it"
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

end AssistantEffectsAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: AssistantEffectsAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match AssistantEffectsAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
