import Lean.Data.Json
import BizKitPaymentPortCheckout

/-!
# Quint and Lean agree on the committed traces (payment_port.checkout)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree payment_port.checkout`.
-/

open Lean BizKitPaymentPortCheckout

namespace PaymentPortCheckoutAgreement

def orders : List Order := [.o1, .o2]

def orderName : Order → String | .o1 => "o1" | .o2 => "o2"

def statusName : Status → String
  | .none => "none" | .quoted => "quoted" | .pending => "pending" | .paid => "paid"
  | .declined => "declined" | .mismatch => "mismatch"

def provName : Prov → String
  | .none => "none" | .captured => "captured" | .capturedWrong => "captured_wrong"
  | .pending => "pending" | .declined => "declined"

/-- A Quint map over the orders. -/
def byOrder (f : Order → Json) : Json :=
  Json.mkObj (orders.map fun o => (orderName o, f o))

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("status", byOrder fun o => Json.str (statusName (s.slot o).st)),
    ("provider", byOrder fun o => Json.str (provName (s.slot o).pv)),
    ("entitled", byOrder fun o => toJson (s.slot o).en),
    ("paidAfterPending", toJson s.paidAfterPending),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def order? : String → Except String Order
  | "o1" => pure .o1 | "o2" => pure .o2 | s => throw s!"unknown order {s}"
def prov? : String → Except String Prov
  | "captured" => pure .captured | "captured_wrong" => pure .capturedWrong
  | "pending" => pure .pending | "declined" => pure .declined
  | s => throw s!"unknown outcome {s}"

def action (step : Json) : Except String Action := do
  let a ← step.getObjVal? "args"
  let o ← order? (← str a "o")
  match ← (← step.getObjVal? "action").getStr? with
  | "quote" => pure (o, .quote)
  | "pay" => pure (o, .pay (← prov? (← str a "first")))
  | "settle" => pure (o, .settle (← prov? (← str a "late")))
  | "reconcile" => pure (o, .reconcile)
  | "entitle" => pure (o, .entitle)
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

end PaymentPortCheckoutAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: PaymentPortCheckoutAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match PaymentPortCheckoutAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
