import BizKitGroupBuyCoreBinding

/-!
# BizKitGroupBuyCoreBindingVectors — the binding round's twin's codec

`Codec.binding` is `M` (BizKitGroupBuyCoreBinding) at Quint's instance of `group_buy_core_spec`
(formal/quint/obligations/group_buy_core.qnt), as the sameness links read and write it: method
`reachable` (F2 plan D2), whose family formal_vectors writes with `quint-reach`, then S1, S2 and
S3 (formal/sameness/check.sh). Its state half is a field table (`BizKitVectors.Codec.Table`), a
row per Quint var in Quint's order: `pledged`, a set of `BUYERS`' atoms; `activated`, a boolean;
`activations`, an integer; `boundAtActivation`, a set of `BUYERS`' atoms; `stockMoved` and
`moneyMoved`, integers. A Quint set is one of `M`'s lists, so `same` compares a set var's
elements in any order. Every var is a component and none a ghost: each ghost var of the model
(`activations`, `boundAtActivation`, `stockMoved`, `moneyMoved`) is read by its invariant, so the
reachable family compares every var (D2), and `quint-reach` refuses a codec that lists a ghost.
Each action takes the buyer `step` picks (`nondet b = BUYERS.oneOf()`): Quint calls it with the
buyer's literal, `pledgeCross("a")`, and itf.py writes the pick as `b=a`. No `projection` yet, so
S1 runs the edges of seeded Lean walks.

What is pinned here follows from the registry's sameness block, not from findings. The block
names `M.initial`, `M.step`, `M.Obligation` and `M.Witness` by its quotes, and its certificates
the lean block's witness and control theorems; those are pinned whole, or restated, in
BizKitGroupBuyCoreBinding's `Pins`. The block's links read the codec, `binding`, so here each of
its fields is pinned, and each definition of this module a field reads. The rule, as in
BizKitGroupBuyCoreBinding's `Pins`: a definition over a finite domain is pinned whole by `rfl` or
by a table of every point of it; a definition over an infinite domain only by a theorem over every
point of it that equates it with a second transcription of its source. Here every domain is
infinite (any string is a buyer, any integer a count, any list a set) but the registry's text
fields and the certificate targets. So:

* By `rfl`, the fields whose body is a definition: `step` (`M.step`), `inits` (`[M.initial]`),
  `alphabet` (`Pins.actions`), `call`, `vars`, `same`, `invariant`, `witnesses`, `family`,
  `pairs`, `projection` (none), `decodeState`, `decodeAction`, `leanState` and `leanAction`; the
  predicates the links read (`SamenessSpec.predicates`), `obligation` and the negated witness.
* By `#guard`s that spell them out, the text fields: `obligation`, `model`, `file`, `spec`,
  `guard`, `components`, `ghosts` (none), `imports`, `stateType`, `reachable`, `invariantProp`
  and `existsRun`; and the two certificates S3 writes, at every target the block names.
* By a theorem over every point, against a second transcription: `table`, whole, by `rfl`
  against Quint's var declarations (each var's name, kind and atoms, and the field it reads and
  writes), so `vars`, `decodeState`, `leanState` and `same`, which BizKitVectors computes from
  the table, are fixed with it; `vars` and `leanState` at every state, by `rfl` against each
  var's Quint and Lean literal; `same` at every pair of states in either reading, by a theorem
  that it holds exactly where each set var holds the same elements and every other var the same
  value; `call` and `leanAction` at every action and buyer, by `rfl` against Quint's call
  `name("b")` and Lean's `M.Action.name "b"`; `action` (`decodeAction`) at every name and list
  of tokens, by `rfl` against itf.py's pick `b=<buyer>` read as one of `BUYERS` and Quint's
  three action names; `Pins.actions` by value against `step`'s `nondet b = BUYERS.oneOf()`.

Checks on top, none of them a pin of a whole definition: `call`, `action` and `leanAction` at
every action instance and Quint action name, and `action`'s refusals (an unknown name, a missing,
extra or unknown pick); `vars`, the `state` lines, `leanState`, the decode round trip (to the
state with its sets sorted, `same` to it), `same` and the predicates at every state of
`allOrders`, whose docstring states what it covers: each set var any list of distinct buyers, in
any order, so every state `M` reaches, where `Pins.allM` holds each set in `BUYERS`' order only;
`same` at sets reversed with a repeat; `decodeState`'s refusals (a buyer outside `BUYERS`, a
repeated element, a boolean or an integer as itf.py does not write it, a var it does not know, an
integer line missing or repeated); a negative count as Lean source. Nothing here pins `M`'s
behaviour: a pin on it, such as the reachable family's size, would fail this module's build under
a recorded `M` mutant, which run.py counts as a runner error, not as the kill of the link it
names. No `sorry`, no `native_decide`.
-/

open BizKitVectors

namespace BizKitGroupBuyCoreBinding.Codec

/-- A row per Quint var, in Quint's order; a set var holds atoms of `BUYERS`. -/
def table : BizKitVectors.Codec.Table M.State where
  fields := [.atoms "pledged" M.BUYERS (·.pledged) fun σ ps => { σ with pledged := ps },
    .bool "activated" (·.activated) fun σ b => { σ with activated := b },
    .int "activations" (·.activations) fun σ n => { σ with activations := n },
    .atoms "boundAtActivation" M.BUYERS (·.boundAtActivation) fun σ bs => { σ with boundAtActivation := bs },
    .int "stockMoved" (·.stockMoved) fun σ n => { σ with stockMoved := n },
    .int "moneyMoved" (·.moneyMoved) fun σ n => { σ with moneyMoved := n }]
  blank := M.initial

/-- An action instance as Quint calls it: the action at the buyer's literal. -/
def call : M.Action → String × List String
  | .pledgeCross b => ("pledgeCross", [BizKitVectors.Codec.str b])
  | .pledgeJoin b => ("pledgeJoin", [BizKitVectors.Codec.str b])
  | .withdraw b => ("withdraw", [BizKitVectors.Codec.str b])

/-- An action from its Quint name and its one nondet pick, `b`, one of `BUYERS`. -/
def action (name : String) (toks : List String) : Except String M.Action := do
  let b ← match ← BizKitVectors.Codec.exactly toks ["b"] with
    | [v] => BizKitVectors.Codec.atomOf M.BUYERS v
    | _ => throw "unreachable"
  match name with
  | "pledgeCross" => return .pledgeCross b
  | "pledgeJoin" => return .pledgeJoin b
  | "withdraw" => return .withdraw b
  | _ => throw s!"group_buy_core_spec's step takes no action {name}"

/-- An action as Lean source: the constructor at the buyer's literal. -/
def leanAction (a : M.Action) : String :=
  " ".intercalate (s!"BizKitGroupBuyCoreBinding.M.Action.{(call a).1}" :: (call a).2)

/-- `M` at Quint's instance, the twin of `group_buy_core_spec` in group_buy_core.qnt. -/
def binding : SamenessSpec where
  obligation := "group_buy_core.binding"
  model := "M"
  file := "group_buy_core"
  spec := "group_buy_core_spec"
  guard := "GUARDED"
  State := M.State
  Action := M.Action
  components := ["pledged", "activated", "activations", "boundAtActivation", "stockMoved", "moneyMoved"]
  ghosts := []
  inits := [M.initial]
  alphabet := [.pledgeCross "a", .pledgeCross "b", .pledgeCross "c", .pledgeJoin "a", .pledgeJoin "b",
    .pledgeJoin "c", .withdraw "a", .withdraw "b", .withdraw "c"]
  step := M.step
  call := call
  vars := table.vars
  same _ := table.same
  invariant := ("obligation", fun σ => decide (M.Obligation σ))
  witnesses := [("obligationWitness", "¬ BizKitGroupBuyCoreBinding.M.Witness", fun σ => decide (¬ M.Witness σ))]
  family _ _ := []
  pairs := []
  decodeState := table.decodeState
  decodeAction := action
  imports := ["BizKitGroupBuyCoreBinding"]
  stateType := "BizKitGroupBuyCoreBinding.M.State"
  reachable g := s!"BizKitGroupBuyCoreBinding.M.Reachable {BizKitVectors.Codec.bool g}"
  invariantProp := "BizKitGroupBuyCoreBinding.M.Obligation"
  existsRun := "BizKitGroupBuyCoreBinding.M.exists_run"
  leanState := table.leanState
  leanAction := leanAction

/-! ## Pins -/

-- The fields whose body is a definition, by `rfl`.
example : binding.step = M.step := rfl
example : binding.inits = [M.initial] := rfl
example : binding.alphabet = Pins.actions := rfl
example : binding.call = call := rfl
example : binding.vars = table.vars := rfl
example : binding.same = fun _ => table.same := rfl
example : binding.invariant = ("obligation", fun σ => decide (M.Obligation σ)) := rfl
example : binding.witnesses =
    [("obligationWitness", "¬ BizKitGroupBuyCoreBinding.M.Witness", fun σ => decide (¬ M.Witness σ))] := rfl
example : binding.family = fun _ _ => [] := rfl
example : binding.pairs = [] := rfl
example : binding.projection = none := rfl
example : binding.decodeState = table.decodeState := rfl
example : binding.decodeAction = action := rfl
example : binding.leanState = table.leanState := rfl
example : binding.leanAction = leanAction := rfl
-- The predicates the reachable family, S1 and S2 read: Quint's `obligation`, and
-- `obligationWitness`, true until the witness is found.
example : binding.predicates =
    [("obligation", fun σ => decide (M.Obligation σ)), ("obligationWitness", fun σ => !decide (¬ M.Witness σ))] :=
  rfl

-- The text fields, spelled out: Quint's file, module and guard constant, the registry's names,
-- every var a component and no ghost, and the Lean source S3's certificates are written in.
#guard (binding.obligation, binding.model, binding.file, binding.spec, binding.guard) ==
  ("group_buy_core.binding", "M", "group_buy_core", "group_buy_core_spec", "GUARDED")
#guard binding.components == ["pledged", "activated", "activations", "boundAtActivation", "stockMoved", "moneyMoved"] &&
  binding.ghosts.isEmpty
#guard (binding.imports, binding.stateType, binding.reachable true, binding.reachable false,
    binding.invariantProp, binding.existsRun) ==
  (["BizKitGroupBuyCoreBinding"], "BizKitGroupBuyCoreBinding.M.State",
   "BizKitGroupBuyCoreBinding.M.Reachable true", "BizKitGroupBuyCoreBinding.M.Reachable false",
   "BizKitGroupBuyCoreBinding.M.Obligation", "BizKitGroupBuyCoreBinding.M.exists_run")
-- The certificates S3 writes, at each target the block names: the witness's and the control's.
-- The witness and control theorems they name are restated in BizKitGroupBuyCoreBinding's `Pins`,
-- where run.py's `sorry` pass reaches them: restated here, a weakened theorem would fail this
-- module's build, a runner error, before S3 could refute it.
#guard binding.certificate "obligationWitness" ==
  some (true, "∃ σ : BizKitGroupBuyCoreBinding.M.State, BizKitGroupBuyCoreBinding.M.Reachable true σ ∧ " ++
    "¬ BizKitGroupBuyCoreBinding.M.Witness σ")
#guard binding.certificate "control" ==
  some (false, "∃ σ : BizKitGroupBuyCoreBinding.M.State, BizKitGroupBuyCoreBinding.M.Reachable false σ ∧ " ++
    "¬ BizKitGroupBuyCoreBinding.M.Obligation σ")
#guard (binding.certificate "witness").isNone
-- What a certificate's proof reads: `M.exists_run`, its statement restated, and `M.run` whole, by
-- `rfl` at the empty and at every other list of actions.
example : ∀ {g : Bool} {p : M.State → Prop} [DecidablePred p] (σ : M.State) (as : List M.Action),
    M.Init σ → (M.run g σ as).any (fun τ => decide (p τ)) = true → ∃ τ, M.Reachable g τ ∧ p τ :=
  @M.exists_run
example (g : Bool) (σ : M.State) : M.run g σ [] = some σ := rfl
example (g : Bool) (σ : M.State) (a : M.Action) (as : List M.Action) :
    M.run g σ (a :: as) = (M.step g σ a).bind (M.run g · as) := rfl

-- The alphabet, by value: `step`'s `nondet b = BUYERS.oneOf()`, each action at each of
-- `BUYERS = Set("a", "b", "c")`.
example : Pins.actions =
    ([M.Action.pledgeCross, M.Action.pledgeJoin, M.Action.withdraw].flatMap fun f => ["a", "b", "c"].map f) := rfl

-- `table`, whole, against Quint's var declarations: each var in Quint's order, its kind (a
-- `Set[str]` of `BUYERS`' atoms, a `bool`, an `int`), the field of `M.State` it reads, and the
-- state a decode gives it, that field set and every other kept; a decode starts from `init`.
example : table =
    { fields := [
        { var := "pledged", kind := .atoms ["a", "b", "c"], get := fun σ => .atoms σ.pledged,
          put := fun σ v => match v with
            | .atoms ps => ⟨ps, σ.activated, σ.activations, σ.boundAtActivation, σ.stockMoved, σ.moneyMoved⟩
            | _ => σ },
        { var := "activated", kind := .bool, get := fun σ => .bool σ.activated,
          put := fun σ v => match v with
            | .bool b => ⟨σ.pledged, b, σ.activations, σ.boundAtActivation, σ.stockMoved, σ.moneyMoved⟩
            | _ => σ },
        { var := "activations", kind := .int, get := fun σ => .int σ.activations,
          put := fun σ v => match v with
            | .int n => ⟨σ.pledged, σ.activated, n, σ.boundAtActivation, σ.stockMoved, σ.moneyMoved⟩
            | _ => σ },
        { var := "boundAtActivation", kind := .atoms ["a", "b", "c"], get := fun σ => .atoms σ.boundAtActivation,
          put := fun σ v => match v with
            | .atoms bs => ⟨σ.pledged, σ.activated, σ.activations, bs, σ.stockMoved, σ.moneyMoved⟩
            | _ => σ },
        { var := "stockMoved", kind := .int, get := fun σ => .int σ.stockMoved,
          put := fun σ v => match v with
            | .int n => ⟨σ.pledged, σ.activated, σ.activations, σ.boundAtActivation, n, σ.moneyMoved⟩
            | _ => σ },
        { var := "moneyMoved", kind := .int, get := fun σ => .int σ.moneyMoved,
          put := fun σ v => match v with
            | .int n => ⟨σ.pledged, σ.activated, σ.activations, σ.boundAtActivation, σ.stockMoved, n⟩
            | _ => σ }],
      blank := M.initial } := rfl

-- `vars` and `leanState` at every state: each var's Quint literal (a set sorted, each element
-- once), and the state as Lean source, each var's Lean literal in `M.State`'s order.
example (σ : M.State) : binding.vars σ =
    [("pledged", BizKitVectors.Codec.set (σ.pledged.map fun a => "\"" ++ a ++ "\"")),
     ("activated", if σ.activated then "true" else "false"), ("activations", toString σ.activations),
     ("boundAtActivation", BizKitVectors.Codec.set (σ.boundAtActivation.map fun a => "\"" ++ a ++ "\"")),
     ("stockMoved", toString σ.stockMoved), ("moneyMoved", toString σ.moneyMoved)] := rfl
example (σ : M.State) : binding.leanState σ =
    "⟨" ++ ", ".intercalate [BizKitVectors.Codec.leanList (σ.pledged.map fun a => "\"" ++ a ++ "\""),
      if σ.activated then "true" else "false",
      if σ.activations < 0 then s!"({σ.activations})" else toString σ.activations,
      BizKitVectors.Codec.leanList (σ.boundAtActivation.map fun a => "\"" ++ a ++ "\""),
      if σ.stockMoved < 0 then s!"({σ.stockMoved})" else toString σ.stockMoved,
      if σ.moneyMoved < 0 then s!"({σ.moneyMoved})" else toString σ.moneyMoved] ++ "⟩" := rfl

/-- `same`, in either reading, at every pair of states: each set var holds the same elements,
in any order and however often, and every other var the same value. -/
theorem same_iff (g : Bool) (σ τ : M.State) : binding.same g σ τ = true ↔
    (((∀ a ∈ σ.pledged, a ∈ τ.pledged) ∧ ∀ a ∈ τ.pledged, a ∈ σ.pledged) ∧ σ.activated = τ.activated ∧
      σ.activations = τ.activations ∧
      ((∀ a ∈ σ.boundAtActivation, a ∈ τ.boundAtActivation) ∧ ∀ a ∈ τ.boundAtActivation, a ∈ σ.boundAtActivation) ∧
      σ.stockMoved = τ.stockMoved ∧ σ.moneyMoved = τ.moneyMoved) := by
  simp [binding, table, BizKitVectors.Codec.Table.same, BizKitVectors.Codec.Value.same,
    BizKitVectors.Codec.Field.atoms, BizKitVectors.Codec.Field.bool, BizKitVectors.Codec.Field.int,
    BizKitVectors.Codec.sameList]

-- `call` and `leanAction` at every action and buyer: Quint's call `name("b")`, and Lean's
-- constructor at the buyer's literal.
example (b : String) : call (.pledgeCross b) = ("pledgeCross", ["\"" ++ b ++ "\""]) := rfl
example (b : String) : call (.pledgeJoin b) = ("pledgeJoin", ["\"" ++ b ++ "\""]) := rfl
example (b : String) : call (.withdraw b) = ("withdraw", ["\"" ++ b ++ "\""]) := rfl
example (b : String) : leanAction (.pledgeCross b) =
    "BizKitGroupBuyCoreBinding.M.Action.pledgeCross" ++ " " ++ ("\"" ++ b ++ "\"") := rfl
example (b : String) : leanAction (.pledgeJoin b) =
    "BizKitGroupBuyCoreBinding.M.Action.pledgeJoin" ++ " " ++ ("\"" ++ b ++ "\"") := rfl
example (b : String) : leanAction (.withdraw b) =
    "BizKitGroupBuyCoreBinding.M.Action.withdraw" ++ " " ++ ("\"" ++ b ++ "\"") := rfl

-- `action` at every name and list of tokens: the tokens are exactly itf.py's one pick `b=<v>`,
-- `v` is one of `BUYERS`, and the name is one of Quint's three actions.
example (name : String) (toks : List String) : action name toks =
    (do
      let b ← match ← BizKitVectors.Codec.exactly toks ["b"] with
        | [v] => BizKitVectors.Codec.atomOf ["a", "b", "c"] v
        | _ => throw "unreachable"
      match name with
      | "pledgeCross" => return M.Action.pledgeCross b
      | "pledgeJoin" => return .pledgeJoin b
      | "withdraw" => return .withdraw b
      | _ => throw s!"group_buy_core_spec's step takes no action {name}") := rfl

/-! ### Checks on top

None of these pins a whole definition: each is a table over part of an infinite domain. -/

-- `call`, `leanAction` and `action` at every action instance, in `Pins.actions`' order.
#guard Pins.actions.map call ==
  [("pledgeCross", ["\"a\""]), ("pledgeCross", ["\"b\""]), ("pledgeCross", ["\"c\""]),
   ("pledgeJoin", ["\"a\""]), ("pledgeJoin", ["\"b\""]), ("pledgeJoin", ["\"c\""]),
   ("withdraw", ["\"a\""]), ("withdraw", ["\"b\""]), ("withdraw", ["\"c\""])]
#guard Pins.actions.map leanAction ==
  ["BizKitGroupBuyCoreBinding.M.Action.pledgeCross \"a\"", "BizKitGroupBuyCoreBinding.M.Action.pledgeCross \"b\"",
   "BizKitGroupBuyCoreBinding.M.Action.pledgeCross \"c\"", "BizKitGroupBuyCoreBinding.M.Action.pledgeJoin \"a\"",
   "BizKitGroupBuyCoreBinding.M.Action.pledgeJoin \"b\"", "BizKitGroupBuyCoreBinding.M.Action.pledgeJoin \"c\"",
   "BizKitGroupBuyCoreBinding.M.Action.withdraw \"a\"", "BizKitGroupBuyCoreBinding.M.Action.withdraw \"b\"",
   "BizKitGroupBuyCoreBinding.M.Action.withdraw \"c\""]
#guard (["pledgeCross", "pledgeJoin", "withdraw"].flatMap fun n => ["a", "b", "c"].map fun b =>
    match action n [s!"b={b}"] with | .ok a => some a | .error _ => none) == Pins.actions.map some
-- `action` refuses a name that is no Quint action of `step`, and a pick that is missing, extra,
-- named otherwise, not `field=value`, or no buyer of `BUYERS`.
#guard ["init", "step", "pledge", "Withdraw", ""].all fun n =>
  match action n ["b=a"] with | .ok _ => false | .error _ => true
#guard [[], ["b=a", "c=b"], ["b=a", "b=b"], ["x=a"], ["b"], ["b=d"], ["b=\"\""], ["b=A"]].all fun toks =>
  ["pledgeCross", "pledgeJoin", "withdraw"].all fun n =>
    match action n toks with | .ok _ => false | .error _ => true

/-- Every order of the `n` elements of `s`: `[]` alone for none, else each element first, then each
order of the rest. For a list without a repeat, its permutations. -/
def ordersOf : Nat → List String → List (List String)
  | 0, _ => [[]]
  | n + 1, s => if s.isEmpty then [[]] else s.flatMap fun a => (ordersOf n (s.erase a)).map (a :: ·)

/-- Every list of distinct buyers of `BUYERS`, in any order: each order of each subset of
`Pins.subsets`. 16 lists. -/
def setLists : List (List String) := Pins.subsets.flatMap fun s => ordersOf s.length s

/-- The states the checks below run at, 6144, and the one place their coverage is stated: each
set var one of `setLists`, `activated` either value, `activations` 0 to 2, `stockMoved` and
`moneyMoved` 0 and 1.

`Pins.allM` has the same shape with `Pins.subsets` for `setLists`: it is every state of Quint's
vars at the instance read as Quint sets, each set held in `BUYERS`' order, which is sorted; 1536
states. But `M` holds a set as a list, and `union1` appends a new buyer, so a state `M` reaches
can hold a set out of that order, such as `⟨["a", "c", "b"], true, 1, ["a", "c"], 0, 0⟩`, and
`Pins.allM` holds only such a state's sorted twin. `allOrders` holds every state `M` reaches, in
either mode, itself: its sets start empty, `union1` adds an absent buyer and `exclude` removes
one, and each buyer is one of `BUYERS` (the alphabet, `Pins.actions`), so a set holds distinct
buyers; `activations` saturates at 2; `stockMoved` and `moneyMoved` are never assigned.
BizKitGroupBuyCoreBinding's `Pins` pin `M.step`, `union1` and `exclude` whole. -/
def allOrders : List M.State :=
  setLists.flatMap fun p => [false, true].flatMap fun act => [(0 : Int), 1, 2].flatMap fun n =>
    setLists.flatMap fun bd => [(0 : Int), 1].flatMap fun s => [(0 : Int), 1].map fun m =>
      ⟨p, act, n, bd, s, m⟩

/-- `σ` with each set var sorted, as a decode reads it back: its twin in `Pins.allM`. -/
def sorted (σ : M.State) : M.State :=
  { σ with pledged := σ.pledged.mergeSort fun a b => decide (a ≤ b),
           boundAtActivation := σ.boundAtActivation.mergeSort fun a b => decide (a ≤ b) }

-- `setLists`: of the 40 lists over `BUYERS` of at most 3 elements, exactly those without a
-- repeat; each sorted is one of `Pins.subsets`, so `sorted` maps `allOrders` into `Pins.allM`.
#guard
  let words : List (List String) := [[]] ++ M.BUYERS.map ([·]) ++
    (M.BUYERS.flatMap fun a => M.BUYERS.map ([a, ·])) ++
    M.BUYERS.flatMap fun a => M.BUYERS.flatMap fun b => M.BUYERS.map ([a, b, ·])
  words.length == 40 && setLists.length == 16 && words.all (fun l => setLists.contains l == (l.eraseDups == l)) &&
    setLists.all fun l => Pins.subsets.contains (l.mergeSort fun a b => decide (a ≤ b))
#guard allOrders.length == 6144
-- `vars`, the `state` lines itf.py writes and `leanState` at every state of `allOrders`: a set
-- var's Quint literal is sorted, each element once; its lines are sorted among the others, so a
-- state's lines are its sorted twin's; Lean source keeps each list's order.
#guard allOrders.all fun σ =>
  table.vars σ == [("pledged", BizKitVectors.Codec.set (σ.pledged.map BizKitVectors.Codec.str)),
    ("activated", toString σ.activated), ("activations", toString σ.activations),
    ("boundAtActivation", BizKitVectors.Codec.set (σ.boundAtActivation.map BizKitVectors.Codec.str)),
    ("stockMoved", toString σ.stockMoved), ("moneyMoved", toString σ.moneyMoved)]
#guard allOrders.all fun σ =>
  table.lines σ == [["activated", toString σ.activated], ["activations", toString σ.activations]] ++
    (sorted σ).boundAtActivation.map (["boundAtActivation", ·]) ++ [["moneyMoved", toString σ.moneyMoved]] ++
    (sorted σ).pledged.map (["pledged", ·]) ++ [["stockMoved", toString σ.stockMoved]]
#guard allOrders.all fun σ =>
  table.leanState σ == s!"⟨{BizKitVectors.Codec.leanList (σ.pledged.map BizKitVectors.Codec.str)}, " ++
    s!"{σ.activated}, {σ.activations}, " ++
    s!"{BizKitVectors.Codec.leanList (σ.boundAtActivation.map BizKitVectors.Codec.str)}, " ++
    s!"{σ.stockMoved}, {σ.moneyMoved}⟩"
-- The decode round trip at every state of `allOrders`: a state's lines decode to its sorted twin,
-- which is `same` to it in either reading. It is the state itself only where its sets are sorted.
#guard allOrders.all fun σ =>
  match table.decodeState (table.lines σ) with
  | .ok τ => τ == sorted σ && [true, false].all fun g => binding.same g τ σ && binding.same g σ τ
  | .error _ => false
-- At a state off `allOrders`, a negative count is parenthesized as Lean source.
#guard table.leanState ⟨["c", "a"], false, -1, [], 0, 2⟩ == "⟨[\"c\", \"a\"], false, (-1), [], 0, 2⟩"
-- `decodeState` refuses a buyer outside `BUYERS`, an element twice, a boolean or an integer as
-- itf.py does not write it, a line of two tokens, a var it does not know, and an integer var's
-- line missing or repeated.
#guard
  let lines := table.lines ⟨["a"], false, 0, ["a"], 0, 0⟩
  let put (v : String) (toks : List String) := lines.map fun l => if l.head? == some v then v :: toks else l
  [put "pledged" ["d"], lines ++ [["pledged", "a"]], put "activated" ["1"], put "activations" ["01"],
   put "stockMoved" ["+0"], put "boundAtActivation" ["a", "b"], lines ++ [["ghost", "true"]],
   lines.filter (·.head? != some "moneyMoved"), lines ++ [["activations", "0"]]].all fun ls =>
    match table.decodeState ls with | .ok _ => false | .error _ => true
-- `same`, in either reading: it holds at every state of `allOrders` against itself with each set
-- reversed and an element repeated, and fails wherever one var differs.
#guard [true, false].all fun g => allOrders.all fun σ =>
  binding.same g σ { σ with pledged := σ.pledged.reverse ++ σ.pledged.take 1,
                            boundAtActivation := σ.boundAtActivation.reverse ++ σ.boundAtActivation.take 1 } &&
  [{ σ with pledged := if σ.pledged.contains "a" then σ.pledged.erase "a" else σ.pledged ++ ["a"] },
   { σ with activated := !σ.activated }, { σ with activations := σ.activations + 1 },
   { σ with boundAtActivation := if σ.boundAtActivation.contains "c" then σ.boundAtActivation.erase "c"
                                 else σ.boundAtActivation ++ ["c"] },
   { σ with stockMoved := σ.stockMoved - 1 }, { σ with moneyMoved := σ.moneyMoved + 2 }].all
    fun τ => !binding.same g σ τ && !binding.same g τ σ
-- The predicates' values at every state of `allOrders`.
#guard binding.predicates.map (·.1) == ["obligation", "obligationWitness"]
#guard allOrders.all fun σ => binding.predicates.map (·.2 σ) == [decide (M.Obligation σ), decide (M.Witness σ)]

end BizKitGroupBuyCoreBinding.Codec
