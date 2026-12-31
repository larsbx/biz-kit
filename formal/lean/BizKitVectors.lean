/-!
# BizKitVectors — the generic conformance-vector library

A vector file (`biz-kit.vectors.v2`, `formal/vectors/README.md`) records histories of an
obligation's executable model. `checkAll spec` re-checks every token of a tokenized file
against `spec`; it is kernel-reducible, so `checkAll spec lines = true` is proved
`by decide +kernel`, and `checkAll_sound` states what such a proof establishes.

The kernel compares string literals cheaply but builds strings slowly: it reduces their
UTF-8 encoding (64 strings of 156 characters took 35 s, measured). So a spec returns its
tokens as literals, nothing `checkAll` evaluates builds, joins or splits a string, and every
definition it evaluates is structurally recursive. `tokenize` alone uses `String.splitOn`,
which the kernel cannot reduce: it is compiled code that `vector_lines%` runs, and
`checkAll` never references it.

The rest is compiled code `checkAll` never references either: the generator of every
obligation's committed file (`Link`, its `Part`s and hooks, `formal_vectors gen`), the walk
it shares with S1 (`seededWalk`), how the sameness links read a file (`VectorSpec.trace`),
the sameness codec (`SamenessSpec`) with the projection S1 checks a file's steps against
(`Projection`), and in `Codec` the literal and token helpers every codec uses, with field
tables, a codec's state half built from a row per Quint var. Last come the Quint text of the
sameness links' runs, the family of method `reachable` (`reachRuns`), every action instance at
every state a twin reaches, and the Quint modules formal_vectors writes (`familyModules`), whose
`#guard`s run on ReachToy, a field-table twin. At the end, `Refinement`: the lemma that lifts a
code-shaped model's step, read through a projection, to the states it reaches (F2 plan D5).
-/

namespace BizKitVectors

/-- Lines of tokens. -/
abbrev Lines := List (List String)

/-- An obligation's executable model, as its vector files are checked against it. -/
structure VectorSpec where
  State : Type
  Event : Type
  Verdict : Type
  /-- The instances the header lists a probe alphabet for. -/
  instances : List String
  /-- `init name instance`: a vector's initial state (`plain`, `seeded`, …). -/
  init : String → String → Option State
  /-- One judged step, total: `true` is the fenced judge, `false` the unfenced appender. -/
  step : Bool → State → Event → Verdict × State
  /-- The event an instance's tokens name. -/
  decode : String → List String → Option Event
  /-- A verdict's tokens. -/
  encode : Verdict → List String
  /-- The verdict classes, each with the one-token `code` that probe lines use. -/
  classes : List Verdict
  code : Verdict → String
  /-- A state as a set of lines, ghosts included. -/
  render : State → Lines
  /-- The propositions a vector's `inv` line records about its final state. -/
  inv : State → List Bool
  /-- An instance's probe alphabet, as event tokens in canonical order. -/
  alphabet : String → Lines
  /-- The verdicts with which `P` takes a step, which a link's `cover` parts and S1's projection
  rule (`Projection.edges`) read. -/
  accepts : Verdict → Bool

/-- A `pre` (unfenced) or `step` (judged in the vector's mode) record, with the `+`, `-` and
`probe` lines after it, which describe the state after the step. -/
structure Step where
  fenced : Bool
  event : List String
  verdict : List String
  added : Lines
  removed : Lines
  probes : Lines

/-- A `vector id mode init instance` record, its steps, `inv` line and final state. -/
structure Vector where
  id : String
  mode : String
  init : String
  inst : String
  steps : List Step
  inv : List String
  state : Lines

/-! ## Reading -/

/-- A vector file's records: one per line, tokens separated by single spaces; `#` lines are
comments. A line the generator would not write (empty, an empty token, other whitespace) or
a missing final newline is an error, so every reader of the file sees the same tokens. -/
def tokenize (text : String) : Except String Lines :=
  match (text.splitOn "\n").reverse with
  | "" :: lines => lines.reverse.zipIdx.filterMapM fun (line, n) =>
    if line.startsWith "#" then pure none
    else
      let toks := line.splitOn " "
      if toks.any fun t => t.isEmpty || t.any Char.isWhitespace then
        throw s!"line {n + 1} is not single-space-separated tokens"
      else pure (some toks)
  | _ => throw "the file does not end with a newline"

/-- The header a file starts with: an `alpha` line per probe event of each instance, then a
`code` line per verdict class. -/
def VectorSpec.header (spec : VectorSpec) : Lines :=
  (spec.instances.flatMap fun i => (spec.alphabet i).map ("alpha" :: i :: ·)) ++
    spec.classes.map fun v => "code" :: spec.code v :: spec.encode v

/-- `event => verdict`. -/
def arrow (toks : List String) : Option (List String × List String) :=
  match toks.span (· != "=>") with
  | (event, _ :: verdict) => some (event, verdict)
  | _ => none

/-- A `step` or `pre` line, with the annotation lines after it. -/
def record (kind : String) (toks : List String) (ann : Lines) : Option Step := do
  let fenced ← match kind with
    | "step" => some true
    | "pre" => some false
    | _ => none
  let (event, verdict) ← arrow toks
  let tails (head : String) :=
    ann.filterMap fun l => if l.head? == some head then some l.tail else none
  return { fenced, event, verdict, added := tails "+", removed := tails "-",
           probes := tails "probe" }

/-- The steps of a vector body; `none` on any other line, or an annotation before the first
step. -/
def steps (body : Lines) : Option (List Step) :=
  match body.foldr push (some ([], [])) with
  | some ([], ss) => some ss
  | _ => none
where
  push : List String → Option (Lines × List Step) → Option (Lines × List Step)
    | l@("+" :: _), some (ann, ss) | l@("-" :: _), some (ann, ss)
    | l@("probe" :: _), some (ann, ss) => some (l :: ann, ss)
    | kind :: toks, some (ann, ss) => (record kind toks ann).map fun s => ([], s :: ss)
    | _, _ => none

/-- One block: a `vector` line, steps, the `inv` line, then the final state's lines. -/
def vector : Lines → Option Vector
  | ["vector", id, mode, init, inst] :: body =>
    match body.span (·.head? != some "inv") with
    | (lines, ("inv" :: inv) :: state) =>
      (steps lines).map fun ss => { id, mode, init, inst, steps := ss, inv, state }
    | _ => none
  | _ => none

/-- The blocks of a body, each closed by an `end` line; `none` if lines follow the last one. -/
def blocks : Lines → Lines → Option (List Lines)
  | [], [] => some []
  | [], _ :: _ => none
  | ["end"] :: ls, acc => (blocks ls []).map (acc.reverse :: ·)
  | l :: ls, acc => blocks ls (l :: acc)

/-- The vectors of the lines after the header. -/
def parse (body : Lines) : Option (List Vector) := (blocks body []).bind (·.mapM vector)

/-! ## Checking (kernel-reducible) -/

def mode : String → Option Bool
  | "guarded" => some true
  | "control" => some false
  | _ => none

def boolTok (b : Bool) : String := if b then "true" else "false"

/-- `a` and `b` hold the same lines. -/
def setEq (a b : Lines) : Bool := a.all b.contains && b.all a.contains

/-- The lines of `a` that are not in `b`. -/
def diff (a b : Lines) : Lines := a.filter (!b.contains ·)

/-- The fenced verdict of each probe event of `inst` at `σ`, as tokens. -/
def VectorSpec.probe (spec : VectorSpec) (inst : String) (σ : spec.State) : Option Lines :=
  (spec.alphabet inst).mapM fun toks =>
    (spec.decode inst toks).map fun e => spec.encode (spec.step true σ e).1

/-- A probe line's codes, read through the header's `code` lines. -/
def VectorSpec.decodeProbe (spec : VectorSpec) (codes : List String) : Option Lines :=
  codes.mapM fun c => (spec.classes.find? (spec.code · == c)).map spec.encode

/-- A step's record against the verdict `v` and successor `σ'` that `spec` computes at `σ`. -/
def VectorSpec.checkStep (spec : VectorSpec) (inst : String) (σ σ' : spec.State)
    (v : spec.Verdict) (s : Step) : Bool :=
  spec.encode v == s.verdict &&
    setEq s.added (diff (spec.render σ') (spec.render σ)) &&
    setEq s.removed (diff (spec.render σ) (spec.render σ')) &&
    (s.probes.isEmpty ||
      match spec.probe inst σ' with
      | some vs => s.probes.all (spec.decodeProbe · == some vs)
      | none => false)

/-- Replay the steps from `σ`, `g` the vector's mode; `none` at the first record that differs. -/
def VectorSpec.replay (spec : VectorSpec) (inst : String) (g : Bool) :
    spec.State → List Step → Option spec.State
  | σ, [] => some σ
  | σ, s :: ss =>
    match spec.decode inst s.event with
    | some e =>
      match spec.step (g && s.fenced) σ e with
      | (v, σ') => if spec.checkStep inst σ σ' v s then spec.replay inst g σ' ss else none
    | none => none

def VectorSpec.checkVector (spec : VectorSpec) (v : Vector) : Bool :=
  spec.instances.contains v.inst &&
    match mode v.mode, spec.init v.init v.inst with
    | some g, some σ₀ =>
      match spec.replay v.inst g σ₀ v.steps with
      | some σ => v.inv == (spec.inv σ).map boolTok && setEq v.state (spec.render σ)
      | none => false
    | _, _ => false

/-- The file is the header, then at least one vector, each a run of `spec`. -/
def checkAll (spec : VectorSpec) (ls : Lines) : Bool :=
  decide (spec.classes.map spec.code).Nodup && ls.take spec.header.length == spec.header &&
    match parse (ls.drop spec.header.length) with
    | some vs => !vs.isEmpty && vs.all spec.checkVector
    | none => false

/-! ## What `checkAll` establishes -/

/-- Replaying `steps` from `σ` ends in `σ''`, and each step's verdict, delta and probes are
what `spec` computes. -/
inductive Replays (spec : VectorSpec) (inst : String) (g : Bool) :
    spec.State → List Step → spec.State → Prop
  | nil {σ} : Replays spec inst g σ [] σ
  | cons {σ σ' σ'' : spec.State} {v : spec.Verdict} {e : spec.Event} {s : Step}
      {ss : List Step} :
      spec.decode inst s.event = some e →
      spec.step (g && s.fenced) σ e = (v, σ') →
      spec.encode v = s.verdict →
      (∀ l, l ∈ s.added ↔ l ∈ spec.render σ' ∧ l ∉ spec.render σ) →
      (∀ l, l ∈ s.removed ↔ l ∈ spec.render σ ∧ l ∉ spec.render σ') →
      (∀ p ∈ s.probes, ∃ vs, spec.probe inst σ' = some vs ∧ spec.decodeProbe p = some vs) →
      Replays spec inst g σ' ss σ'' → Replays spec inst g σ (s :: ss) σ''

/-- A vector is a run of `spec`: from its initial state, every verdict, delta and probe, and
the final state and invariants, are what `spec` computes. -/
def VectorHolds (spec : VectorSpec) (v : Vector) : Prop :=
  v.inst ∈ spec.instances ∧ ∃ g σ₀ σ, mode v.mode = some g ∧ spec.init v.init v.inst = some σ₀ ∧
    Replays spec v.inst g σ₀ v.steps σ ∧ v.inv = (spec.inv σ).map boolTok ∧
    ∀ l, l ∈ v.state ↔ l ∈ spec.render σ

theorem setEq_sound {a b : Lines} (h : setEq a b = true) : ∀ l, l ∈ a ↔ l ∈ b := by
  simp only [setEq, Bool.and_eq_true, List.all_eq_true, List.contains_iff_mem] at h
  exact fun l => ⟨h.1 l, h.2 l⟩

theorem mem_diff {a b : Lines} {l : List String} : l ∈ diff a b ↔ l ∈ a ∧ l ∉ b := by
  simp [diff]

theorem replay_sound (spec : VectorSpec) (inst : String) (g : Bool) :
    ∀ {σ σ'' : spec.State} {ss : List Step}, spec.replay inst g σ ss = some σ'' →
      Replays spec inst g σ ss σ''
  | σ, σ'', [], h => by cases h; exact .nil
  | σ, σ'', s :: ss, h => by
    cases he : spec.decode inst s.event with
    | none => simp [VectorSpec.replay, he] at h
    | some e =>
      rcases hstep : spec.step (g && s.fenced) σ e with ⟨v, σ'⟩
      simp only [VectorSpec.replay, he, hstep] at h
      split at h
      case isFalse => cases h
      case isTrue hc =>
        simp only [VectorSpec.checkStep, Bool.and_eq_true, beq_iff_eq, Bool.or_eq_true,
          List.isEmpty_iff] at hc
        obtain ⟨⟨⟨hv, hadd⟩, hrem⟩, hp⟩ := hc
        refine .cons he hstep hv (fun l => (setEq_sound hadd l).trans mem_diff)
          (fun l => (setEq_sound hrem l).trans mem_diff) (fun p hp' => ?_)
          (replay_sound spec inst g h)
        rcases hp with hnil | hp
        · simp [hnil] at hp'
        · split at hp
          case h_1 vs hvs => exact ⟨vs, hvs, beq_iff_eq.1 (List.all_eq_true.1 hp p hp')⟩
          case h_2 => cases hp

theorem checkVector_sound (spec : VectorSpec) (v : Vector) (h : spec.checkVector v = true) :
    VectorHolds spec v := by
  simp only [VectorSpec.checkVector, Bool.and_eq_true, List.contains_iff_mem] at h
  obtain ⟨hi, h⟩ := h
  split at h
  case h_2 => cases h
  case h_1 g σ₀ hg hσ₀ =>
    split at h
    case h_2 => cases h
    case h_1 σ hr =>
      simp only [Bool.and_eq_true, beq_iff_eq] at h
      exact ⟨hi, g, σ₀, σ, hg, hσ₀, replay_sound spec v.inst g hr, h.1, setEq_sound h.2⟩

/-- §1.6: a file `checkAll` accepts is `spec`'s header followed by at least one vector, and
each vector is a run of `spec`. The header's codes are distinct, so its `code` lines read
every probe back to the verdicts `VectorHolds` states. -/
theorem checkAll_sound (spec : VectorSpec) (ls : Lines) (h : checkAll spec ls = true) :
    (spec.classes.map spec.code).Nodup ∧ ∃ body vs, ls = spec.header ++ body ∧
      parse body = some vs ∧ vs ≠ [] ∧ ∀ v ∈ vs, VectorHolds spec v := by
  simp only [checkAll, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  obtain ⟨⟨hcodes, hhead⟩, h⟩ := h
  split at h
  case h_2 => cases h
  case h_1 vs hvs =>
    simp only [Bool.and_eq_true, Bool.not_eq_true', List.isEmpty_eq_false_iff,
      List.all_eq_true] at h
    have hls := List.take_append_drop spec.header.length ls
    rw [hhead] at hls
    exact ⟨hcodes, _, vs, hls.symm, hvs, h.1, fun v hv => checkVector_sound spec v (h.2 v hv)⟩

/-! ## A file in parts

The kernel keeps the results it reduces for as long as it checks one declaration, so a whole
file's `decide +kernel` holds them all (13.5 GB for the coop key fence's, measured). A file
split into parts of whole vectors is checked one declaration per part (`checkPart`), and
`checkAll_of_parts` gives `checkAll` of the whole. -/

/-- Whole vectors, at least one, each a run of `spec`: a part of a file after its header. -/
def checkPart (spec : VectorSpec) (part : Lines) : Bool :=
  match parse part with
  | some vs => !vs.isEmpty && vs.all spec.checkVector
  | none => false

/-- Each part checks: `checkPart spec p = true ∧ … ∧ True`, a conjunct per part. -/
def PartsHold (spec : VectorSpec) : List Lines → Prop
  | [] => True
  | p :: ps => checkPart spec p = true ∧ PartsHold spec ps

/-- The lines, the header and then runs of `n` vectors, each run closed by its last `end` line:
the parts `vector_parts%` checks. -/
def parts (n : Nat) (ls : Lines) : List Lines :=
  ls.takeWhile (·.head? != some "vector") :: groups (ls.dropWhile (·.head? != some "vector")) [] 0
where
  groups : Lines → Lines → Nat → List Lines
    | [], acc, _ => if acc.isEmpty then [] else [acc.reverse]
    | l :: ls, acc, k =>
      if l == ["end"] && k + 1 == n then (l :: acc).reverse :: groups ls [] 0
      else groups ls (l :: acc) (if l == ["end"] then k + 1 else k)

theorem flatten_groups (n : Nat) :
    ∀ (ls acc : Lines) (k : Nat), (parts.groups n ls acc k).flatten = acc.reverse ++ ls
  | [], acc, _ => by cases acc <;> simp [parts.groups]
  | l :: ls, acc, k => by
    unfold parts.groups
    split <;> simp [flatten_groups n ls]

/-- The parts are the lines. -/
theorem flatten_parts (n : Nat) (ls : Lines) : (parts n ls).flatten = ls := by
  simp [parts, flatten_groups]

theorem blocks_append {a acc ba} (b : Lines) (h : blocks a acc = some ba) :
    blocks (a ++ b) acc = (blocks b []).map (ba ++ ·) := by
  induction a generalizing acc ba with
  | nil =>
    cases acc with
    | nil => simp [blocks] at h; subst h; simp
    | cons x xs => simp [blocks] at h
  | cons l a ih =>
    by_cases he : l = ["end"]
    · subst he
      simp only [blocks, List.cons_append] at h ⊢
      cases hb : blocks a [] with
      | none => simp [hb] at h
      | some ba' =>
        simp [hb] at h; subst h
        rw [ih hb]; cases blocks b [] <;> simp
    · have step : ∀ t, blocks (l :: t) acc = blocks t (l :: acc) := by
        intro t; rw [blocks.eq_def]; split <;> simp_all
      rw [step] at h; rw [List.cons_append, step]; exact ih h

theorem parse_append {a b va vb} (ha : parse a = some va) (hb : parse b = some vb) :
    parse (a ++ b) = some (va ++ vb) := by
  unfold parse at *
  cases hx : blocks a [] with
  | none => simp [hx] at ha
  | some ba =>
    cases hy : blocks b [] with
    | none => simp [hy] at hb
    | some bb =>
      simp only [hx, hy, Option.bind_some] at ha hb
      rw [blocks_append b hx, hy]
      simp [List.mapM_append, ha, hb]

theorem partsHold_parse (spec : VectorSpec) :
    ∀ {ps : List Lines}, PartsHold spec ps →
      ∃ vs, parse ps.flatten = some vs ∧ (ps ≠ [] → vs ≠ []) ∧ ∀ v ∈ vs, spec.checkVector v = true
  | [], _ => ⟨[], rfl, by simp, by simp⟩
  | p :: ps, ⟨hp, hq⟩ => by
    obtain ⟨ws, hws, _, hw⟩ := partsHold_parse spec hq
    unfold checkPart at hp
    split at hp
    case h_2 => cases hp
    case h_1 vs hvs =>
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.isEmpty_eq_false_iff, List.all_eq_true] at hp
      refine ⟨vs ++ ws, ?_, by simp [hp.1], ?_⟩
      · rw [List.flatten_cons]; exact parse_append hvs hws
      · intro v hv
        rcases List.mem_append.1 hv with h | h
        · exact hp.2 v h
        · exact hw v h

/-- A file in parts, the header first and then whole vectors, passes `checkAll` when its codes are
distinct, its first part is the header, some part follows, and each such part checks. It rests on
`propext` and `Quot.sound`, as `checkAll_sound` does: `beq_iff_eq`, not `beq_self_eq_true`, whose
`ReflBEq String` instance rests on `Classical.choice` (formal/vectors/check.sh audits this). -/
theorem checkAll_of_parts (spec : VectorSpec) (ps : List Lines)
    (hh : (decide (spec.classes.map spec.code).Nodup && ps.head? == some spec.header && !ps.tail.isEmpty) = true)
    (hp : PartsHold spec ps.tail) : checkAll spec ps.flatten = true := by
  cases ps with
  | nil => simp at hh
  | cons h ps =>
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq, List.head?_cons, Option.some.injEq,
      List.tail_cons, Bool.not_eq_true', List.isEmpty_eq_false_iff] at hh hp
    obtain ⟨⟨hn, rfl⟩, hps⟩ := hh
    obtain ⟨vs, hvs, hne, hall⟩ := partsHold_parse spec hp
    rw [checkAll, decide_eq_true hn, List.flatten_cons, List.take_left' rfl, List.drop_left' rfl, hvs]
    simp only [Bool.true_and, beq_iff_eq, Bool.and_eq_true, true_and, Bool.not_eq_true',
      List.isEmpty_eq_false_iff, List.all_eq_true]
    exact ⟨hne hps, hall⟩

/-! ## Writing and tracing (compiled)

The generator's half of the format, and how the sameness links read a committed file. Both are
compiled code that `checkAll` never references; what they write or read is what the kernel
checks. -/

/-- A history to write: a vector's id, mode, initial state and instance, and each step's
`(fenced, event tokens, probed)`. -/
structure History where
  id : String
  guarded : Bool
  init : String
  inst : String
  steps : List (Bool × List String × Bool)

def line (toks : List String) : String := " ".intercalate toks

/-- The lines, sorted: a set of lines is written in one order. -/
def sortedLines (ls : Lines) : List String := (ls.map line).mergeSort fun a b => decide (a ≤ b)

/-- The header's lines. -/
def VectorSpec.headerLines (spec : VectorSpec) : List String := spec.header.map line

/-- The lines of the vector `spec` computes for `h`: each step's record, its delta and probe, then
the `inv` line and the final state; and the verdict tokens of its fenced steps. It refuses `h`
when the spec lacks its initial state at its instance, when a step's tokens do not decode there,
and at a probed step when an event of the instance's alphabet does not decode. -/
def VectorSpec.write (spec : VectorSpec) (h : History) : Except String (List String × Lines) := do
  let some σ₀ := spec.init h.init h.inst | throw s!"vector {h.id}: no initial state {h.init} at {h.inst}"
  let (σ, body, fenced) ← h.steps.foldlM (init := (σ₀, ([] : List String), ([] : Lines)))
    fun (σ, body, fenced) (judged, toks, probed) => do
      let some e := spec.decode h.inst toks | throw s!"vector {h.id}: `{line toks}` is no event of {h.inst}"
      let (v, σ') := spec.step (h.guarded && judged) σ e
      let probe ← if !probed then pure [] else
        match (spec.alphabet h.inst).mapM fun a => (spec.decode h.inst a).map fun b => spec.code (spec.step true σ' b).1 with
        | some codes => pure [line ("probe" :: codes)]
        | none => throw s!"vector {h.id}: the alphabet of {h.inst} does not decode"
      let record := line ((if judged then "step" else "pre") :: toks ++ "=>" :: spec.encode v)
      pure (σ', body ++ record :: (sortedLines (diff (spec.render σ') (spec.render σ))).map ("+ " ++ ·) ++
          (sortedLines (diff (spec.render σ) (spec.render σ'))).map ("- " ++ ·) ++ probe,
        if h.guarded && judged then fenced ++ [spec.encode v] else fenced)
  let head := line ["vector", h.id, if h.guarded then "guarded" else "control", h.init, h.inst]
  return (head :: body ++ line ("inv" :: (spec.inv σ).map boolTok) :: sortedLines (spec.render σ) ++ ["end"],
    fenced)

/-- A step of a vector as `spec` replays it: where it is (`vector <id> step <n> `<event>``,
counting from 1), whether the fence judged it, the state before it, its event, and the verdict
and state `spec.step` gives. -/
structure VectorSpec.Replayed (spec : VectorSpec) where
  place : String
  fenced : Bool
  pre : spec.State
  event : spec.Event
  verdict : spec.Verdict
  post : spec.State

/-- Each step of each vector of a tokenized file, as `spec` replays it. The file must start with
`spec.header`. -/
def VectorSpec.trace (spec : VectorSpec) (ls : Lines) : Except String (List spec.Replayed) := do
  unless ls.take spec.header.length == spec.header do throw "the file does not start with the spec's header"
  let some vs := parse (ls.drop spec.header.length) | throw "the file's vectors do not parse"
  vs.foldlM (init := []) fun out v => do
    let (some g, some σ₀) := (mode v.mode, spec.init v.init v.inst)
      | throw s!"vector {v.id}: no mode {v.mode} or initial state {v.init} at {v.inst}"
    let (_, _, out) ← v.steps.foldlM (init := (σ₀, 1, out)) fun (σ, n, out) s => do
      let some e := spec.decode v.inst s.event | throw s!"vector {v.id}: `{line s.event}` is no event of {v.inst}"
      let (r, σ') := spec.step (g && s.fenced) σ e
      pure (σ', n + 1, out ++ [⟨s!"vector {v.id} step {n} `{line s.event}`", g && s.fenced, σ, e, r, σ'⟩])
    pure out

/-! ## The generator (compiled; `formal_vectors gen`)

A `Link` is an obligation's committed file: the exhaustive depth 1, then its parts, each drawn
by `mkStdGen 1` or, for a `cover` part, by no draw at all. The vectors are the spec's, whatever
the walks: the kernel checks each committed token against `spec.step`. Every link's vectors
start at the instance `I0`, Quint's ι₀, unless a part names another. -/

/-- A seeded walk of `n` steps: at each state, one of the choices `choices` offers there, drawn
uniformly from `gen`, and `next` moves the state; each step is the state it leaves and its
choice. It ends early where nothing is offered. The generator's walks and S1's seeded walks
(`formal_vectors quint-edges` without a file) are both this walk, so their draws are one rule. -/
def seededWalk {σ α : Type} (choices : σ → List α) (next : σ → α → σ) :
    Nat → σ → StdGen → List (σ × α) × StdGen
  | 0, _, gen => ([], gen)
  | n + 1, s, gen =>
    let cs := choices s
    let (j, gen) := randNat gen 0 (cs.length - 1)
    match cs[j]? with
    | some a => let (rest, gen) := seededWalk choices next n (next s a) gen; ((s, a) :: rest, gen)
    | none => ([], gen)

/-- `count` walks of `len` events at `inst`, from the link's initial states in turn, after `pre`
unfenced events. `probes` walks, every `count / probes`-th, each probe the state after one of
their steps, in turn; with `twins`, two of a walk's steps are a pair of the link's twins at
`inst`, in order. -/
structure Walks where
  name : String
  count : Nat
  guarded : Bool := true
  inst : String := "I0"
  pre : Nat := 0
  len : Nat := 12
  probes : Nat := 0
  twins : Bool := false

/-- A part of a link's file. -/
inductive Part where
  /-- Seeded walks. -/
  | walks (w : Walks)
  /-- One fenced vector per presence class that no initial state is in: the shortest path of
  accepted steps to it from the link's initial states at `inst`, at most `len` long, the first
  found breadth first. It must reach exactly `classes` classes, or the file is not written. -/
  | cover (inst : String) (len classes : Nat)

/-- The part as the file's third line names it. -/
def Part.plan : Part → String
  | .walks p =>
    s!"{p.name}={p.count}x{if p.pre == 0 then toString p.len else s!"({p.pre}+{p.len})"}" ++
      (if p.twins then "+twins" else "") ++ (if p.probes == 0 then "" else s!" probes={p.probes}")
  | .cover _ len classes => s!"cover={classes}x<={len}"

/-- The walk's events with a random pair of `pairs` at two random steps, in order. -/
def paired {α : Type} (pairs : List (α × α)) (es : List α) (gen : StdGen) : List α × StdGen :=
  let (j, gen) := randNat gen 0 (pairs.length - 1)
  let (a, gen) := randNat gen 0 (es.length - 2)
  let (b, gen) := randNat gen (a + 1) (es.length - 1)
  match pairs[j]? with
  | some (e, e') => ((es.set a e).set b e', gen)
  | none => (es, gen)

/-- An obligation's committed file: its spec, the events its walks draw from, its initial states,
its parts after the exhaustive depth 1 at `I0`, and the verdict classes some fenced step must
take. The hooks: `twins`, the pairs a `twins` walk places; `tables`, comment lines the header
carries for the adapter; `presence`, a state's presence class, which `cover` parts read with the
spec's `accepts`. -/
structure Link where
  obligation : String
  specName : Lean.Name
  spec : VectorSpec
  /-- The events offered at an instance and state, in order. -/
  choices : String → spec.State → List spec.Event
  /-- An event's tokens, as `spec.decode` reads them. -/
  tokens : spec.Event → List String
  inits : List String
  parts : List Part
  required : List spec.Verdict
  twins : String → List (spec.Event × spec.Event) := fun _ => []
  tables : List String := []
  presence : spec.State → String := fun _ => ""

/-- `n` events drawn from `choices inst`, the state moving by the step in mode `g`. -/
def Link.walk (l : Link) (inst : String) (g : Bool) (n : Nat) (σ : l.spec.State) (gen : StdGen) :
    List l.spec.Event × StdGen :=
  let (steps, gen) := seededWalk (l.choices inst) (fun σ e => (l.spec.step g σ e).2) n σ gen
  (steps.map (·.2), gen)

def Link.after (l : Link) (g : Bool) (σ : l.spec.State) (es : List l.spec.Event) : l.spec.State :=
  es.foldl (fun σ e => (l.spec.step g σ e).2) σ

/-- A `walks` part's histories, numbered from `first`. An initial state the spec lacks at `inst`
gives a vector without steps, which `spec.write` refuses. -/
def Link.walks (l : Link) (p : Walks) (first : Nat) (gen : StdGen) : List History × StdGen :=
  (List.range p.count).foldl (init := ([], gen)) fun (hs, gen) w =>
    let init := l.inits.getD (w % l.inits.length) "plain"
    match l.spec.init init p.inst with
    | none => (hs ++ [⟨s!"v{first + w}", p.guarded, init, p.inst, []⟩], gen)
    | some σ₀ =>
      let (pre, gen) := l.walk p.inst false p.pre σ₀ gen
      let (es, gen) := l.walk p.inst p.guarded p.len (l.after false σ₀ pre) gen
      let (es, gen) := if p.twins then paired (l.twins p.inst) es gen else (es, gen)
      let stride := max 1 (p.count / max 1 p.probes)
      let probed := if w % stride == 0 && w / stride < p.probes then some (w / stride % p.len) else none
      let steps := pre.map (fun e => (false, l.tokens e, false)) ++
        es.zipIdx.map fun (e, j) => (true, l.tokens e, probed == some j)
      (hs ++ [⟨s!"v{first + w}", p.guarded, init, p.inst, steps⟩], gen)

/-- Breadth first from all the link's initial states at `inst` at once, over the fenced steps of
`choices` the spec accepts, at most `len` deep: for each presence class no initial state is in, in
the order found, the initial state and the first path found to it, of the fewest steps from any of
them. Each level keeps the order its states were found in, the initial states the link's. States
are told apart by their rendered lines, ghosts included. -/
def Link.cover (l : Link) (inst : String) (len : Nat) : List (String × List l.spec.Event) :=
  let starts := l.inits.filterMap fun init => (l.spec.init init inst).map (init, ·, ([] : List l.spec.Event))
  let seen := starts.map fun (_, σ, _) => sortedLines (l.spec.render σ)
  let known := starts.map fun (_, σ, _) => l.presence σ
  let (_, _, _, found) := (List.range len).foldl (init := (starts, seen, known, [])) fun (frontier, seen, known, found) _ =>
    frontier.foldl (init := ([], seen, known, found)) fun (next, seen, known, found) (init, σ, path) =>
      (l.choices inst σ).foldl (init := (next, seen, known, found)) fun (next, seen, known, found) e =>
        let (v, σ') := l.spec.step true σ e
        let key := sortedLines (l.spec.render σ')
        if !l.spec.accepts v || seen.contains key then (next, seen, known, found)
        else
          let c := l.presence σ'
          (next ++ [(init, σ', path ++ [e])], key :: seen, if known.contains c then known else known ++ [c],
            if known.contains c then found else found ++ [(init, path ++ [e])])
  found

/-- Every event `choices` offers at an initial state of `I0`, alone, from each initial state,
fenced and unfenced. -/
def Link.depth1 (l : Link) : List History :=
  let hs := [true, false].flatMap fun g => l.inits.flatMap fun init =>
    (((l.spec.init init "I0").map (l.choices "I0")).getD []).map fun e => (g, init, e)
  hs.zipIdx.map fun ((g, init, e), n) => ⟨s!"v{n}", g, init, "I0", [(true, l.tokens e, false)]⟩

/-- Depth 1, then each part in order, numbered on; one `StdGen` runs through the walks. It fails
when a `cover` part reaches another number of presence classes than it names. -/
def Link.histories (l : Link) : Except String (List History) := do
  let (hs, _) ← l.parts.foldlM (init := (l.depth1, mkStdGen 1)) fun (hs, gen) p => match p with
    | .walks w => let (more, gen) := l.walks w hs.length gen; pure (hs ++ more, gen)
    | .cover inst len classes => do
      let found := l.cover inst len
      unless found.length == classes do
        throw s!"{l.obligation}: a cover part names {classes} presence classes at {inst} and reaches \
          {found.length} within {len} accepted steps"
      pure (hs ++ found.zipIdx.map (fun ((init, path), n) =>
        ⟨s!"v{hs.length + n}", true, init, inst, path.map fun e => (true, l.tokens e, false)⟩), gen)
  return hs

/-- The file `formal_vectors gen` writes, or the first error met; `gen` exits 1 on any. The errors
come from three sources: every error of `Link.histories`, every history `VectorSpec.write`
refuses (their docstrings say when), and this function's own two checks, that the spec has each
of the link's initial states at `I0` (checked first) and that some fenced step takes each
required verdict class (checked last). -/
def Link.text (l : Link) : Except String String := do
  if let some init := l.inits.find? (l.spec.init · "I0" |>.isNone) then
    throw s!"{l.obligation}: no initial state {init} at I0"
  let written ← (← l.histories).mapM l.spec.write
  let fenced := written.flatMap (·.2)
  let missing := l.required.filter fun v => !fenced.contains (l.spec.encode v)
  unless missing.isEmpty do
    throw s!"{l.obligation}: no fenced step takes {", ".intercalate (missing.map (line ∘ l.spec.encode))}"
  let plan := " ".intercalate (s!"seed=1 depth1={l.depth1.length}" :: l.parts.map Part.plan)
  return "\n".intercalate ([s!"# biz-kit.vectors.v2 obligation={l.obligation} spec={l.specName}",
    s!"# generator=formal_vectors gen {l.obligation}",
    s!"# {plan}; regenerate with `lake exe formal_vectors gen {l.obligation}`, never edit"] ++
    l.tables ++ l.spec.headerLines ++ written.flatMap (·.1)) ++ "\n"

/-! ## Sameness codecs

`formal_vectors` compares a Lean twin with its Quint model at Quint's instance ι₀ (formal_layer
§1.7–1.8) through a `SamenessSpec`: the twin's step and predicates at the instance's atoms, the
Quint literals of its states and actions, how a `biz-kit.histories.v1` history
(formal/sameness/itf.py) reads back into them, and the Lean source of an S3 certificate. It is
compiled code; the kernel never reduces it. -/

/-- How a twin reads the vectors of `P`, the obligation's executable model, for S1 (F2 plan
§3.1, D3): `P`'s spec, the twin's state of `P`'s (`sproj`), and the twin's action an event is at
a state of `P`, `none` for a stutter (`eproj`). -/
structure Projection (State Action : Type) where
  vectors : VectorSpec
  sproj : vectors.State → Except String State
  eproj : vectors.State → vectors.Event → Except String (Option Action)

/-- Each step of a committed vector file, as `p.vectors` replays it, with its projections: the
twin's states before and after it, and the action it is. -/
def Projection.vectorSteps {State Action : Type} (p : Projection State Action) (ls : Lines) :
    Except String (List (p.vectors.Replayed × State × State × Option Action)) := do
  (← p.vectors.trace ls).mapM fun s => return (s, ← p.sproj s.pre, ← p.sproj s.post, ← p.eproj s.pre s.event)

/-- S1's projection rule on a committed vector file, with the twin's `step` and `same`. Each step
`P` takes (its spec `accepts` the verdict) that projects to an action must be the twin's step on
that action, in the step's mode, from the projection of the state before it to one `same true` as
the projection of the state after it; every other step must leave the projection `same true` as
it was. The result is a `projection: …` reason for each step that breaks the rule, in file order,
and the twin's edges: each step's action from the projection of the state before it, in the mode
the step was judged in, whatever `P`'s verdict. -/
def Projection.edges {State Action : Type} (p : Projection State Action) (step : Bool → State → Action → Option State)
    (same : Bool → State → State → Bool) (ls : Lines) :
    Except String (List String × List (Bool × State × Action)) := do
  let (fails, edges) := (← p.vectorSteps ls).foldl (init := (([] : List String), ([] : List (Bool × State × Action))))
    fun (fails, edges) (s, σ, σ', a) =>
      let at_ := s!"projection: {s.place} ({if s.fenced then "fenced" else "unfenced"})"
      let fail := match a, p.vectors.accepts s.verdict with
        | some a, true => match step s.fenced σ a with
          | some τ => if same true τ σ' then none else some s!"{at_}: the twin's successor is not the projection of P's"
          | none => some s!"{at_}: the twin refuses the projected action, which P takes"
        | some _, false =>
          if same true σ σ' then none else some s!"{at_}: P refuses it, yet its projected state changes"
        | none, _ =>
          if same true σ σ' then none else some s!"{at_}: it projects to no action, yet its projected state changes"
      (fail.toList ++ fails, (a.map (s.fenced, σ, ·)).toList ++ edges)
  return (fails.reverse, edges.reverse)

/-- A Lean twin at Quint's instance, as the sameness links read and write it. -/
structure SamenessSpec where
  /-- The registry obligation; the codec's name (`sameness.model`); the Quint file's stem, its
  spec module and guard constant. -/
  obligation : String
  model : String
  file : String
  spec : String
  guard : String
  State : Type
  Action : Type
  /-- The Quint vars `local` compares, and the vars the twin forgets, its ghosts. -/
  components : List String
  ghosts : List String
  /-- The instance's initial states and action instances (Quint's `init` and `step`). -/
  inits : List State
  alphabet : List Action
  /-- One action, `none` where its guard is false; `true` is the fenced model. -/
  step : Bool → State → Action → Option State
  /-- An action instance as Quint calls it: the action's name and its argument literals. -/
  call : Action → String × List String
  /-- Each var, components then ghosts, with its value as a Quint literal. -/
  vars : State → List (String × String)
  /-- Whether two states hold the same sets in every var (`true`) or in the components. -/
  same : Bool → State → State → Bool
  /-- The invariant: its Quint name and Lean value. -/
  invariant : String × (State → Bool)
  /-- Each Quint witness `val` (true until its witness is found): its name, and the Lean
  proposition, as source and as a value, that holds where it is found. -/
  witnesses : List (String × String × (State → Bool))
  /-- 𝔽 of the Lean shape of an action instance in a mode, and every state of at most two
  elements across the components (§1.8): the `local` families, their ghosts empty. -/
  family : Bool → Action → List State
  pairs : List State
  /-- How the twin reads the obligation's committed vector file, which S1 checks with
  `Projection.edges`; `none` while the obligation has none. -/
  projection : Option (Projection State Action) := none
  /-- A state from its `<var> <token>…` lines; an action from its Quint name and nondet picks. -/
  decodeState : List (List String) → Except String State
  decodeAction : String → List String → Except String Action
  /-- Lean source of an S3 certificate: the modules it imports, the state type, the
  reachability predicate of a mode and the invariant's proposition, a run from an initial
  state that proves `∃ σ, reachable σ ∧ p σ` (`exists_run`), and states and actions. -/
  imports : List String
  stateType : String
  reachable : Bool → String
  invariantProp : String
  existsRun : String
  leanState : State → String
  leanAction : Action → String

/-- The registered predicates as Quint states them: the invariant, then each witness `val`. -/
def SamenessSpec.predicates (spec : SamenessSpec) : List (String × (spec.State → Bool)) :=
  spec.invariant :: spec.witnesses.map fun (name, _, found) => (name, fun σ => !found σ)

/-- The proposition the S3 certificate of a witness or of `control` proves, and the mode its
trace runs in. -/
def SamenessSpec.certificate (spec : SamenessSpec) (target : String) : Option (Bool × String) :=
  if target == "control" then
    some (false, s!"∃ σ : {spec.stateType}, {spec.reachable false} σ ∧ ¬ {spec.invariantProp} σ")
  else (spec.witnesses.find? (·.1 == target)).map fun (_, found, _) =>
    (true, s!"∃ σ : {spec.stateType}, {spec.reachable true} σ ∧ {found} σ")

namespace Codec

/-! ### Literals and tokens

What every codec writes and reads: Quint and Lean literals, and the tokens of a
`biz-kit.histories.v1` line (formal/sameness/itf.py). -/

/-- A Quint (and Lean) string literal of an atom: atoms hold no quote or backslash. -/
def str (s : String) : String := "\"" ++ s ++ "\""

def bool (b : Bool) : String := if b then "true" else "false"

def tuple (xs : List String) : String := "(" ++ ", ".intercalate xs ++ ")"

def record (fields : List (String × String)) : String :=
  "{ " ++ ", ".intercalate (fields.map fun (f, v) => f ++ ": " ++ v) ++ " }"

/-- A Quint set of these element literals, sorted, each once. -/
def set (xs : List String) : String :=
  "Set(" ++ ", ".intercalate (xs.mergeSort (fun a b => decide (a ≤ b))).eraseDups ++ ")"

def lean (fields : List String) : String := "⟨" ++ ", ".intercalate fields ++ "⟩"

def leanList (xs : List String) : String := "[" ++ ", ".intercalate xs ++ "]"

/-- Set equality of two lists. -/
def sameList {α : Type} [DecidableEq α] (a b : List α) : Bool := a.all (b.contains ·) && b.all (a.contains ·)

/-- A history line's `field=value` tokens; a string value is written as it is, `""` for the
empty string (itf.py). -/
def fields (toks : List String) : Except String (List (String × String)) :=
  toks.mapM fun t => match t.splitOn "=" with
    | [k, v] => pure (k, v)
    | _ => throw s!"the token {t} is not field=value"

/-- The values of these fields, in this order: the tokens hold exactly them. -/
def exactly (toks : List String) (names : List String) : Except String (List String) := do
  let fs ← fields toks
  if (fs.map (·.1)).mergeSort (fun a b => decide (a ≤ b)) != names.mergeSort (fun a b => decide (a ≤ b)) then
    throw s!"the fields {fs.map (·.1)} are not {names}"
  names.mapM fun n => pure ((fs.lookup n).getD "")

def pick (picks : List (String × String)) (name : String) : Except String String :=
  match picks.lookup name with
  | some v => pure v
  | none => throw s!"no pick {name}"

def boolOf : String → Except String Bool
  | "true" => pure true
  | "false" => pure false
  | s => throw s!"{s} is not a boolean"

/-- A pair var's element, `_1=… _2=…`. -/
def pairOf (toks : List String) : Except String (String × String) := do
  match ← exactly toks ["_1", "_2"] with
  | [a, b] => pure (a, b)
  | _ => throw "unreachable"

/-! ### Field tables

A twin whose state is a record of Quint vars, each a boolean, an integer, an atom or a set of
atoms, gets the state half of its codec from a table: a row per var gives its name, its kind,
the printer (the var's value in a state) and the parser's write (a state with the var set to a
value read back). `Table.vars`, `Table.decodeState` and `Table.leanState` are then
`SamenessSpec`'s fields of those names, and `Table.lines` the `state` lines itf.py writes of a
state. A Lean source state is the anonymous constructor of the rows' values in order: the state
structure's fields are the rows, a `Bool`, an `Int`, a `String` and a `List String` for each
kind. -/

/-- A var's value. -/
inductive Value where
  | bool (b : Bool)
  | int (n : Int)
  | atom (a : String)
  | atoms (as : List String)
  deriving DecidableEq, Repr

/-- A var's kind; an atom is one of the instance's atoms the var can hold, `among`. -/
inductive Kind where
  | bool
  | int
  | atom (among : List String)
  | atoms (among : List String)

/-- A row of a table. -/
structure Field (State : Type) where
  var : String
  kind : Kind
  get : State → Value
  put : State → Value → State

/-- The rows and the state a decode starts from; every row then sets its var. -/
structure Table (State : Type) where
  fields : List (Field State)
  blank : State

def Value.quint : Value → String
  | .bool b => Codec.bool b
  | .int n => toString n
  | .atom a => str a
  | .atoms as => Codec.set (as.map str)

def Value.lean : Value → String
  | .bool b => Codec.bool b
  | .int n => if n < 0 then s!"({n})" else toString n
  | .atom a => str a
  | .atoms as => leanList (as.map str)

/-- An atom's token: itf.py writes the empty string as `""`. -/
def atomTok (a : String) : String := if a.isEmpty then "\"\"" else a

/-- Its tokens on the var's lines: a line per element of a set, one line otherwise. -/
def Value.tokens : Value → List (List String)
  | .bool b => [[Codec.bool b]]
  | .int n => [[toString n]]
  | .atom a => [[atomTok a]]
  | .atoms as => as.map fun a => [atomTok a]

/-- Equal values, a set's elements in any order. -/
def Value.same : Value → Value → Bool
  | .atoms as, .atoms bs => sameList as bs
  | v, w => v == w

def atomOf (among : List String) (t : String) : Except String String :=
  let a := if t == "\"\"" then "" else t
  if among.contains a then pure a else throw s!"{t} is not one of {among}"

/-- An integer in decimal, as itf.py writes it: no sign but `-`, no leading zero. -/
def intOf (t : String) : Except String Int :=
  match t.toInt? with
  | some n => if toString n == t then pure n else throw s!"{t} is not an integer as itf.py writes it"
  | none => throw s!"{t} is not an integer"

/-- A value of this kind from the tokens of the var's lines: one line of one token, or for a set
a line of one token per element, each once. -/
def Kind.read : Kind → List (List String) → Except String Value
  | .atoms u, lines => do
    let as ← lines.mapM fun
      | [t] => atomOf u t
      | toks => throw s!"{toks} is not one atom"
    if as.eraseDups.length != as.length then throw s!"{as} repeats an element"
    return .atoms as
  | .bool, [[t]] => .bool <$> boolOf t
  | .int, [[t]] => .int <$> intOf t
  | .atom u, [[t]] => .atom <$> atomOf u t
  | _, lines => throw s!"{lines} is not one line of one token"

namespace Field

def bool {σ : Type} (var : String) (get : σ → Bool) (put : σ → Bool → σ) : Field σ :=
  { var, kind := .bool, get := (.bool ∘ get), put := fun s v => match v with | .bool b => put s b | _ => s }

def int {σ : Type} (var : String) (get : σ → Int) (put : σ → Int → σ) : Field σ :=
  { var, kind := .int, get := (.int ∘ get), put := fun s v => match v with | .int n => put s n | _ => s }

def atom {σ : Type} (var : String) (among : List String) (get : σ → String) (put : σ → String → σ) :
    Field σ :=
  { var, kind := .atom among, get := (.atom ∘ get), put := fun s v => match v with | .atom a => put s a | _ => s }

def atoms {σ : Type} (var : String) (among : List String) (get : σ → List String)
    (put : σ → List String → σ) : Field σ :=
  { var, kind := .atoms among, get := (.atoms ∘ get),
    put := fun s v => match v with | .atoms as => put s as | _ => s }

end Field

namespace Table

variable {σ : Type}

/-- Each var with its value as a Quint literal. -/
def vars (t : Table σ) (s : σ) : List (String × String) := t.fields.map fun f => (f.var, (f.get s).quint)

/-- The `<var> <token>` lines of a state, sorted. -/
def lines (t : Table σ) (s : σ) : List (List String) :=
  (t.fields.flatMap fun f => (f.get s).tokens.map (f.var :: ·)).mergeSort fun a b => decide (line a ≤ line b)

/-- A state from its `<var> <token>…` lines: every line names a row's var, and every row reads
its value from its own lines. -/
def decodeState (t : Table σ) (lines : List (List String)) : Except String σ := do
  for l in lines do
    match l with
    | v :: _ => unless t.fields.any (·.var == v) do throw s!"no var {v}"
    | [] => throw "an empty state line"
  t.fields.foldlM (init := t.blank) fun s f => do
    let v ← (f.kind.read (lines.filterMap fun l => if l.head? == some f.var then some l.tail else none)).mapError
      (s!"{f.var}: " ++ ·)
    pure (f.put s v)

/-- Lean source of a state: the anonymous constructor of the rows' values. -/
def leanState (t : Table σ) (s : σ) : String := Codec.lean (t.fields.map fun f => (f.get s).lean)

/-- The same value in every var. -/
def same (t : Table σ) (s s' : σ) : Bool := t.fields.all fun f => (f.get s).same (f.get s')

end Table

end Codec

/-! ### Runs

The Quint text of the `local` link's runs, which formal_vectors writes into shards, and the
reachable family (D2): every action instance at every state the twin reaches, in each mode. -/

/-- `all { v' = …, … }`: the state's vars, ghosts included. -/
def assign (spec : SamenessSpec) (σ : spec.State) : String :=
  "all { " ++ ", ".intercalate ((spec.vars σ).map fun (v, lit) => s!"{v}' = {lit}") ++ " }"

/-- `v == … and …`: the state's components, or every var. -/
def equal (spec : SamenessSpec) (all : Bool) (σ : spec.State) : String :=
  " and ".intercalate (((spec.vars σ).filter fun (v, _) => all || spec.components.contains v).map
    fun (v, lit) => s!"{v} == {lit}")

/-- An action instance as Quint calls it; a nullary action by its name alone, since Quint refuses
`a()`. -/
def callText (spec : SamenessSpec) (a : spec.Action) : String :=
  match spec.call a with
  | (name, []) => name
  | (name, args) => s!"{name}({", ".intercalate args})"

/-- `p == … and …`: each predicate's value at the state. -/
def holds (spec : SamenessSpec) (preds : List (String × (spec.State → Bool))) (σ : spec.State) : String :=
  " and ".intercalate (preds.map fun (name, p) => s!"{name} == {Codec.bool (p σ)}")

/-- One edge: the predicates before, then the whole state and the predicates after, or the
refusal. S1 checks the invariant alone (`[spec.invariant]`), the reachable family every registered
predicate (`spec.predicates`). -/
def edgeRun (spec : SamenessSpec) (preds : List (String × (spec.State → Bool))) (g : Bool) (σ : spec.State)
    (a : spec.Action) : String :=
  let pre := s!"{assign spec σ}.expect({holds spec preds σ})"
  match spec.step g σ a with
  | some σ' => s!"{pre}.then({callText spec a}).expect({equal spec true σ'} and {holds spec preds σ'})"
  | none => s!"{pre}.then({callText spec a}.fail())"

/-- `seen` and each state of `found` it lacks, by `same true`, in order. -/
def SamenessSpec.adjoin (spec : SamenessSpec) (seen found : List spec.State) : List spec.State :=
  found.foldl (init := seen) fun acc τ => if acc.any (spec.same true τ) then acc else acc ++ [τ]

/-- The states reachable in mode `g`: `seen`, which holds `frontier`, then level by level the
successors of each frontier state under each action instance, in order, each once by `same true`.
An error once more than `max` are found, or if `fuel` levels do not exhaust them. -/
def SamenessSpec.reachFrom (spec : SamenessSpec) (g : Bool) (max : Nat) :
    Nat → List spec.State → List spec.State → Except String (List spec.State)
  | _, seen, [] => pure seen
  | 0, _, _ => throw s!"{spec.obligation}: the reachable states outran their levels"
  | fuel + 1, seen, frontier => do
    let next := spec.adjoin seen (frontier.flatMap fun σ => spec.alphabet.filterMap (spec.step g σ))
    if next.length > max then
      let model := if g then "guarded" else "control"
      throw s!"{spec.obligation}: more than {max} states are reachable in the {model} model"
    spec.reachFrom g max fuel next (next.drop seen.length)

/-- The states reachable from the initial states in mode `g`, at most `max` of them, else an
error: fail-closed, the family is never cut short. Each new level adds a state, so `max + 1`
levels exhaust them. -/
def SamenessSpec.reach (spec : SamenessSpec) (g : Bool) (max : Nat) : Except String (List spec.State) := do
  let inits := spec.adjoin [] spec.inits
  if inits.length > max then
    throw s!"{spec.obligation}: more than {max} initial states"
  spec.reachFrom g max (max + 1) inits inits

/-- The reachable family in mode `g` (D2): at each reachable state, each action instance in the
alphabet's order, as `edgeRun` with every registered predicate, so `.fail()` where the twin
refuses; and the states. An error above `max` states. -/
def reachRuns (spec : SamenessSpec) (max : Nat) (g : Bool) : Except String (List spec.State × List String) := do
  let states ← spec.reach g max
  return (states, states.flatMap fun σ => spec.alphabet.map (edgeRun spec spec.predicates g σ))

/-! ### Modules

The Quint modules formal_vectors writes, as pure text: it only writes them. Every family's shards
and initial-state modules come from `shardModules` and `initModule` under the mode they are for,
the `local` and `reachable` families' from `familyModules`. -/

/-- A Quint module formal_vectors writes: its file, its text and its manifest lines. -/
structure Module where
  path : System.FilePath
  text : String
  manifest : List String

/-- A mode as module names spell it. -/
def modeName (g : Bool) : String := if g then "guarded" else "control"

def pad (n : Nat) : String := let s := toString n; "".pushn '0' (3 - s.length) ++ s

/-- A module's first lines: it imports the spec under the guard value of mode `g`. -/
def header (spec : SamenessSpec) (sub name : String) (g : Bool) : String :=
  s!"// Written by `formal_vectors {sub} {spec.obligation}` for the sameness links; never edit.\n" ++
    s!"module {name} \{\n  import {spec.spec}({spec.guard} = {Codec.bool g}).* from \"./{spec.file}\"\n"

/-- The runs in consecutive shards of at most 200 runs and about 100 KB: Quint's typecheck,
about 90 ms per KB, dominates a shard's time, and shards run in parallel. -/
def bySize (runs : List String) : List (List String) :=
  let (done, cur, _) := runs.foldl (init := (([] : List (List String)), ([] : List String), 0))
    fun (done, cur, size) r =>
      if !cur.isEmpty && (cur.length == 200 || size + r.length > 100000) then (cur.reverse :: done, [r], r.length)
      else (done, r :: cur, size + r.length)
  (if cur.isEmpty then done else cur.reverse :: done).reverse

/-- The runs of mode `g`, written by the subcommand `sub`, in shards named `<pre>_<nnn>`, each with
its manifest line `<file> <module> <runs>`. -/
def shardModules (spec : SamenessSpec) (dir : System.FilePath) (sub pre : String) (g : Bool)
    (runs : List String) : List Module :=
  (bySize runs).zipIdx.map fun (rs, j) =>
    let name := s!"{pre}_{pad j}"
    let file := dir / s!"{name}.qnt"
    { path := file, manifest := [s!"{file} {name} {rs.length}"],
      text := header spec sub name g ++ String.join (rs.zipIdx.map fun (r, i) => s!"  run r{i} = {r}\n") ++ "}\n" }

/-- (E1) in mode `g`: a module of the initial-state checks, written by the subcommand `sub`, and
its `verify` lines. -/
def initModule (spec : SamenessSpec) (dir : System.FilePath) (sub : String) (g : Bool) : Module :=
  let name := s!"local_init_{modeName g}"
  let file := dir / s!"{name}.qnt"
  let each := spec.inits.zipIdx.map fun (σ, j) => (s!"initNot{j}", s!"not({equal spec true σ})")
  let vals := ("initIsLean", " or ".intercalate (spec.inits.map fun σ => s!"({equal spec true σ})")) :: each
  { path := file, text := header spec sub name g ++ String.join (vals.map fun (v, e) => s!"  val {v} = {e}\n") ++ "}\n",
    manifest := s!"verify {file} {name} initIsLean ok" :: each.map fun (v, _) => s!"verify {file} {name} {v} violation" }

/-- A family in both modes, written by the subcommand `sub`: each mode's runs in shards
`<pre>_<mode>_<nnn>`, then each mode's initial-state module, every module under its own mode. -/
def familyModules (spec : SamenessSpec) (dir : System.FilePath) (sub pre : String) (runs : Bool → List String) :
    List Module :=
  [true, false].flatMap (fun g => shardModules spec dir sub s!"{pre}_{modeName g}" g (runs g)) ++
    [true, false].map (initModule spec dir sub)

/-- The reachable family's modules in `dir` (D2), `reachRuns`' in each mode within `max` states,
and a line per mode with its counts; an error above `max` states in a mode. -/
def reachModules (spec : SamenessSpec) (dir : System.FilePath) (max : Nat) :
    Except String (List Module × List String) := do
  let (guardedStates, guarded) ← reachRuns spec max true
  let (controlStates, control) ← reachRuns spec max false
  let counts := [(true, guardedStates.length, guarded.length), (false, controlStates.length, control.length)].map
    fun (g, states, runs) =>
      s!"quint-reach {spec.obligation} {modeName g}: {states} states, {spec.alphabet.length} action instances, {runs} runs"
  return (familyModules spec dir "quint-reach" "reach" fun g => if g then guarded else control, counts)

/-! ### ReachToy: the reachable family

A turnstile at one instance, built with a field table: unlocked, a passer goes through and it
locks again, twice at most, each passer once when fenced; locked and unused, it can be swapped to
the other side. It starts locked and unused on either side. Its invariant is that each entry is a
distinct passer, which the unfenced model breaks; its witness is two entries. The `#guard`s pin
the reachable sets per mode, `reachRuns` failing closed one state below them, a refusal run exactly
where Lean refuses, each predicate's value expected before every step and after every step Lean
takes, and the modules formal_vectors writes, each under its own mode. The toy has no S3
certificate: its Lean source fields are empty. -/

namespace ReachToy

/-- Whether it is unlocked, its side, how many went through, and who. -/
structure Gate where
  opened : Bool
  side : String
  entries : Int
  passed : List String
  deriving DecidableEq, Repr

inductive Move where
  | unlock
  | pass (p : String)
  | swap
  deriving DecidableEq, Repr

def table : Codec.Table Gate where
  fields := [.bool "opened" (·.opened) fun σ b => { σ with opened := b },
    .atom "side" ["in", "out"] (·.side) fun σ a => { σ with side := a },
    .int "entries" (·.entries) fun σ n => { σ with entries := n },
    .atoms "passed" ["a", "b"] (·.passed) fun σ ps => { σ with passed := ps }]
  blank := ⟨false, "in", 0, []⟩

def step (g : Bool) (σ : Gate) : Move → Option Gate
  | .unlock => if σ.opened then none else some { σ with opened := true }
  | .pass p =>
    if σ.opened && σ.entries < 2 && (!g || !σ.passed.contains p) then
      some { σ with opened := false, entries := σ.entries + 1,
                    passed := if σ.passed.contains p then σ.passed else σ.passed ++ [p] }
    else none
  | .swap => if σ.side == "in" && !σ.opened && σ.entries == 0 then some { σ with side := "out" } else none

def call : Move → String × List String
  | .unlock => ("unlock", [])
  | .pass p => ("pass", [Codec.str p])
  | .swap => ("swap", [])

def action (name : String) (toks : List String) : Except String Move := do
  let ps ← Codec.fields toks
  match name with
  | "unlock" => return .unlock
  | "pass" => return .pass (← Codec.atomOf ["a", "b"] (← Codec.pick ps "p"))
  | "swap" => return .swap
  | _ => throw s!"reach_toy's step takes no action {name}"

def spec : SamenessSpec where
  obligation := "self_test.reach_toy"
  model := "ReachToy"
  file := "reach_toy"
  spec := "reach_toy"
  guard := "GUARDED"
  State := Gate
  Action := Move
  components := ["opened", "side", "entries", "passed"]
  ghosts := []
  inits := [⟨false, "in", 0, []⟩, ⟨false, "out", 0, []⟩]
  alphabet := [.unlock, .pass "a", .pass "b", .swap]
  step := step
  call := call
  vars := table.vars
  same _ := table.same
  invariant := ("obligation", fun σ => σ.entries == σ.passed.length)
  witnesses := [("witness", "", fun σ => σ.entries == 2)]
  family _ _ := []
  pairs := []
  decodeState := table.decodeState
  decodeAction := action
  imports := []
  stateType := ""
  reachable _ := ""
  invariantProp := ""
  existsRun := ""
  leanState := table.leanState
  leanAction _ := ""

/-- The family's states in a mode, each with its runs, with room for every reachable state. -/
def runs (g : Bool) : List (Gate × List String) :=
  match reachRuns spec 100 g with
  | .ok (σs, rs) => σs.zipIdx.map fun (σ, i) => (σ, (rs.drop (4 * i)).take 4)
  | .error _ => []

end ReachToy

-- 16 states fenced, 24 unfenced, where passing twice breaks the invariant: 8 of them.
#guard [true, false].map (fun g => match ReachToy.spec.reach g 100 with
  | .ok σs => (σs.length, (σs.filter fun σ => !(ReachToy.spec.invariant.2 σ)).length)
  | .error _ => (0, 0)) == [(16, 0), (24, 8)]

-- Fail-closed: one state fewer than the reachable set is an error, and exactly it is none.
#guard [(true, 16), (false, 24)].all fun (g, n) =>
  (match reachRuns ReachToy.spec (n - 1) g with | .error _ => true | .ok _ => false) &&
  (match reachRuns ReachToy.spec n g with | .ok (σs, rs) => σs.length == n && rs.length == 4 * n | .error _ => false)

-- A refusal run exactly where Lean refuses: 47 of 64 fenced, 71 of 96 unfenced.
#guard [true, false].all fun g => (ReachToy.runs g).all fun (σ, rs) =>
  (ReachToy.spec.alphabet.zip rs).all fun (a, r) => r.endsWith ".fail())" == (ReachToy.step g σ a).isNone
#guard [true, false].map (fun g => ((ReachToy.runs g).flatMap (·.2)).countP (·.endsWith ".fail())")) == [47, 71]

-- Each run expects each predicate once before its step, at Lean's value at the state, and once
-- after it where Lean steps, at Lean's value at the successor; none after a refusal.
#guard [true, false].all fun g => (ReachToy.runs g).all fun (σ, rs) =>
  (ReachToy.spec.alphabet.zip rs).all fun (a, r) =>
    let expects (part : String) (τ : Option ReachToy.Gate) := ReachToy.spec.predicates.all fun (name, p) =>
      (part.splitOn s!"{name} == ").length == (if τ.isSome then 2 else 1) &&
        τ.all fun τ => (part.splitOn s!"{name} == {p τ}").length == 2
    match r.splitOn ".then(" with
    | [pre, post] => expects pre (some σ) && expects post (ReachToy.step g σ a)
    | _ => false

-- Each mode's shards and initial-state module import the spec under that mode's guard value, and
-- the manifest and counts say so.
#guard (reachModules ReachToy.spec "d" 100).toOption.map (fun (ms, counts) =>
    (ms.map fun m => (m.manifest, (m.text.splitOn "\n").getD 2 ""), counts)) == some
  ([("reach_guarded_000", true, 64), ("reach_control_000", false, 96)].map (fun (n, g, k) =>
      ([s!"d/{n}.qnt {n} {k}"], s!"  import reach_toy(GUARDED = {g}).* from \"./reach_toy\"")) ++
    [("local_init_guarded", true), ("local_init_control", false)].map (fun (n, g) =>
      (["initIsLean ok", "initNot0 violation", "initNot1 violation"].map (s!"verify d/{n}.qnt {n} " ++ ·),
       s!"  import reach_toy(GUARDED = {g}).* from \"./reach_toy\"")),
   ["quint-reach self_test.reach_toy guarded: 16 states, 4 action instances, 64 runs",
    "quint-reach self_test.reach_toy control: 24 states, 4 action instances, 96 runs"])

-- The text of a step and of a refusal, a nullary action called without parentheses.
#guard (ReachToy.runs true).head?.map (·.2.take 2) == some
  ["all { opened' = false, side' = \"in\", entries' = 0, passed' = Set() }" ++
     ".expect(obligation == true and witness == true).then(unlock)" ++
     ".expect(opened == true and side == \"in\" and entries == 0 and passed == Set() and " ++
     "obligation == true and witness == true)",
   "all { opened' = false, side' = \"in\", entries' = 0, passed' = Set() }" ++
     ".expect(obligation == true and witness == true).then(pass(\"a\").fail())"]

/-! ## Refinement

F2 plan D5: one lemma every family instantiates. A model is its initial states and a step,
`none` where the step is disabled; `Reachable` is what it reaches. If a projection `sproj` takes
`P`'s initial states to `M`'s, and each step `P` takes either leaves the projection as it was (a
stutter) or is `M`'s step on the action `eproj` names, then each state `P` reaches projects to one
`M` reaches. `M` may enable steps `P` never takes: this is inclusion, not equality. -/

namespace Refinement

/-- The states a model reaches from its initial states `start` by the steps `next` enables. -/
inductive Reachable {S A : Type} (start : S → Prop) (next : S → A → Option S) : S → Prop
  | init {σ} : start σ → Reachable start next σ
  | step {σ σ' a} : Reachable start next σ → next σ a = some σ' → Reachable start next σ'

/-- **The refinement lemma**: `init_proj` and `step_proj` give `reachable_proj`. -/
theorem reachable_proj {S A T B : Type} {pstart : S → Prop} {pnext : S → A → Option S}
    {mstart : T → Prop} {mnext : T → B → Option T} (sproj : S → T) (eproj : S → A → Option B)
    (init_proj : ∀ σ, pstart σ → mstart (sproj σ))
    (step_proj : ∀ σ e σ', pnext σ e = some σ' →
      sproj σ' = sproj σ ∨ ∃ a, eproj σ e = some a ∧ mnext (sproj σ) a = some (sproj σ'))
    {σ : S} (h : Reachable pstart pnext σ) : Reachable mstart mnext (sproj σ) := by
  induction h with
  | init hi => exact .init (init_proj _ hi)
  | step _ hs ih =>
    rcases step_proj _ _ _ hs with he | ⟨_, _, ha⟩
    · exact he ▸ ih
    · exact .step ih ha

end Refinement

end BizKitVectors
