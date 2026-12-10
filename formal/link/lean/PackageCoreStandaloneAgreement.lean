import Lean.Data.Json
import BizKitPackageCoreStandalone

/-!
# Quint and Lean agree on the committed traces (package_core.standalone)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree package_core.standalone`.
-/

open Lean BizKitPackageCoreStandalone

namespace PackageCoreStandaloneAgreement

def buyers : List Buyer := [.b1, .b2]
def products : List Product := [.p1, .p2]

def buyerName : Buyer → String | .b1 => "b1" | .b2 => "b2"
def productName : Product → String | .p1 => "p1" | .p2 => "p2"

/-- A Quint set of (buyer, product) tuples, as `link.py` renders it: sorted. -/
def pairs (f : Buyer → Product → Bool) : Json :=
  Json.arr <| List.toArray <| buyers.flatMap fun b => (products.filter (f b)).map fun p =>
    Json.mkObj [("#tup", Json.arr #[Json.str (buyerName b), Json.str (productName p)])]

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("active", toJson s.active),
    ("built", Json.arr ((products.filter s.built).map (Json.str ∘ productName)).toArray),
    ("sold", pairs s.sold),
    ("installed", pairs s.installed),
    ("ranAfterLapse", toJson s.ranAfterLapse),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def buyer? : String → Except String Buyer
  | "b1" => pure .b1 | "b2" => pure .b2 | s => throw s!"unknown buyer {s}"
def product? : String → Except String Product
  | "p1" => pure .p1 | "p2" => pure .p2 | s => throw s!"unknown product {s}"
def bundle? : String → Except String Bundle
  | "exact" => pure .exact | "partial" => pure .«partial» | s => throw s!"unknown bundle {s}"
def lock? : String → Except String Lock
  | "match" => pure .«match» | "other" => pure .other | s => throw s!"unknown lock {s}"
def components? : String → Except String Components
  | "genuine" => pure .genuine | "swapped" => pure .swapped | s => throw s!"unknown components {s}"
def ent? : String → Except String Ent
  | "own" => pure .own | "other_holder" => pure .otherHolder | "forged" => pure .forged
  | s => throw s!"unknown entitlement {s}"
def lic? : String → Except String Lic
  | "own" => pure .own | "other_holder" => pure .otherHolder
  | "other_product" => pure .otherProduct | "forged" => pure .forged
  | s => throw s!"unknown licence {s}"
def use? : String → Except String Use
  | "run" => pure .run | "build" => pure .build | s => throw s!"unknown use {s}"

def action (step : Json) : Except String Action := do
  let a ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "build" => pure (.build (← product? (← str a "p")) (← bundle? (← str a "bundle")))
  | "sell" => pure (.sell (← buyer? (← str a "b")) (← product? (← str a "p")))
  | "lapse" => pure .lapse
  | "install" =>
    pure (.install (← buyer? (← str a "b")) (← product? (← str a "p")) (← lock? (← str a "lock"))
      (← components? (← str a "components")) (← ent? (← str a "ent")) (← lic? (← str a "lic")))
  | "use" => pure (.use (← buyer? (← str a "b")) (← product? (← str a "p")) (← use? (← str a "act")))
  | x => throw s!"unknown action {x}"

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

end PackageCoreStandaloneAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: PackageCoreStandaloneAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match PackageCoreStandaloneAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
