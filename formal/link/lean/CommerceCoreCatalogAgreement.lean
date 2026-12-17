import Lean.Data.Json
import BizKitCommerceCoreCatalog

/-!
# Quint and Lean agree on the committed traces (commerce_core.catalog)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree commerce_core.catalog`.
-/

open Lean BizKitCommerceCoreCatalog

namespace CommerceCoreCatalogAgreement

def visName : Option Vis → String
  | some .published => "published" | some .hidden => "hidden" | some .disabled => "disabled"
  | none => ""
def skuName : Sku → String | .dish => "DISH" | .tea => "TEA"

def vis? : String → Except String Vis
  | "published" => pure .published | "hidden" => pure .hidden | "disabled" => pure .disabled
  | s => throw s!"unknown visibility {s}"

def offer (o : Offer) : Json :=
  Json.mkObj [("price", toJson o.price), ("bound", toJson o.bound)]

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def skus (l : List Sku) : Json :=
  Json.arr ((l.map skuName).toArray.qsort (· < ·) |>.map Json.str)

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("sellerVersion", toJson s.sellerVersion),
    ("sellerPrice", toJson s.sellerPrice),
    ("sellerVisibility", Json.str (visName s.sellerVisibility)),
    ("offers", Json.arr (s.offers.toArray.map offer)),
    ("shopVersion", toJson s.shopVersion),
    ("shopPrice", toJson s.shopPrice),
    ("shopVisibility", Json.str (visName s.shopVisibility)),
    ("legacy", toJson s.legacy),
    ("menuRevision", toJson s.menuRevision),
    ("menuSkus", skus s.menuSkus),
    ("violated", toJson s.violated),
    ("movedRefused", toJson s.movedRefused),
    ("offerRefused", toJson s.offerRefused)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def nat (args : Json) (k : String) : Except String Nat := do (← args.getObjVal? k).getNat?
def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "sellerPut" => pure (.sellerPut (← nat args "e") (← nat args "p") (← vis? (← str args "v")))
  | "offer" => pure (.offer (← nat args "p"))
  | "shopPut" => pure (.shopPut (← nat args "e") (← nat args "p") (← vis? (← str args "v")))
  | "menu" => pure (.menu (← nat args "e"))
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

end CommerceCoreCatalogAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: CommerceCoreCatalogAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match CommerceCoreCatalogAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
