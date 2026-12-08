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
the `inv` line and the final state; and the verdict tokens of its fenced steps. -/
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

/-- Each step of each vector of a tokenized file, as `spec` replays it: whether the fence judged
it, the state before it and its event. The file must start with `spec.header`. -/
def VectorSpec.trace (spec : VectorSpec) (ls : Lines) : Except String (List (Bool × spec.State × spec.Event)) := do
  unless ls.take spec.header.length == spec.header do throw "the file does not start with the spec's header"
  let some vs := parse (ls.drop spec.header.length) | throw "the file's vectors do not parse"
  vs.foldlM (init := []) fun out v => do
    let (some g, some σ₀) := (mode v.mode, spec.init v.init v.inst)
      | throw s!"vector {v.id}: no mode {v.mode} or initial state {v.init} at {v.inst}"
    let (_, out) ← v.steps.foldlM (init := (σ₀, out)) fun (σ, out) s => do
      let some e := spec.decode v.inst s.event | throw s!"vector {v.id}: `{line s.event}` is no event of {v.inst}"
      pure ((spec.step (g && s.fenced) σ e).2, out ++ [(g && s.fenced, σ, e)])
    pure out

/-! ## Sameness codecs

`formal_vectors` compares a Lean twin with its Quint model at Quint's instance ι₀ (formal_layer
§1.7–1.8) through a `SamenessSpec`: the twin's step and predicates at the instance's atoms, the
Quint literals of its states and actions, how a `biz-kit.histories.v1` history
(formal/sameness/itf.py) reads back into them, and the Lean source of an S3 certificate. It is
compiled code; the kernel never reduces it. -/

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
  /-- S1's edges: the mode, state and action of each step of a committed vector file whose
  projection is an action of the twin, `none` for a stutter. -/
  vectorEdges : Lines → Except String (List (Bool × State × Action))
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

end BizKitVectors
