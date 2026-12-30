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

`ToySpec`, a two-state lamp, tests the compiled half of the library: the generic generator
(`BizKitVectors.Link`) and a field-table codec (`BizKitVectors.Codec.Table`).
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

/-! ## ToySpec: the generic generator and a field-table codec

A lamp, off or on: two states, whose four vars are one of each kind a field table holds. Fenced,
switching the lamp to the state it is in is refused; unfenced, it changes nothing. `ToySpec.link`
writes a file through every kind of part of the generic generator and all four of its hooks, and
the lamp's field table is the state half of a codec. The `#guard`s pin the file, the `cover` part's
fail-closed count, the generator failing with `VectorSpec.write`'s error on a history it refuses,
`cover` against every run of the lamp and of the key fence (`coverHolds`), the table's round trip
on both states and its `same` row by row. -/

/-- The lamp: whether it is lit, its watts, its mode and its lit bulbs. -/
structure Lamp where
  lit : Bool
  watts : Int
  mode : String
  bulbs : List String
  deriving DecidableEq, Repr

namespace Lamp

def off : Lamp := ⟨false, 0, "dark", []⟩
def on : Lamp := ⟨true, 1, "bright", ["b1"]⟩

/-- A row per var, one of each kind. -/
def table : BizKitVectors.Codec.Table Lamp where
  fields := [.bool "lit" (·.lit) fun σ b => { σ with lit := b },
    .int "watts" (·.watts) fun σ n => { σ with watts := n },
    .atom "mode" ["dark", "bright"] (·.mode) fun σ a => { σ with mode := a },
    .atoms "bulbs" ["b1", "b2"] (·.bulbs) fun σ bs => { σ with bulbs := bs }]
  blank := off

end Lamp

inductive Switch | on | off

inductive Answer | ok | already

def switch (fenced : Bool) (σ : Lamp) : Switch → Answer × Lamp
  | .on => if σ.lit then (if fenced then .already else .ok, σ) else (.ok, Lamp.on)
  | .off => if σ.lit then (.ok, Lamp.off) else (if fenced then .already else .ok, σ)

/-- The two-state toy of the generic generator; its state lines are its field table's. -/
def ToySpec : BizKitVectors.VectorSpec where
  State := Lamp
  Event := Switch
  Verdict := Answer
  instances := ["I0"]
  init
    | "plain", "I0" => some Lamp.off
    | _, _ => none
  step := switch
  decode
    | "I0", ["switch", "on"] => some .on
    | "I0", ["switch", "off"] => some .off
    | _, _ => none
  encode | .ok => ["ok"] | .already => ["fence", "already"]
  classes := [.ok, .already]
  code | .ok => "o" | .already => "a"
  render := Lamp.table.lines
  inv σ := [σ.lit == !σ.bulbs.isEmpty]
  alphabet
    | "I0" => [["switch", "on"], ["switch", "off"]]
    | _ => []

/-- Every kind of part and all four hooks: twin pairs, a table line, presence classes and accepted
verdicts. -/
def ToySpec.link : BizKitVectors.Link where
  obligation := "self_test.lamp"
  specName := ``ToySpec
  spec := ToySpec
  choices _ _ := [.on, .off]
  tokens
    | .on => ["switch", "on"]
    | .off => ["switch", "off"]
  inits := ["plain"]
  parts := [.walks { name := "walks", count := 2, len := 3, probes := 1 },
    .walks { name := "control", count := 1, guarded := false, len := 2 },
    .walks { name := "prefixed", count := 1, pre := 1, len := 1 },
    .walks { name := "twins", count := 1, len := 2, twins := true },
    .cover "I0" 2 1]
  required := [.ok, .already]
  twins _ := [(.off, .on)]
  tables := ["# lamp I0 bulbs=b1 b2"]
  presence σ := if σ.lit then "lit" else "dark"
  accepts
    | .ok => true
    | .already => false

/-- The toy file's lines but its `+` and `-` lines. `mkStdGen 1` draws 1 0 1, 1 0 1 (walks), 0 1
(control), 0 then 0 (prefixed), 1 1 (twins), then 0 0 1 place the twin pair `switch off`,
`switch on` at the twins walk's steps 0 and 1. The walks are v4 and v5, every second walk probed
after its first step; the cover part's one class, `lit`, is v9: the shortest accepted path to it
is one step, `switch off` being refused at `off`. -/
def ToySpec.skeleton : List String :=
  ["# biz-kit.vectors.v2 obligation=self_test.lamp spec=BizKitVectorsSelfTest.ToySpec",
   "# generator=formal_vectors gen self_test.lamp",
   "# seed=1 depth1=4 walks=2x3 probes=1 control=1x2 prefixed=1x(1+1) twins=1x2+twins cover=1x<=2; \
     regenerate with `lake exe formal_vectors gen self_test.lamp`, never edit",
   "# lamp I0 bulbs=b1 b2",
   "alpha I0 switch on", "alpha I0 switch off", "code o ok", "code a fence already",
   "vector v0 guarded plain I0", "step switch on => ok",
   "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end",
   "vector v1 guarded plain I0", "step switch off => fence already",
   "inv true", "lit false", "mode dark", "watts 0", "end",
   "vector v2 control plain I0", "step switch on => ok",
   "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end",
   "vector v3 control plain I0", "step switch off => ok",
   "inv true", "lit false", "mode dark", "watts 0", "end",
   "vector v4 guarded plain I0", "step switch off => fence already", "probe o a",
   "step switch on => ok", "step switch off => ok",
   "inv true", "lit false", "mode dark", "watts 0", "end",
   "vector v5 guarded plain I0", "step switch off => fence already",
   "step switch on => ok", "step switch off => ok",
   "inv true", "lit false", "mode dark", "watts 0", "end",
   "vector v6 control plain I0", "step switch on => ok", "step switch off => ok",
   "inv true", "lit false", "mode dark", "watts 0", "end",
   "vector v7 guarded plain I0", "pre switch on => ok", "step switch on => fence already",
   "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end",
   "vector v8 guarded plain I0", "step switch off => fence already", "step switch on => ok",
   "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end",
   "vector v9 guarded plain I0", "step switch on => ok",
   "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end"]

-- The file: its skeleton, 11 switches of 7 delta lines each, v0 whole; and a run of `ToySpec`.
#guard match ToySpec.link.text with
  | .ok text =>
    let ls := (text.splitOn "\n").dropLast
    let delta (l : String) := l.startsWith "+ " || l.startsWith "- "
    text.endsWith "\n" && ls.filter (!delta ·) == ToySpec.skeleton && (ls.filter delta).length == 77 &&
      (ls.drop 8).take 15 == ["vector v0 guarded plain I0", "step switch on => ok",
        "+ bulbs b1", "+ lit true", "+ mode bright", "+ watts 1", "- lit false", "- mode dark", "- watts 0",
        "inv true", "bulbs b1", "lit true", "mode bright", "watts 1", "end"]
  | .error _ => false
#guard match ToySpec.link.text >>= BizKitVectors.tokenize with
  | .ok ls => BizKitVectors.checkAll ToySpec ls
  | .error _ => false

-- The `cover` part fails closed: it must reach exactly the presence classes it names, within its
-- length: two named, one reached; one named, none reached in no step; none named, one reached.
#guard [(2, 2, 1), (0, 1, 0), (2, 0, 1)].all fun (len, classes, reached) =>
  match ({ ToySpec.link with parts := [.cover "I0" len classes] } : BizKitVectors.Link).text with
  | .error e => e == s!"self_test.lamp: a cover part names {classes} presence classes at I0 and reaches \
      {reached} within {len} accepted steps"
  | .ok _ => false

-- The generator fails with `VectorSpec.write`'s error on the first history it refuses, for each
-- of its reasons: a walk at an instance where the spec lacks the link's initial state, an event
-- whose tokens the spec does not decode, and a probe where the alphabet does not decode.
#guard ([({ ToySpec.link with parts := [.walks { name := "w", count := 1, inst := "I1" }] },
      "vector v4: no initial state plain at I1"),
    ({ ToySpec.link with tokens := fun _ => ["flip"] }, "vector v0: `flip` is no event of I0"),
    ({ ToySpec.link with spec := { ToySpec with alphabet := fun _ => [["flip"]] } },
      "vector v4: the alphabet of I0 does not decode")] : List (BizKitVectors.Link × String)).all
  fun (l, e) => match l.text with
    | .error e' => e' == e
    | .ok _ => false

/-- The runs of at most `n` fenced steps from `σ` that `l` accepts: each path's tokens and the
presence class it ends in. -/
def accepted (l : BizKitVectors.Link) (inst : String) :
    Nat → l.spec.State → List (List (List String) × String)
  | 0, σ => [([], l.presence σ)]
  | n + 1, σ => ([], l.presence σ) :: (l.choices inst σ).flatMap fun e =>
    let (v, σ') := l.spec.step true σ e
    if l.accepts v then (accepted l inst n σ').map fun (p, c) => (l.tokens e :: p, c) else []

/-- `Link.cover`'s contract, against every run: the classes that runs of at most `len` accepted
fenced steps from the initial states at `inst` reach, but no initial state is in, are found once
each, each by such a run from its initial state, of the fewest steps any run to the class takes. -/
def coverHolds (l : BizKitVectors.Link) (inst : String) (len : Nat) : Bool :=
  let starts := l.inits.filterMap fun i => (l.spec.init i inst).map (i, ·)
  let runs := starts.flatMap fun (i, σ) => (accepted l inst len σ).map fun (p, c) => (i, p, c)
  let initial := starts.map fun (_, σ) => l.presence σ
  let classes := (runs.map (·.2.2)).eraseDups.filter (!initial.contains ·)
  let found := (l.cover inst len).map fun (i, es) => (i, es.map l.tokens)
  found.length == classes.length && classes.all fun c =>
    let fewest := ((runs.filter (·.2.2 == c)).map (·.2.1.length)).min?
    found.any fun (i, p) => runs.contains (i, p, c) && some p.length == fewest

/-- The key fence of the first half at `T0`, its presence class `k1`'s holder: fenced, `claim k1
h2` is refused at `seeded`, so `h2` takes two steps from it, `release k1` first; unfenced it takes
one. -/
def fenceLink : BizKitVectors.Link where
  obligation := "self_test.fence"
  specName := ``toySpec
  spec := toySpec
  choices _ _ := [.claim .k1 .h1, .claim .k1 .h2, .claim .k2 .h1, .claim .k2 .h2, .release .k1,
    .release .k2]
  tokens
    | .claim k h => ["claim", k.tok, h.tok]
    | .release k => ["release", k.tok]
  inits := ["seeded"]
  parts := []
  required := []
  presence σ := match σ.find? (·.1 == .k1) with
    | some (_, h) => h.tok
    | none => "free"
  accepts
    | .ok => true
    | _ => false

-- `cover` keeps its contract, with as many classes found as listed: on the lamp; on the lamp
-- with one class for both states, or with no verdict accepted; on the key fence within one step
-- and two, and from two initial states, `plain` reaching `h2` in one step.
#guard [(ToySpec.link, "I0", 2, 1), ({ ToySpec.link with presence := fun _ => "lamp" }, "I0", 2, 0),
    ({ ToySpec.link with accepts := fun _ => false }, "I0", 2, 0), (fenceLink, "T0", 1, 1),
    (fenceLink, "T0", 2, 2), ({ fenceLink with inits := ["seeded", "plain"] }, "T0", 2, 1)].all
  fun (l, inst, len, n) => coverHolds l inst len && (l.cover inst len).length == n

-- The field table: the Quint literal of each var, and the Lean source of a state, which elaborates
-- back to it.
#guard Lamp.table.vars Lamp.on == [("lit", "true"), ("watts", "1"), ("mode", "\"bright\""), ("bulbs", "Set(\"b1\")")] &&
  Lamp.table.vars Lamp.off == [("lit", "false"), ("watts", "0"), ("mode", "\"dark\""), ("bulbs", "Set()")] &&
  Lamp.table.leanState Lamp.on == "⟨true, 1, \"bright\", [\"b1\"]⟩"
example : (⟨true, 1, "bright", ["b1"]⟩ : Lamp) = Lamp.on := rfl

-- Its round trip on every state: the `state` lines itf.py writes of it read back to it, and none
-- with a token outside its var's kind or atoms does; nor an unknown var, a second value of a
-- scalar, a missing scalar, a token too many, a non-canonical integer or a repeated element.
#guard [Lamp.off, Lamp.on].all fun σ =>
  let ls := Lamp.table.lines σ
  (match Lamp.table.decodeState ls with
    | .ok τ => τ == σ && Lamp.table.same σ τ
    | .error _ => false) &&
  ((List.range ls.length).all fun i => match ls[i]? with
    | some [v, _] => (Lamp.table.decodeState (ls.set i [v, "x"]) matches .error _)
    | _ => false) &&
  [ls ++ [["lux", "1"]], ls ++ [["lit", "true"]], ls.filter (·.head? != some "mode"),
    ls.map (fun l => if l.head? == some "watts" then l ++ ["1"] else l),
    ls.map (fun l => if l.head? == some "watts" then ["watts", "01"] else l)].all
    fun bad => Lamp.table.decodeState bad matches .error _
#guard Lamp.table.lines Lamp.on == [["bulbs", "b1"], ["lit", "true"], ["mode", "bright"], ["watts", "1"]] &&
  Lamp.table.decodeState (Lamp.table.lines Lamp.on ++ [["bulbs", "b1"]]) matches .error _

-- `same` row by row: a state and its copy with one row's value from another state are the same
-- exactly when that row's two values are, a set's elements in any order.
#guard
  let sorted (v : BizKitVectors.Codec.Value) : BizKitVectors.Codec.Value := match v with
    | .atoms as => .atoms (as.mergeSort fun a b => decide (a ≤ b))
    | v => v
  let states := [Lamp.off, Lamp.on, { Lamp.on with bulbs := ["b1", "b2"] },
    { Lamp.on with bulbs := ["b2", "b1"] }]
  states.all fun σ => states.all fun τ => Lamp.table.fields.all fun f =>
    Lamp.table.same σ (f.put σ (f.get τ)) == (sorted (f.get σ) == sorted (f.get τ))

-- A negative integer: its Quint literal, its Lean source (parenthesized), its token, read back.
#guard
  let v := BizKitVectors.Codec.Value.int (-3)
  v.quint == "-3" && v.lean == "(-3)" && v.tokens == [["-3"]] &&
    match BizKitVectors.Codec.Kind.int.read [["-3"]] with
    | .ok w => w == v
    | .error _ => false

end BizKitVectorsSelfTest
