import Lean.Data.Json
import BizKitLicenceCoreVerification

/-!
# Quint and Lean agree on the committed traces (licence_core.verification)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree licence_core.verification`.
-/

open Lean BizKitLicenceCoreVerification

namespace LicenceCoreVerificationAgreement

def homes : Array Home := #[.acme, .beta]
def ids : Array Id := #[.c1, .c2, .f1]

def homeName : Home → String | .acme => "acme" | .beta => "beta"
def idName : Id → String | .c1 => "c1" | .c2 => "c2" | .f1 => "f1"

def home? : String → Except String Home
  | "acme" => pure .acme | "beta" => pure .beta | s => throw s!"unknown home {s}"
def id? : String → Except String Id
  | "c1" => pure .c1 | "c2" => pure .c2 | "f1" => pure .f1 | s => throw s!"unknown id {s}"
def certName? : String → Except String CertName
  | "acme_l1" => pure .acme_l1 | "beta_l2" => pure .beta_l2
  | "forged" => pure .forged | "tampered" => pure .tampered
  | s => throw s!"unknown certificate {s}"

/-- A Quint set, as `link.py` renders it: a sorted array. -/
def set {α : Type} (all : Array α) (name : α → String) (mem : α → Bool) : Json :=
  Json.arr ((all.filter mem).map (Json.str ∘ name))

def perHome (f : Home → Json) : Json :=
  Json.mkObj (homes.toList.map fun h => (homeName h, f h))

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("running", set homes homeName s.running),
    ("licence", perHome fun h => Json.str ((s.licence h).elim "" idName)),
    ("revoked", set ids idName s.revoked),
    ("known", perHome fun h => set ids idName (s.known h)),
    ("member", perHome fun h => toJson (s.member h)),
    ("online", toJson s.online),
    ("cutServed", set homes homeName s.cutServed),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?

def action (step : Json) : Except String Action := do
  let args ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "install" =>
    pure (.install (← home? (← str args "h")) (← certName? (← str args "k")) (← (← args.getObjVal? "l").getNat?))
  | "revoke" => pure (.revoke (← id? (← str args "i")))
  | "deliver" => pure (.deliver (← home? (← str args "h")))
  | "forgeList" => pure (.forgeList (← home? (← str args "h")) (← id? (← str args "i")))
  | "lapse" => pure (.lapse (← home? (← str args "h")))
  | "join" => pure (.join (← home? (← str args "h")))
  | "setOnline" => pure (.setOnline (← (← args.getObjVal? "b").getBool?))
  | "command" => pure (.command (← home? (← str args "h")))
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

end LicenceCoreVerificationAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: LicenceCoreVerificationAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match LicenceCoreVerificationAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
