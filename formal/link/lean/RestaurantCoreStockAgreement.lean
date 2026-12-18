import Lean.Data.Json
import BizKitRestaurantCoreStock

/-!
# Quint and Lean agree on the committed traces (restaurant_core.stock)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree restaurant_core.stock`.
-/

open Lean BizKitRestaurantCoreStock

namespace RestaurantCoreStockAgreement

def items : List Item := [.bun, .patty]
def orders : List Order := [.o1, .o2, .o3]

def itemName : Item → String | .bun => "bun" | .patty => "patty"
def orderName : Order → String | .o1 => "o1" | .o2 => "o2" | .o3 => "o3"
def locName : Loc → String | .kitchen => "kitchen" | .store => "store"
def variantName : Variant → String
  | .bun => "bun" | .store => "store" | .grams => "grams" | .none => "none"
def statusName : Status → String
  | .none => "none" | .active => "active" | .committed => "committed"
  | .released => "released" | .expired => "expired"

def item? : String → Except String Item
  | "bun" => pure .bun | "patty" => pure .patty | s => throw s!"unknown item {s}"
def order? : String → Except String Order
  | "o1" => pure .o1 | "o2" => pure .o2 | "o3" => pure .o3 | s => throw s!"unknown order {s}"
def dir? : String → Except String Dir
  | "out" => pure .out | "in" => pure .inward | s => throw s!"unknown direction {s}"
def op? : String → Except String DeviceOp
  | "reserve" => pure .reserve | "commit" => pure .commit | "release" => pure .release
  | s => throw s!"unknown device op {s}"
def kind? : String → Except String Kind
  | "stale" => pure .stale | "duplicate" => pure .duplicate | s => throw s!"unknown kind {s}"
def variant? : String → Except String Variant
  | "bun" => pure .bun | "store" => pure .store | "grams" => pure .grams | "none" => pure .none
  | s => throw s!"unknown recipe {s}"

def res (r : Res) : Json :=
  Json.mkObj [("remaining", toJson r.remaining), ("expires", toJson r.expires),
    ("status", Json.str (statusName r.status)), ("loc", Json.str (locName r.loc))]

def agg (a : Agg) : Json :=
  Json.mkObj [
    ("kitchen", toJson a.kitchen),
    ("store", toJson a.store),
    ("version", toJson a.version),
    ("watermark", toJson a.watermark),
    ("res", Json.mkObj (orders.map fun o => (orderName o, res (a.res o))))]

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def itemSet (f : Item → Bool) : Json :=
  Json.arr ((items.filter f).map itemName |>.toArray.qsort (· < ·) |>.map Json.str)

def orderSet (f : Order → Bool) : Json :=
  Json.arr ((orders.filter f).map orderName |>.toArray.qsort (· < ·) |>.map Json.str)

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("stock", Json.mkObj (items.map fun i => (itemName i, agg (s.stock i)))),
    ("holds", Json.mkObj (orders.map fun o => (orderName o, itemSet (s.holds o)))),
    ("orders", orderSet s.orders),
    ("toast", Json.str (variantName s.toast)),
    ("violated", toJson s.violated),
    ("shortRefused", toJson s.shortRefused),
    ("expiredRefused", toJson s.expiredRefused)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def nat (args : Json) (k : String) : Except String Nat := do (← args.getObjVal? k).getNat?
def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "receive" => pure (.receive (← item? (← str args "i")) (← nat args "q") (← nat args "t"))
  | "transfer" =>
    pure (.transfer (← item? (← str args "i")) (← dir? (← str args "dir")) (← nat args "q") (← nat args "t"))
  | "forge" =>
    pure (.forge (← item? (← str args "i")) (← op? (← str args "op")) (← order? (← str args "o"))
      (← nat args "t"))
  | "resend" =>
    pure (.resend (← item? (← str args "i")) (← kind? (← str args "k")) (← nat args "t"))
  | "recipe" => pure (.recipe (← variant? (← str args "v")) (← nat args "t"))
  | "place" =>
    pure (.place (← order? (← str args "o")) (← nat args "b") (← nat args "m") (← nat args "x")
      (← nat args "t"))
  | "prepare" => pure (.prepare (← order? (← str args "o")) (← nat args "t"))
  | "cancel" => pure (.cancel (← order? (← str args "o")) (← nat args "t"))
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

end RestaurantCoreStockAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: RestaurantCoreStockAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match RestaurantCoreStockAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
