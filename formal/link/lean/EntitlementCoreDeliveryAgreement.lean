import Lean.Data.Json
import BizKitEntitlementCoreDelivery

/-!
# Quint and Lean agree on the committed traces (entitlement_core.delivery)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree entitlement_core.delivery`.
-/

open Lean BizKitEntitlementCoreDelivery

namespace EntitlementCoreDeliveryAgreement

def buyers : Array Buyer := #[.b1, .b2]
def rels : Array Rel := #[.r1, .r2]
def idsA : Array Id := #[.e1, .e2, .e3]

def buyerName : Buyer → String | .b1 => "b1" | .b2 => "b2"
def relName : Rel → String | .r1 => "r1" | .r2 => "r2"
def idName : Id → String | .e1 => "e1" | .e2 => "e2" | .e3 => "e3"

def buyer? : String → Except String Buyer
  | "b1" => pure .b1 | "b2" => pure .b2 | s => throw s!"unknown buyer {s}"
def rel? : String → Except String Rel
  | "r1" => pure .r1 | "r2" => pure .r2 | s => throw s!"unknown release {s}"
def id? : String → Except String Id
  | "e1" => pure .e1 | "e2" => pure .e2 | "e3" => pure .e3 | s => throw s!"unknown id {s}"

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def set {α : Type} (all : Array α) (name : α → String) (mem : α → Bool) : Json :=
  Json.arr ((all.filter mem).map (Json.str ∘ name))

def opt {α : Type} (name : α → String) : Option α → Json
  | some a => Json.str (name a) | none => Json.str ""

def perBuyer (f : Buyer → Json) : Json := Json.mkObj (buyers.toList.map fun b => (buyerName b, f b))
def perId (f : Id → Json) : Json := Json.mkObj (idsA.toList.map fun i => (idName i, f i))

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("listed", set rels relName s.listed),
    ("soldTo", perId fun i => opt buyerName (s.soldTo i)),
    ("soldRel", perId fun i => opt relName (s.soldRel i)),
    ("held", perBuyer fun b => set idsA idName (s.held b)),
    ("installed", perBuyer fun b => set rels relName (s.installed b)),
    ("keptAfterWithdraw", set buyers buyerName s.keptAfterWithdraw),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  let b := do buyer? (← str args "b")
  let r := do rel? (← str args "r")
  let i := do id? (← str args "i")
  match ← (← step.getObjVal? "action").getStr? with
  | "sell" => pure (.sell (← b) (← r) (← i))
  | "deliver" => pure (.deliver (← b) (← i))
  | "forge" => pure (.forge (← b) (← r) (← i))
  | "install" => pure (.install (← b) (← i) (← r))
  | "withdraw" => pure (.withdraw (← r))
  | "use" => pure (.use (← b) (← r))
  | "reconcile" => pure (.reconcile (← b))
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

end EntitlementCoreDeliveryAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: EntitlementCoreDeliveryAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match EntitlementCoreDeliveryAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
