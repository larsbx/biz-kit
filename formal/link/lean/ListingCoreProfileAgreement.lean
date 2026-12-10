import Lean.Data.Json
import BizKitListingCoreProfile

/-!
# Quint and Lean agree on the committed traces (listing_core.profile)

For every step of the committed Quint traces: Lean's `enabled` admits the
action, and Lean's `next` reaches the state Quint reached (rendered in
Quint's terms, the link label dropped).
Run: `python3 -I formal/link/link.py agree listing_core.profile`.
-/

open Lean BizKitListingCoreProfile

namespace ListingCoreProfileAgreement

/-- A Lean state in the Quint model's variables. -/
def render (s : State) : Json :=
  Json.mkObj [
    ("admitted", toJson s.admitted),
    ("refused", toJson s.refused),
    ("honestGenerated", toJson s.honestGenerated),
    ("violated", toJson s.violated)]

def quintState (j : Json) : Except String Json := do
  pure <| Json.obj ((← j.getObj?).erase "label")

def str (args : Json) (k : String) : Except String String := do (← args.getObjVal? k).getStr?
def bool (args : Json) (k : String) : Except String Bool := do (← args.getObjVal? k).getBool?
def nat (args : Json) (k : String) : Except String Nat := do (← args.getObjVal? k).getNat?

def lock? : String → Except String Lock
  | "match" => pure .«match» | "fingerprint" => pure .fingerprint | "identity" => pure .identity
  | s => throw s!"unknown lock {s}"
def commit? : String → Except String Commit
  | "full" => pure .full | "short" => pure .short | s => throw s!"unknown commit {s}"
def forms? : String → Except String Forms
  | "extension" => pure .extension | "standalone" => pure .standalone | "both" => pure .both
  | s => throw s!"unknown forms {s}"
def bundle? : String → Except String Bundle
  | "none" => pure .none | "exact" => pure .exact | "partial" => pure .«partial»
  | s => throw s!"unknown bundle {s}"
def status? : String → Except String PStatus
  | "same" => pure .same | "other" => pure .other | s => throw s!"unknown status {s}"

def action (step : Json) : Except String Action := do
  let a ← step.getObjVal? "args"
  match ← (← step.getObjVal? "action").getStr? with
  | "submit" =>
    pure (.submit {
      lock := ← lock? (← str a "lock"), commit := ← commit? (← str a "commit"),
      forms := ← forms? (← str a "forms"), bundle := ← bundle? (← str a "bundle"),
      claimed := ← nat a "claimed", verified := ← nat a "verified",
      status := ← status? (← str a "status"), generated := ← bool a "generated",
      receipt := ← bool a "receipt", reviewed := ← bool a "reviewed",
      unreviewed := ← bool a "unreviewed" })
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

end ListingCoreProfileAgreement

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: ListingCoreProfileAgreement <sequences.json>"; return 2
  let doc ← IO.ofExcept (Json.parse (← IO.FS.readFile path))
  match ListingCoreProfileAgreement.checkAll doc with
  | .ok (traces, steps) =>
    IO.println s!"ok: Lean agrees with Quint on {traces} traces, {steps} steps"
    return 0
  | .error e =>
    IO.eprintln s!"DISAGREE: {e}"
    return 1
