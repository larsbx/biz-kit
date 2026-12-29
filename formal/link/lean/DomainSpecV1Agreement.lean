import Lean.Data.Json
import BizKitDispatchAssignmentsV1
import BizKitSpecificationApprovalsV1

/-!
# Lean and Elixir read and run a written specification alike

Reads a `domain-spec.v1` document and the histories `mix domain_spec --histories` made from
it with the Elixir machine, and asks `Spec.domain`, the document's meaning, for the same
verdict and the same records after every request. The document is read here independently of the
Elixir parser; where a generated Lean term of it is committed, it must be that one.

Run: `lake env lean --run ../link/lean/DomainSpecV1Agreement.lean <document> <histories>`.
-/

open Lean BizKitDomainSpec BizKitDomainSpecV1

namespace DomainSpecV1Agreement

def strs (j : Json) (k : String) : Except String (List String) := do
  (← (← j.getObjVal? k).getArr?).toList.mapM (·.getStr?)
def str (j : Json) (k : String) : Except String String := do (← j.getObjVal? k).getStr?
def each {α} (j : Json) (k : String) (f : Json → Except String α) : Except String (List α) := do
  (← (← j.getObjVal? k).getArr?).toList.mapM f
def has (j : Json) (k : String) : Bool := (j.getObjVal? k).isOk

def readBy (j : Json) : Except String By := do
  if has j "role" then return .role (← str j "role")
  return .holder (← str j "holder") (← strs j "during") (← strs j "same")

def readAction (j : Json) : Except String ActionSpec := do
  let step ← if has j "create" then Step.create <$> str j "create" else do
    let m ← j.getObjVal? "move"
    pure (Step.move (← strs m "from") (← str m "to"))
  return ⟨← str j "name", ← each j "by" readBy, step⟩

def readResource (j : Json) : Except String ResourceSpec := do
  let signer ← match ← j.getObjVal? "signer" with
    | .null => pure none
    | s => pure (some (← str s "key_id", ← str s "pubkey"))
  return ⟨← str j "name", ← strs j "key", ← strs j "required", ← strs j "optional", signer,
    ← each j "exclusive" fun e => return ⟨← strs e "each", ← strs e "within", ← strs e "during"⟩,
    ← each j "actions" readAction⟩

def readSpec (j : Json) : Except String Spec := do
  return ⟨← each j "resources" readResource,
    ← each j "tools" fun t => return (← str t "name", ← str t "resource", ← str t "action")⟩

def readFields (j : Json) : Except String Fields := do
  (← j.getObj?).toList.mapM fun (k, v) => return (k, ← v.getStr?)

def readRequest (j : Json) : Except String Req := do
  let a ← j.getObjVal? "actor"
  let version ← match ← j.getObjVal? "version" with
    | .null => pure none
    | v => some <$> v.getNat?
  return ⟨⟨← strs a "roles", ← str a "key_id", ← str a "pubkey"⟩, ← str j "resource",
    ← str j "action", ← readFields (← j.getObjVal? "fields"), version⟩

/-- Fields in one order, so that records compare. -/
def tidy (r : Record) : Record := { r with fields := r.fields.mergeSort fun a b => a.1 ≤ b.1 }

def readRecord (j : Json) : Except String Record := do
  return tidy ⟨← readFields (← j.getObjVal? "fields"), ← str j "status",
    ← (← j.getObjVal? "version").getNat?⟩

def sameRecords (a b : List Record) : Bool :=
  a.length == b.length && a.all b.contains && b.all a.contains

def play (D : Spec) (h : List Json) : Except String (Nat × Nat) := do
  let (_, asked, admitted) ← h.foldlM (init := (D.domain.init, 0, 0)) fun (s, n, k) j => do
    let r ← readRequest j
    let want ← j.getObjVal? "records"
    unless D.domain.admits s r == !want.isNull do
      throw s!"request {n}: Lean says {D.domain.admits s r}: {j.compress}"
    let s' := D.domain.next s r
    unless want.isNull do
      for R in D.resources do
        unless sameRecords ((s' R.name).map tidy) (← each want R.name readRecord) do
          throw s!"request {n}: the records of {R.name} differ: {j.compress}"
    pure (s', n + 1, if want.isNull then k else k + 1)
  return (asked, admitted)

def check (doc histories : Json) : Except String String := do
  let D ← readSpec doc
  let committed := [("dispatch.assignments", BizKitDispatchAssignmentsV1.spec),
    ("proof-bank.approvals", BizKitSpecificationApprovalsV1.spec)]
  if (committed.lookup (← str doc "id")).any (· != D) then
    throw "the committed Lean term is not this document"
  let played ← (← histories.getArr?).toList.mapM fun h => do play D (← h.getArr?).toList
  let asked := (played.map Prod.fst).sum
  let admitted := (played.map Prod.snd).sum
  if admitted == 0 || admitted == asked then throw "the histories show nothing"
  return s!"ok: Lean agrees with Elixir on {played.length} histories, {asked} requests, {admitted} admitted"

end DomainSpecV1Agreement

def main : List String → IO UInt32
  | [doc, histories] => do
    let read (p : String) := do IO.ofExcept (Json.parse (← IO.FS.readFile p))
    match DomainSpecV1Agreement.check (← read doc) (← read histories) with
    | .ok m => IO.println m; return 0
    | .error e => IO.eprintln s!"DISAGREE: {e}"; return 1
  | _ => do IO.eprintln "usage: DomainSpecV1Agreement <document.json> <histories.json>"; return 2
