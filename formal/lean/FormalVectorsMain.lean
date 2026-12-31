import BizKitKeyFenceVectors

/-!
# formal_vectors — the sameness links' tool

`lake build formal_vectors`; formal/sameness/check.sh runs it in formal/lean (formal_layer
§1.7–1.8). Each subcommand takes an obligation `<ob>` with a codec (a `SamenessSpec`):

* `list`: `<ob> <model> <Quint file stem> <spec>` per codec.
* `gen <ob>`: the obligation's committed vector file (its entry of `links`, a `BizKitVectors.Link`)
  on stdout, deterministic; exit 1, the error on stderr, on any error of `Link.text`, whose
  docstring gives their sources.
* `quint-local <ob> <dir>`: (E2) on 𝔽 of the Lean shape of every action instance, in both
  modes, as `quint test` runs on the components; and (E1) as `verify` lines, Apalache's
  verdicts on the initial states: none is outside Lean's (`initIsLean`), each of Lean's is one
  (`initNot<j>` is violated). It first compares <dir>/shape.json, shape.py's reading of the
  spec, with the codec: the vars must be the components and the ghosts, each ghost unread and
  every var with a `ghost` update a ghost, and the action instances must be Lean's alphabet.
  It refuses a mismatch, which voids `BizKitSetModel.determined`; a form that differs from
  Lean's is the runs' to expose.
* `quint-sma <ob> <dir>`: (E3) on every state of at most two elements across the components,
  50 states chained per run, after the same comparison.
* `quint-edges <ob> <dir> [<vectors>]`: S1, each run asserting enabledness, the whole successor
  and the invariant before and after: every distinct edge the projections of a committed vector
  file traverse, in the mode its step was judged in, or without one the edges of seeded Lean
  walks of both modes from each initial state. With a file it first checks that each committed
  step commutes with the codec's projection (`BizKitVectors.Projection.edges`) and refutes the
  link, writing no shard, with a `FAIL projection: …` line per step that does not.
* `itf-replay <ob>`: S2 on the histories on stdin (formal/sameness/itf.py): every initial
  state is Lean's, every step Lean's successor, every probed predicate Lean's value; every
  registered predicate is seen true and false, the fenced walks keep the invariant, and each of
  Lean's initial states is some walk's.
* `certify <ob> <witness>|control <dir> <theorem>`: S3 on the one history on stdin, Apalache's
  trace: Lean infers each step's action from its alphabet and writes <dir>/Cert_<target>.lean,
  which proves the certified proposition by `decide` along the trace and pins <theorem>, the
  registered Lean theorem, to it; prints the module's path.

Quint modules are written into <dir>, which holds the obligation's Quint file, and one line per
shard is printed, `<file> <module> <runs>`, every run named `r<digits>`. Exit 0: done, the link
agrees; 1: `FAIL <reason>` lines on stdout refute the link; 2: a usage or tool error on stderr,
which establishes nothing. Init only, so no JSON library: shape.json's reader is below.
-/

open BizKitVectors

namespace FormalVectors

/-! ## shape.py's JSON -/

inductive Json where
  | null
  | bool (b : Bool)
  | num (n : Int)
  | str (s : String)
  | arr (xs : List Json)
  | obj (kvs : List (String × Json))
  deriving Inhabited

def hexDigit (c : Char) : Option Nat :=
  if c.isDigit then some (c.toNat - '0'.toNat)
  else if 'a' ≤ c ∧ c ≤ 'f' then some (c.toNat - 'a'.toNat + 10)
  else if 'A' ≤ c ∧ c ≤ 'F' then some (c.toNat - 'A'.toNat + 10)
  else none

partial def jsonString (acc : String) : List Char → Except String (String × List Char)
  | '"' :: rest => .ok (acc, rest)
  | '\\' :: 'u' :: rest =>
    match (rest.take 4).mapM hexDigit with
    | some [a, b, c, d] => jsonString (acc.push (Char.ofNat (((a * 16 + b) * 16 + c) * 16 + d))) (rest.drop 4)
    | _ => .error "a \\u escape without four hex digits"
  | '\\' :: c :: rest =>
    match [('n', '\n'), ('t', '\t'), ('r', '\r'), ('b', '\x08'), ('f', '\x0c'), ('"', '"'), ('\\', '\\'), ('/', '/')].lookup c with
    | some e => jsonString (acc.push e) rest
    | none => .error s!"the escape \\{c}"
  | c :: rest => jsonString (acc.push c) rest
  | [] => .error "an unterminated string"

mutual
partial def jsonValue (cs : List Char) : Except String (Json × List Char) :=
  match cs.dropWhile Char.isWhitespace with
  | '{' :: rest => jsonObject [] rest
  | '[' :: rest => jsonArray [] rest
  | '"' :: rest => (jsonString "" rest).map fun (s, r) => (.str s, r)
  | 't' :: 'r' :: 'u' :: 'e' :: r => .ok (.bool true, r)
  | 'f' :: 'a' :: 'l' :: 's' :: 'e' :: r => .ok (.bool false, r)
  | 'n' :: 'u' :: 'l' :: 'l' :: r => .ok (.null, r)
  | c :: r =>
    let (digits, rest) := r.span Char.isDigit
    match (String.ofList (c :: digits)).toInt? with
    | some n => .ok (.num n, rest)
    | none => .error s!"unexpected {c}"
  | [] => .error "unexpected end"

partial def jsonArray (acc : List Json) (cs : List Char) : Except String (Json × List Char) :=
  match cs.dropWhile Char.isWhitespace with
  | ']' :: rest => .ok (.arr acc.reverse, rest)
  | cs => do
    let (v, rest) ← jsonValue cs
    match rest.dropWhile Char.isWhitespace with
    | ',' :: rest => jsonArray (v :: acc) rest
    | ']' :: rest => .ok (.arr (v :: acc).reverse, rest)
    | _ => .error "an array element is not followed by , or ]"

partial def jsonObject (acc : List (String × Json)) (cs : List Char) : Except String (Json × List Char) :=
  match cs.dropWhile Char.isWhitespace with
  | '}' :: rest => .ok (.obj acc.reverse, rest)
  | '"' :: rest => do
    let (k, rest) ← jsonString "" rest
    let rest ← match rest.dropWhile Char.isWhitespace with
      | ':' :: rest => pure rest
      | _ => throw s!"the key {k} is not followed by :"
    let (v, rest) ← jsonValue rest
    match rest.dropWhile Char.isWhitespace with
    | ',' :: rest => jsonObject ((k, v) :: acc) rest
    | '}' :: rest => .ok (.obj ((k, v) :: acc).reverse, rest)
    | _ => .error "an object member is not followed by , or }"
  | _ => .error "an object key is not a string"
end

def Json.parse (text : String) : Except String Json := do
  let (v, rest) ← jsonValue text.toList
  if rest.all Char.isWhitespace then pure v else throw "text after the JSON value"

def Json.get (j : Json) (k : String) : Json :=
  match j with
  | .obj kvs => (kvs.lookup k).getD .null
  | _ => .null

def Json.items : Json → List Json
  | .arr xs => xs
  | _ => []

def Json.string? : Json → Option String
  | .str s => some s
  | _ => none

def Json.strings (j : Json) : List String := j.items.filterMap Json.string?

/-- What the `local` links read of shape.py's classification. -/
structure Shape where
  spec : String
  guard : String
  vars : List String
  unread : List String
  /-- The vars some action instance updates outside the grammar, as ghosts. -/
  ghostly : List String
  alphabet : List (List String)
  /-- Nothing rejected: every instance and the invariant classified. -/
  clean : Bool

def Shape.ofJson (j : Json) : Except String Shape := do
  let some spec := (j.get "spec").string? | throw "shape.json names no spec"
  let some guard := (j.get "guard").string? | throw "shape.json names no guard constant"
  let actions : List (String × Json) := match j.get "actions" with | .obj kvs => kvs | _ => []
  let forms := actions.flatMap fun (_, entry) => (entry.get "guarded").items ++ (entry.get "control").items
  let ghostly := forms.flatMap fun f => match f.get "updates" with
    | .obj kvs => kvs.filterMap fun (var, form) => if form.string? == some "ghost" then some var else none
    | _ => []
  let rejected := (match j.get "invariant" with | .obj kvs => kvs.lookup "rejected" | _ => some .null).isSome
  return { spec, guard, vars := (j.get "vars").strings, unread := (j.get "unread").strings, ghostly := ghostly.eraseDups,
           alphabet := (j.get "alphabet").items.map Json.strings,
           clean := (j.get "rejected").items.isEmpty && (j.get "problems").items.isEmpty && !rejected }

/-! ## Quint text -/

def mode (g : Bool) : String := if g then "guarded" else "control"

def subset (a b : List String) : Bool := a.all b.contains

/-- `all { v' = …, … }`: the state's vars, ghosts included. -/
def assign (spec : SamenessSpec) (σ : spec.State) : String :=
  "all { " ++ ", ".intercalate ((spec.vars σ).map fun (v, lit) => s!"{v}' = {lit}") ++ " }"

/-- `v == … and …`: the state's components, or every var. -/
def equal (spec : SamenessSpec) (all : Bool) (σ : spec.State) : String :=
  " and ".intercalate (((spec.vars σ).filter fun (v, _) => all || spec.components.contains v).map
    fun (v, lit) => s!"{v} == {lit}")

def callText (spec : SamenessSpec) (a : spec.Action) : String :=
  let (name, args) := spec.call a
  s!"{name}({", ".intercalate args})"

def holds (spec : SamenessSpec) (σ : spec.State) : String :=
  s!"{spec.invariant.1} == {BizKitVectors.Codec.bool (spec.invariant.2 σ)}"

/-- (E2) at one state: the components after the action, or its refusal. -/
def localRun (spec : SamenessSpec) (g : Bool) (a : spec.Action) (σ : spec.State) : String :=
  match spec.step g σ a with
  | some σ' => s!"{assign spec σ}.then({callText spec a}).expect({equal spec false σ'})"
  | none => s!"{assign spec σ}.then({callText spec a}.fail())"

/-- S1 at one edge: the invariant before, then the whole state and the invariant after, or the
refusal. -/
def edgeRun (spec : SamenessSpec) (g : Bool) (σ : spec.State) (a : spec.Action) : String :=
  let pre := s!"{assign spec σ}.expect({holds spec σ})"
  match spec.step g σ a with
  | some σ' => s!"{pre}.then({callText spec a}).expect({equal spec true σ'} and {holds spec σ'})"
  | none => s!"{pre}.then({callText spec a}.fail())"

/-- (E3) at each of the states, chained. -/
def smaRun (spec : SamenessSpec) (σs : List spec.State) : String :=
  ".then(".intercalate (σs.map fun σ => s!"{assign spec σ}.expect({holds spec σ})") ++
    String.join (List.replicate (σs.length - 1) ")")

/-- `l` in consecutive chunks of `n` elements, the last one possibly shorter. -/
def chunks {α : Type} (n : Nat) (l : List α) : List (List α) :=
  (List.range ((l.length + n - 1) / n)).map fun i => (l.drop (i * n)).take n

def pad (n : Nat) : String := let s := toString n; "".pushn '0' (3 - s.length) ++ s

def header (spec : SamenessSpec) (sub name : String) (g : Bool) : String :=
  s!"// Written by `formal_vectors {sub} {spec.obligation}` for the sameness links; never edit.\n" ++
    s!"module {name} \{\n  import {spec.spec}({spec.guard} = {BizKitVectors.Codec.bool g}).* from \"./{spec.file}\"\n"

/-- The runs in consecutive shards of at most 200 runs and about 100 KB: Quint's typecheck,
about 90 ms per KB, dominates a shard's time, and shards run in parallel. -/
def bySize (runs : List String) : List (List String) :=
  let (done, cur, _) := runs.foldl (init := (([] : List (List String)), ([] : List String), 0))
    fun (done, cur, size) r =>
      if !cur.isEmpty && (cur.length == 200 || size + r.length > 100000) then (cur.reverse :: done, [r], r.length)
      else (done, r :: cur, size + r.length)
  (if cur.isEmpty then done else cur.reverse :: done).reverse

/-- Writes the runs into shards named `<pre>_<nnn>`; their manifest lines. -/
def shards (spec : SamenessSpec) (dir : System.FilePath) (sub pre : String) (g : Bool) (runs : List String) :
    IO (List String) :=
  (bySize runs).zipIdx.mapM fun (rs, j) => do
    let name := s!"{pre}_{pad j}"
    let file := dir / s!"{name}.qnt"
    IO.FS.writeFile file (header spec sub name g ++
      String.join (rs.zipIdx.map fun (r, i) => s!"  run r{i} = {r}\n") ++ "}\n")
    return s!"{file} {name} {rs.length}"

/-- (E1) in one mode: a module of the initial-state checks, and its `verify` lines. -/
def inits (spec : SamenessSpec) (dir : System.FilePath) (g : Bool) : IO (List String) := do
  let name := s!"local_init_{mode g}"
  let file := dir / s!"{name}.qnt"
  let each := spec.inits.zipIdx.map fun (σ, j) => (s!"initNot{j}", s!"not({equal spec true σ})")
  let vals := ("initIsLean", " or ".intercalate (spec.inits.map fun σ => s!"({equal spec true σ})")) :: each
  IO.FS.writeFile file (header spec "quint-local" name g ++
    String.join (vals.map fun (v, e) => s!"  val {v} = {e}\n") ++ "}\n")
  return s!"verify {file} {name} initIsLean ok" :: each.map fun (v, _) => s!"verify {file} {name} {v} violation"

/-- The FAIL reasons of shape.py's reading against the codec; a tool error if it is not of the
codec's spec or not clean. -/
def compare (spec : SamenessSpec) (sh : Shape) : Except String (List String) := do
  unless sh.spec == spec.spec && sh.guard == spec.guard do
    throw s!"shape.json reads {sh.spec} with {sh.guard}, not the codec's {spec.spec} with {spec.guard}"
  unless sh.clean do throw "shape.json lists rejections: shape.py did not classify the spec"
  let lean := spec.components ++ spec.ghosts
  let components := subset sh.vars lean && subset lean sh.vars && subset spec.ghosts sh.unread &&
    subset sh.ghostly spec.ghosts
  let alphabet := spec.alphabet.map fun a => let (n, args) := spec.call a; n :: args
  let quintOnly := sh.alphabet.filter (!alphabet.contains ·)
  let leanOnly := alphabet.filter (!sh.alphabet.contains ·)
  let sample (l : List (List String)) := match l with | a :: _ => s!" ({" ".intercalate a}, …)" | [] => ""
  return (if components then [] else
      [s!"components: Quint's state is {" ".intercalate sh.vars} ({" ".intercalate sh.unread} unread, " ++
        s!"{" ".intercalate sh.ghostly} updated as ghosts); Lean's components are {" ".intercalate spec.components}" ++
        s!" and its ghosts {" ".intercalate spec.ghosts}"]) ++
    (if quintOnly.isEmpty && leanOnly.isEmpty && sh.alphabet.length == alphabet.length then [] else
      [s!"alphabet: Quint's step has {sh.alphabet.length} action instances, {quintOnly.length} of them not " ++
        s!"Lean's{sample quintOnly}; Lean's has {alphabet.length}, {leanOnly.length} of them not Quint's{sample leanOnly}"])

/-- shape.py's reading of the codec's own spec: its components and ghosts, each ghost unread and
updated as a ghost, and its alphabet. -/
def codecShape (spec : SamenessSpec) : Shape :=
  { spec := spec.spec, guard := spec.guard, vars := spec.components ++ spec.ghosts, unread := spec.ghosts,
    ghostly := spec.ghosts, alphabet := spec.alphabet.map fun a => let (n, args) := spec.call a; n :: args,
    clean := true }

open BizKitKeyFence.Codec in
#guard compare coop (codecShape coop) matches .ok []

-- A component an action updates as a ghost, outside the grammar, fails even if no guard and not the
-- invariant reads it: `BizKitSetModel.determined` covers only the grammar's forms.
open BizKitKeyFence.Codec in
#guard
  let ghostly := ["revoked", "deactivated"]
  match compare coop { codecShape coop with ghostly, unread := ghostly } with
  | .ok [fail] => fail.startsWith "components: "
  | _ => false

-- Quint's vars are exactly Lean's components and ghosts: a component Quint lacks fails, as does a var
-- Lean lacks.
open BizKitKeyFence.Codec in
#guard [["binds", "revoked"], ["binds", "deactivated", "revoked", "grants"]].all fun vars =>
  match compare coop { codecShape coop with vars } with
  | .ok [fail] => fail.startsWith "components: "
  | _ => false

def readShape (spec : SamenessSpec) (dir : System.FilePath) : IO (List String) := do
  let text ← IO.FS.readFile (dir / "shape.json")
  match Json.parse text >>= Shape.ofJson >>= compare spec with
  | .ok fails => return fails
  | .error e => throw (IO.userError s!"{dir / "shape.json"}: {e}")

/-- FAIL lines and exit 1, or the manifest and exit 0. -/
def report (fails : List String) (lines : IO (List String)) : IO UInt32 := do
  unless fails.isEmpty do
    for f in fails do IO.println s!"FAIL {f}"
    return 1
  for l in ← lines do IO.println l
  return 0

def quintLocal (spec : SamenessSpec) (dir : System.FilePath) : IO UInt32 := do
  report (← readShape spec dir) do
    let runs ← [true, false].flatMapM fun g =>
      shards spec dir "quint-local" s!"local_{mode g}" g
        (spec.alphabet.flatMap fun a => (spec.family g a).map (localRun spec g a))
    return runs ++ (← [true, false].flatMapM (inits spec dir))

def quintSma (spec : SamenessSpec) (dir : System.FilePath) : IO UInt32 := do
  report (← readShape spec dir) (shards spec dir "quint-sma" "sma" true ((chunks 50 spec.pairs).map (smaRun spec)))

/-- A walk of `n` actions drawn from the alphabet: each edge, the state moving where Lean steps.
The generator's seeded walk (`BizKitVectors.seededWalk`), over the whole alphabet. -/
def walk (spec : SamenessSpec) (g : Bool) (n : Nat) (σ : spec.State) (gen : StdGen) :
    List (spec.State × spec.Action) × StdGen :=
  seededWalk (fun _ => spec.alphabet) (fun σ a => (spec.step g σ a).getD σ) n σ gen

def walks (spec : SamenessSpec) (g : Bool) (count : Nat) (gen : StdGen) : List (spec.State × spec.Action) × StdGen :=
  (List.range count).foldl (init := ([], gen)) fun (acc, gen) w =>
    match spec.inits[w % spec.inits.length]? with
    | some σ => let (es, gen) := walk spec g 8 σ gen; (acc ++ es, gen)
    | none => (acc, gen)

/-- Sorted, each once. -/
def distinct (l : List String) : List String :=
  (l.mergeSort (fun a b => decide (a ≤ b))).foldr (fun x acc => if acc.head? == some x then acc else x :: acc) []

/-- The (mode, state, action) edges S1 runs, a committed file's through the codec's projection
or seeded walks', and the reasons of the committed steps that break the projection rule. -/
def edges (spec : SamenessSpec) : Option System.FilePath → IO (List String × List (Bool × spec.State × spec.Action))
  | some file => do
    let some p := spec.projection | throw (IO.userError s!"{file}: the codec of {spec.obligation} has no projection")
    match tokenize (← IO.FS.readFile file) >>= p.edges spec.step spec.same with
    | .ok r => return r
    | .error e => throw (IO.userError s!"{file}: {e}")
  | none =>
    let (guarded, gen) := walks spec true 80 (mkStdGen 1)
    let (control, _) := walks spec false 80 gen
    return ([], guarded.map (fun (σ, a) => (true, σ, a)) ++ control.map fun (σ, a) => (false, σ, a))

def quintEdges (spec : SamenessSpec) (dir : System.FilePath) (vectors : Option System.FilePath) : IO UInt32 := do
  let (fails, es) ← edges spec vectors
  let runs (g : Bool) := distinct (es.filterMap fun (m, σ, a) => if m == g then some (edgeRun spec g σ a) else none)
  report fails do
    return (← shards spec dir "quint-edges" "edges_guarded" true (runs true)) ++
      (← shards spec dir "quint-edges" "edges_control" false (runs false))

/-! ## Histories (`biz-kit.histories.v1`, formal/sameness/itf.py) -/

/-- One state of a trace: the action that led to it (`none` at init, name `?` where the trace
does not say), its var lines and Quint's probe tokens. -/
structure Point where
  action : Option (String × List String)
  state : List (List String)
  probe : List String

structure Trace where
  name : String
  guarded : Bool
  points : List Point

def histories (text : String) : Except String (List Trace) := do
  let lines := (text.splitOn "\n").filter (· != "") |>.map (·.splitOn " ")
  unless lines.head? == some ["#", "biz-kit.histories.v1"] do throw "stdin is not biz-kit.histories.v1"
  let (traces, open_) ← lines.tail.foldlM (init := (([] : List Trace), (none : Option Trace))) fun (done, cur) l =>
    match l, cur with
    | ["trace", name, m], none =>
      if m == "guarded" || m == "control" then pure (done, some ⟨name, m == "guarded", []⟩)
      else throw s!"the trace {name} has no mode {m}"
    | "init" :: _, some t => if t.points.isEmpty then pure (done, some { t with points := [⟨none, [], []⟩] })
      else throw s!"trace {t.name}: init after its first state"
    | "step" :: a :: picks, some t => if t.points.isEmpty then throw s!"trace {t.name}: a step before init"
      else pure (done, some { t with points := t.points ++ [⟨some (a, picks), [], []⟩] })
    | "state" :: var :: toks, some t => match t.points.getLast? with
      | some p => pure (done, some { t with points := t.points.dropLast ++ [{ p with state := p.state ++ [var :: toks] }] })
      | none => throw s!"trace {t.name}: a state line before init"
    | "probe" :: toks, some t => match t.points.getLast? with
      | some p => if p.probe.isEmpty then pure (done, some { t with points := t.points.dropLast ++ [{ p with probe := toks }] })
        else throw s!"trace {t.name}: two probe lines on one state"
      | none => throw s!"trace {t.name}: a probe line before init"
    | ["end"], some t => if t.points.isEmpty then throw s!"trace {t.name} is empty" else pure (done ++ [t], none)
    | l, _ => throw s!"the line {" ".intercalate l} is out of place"
  if open_.isSome then throw "the last trace has no end"
  return traces

def readHistories : IO (List Trace) := do
  match histories (← (← IO.getStdin).readToEnd) with
  | .ok ts => return ts
  | .error e => throw (IO.userError s!"stdin: {e}")

/-! ## S2: Quint's walks, replayed -/

/-- What the replay has seen: the FAIL reasons, the (predicate, value) pairs probed, the
indices of Lean's initial states some walk starts in, and how many steps and probes agreed. -/
structure Seen where
  fails : List String := []
  probed : List (String × Bool) := []
  inits : List Nat := []
  steps : Nat := 0
  probes : Nat := 0

def Seen.note (s : Seen) (p : String × Bool) : Seen :=
  if s.probed.contains p then s else { s with probed := p :: s.probed }

/-- Quint's probe of the state at `where_` against Lean's predicates. -/
def probe (spec : SamenessSpec) (guarded : Bool) (where_ : String) (σ : spec.State) (toks : List String) (s : Seen) :
    Except String Seen :=
  toks.foldlM (init := { s with probes := s.probes + 1 }) fun s tok => do
    let [name, q] := tok.splitOn "=" | throw s!"{where_}: the probe token {tok}"
    let quint ← BizKitVectors.Codec.boolOf q
    let some f := spec.predicates.lookup name | throw s!"{where_}: {spec.model} has no predicate {name}"
    let v := f σ
    if v != quint then throw s!"{where_}: {name} is {q} in Quint, {BizKitVectors.Codec.bool v} in Lean"
    if guarded && name == spec.invariant.1 && !v then throw s!"{where_}: the fenced walk breaks {name}"
    return s.note (name, v)

def step (spec : SamenessSpec) (g : Bool) (where_ : String) (σ : spec.State) (p : Point) :
    Except String spec.State := do
  let τ ← (spec.decodeState p.state).mapError (s!"{where_}: Quint's state does not decode: " ++ ·)
  let some (name, picks) := p.action | throw s!"{where_}: no action"
  let a ← (spec.decodeAction name picks).mapError (s!"{where_}: Quint's action does not decode: " ++ ·)
  match spec.step g σ a with
  | none => throw s!"{where_}: Lean refuses {callText spec a}, which Quint takes"
  | some σ' => if spec.same true σ' τ then pure σ' else throw s!"{where_}: {callText spec a}: Lean's successor differs from Quint's"

def replay (spec : SamenessSpec) (s : Seen) (t : Trace) : Seen :=
  let run : Except String Seen := do
    let first :: rest := t.points | throw s!"trace {t.name} is empty"
    let σ ← (spec.decodeState first.state).mapError (s!"trace {t.name}: Quint's initial state does not decode: " ++ ·)
    let some j := spec.inits.findIdx? (spec.same true σ) | throw s!"trace {t.name}: Quint's initial state is none of Lean's"
    let s ← probe spec t.guarded s!"trace {t.name} init" σ first.probe { s with inits := j :: s.inits }
    let (_, s) ← rest.zipIdx.foldlM (init := (σ, s)) fun (σ, s) (p, i) => do
      let where_ := s!"trace {t.name} step {i + 1}"
      let σ' ← step spec t.guarded where_ σ p
      let s ← if p.probe.isEmpty then pure s else probe spec t.guarded where_ σ' p.probe s
      return (σ', { s with steps := s.steps + 1 })
    return s
  match run with
  | .ok s => s
  | .error e => { s with fails := s.fails ++ [e] }

/-- Each value a registered predicate never takes on the walks, probed or not. -/
def unseen (spec : SamenessSpec) (s : Seen) : List String :=
  spec.predicates.flatMap fun (n, _) => [true, false].filterMap fun v =>
    if s.probed.contains (n, v) then none else some s!"{n} is never {BizKitVectors.Codec.bool v} on the walks"

-- A registered predicate no probe records is unseen both ways.
#guard unseen BizKitKeyFence.Codec.restaurant { probed := [("obligation", true), ("obligation", false)] } ==
  ["obligationWitness is never true on the walks", "obligationWitness is never false on the walks",
   "revocationWitness is never true on the walks", "revocationWitness is never false on the walks"]

def itfReplay (spec : SamenessSpec) : IO UInt32 := do
  let traces ← readHistories
  let s := traces.foldl (replay spec) {}
  let unwalked := (List.range spec.inits.length).filterMap fun j =>
    if s.inits.contains j then none else
      some s!"Lean's initial state {j} is no walk's: {((spec.inits[j]?).map (equal spec true)).getD ""}"
  let fails := s.fails ++ unseen spec s ++ unwalked
  unless fails.isEmpty do
    for f in fails.take 20 do IO.println s!"FAIL {f}"
    if fails.length > 20 then IO.println s!"FAIL and {fails.length - 20} more"
    return 1
  IO.println s!"itf-replay {spec.obligation}: {traces.length} traces, {s.steps} steps and {s.probes} probes agree"
  return 0

/-! ## S3: Apalache's traces, certified -/

/-- The action of Lean's alphabet that leads from `σ` to Quint's next state, as Lean's state. -/
def infer (spec : SamenessSpec) (g : Bool) (where_ : String) (σ : spec.State) (p : Point) :
    Except String (spec.Action × spec.State) := do
  let τ ← (spec.decodeState p.state).mapError (s!"{where_}: Quint's state does not decode: " ++ ·)
  let found := spec.alphabet.filterMap fun a => (spec.step g σ a).bind fun σ' =>
    if spec.same true σ' τ then some (a, σ') else none
  match found with
  | f :: _ => pure f
  | [] => throw s!"{where_}: no action of Lean's alphabet leads from Quint's state to its successor"

def certify (spec : SamenessSpec) (target : String) (dir : System.FilePath) (theorem_ : String) : IO UInt32 := do
  let some (g, prop) := spec.certificate target | throw (IO.userError s!"{spec.model} certifies no {target}")
  let [t] ← readHistories | throw (IO.userError "stdin holds other than one trace")
  unless t.guarded == g do throw (IO.userError s!"the trace of {target} is not {mode g}")
  let run : Except String (spec.State × List spec.Action) := do
    let first :: rest := t.points | throw "the trace is empty"
    let σ₀ ← (spec.decodeState first.state).mapError ("Quint's initial state does not decode: " ++ ·)
    let (_, acts) ← rest.zipIdx.foldlM (init := (σ₀, ([] : List spec.Action))) fun (σ, acts) (p, i) => do
      let (a, σ') ← infer spec g s!"step {i + 1}" σ p
      return (σ', acts ++ [a])
    return (σ₀, acts)
  match run with
  | .error e => IO.println s!"FAIL {e}"; return 1
  | .ok (σ₀, acts) =>
    let file := dir / s!"Cert_{target}.lean"
    IO.FS.writeFile file (String.join (spec.imports.map (s!"import {·}\n")) ++
      s!"\n/-! S3: Apalache's shortest trace of {spec.spec} to {target}, replayed in Lean. Written by\n" ++
      s!"`formal_vectors certify {spec.obligation} {target}`; never edit. -/\n\n" ++
      s!"theorem certificate : {prop} := by\n  exact {spec.existsRun} ({spec.leanState σ₀} : {spec.stateType})\n" ++
      s!"    {BizKitVectors.Codec.leanList (acts.map spec.leanAction)} (by decide) (by decide)\n\n" ++
      s!"/-- The registered theorem states the certified proposition. -/\nexample : {prop} := @{theorem_}\n")
    IO.println file
    return 0

/-! ## Command line -/

/-- The codecs, one per obligation with sameness links; `list` prints them in this order. -/
def codecs : List SamenessSpec := [BizKitKeyFence.Codec.coop, BizKitKeyFence.Codec.restaurant]

/-- The vector links, one per obligation with a committed vector file. -/
def links : List Link := [BizKitKeyFence.Conformance.coop, BizKitKeyFence.Conformance.restaurant]

/-- `k` of the obligation's codec. -/
def codec (ob : String) (k : SamenessSpec → IO UInt32) : IO UInt32 :=
  match codecs.find? (·.obligation == ob) with
  | some spec => k spec
  | none => throw (IO.userError s!"no codec for {ob}")

/-- The committed vector file of the obligation's link. -/
def gen (ob : String) : IO UInt32 := do
  let some link := links.find? (·.obligation == ob)
    | throw (IO.userError s!"no vector link for {ob}")
  match link.text with
  | .ok text => IO.print text; return 0
  | .error e => IO.eprintln s!"formal_vectors gen: {e}"; return 1

def usage : String :=
  "usage: formal_vectors list | gen <ob> | quint-local|quint-sma <ob> <dir> | quint-edges <ob> <dir> [<vectors>] | " ++
    "itf-replay <ob> | certify <ob> <witness>|control <dir> <theorem>"

def run : List String → IO UInt32
  | ["list"] => do
    for spec in codecs do IO.println s!"{spec.obligation} {spec.model} {spec.file} {spec.spec}"
    return 0
  | ["quint-local", ob, dir] => do codec ob (quintLocal · (← IO.FS.realPath dir))
  | ["quint-sma", ob, dir] => do codec ob (quintSma · (← IO.FS.realPath dir))
  | ["gen", ob] => gen ob
  | ["quint-edges", ob, dir] => do codec ob (quintEdges · (← IO.FS.realPath dir) none)
  | ["quint-edges", ob, dir, vectors] => do codec ob (quintEdges · (← IO.FS.realPath dir) (some vectors))
  | ["itf-replay", ob] => codec ob itfReplay
  | ["certify", ob, target, dir, theorem_] => do codec ob (certify · target (← IO.FS.realPath dir) theorem_)
  | _ => do IO.eprintln usage; return 2

end FormalVectors

def main (args : List String) : IO UInt32 := do
  try FormalVectors.run args
  catch e => IO.eprintln s!"formal_vectors: {e}"; return 2
