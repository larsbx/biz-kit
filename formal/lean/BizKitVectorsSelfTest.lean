import BizKitVectors
import BizKitVectorFile

/-!
# BizKitVectorsSelfTest — the vector library on a toy fence

Not a default target. `formal/vectors/check.sh --self-test` builds it, then requires the
kernel to refute every corrupted copy of `formal/vectors/toy.vec`, and the toy checked
against `sharedCodesSpec`. `flatten_chunks` shows that the chunking in `vector_lines%` loses
no line, and `toy_parts` that `vector_parts%` loses none: the toy in parts of three vectors is
its lines, the header and then two parts, and `check_parts` proves it as `vector_lines%` does.

The toy fence: keys `k1 k2`, holders `h1 h2`, a state is a set of bindings. Fenced,
`claim k h` is refused while another holder binds `k`; unfenced, it always binds.
`release k` unbinds `k`, and is refused, fenced or not, when nothing binds it. The `inv`
line records the invariant, each key has one holder, and a witness, h2 holds k1. Instance
`T1` probes only the events of `k1`; otherwise the spec reads every instance alike, so only
its `instances` list rejects a vector of another instance.
-/

namespace BizKitVectorsSelfTest

inductive Key | k1 | k2
  deriving DecidableEq

inductive Holder | h1 | h2
  deriving DecidableEq

inductive Event
  | claim (k : Key) (h : Holder)
  | release (k : Key)

inductive Verdict | ok | taken | unbound

abbrev State := List (Key × Holder)

def Key.tok : Key → String | .k1 => "k1" | .k2 => "k2"

def Holder.tok : Holder → String | .h1 => "h1" | .h2 => "h2"

def key : String → Option Key | "k1" => some .k1 | "k2" => some .k2 | _ => none

def holder : String → Option Holder | "h1" => some .h1 | "h2" => some .h2 | _ => none

def decode : List String → Option Event
  | ["claim", k, h] => return .claim (← key k) (← holder h)
  | ["release", k] => return .release (← key k)
  | _ => none

def step (fenced : Bool) (σ : State) : Event → Verdict × State
  | .claim k h =>
    if fenced && σ.any (fun b => b.1 == k && b.2 != h) then (.taken, σ)
    else (.ok, if σ.contains (k, h) then σ else (k, h) :: σ)
  | .release k => if σ.any (·.1 == k) then (.ok, σ.filter (·.1 != k)) else (.unbound, σ)

def toySpec : BizKitVectors.VectorSpec where
  State := State
  Event := Event
  Verdict := Verdict
  instances := ["T0", "T1"]
  init
    | "plain", _ => some []
    | "seeded", _ => some [(.k1, .h1)]
    | _, _ => none
  step := step
  decode _ := decode
  encode | .ok => ["ok"] | .taken => ["fence", "taken"] | .unbound => ["domain", "unbound"]
  classes := [.ok, .taken, .unbound]
  code | .ok => "o" | .taken => "t" | .unbound => "u"
  render σ := σ.map fun b => ["b", b.1.tok, b.2.tok]
  inv σ := [σ.all (fun b => σ.all fun c => b.1 != c.1 || b.2 == c.2), σ.contains (.k1, .h2)]
  alphabet
    | "T1" => [["claim", "k1", "h1"], ["claim", "k1", "h2"], ["release", "k1"]]
    | _ => [["claim", "k1", "h1"], ["claim", "k1", "h2"], ["claim", "k2", "h1"],
      ["claim", "k2", "h2"], ["release", "k1"], ["release", "k2"]]

/-- The toy with one code for every class, which no header can decode. -/
def sharedCodesSpec : BizKitVectors.VectorSpec := { toySpec with code := fun _ => "o" }

noncomputable def toyVectors : BizKitVectors.Lines := vector_lines% "../vectors/toy.vec"

theorem toy_vectors_hold : BizKitVectors.checkAll toySpec toyVectors = true := by decide +kernel

noncomputable def toyParts : List BizKitVectors.Lines := vector_parts% "../vectors/toy.vec" 3

/-- The parts are the file's lines: the header, the first three vectors, the fourth. -/
theorem toy_parts : toyParts.flatten = toyVectors ∧ toyParts.length = 3 := by decide +kernel

theorem toy_parts_hold : BizKitVectors.checkAll toySpec toyParts.flatten = true :=
  BizKitVectors.checkAll_of_parts toySpec toyParts (by decide +kernel) (by check_parts)

/-- The chunks `vector_lines%` emits flatten back to the file's lines, whatever the chunk size. -/
theorem flatten_chunks (n : Nat) (l : List α) : (BizKitVectorFile.chunks n l).flatten = l := by
  fun_induction BizKitVectorFile.chunks n l <;> simp_all

end BizKitVectorsSelfTest
