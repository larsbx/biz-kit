import Lean.Data.Json
import BizKitMembershipCoreGate

/-!
# Quint and Lean agree on the committed traces (membership_core.gate)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree membership_core.gate`.
-/

open Lean BizKitMembershipCoreGate

namespace MembershipCoreGateAgreement

def homes : Array Home := #[.acme, .beta]
def lsts : Array Lst := #[.l1, .l2]

def homeName : Home → String | .acme => "acme" | .beta => "beta"
def lstName : Lst → String | .l1 => "l1" | .l2 => "l2"
def lstateName : LState → String
  | .none => "none" | .published => "published" | .withdrawn => "withdrawn"

def home? : String → Except String Home
  | "acme" => pure .acme | "beta" => pure .beta | s => throw s!"unknown home {s}"
def lst? : String → Except String Lst
  | "l1" => pure .l1 | "l2" => pure .l2 | s => throw s!"unknown listing {s}"

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def set {α : Type} (all : Array α) (name : α → String) (mem : α → Bool) : Json :=
  Json.arr ((all.filter mem).map (Json.str ∘ name))

def perHome (f : Home → Json) : Json :=
  Json.mkObj (homes.toList.map fun h => (homeName h, f h))

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("now", toJson s.now),
    ("paid", perHome fun h => toJson (s.paid h)),
    ("listing", perHome fun h =>
      Json.mkObj (lsts.toList.map fun l => (lstName l, Json.str (lstateName (s.listing h l))))),
    ("sold", perHome fun h => set lsts lstName (s.sold h)),
    ("ownedAfterLapse", set homes homeName s.ownedAfterLapse),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "tick" => pure .tick
  | "pay" => pure (.pay (← home? (← str args "h")))
  | "publish" => pure (.publish (← home? (← str args "h")) (← lst? (← str args "l")))
  | "buy" => pure (.buy (← home? (← str args "h")) (← lst? (← str args "l")))
  | "sweep" => pure (.sweep (← home? (← str args "h")))
  | "local" => pure (.local (← home? (← str args "h")))
  | "service" => pure (.service (← home? (← str args "h")))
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

end MembershipCoreGateAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: MembershipCoreGateAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match MembershipCoreGateAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
