import Lean.Data.Json
import BizKitOperationsChat

/-!
# TLC and Lean agree on the committed paths (task_host.chat_placement)

Reads the committed TLC paths (formal/link sequences file, every edge of the
state graph) and, for every step, checks that Lean's `enabled` admits the
action and that Lean's bug-free `next`, with places as strings, reaches
exactly the state TLC reached. Finite evidence that the two models are one
transition system on these paths, not a proof.

Run: `python3 -I formal/link/link.py agree task_host.chat_placement`.
-/

open Lean BizKitOperationsChat

namespace OperationsChatAgreement

abbrev S := State String

def setJson (places : List String) (f : String → Bool) : Json :=
  Json.arr <| ((places.filter f).mergeSort (· ≤ ·)).toArray.map Json.str

def parentJson : Parent String → Json
  | .tile => "tile"
  | .detached => "detached"
  | .panel p => Json.str p

/-- A Lean state in the TLA+ model's variables. -/
def render (places : List String) (s : S) : Json :=
  Json.mkObj [
    ("chatAt", Json.str (s.chatAt.getD "none")),
    ("expanded", setJson places s.expanded),
    ("lost", toJson s.lost),
    ("parent", parentJson s.parent),
    ("slots", setJson places s.slots),
    ("snapshot", toJson s.snapshot)]

def action (step : Json) : Except String (Action String) := do
  let args ← (← step.getObjVal? "args").getArr?
  let place : Except String String := do (← (args[0]?).elim (throw "missing place") pure).getStr?
  match ← (← step.getObjVal? "action").getStr? with
  | "Expand" => pure (.expand (← place))
  | "Collapse" => pure (.collapse (← place))
  | "Ask" => pure (.ask (← place))
  | "Dock" => pure .dock
  | "RefreshWithout" => pure .refreshWithout
  | "RefreshWith" => pure .refreshWith
  | a => throw s!"unknown action {a}"

/-- The places the paths name. -/
def places (paths : List (List Json)) : List String :=
  (paths.flatten.filterMap fun step =>
    (step.getObjVal? "args" >>= Json.getArr? >>= fun a => (a[0]?).elim (throw "") Json.getStr?).toOption)
  |>.eraseDups

def checkPath (ps : List String) (init0 : Json) (i : Nat) (path : List Json) : Except String Nat := do
  unless render ps (init : S) == init0 do throw s!"path {i}: Lean's init is not TLC's"
  let (_, n) ← path.foldlM (init := ((init : S), 0)) fun (s, n) step => do
    let a ← action step
    unless enabled s a do
      throw s!"path {i} step {n}: TLC took {step.getObjValD "action"} where Lean's guard refuses it"
    let s' := next fixed s a
    let want ← step.getObjVal? "state"
    unless render ps s' == want do
      throw s!"path {i} step {n}: Lean {(render ps s').compress} but TLC {want.compress}"
    pure (s', n + 1)
  pure n

def checkAll (doc : Json) : Except String (Nat × Nat) := do
  let paths ← (← (← doc.getObjVal? "paths").getArr?).toList.mapM fun p => do pure (← p.getArr?).toList
  let ps := places paths
  let init0 ← doc.getObjVal? "init"
  let mut total := 0
  for (path, i) in paths.zipIdx do
    total := total + (← checkPath ps init0 i path)
  pure (paths.length, total)

end OperationsChatAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: OperationsChatAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match OperationsChatAgreement.checkAll doc with
  | .ok (paths, steps) =>
    IO.println s!"ok: Lean agrees with TLC on {paths} paths, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
