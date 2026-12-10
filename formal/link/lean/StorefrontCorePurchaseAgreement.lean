import Lean.Data.Json
import BizKitStorefrontCorePurchase

/-!
# Quint and Lean agree on the committed traces (storefront_core.purchase)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree storefront_core.purchase`.
-/

open Lean BizKitStorefrontCorePurchase

namespace StorefrontCorePurchaseAgreement

def orders : List Order := [.o1, .o2]

def orderName : Order → String | .o1 => "o1" | .o2 => "o2"

def pageName : Page → String | .none => "none" | .shown => "shown" | .hiding => "hiding"

def statusName : Status → String
  | .none => "none" | .quoted => "quoted" | .cancelled => "cancelled" | .pending => "pending"
  | .closed => "closed" | .entitled => "entitled"

def byOrder (f : Order → Json) : Json := Json.mkObj (orders.map fun o => (orderName o, f o))

/-- A Lean state in the Quint model's variables; a Quint set renders sorted. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("page", Json.str (pageName s.page)),
    ("shopListed", toJson s.listed),
    ("status", byOrder fun o => Json.str (statusName (s.slot o).st)),
    ("entitled", byOrder fun o => toJson (s.slot o).en),
    ("delivered", Json.arr ((orders.filter s.delivered).map (Json.str ∘ orderName)).toArray),
    ("honoured", toJson s.honoured),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def order? : String → Except String Order
  | "o1" => pure .o1 | "o2" => pure .o2 | s => throw s!"unknown order {s}"
def outcome? : String → Except String Outcome
  | "captured" => pure .captured | "pending" => pure .pending | "declined" => pure .declined
  | s => throw s!"unknown outcome {s}"
def lock? : String → Except String Lock
  | "match" => pure .«match» | "other" => pure .other | s => throw s!"unknown lock {s}"
def token? : String → Except String Token
  | "own" => pure .own | "other" => pure .other | s => throw s!"unknown token {s}"

def action (step : Json) : Except String Action := do
  let a ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "publish" => pure (.publish (← (← a.getObjVal? "truthful").getBool?) (← lock? (← str a "lock")))
  | "withdraw" => pure .withdraw
  | "start" => pure (.start (← order? (← str a "o")))
  | "pay" => pure (.pay (← order? (← str a "o")) (← outcome? (← str a "outcome")))
  | "reconcile" => pure (.reconcile (← order? (← str a "o")) (← outcome? (← str a "outcome")))
  | "deliver" => pure (.deliver (← order? (← str a "o")) (← token? (← str a "token")))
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

end StorefrontCorePurchaseAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: StorefrontCorePurchaseAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match StorefrontCorePurchaseAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
