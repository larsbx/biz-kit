import BizKitDispatchCoreLastMile

/-!
# BizKitDispatchCoreLastMileVectors — the last-mile twin's codec

`Codec.lastMile` is `M` (BizKitDispatchCoreLastMile) at Quint's instance of `dispatch_core_spec`
(formal/quint/obligations/dispatch_core.qnt), as the sameness links read and write it: method
`reachable` (F2 plan D2), whose family formal_vectors writes with `quint-reach`, then S1, S2 and
S3 (formal/sameness/check.sh). Its state half is a field table (`BizKitVectors.Codec.Table`), a
row per Quint var in Quint's order: `phase`, an atom of the five phases, and the five booleans.
Every var is a component and none a ghost: every ghost var of the model is read by its
invariant, so the reachable family compares every var (D2), and `quint-reach` refuses a codec
that lists a ghost. The actions are nullary, so Quint calls each by its name alone. No
`Projection` yet: the obligation has no committed vector file.

What is pinned follows from the registry's sameness block, not from findings. The block names
`M.initial`, `M.Open`, `M.step`, `M.Obligation` and `M.Witness` by their quotes; they and the
lean block's theorems are pinned whole, or restated, in BizKitDispatchCoreLastMile's `Pins`. The
block's links read the codec, so here each field of `lastMile` is pinned whole: by `rfl` where
its body is the definition (`step`, `inits`, `alphabet`, `call`, `vars`, `same`, `invariant`,
`witnesses`, `family`, `pairs`, `projection`, `decodeState`, `decodeAction`, `leanState` and
`leanAction`; `State` and `Action` are `M`'s, as the `rfl` on `step` needs), the text fields
(`obligation`, `model`, `file`, `spec`, `guard`, `components`, `ghosts`, `imports`, `stateType`,
`reachable`, `invariantProp` and `existsRun`) by `#guard`s that spell them out, and by a table
where the domain is finite: `call`, `leanAction` and `action` (`decodeAction`) at every
constructor and every Quint action name, `vars`, `table.lines`, `decodeState`, `leanState` and
`same` at every state of Quint's vars at the instance (`Pins.allM`, 160 states). The two
certificates S3 writes, the witness's and the control's, are spelled out. Nothing here pins
`M`'s behaviour: a pin on it, such as the reachable family's size, would fail this module's
build under a recorded `M` mutant, which run.py counts as a runner error, not as the kill of the
link it names. No `sorry`, no `native_decide`.
-/

open BizKitVectors

namespace BizKitDispatchCoreLastMile.Codec

/-- The phases `phase` holds at the instance, Quint's `phase.in(…)` atoms. -/
def phases : List String := ["awaiting_ready", "ready_for_pickup", "in_transit", "delivered", "cancelled"]

/-- A row per Quint var, in Quint's order. -/
def table : BizKitVectors.Codec.Table M.State where
  fields := [.atom "phase" phases (·.phase) fun σ p => { σ with phase := p },
    .bool "cancelRequested" (·.cancelRequested) fun σ b => { σ with cancelRequested := b },
    .bool "pickupRef" (·.pickupRef) fun σ b => { σ with pickupRef := b },
    .bool "proofRef" (·.proofRef) fun σ b => { σ with proofRef := b },
    .bool "pickedUp" (·.pickedUp) fun σ b => { σ with pickedUp := b },
    .bool "delivered" (·.delivered) fun σ b => { σ with delivered := b }]
  blank := M.initial

/-- An action as Quint calls it: every action is nullary. -/
def call : M.Action → String × List String
  | .ready => ("ready", [])
  | .pickUp => ("pickUp", [])
  | .deliver => ("deliver", [])
  | .cancel => ("cancel", [])
  | .confirmCancel => ("confirmCancel", [])
  | .stutter => ("stutter", [])

/-- An action from its Quint name; a nullary action has no nondet picks. -/
def action (name : String) (toks : List String) : Except String M.Action := do
  let _ ← BizKitVectors.Codec.exactly toks []
  match name with
  | "ready" => return .ready
  | "pickUp" => return .pickUp
  | "deliver" => return .deliver
  | "cancel" => return .cancel
  | "confirmCancel" => return .confirmCancel
  | "stutter" => return .stutter
  | _ => throw s!"dispatch_core_spec's step takes no action {name}"

/-- An action as Lean source. -/
def leanAction (a : M.Action) : String := s!"BizKitDispatchCoreLastMile.M.Action.{(call a).1}"

/-- `M` at Quint's instance, the twin of `dispatch_core_spec` in dispatch_core.qnt. -/
def lastMile : SamenessSpec where
  obligation := "dispatch_core.last_mile"
  model := "M"
  file := "dispatch_core"
  spec := "dispatch_core_spec"
  guard := "GUARDED"
  State := M.State
  Action := M.Action
  components := ["phase", "cancelRequested", "pickupRef", "proofRef", "pickedUp", "delivered"]
  ghosts := []
  inits := [M.initial]
  alphabet := [.ready, .pickUp, .deliver, .cancel, .confirmCancel, .stutter]
  step := M.step
  call := call
  vars := table.vars
  same _ := table.same
  invariant := ("obligation", fun σ => decide (M.Obligation σ))
  witnesses := [("obligationWitness", "¬ BizKitDispatchCoreLastMile.M.Witness", fun σ => decide (¬ M.Witness σ))]
  family _ _ := []
  pairs := []
  decodeState := table.decodeState
  decodeAction := action
  imports := ["BizKitDispatchCoreLastMile"]
  stateType := "BizKitDispatchCoreLastMile.M.State"
  reachable g := s!"BizKitDispatchCoreLastMile.M.Reachable {BizKitVectors.Codec.bool g}"
  invariantProp := "BizKitDispatchCoreLastMile.M.Obligation"
  existsRun := "BizKitDispatchCoreLastMile.M.exists_run"
  leanState := table.leanState
  leanAction := leanAction

/-! ## Pins -/

-- The fields whose body is the definition, by `rfl`.
example : lastMile.step = M.step := rfl
example : lastMile.inits = [M.initial] := rfl
example : lastMile.alphabet = Pins.actions := rfl
example : lastMile.call = call := rfl
example : lastMile.vars = table.vars := rfl
example : lastMile.same = fun _ => table.same := rfl
example : lastMile.invariant = ("obligation", fun σ => decide (M.Obligation σ)) := rfl
example : lastMile.witnesses =
    [("obligationWitness", "¬ BizKitDispatchCoreLastMile.M.Witness", fun σ => decide (¬ M.Witness σ))] := rfl
example : lastMile.family = fun _ _ => [] := rfl
example : lastMile.pairs = [] := rfl
example : lastMile.projection = none := rfl
example : lastMile.decodeState = table.decodeState := rfl
example : lastMile.decodeAction = action := rfl
example : lastMile.leanState = table.leanState := rfl
example : lastMile.leanAction = leanAction := rfl

-- The text fields, spelled out: Quint's file, module and guard constant, the registry's names,
-- every var a component and no ghost, and the Lean source S3's certificates are written in.
#guard (lastMile.obligation, lastMile.model, lastMile.file, lastMile.spec, lastMile.guard) ==
  ("dispatch_core.last_mile", "M", "dispatch_core", "dispatch_core_spec", "GUARDED")
#guard lastMile.components == ["phase", "cancelRequested", "pickupRef", "proofRef", "pickedUp", "delivered"] &&
  lastMile.ghosts.isEmpty
#guard (lastMile.imports, lastMile.stateType, lastMile.reachable true, lastMile.reachable false,
    lastMile.invariantProp, lastMile.existsRun) ==
  (["BizKitDispatchCoreLastMile"], "BizKitDispatchCoreLastMile.M.State",
   "BizKitDispatchCoreLastMile.M.Reachable true", "BizKitDispatchCoreLastMile.M.Reachable false",
   "BizKitDispatchCoreLastMile.M.Obligation", "BizKitDispatchCoreLastMile.M.exists_run")
#guard phases == Pins.phases

-- `call`, `leanAction` and `action` at every constructor, in `Pins.actions`' order, and `action`
-- at every Quint action name: a name it does not know, and a pick for a nullary action, are
-- refused.
#guard Pins.actions.map call ==
  [("ready", []), ("pickUp", []), ("deliver", []), ("cancel", []), ("confirmCancel", []), ("stutter", [])]
#guard Pins.actions.map leanAction ==
  ["BizKitDispatchCoreLastMile.M.Action.ready", "BizKitDispatchCoreLastMile.M.Action.pickUp",
   "BizKitDispatchCoreLastMile.M.Action.deliver", "BizKitDispatchCoreLastMile.M.Action.cancel",
   "BizKitDispatchCoreLastMile.M.Action.confirmCancel", "BizKitDispatchCoreLastMile.M.Action.stutter"]
#guard ["ready", "pickUp", "deliver", "cancel", "confirmCancel", "stutter"].map (fun n =>
    match action n [] with | .ok a => some a | .error _ => none) == Pins.actions.map some
#guard ["init", "step", "Ready", "move", ""].all fun n => match action n [] with | .ok _ => false | .error _ => true
#guard Pins.actions.all fun a => match action (call a).1 ["x=1"] with | .ok _ => false | .error _ => true

-- `vars`, the `state` lines itf.py writes, and `leanState` at every state of Quint's vars, against
-- the state's fields; `decodeState` reads each state's lines back to it.
#guard Pins.allM.all fun σ =>
  table.vars σ == [("phase", s!"\"{σ.phase}\""), ("cancelRequested", toString σ.cancelRequested),
    ("pickupRef", toString σ.pickupRef), ("proofRef", toString σ.proofRef),
    ("pickedUp", toString σ.pickedUp), ("delivered", toString σ.delivered)]
#guard Pins.allM.all fun σ =>
  table.lines σ == [["cancelRequested", toString σ.cancelRequested], ["delivered", toString σ.delivered],
    ["phase", σ.phase], ["pickedUp", toString σ.pickedUp], ["pickupRef", toString σ.pickupRef],
    ["proofRef", toString σ.proofRef]]
#guard Pins.allM.all fun σ =>
  table.leanState σ == s!"⟨\"{σ.phase}\", {σ.cancelRequested}, {σ.pickupRef}, {σ.proofRef}, " ++
    s!"{σ.pickedUp}, {σ.delivered}⟩"
#guard Pins.allM.all fun σ => match table.decodeState (table.lines σ) with | .ok τ => τ == σ | .error _ => false

-- `decodeState` refuses a phase outside the five, a boolean that is not one, a var it does not
-- know, and a var's line missing or repeated.
#guard
  let lines := table.lines M.initial
  let put (v : String) (toks : List String) := lines.map fun l => if l.head? == some v then v :: toks else l
  [put "phase" ["held"], put "pickedUp" ["1"], lines ++ [["ghost", "true"]],
   lines.filter (·.head? != some "proofRef"), lines ++ [["delivered", "false"]]].all fun ls =>
    match table.decodeState ls with | .ok _ => false | .error _ => true

-- `same`, in either reading, is equality at every pair of states of Quint's vars.
#guard [true, false].all fun b => Pins.allM.all fun σ => Pins.allM.all fun τ =>
  lastMile.same b σ τ == (σ == τ)

-- The predicates the reachable family and S2 expect, Quint's `obligation` and `obligationWitness`.
#guard lastMile.predicates.map (·.1) == ["obligation", "obligationWitness"]
#guard Pins.allM.all fun σ => lastMile.predicates.map (·.2 σ) == [decide (M.Obligation σ), decide (M.Witness σ)]

-- The certificates S3 writes. The witness and control theorems they name are restated in
-- BizKitDispatchCoreLastMile's `Pins`, where run.py's `sorry` pass reaches them: restated here, a
-- weakened theorem would fail this module's build, a runner error, before S3 could refute it.
#guard lastMile.certificate "obligationWitness" ==
  some (true, "∃ σ : BizKitDispatchCoreLastMile.M.State, BizKitDispatchCoreLastMile.M.Reachable true σ ∧ " ++
    "¬ BizKitDispatchCoreLastMile.M.Witness σ")
#guard lastMile.certificate "control" ==
  some (false, "∃ σ : BizKitDispatchCoreLastMile.M.State, BizKitDispatchCoreLastMile.M.Reachable false σ ∧ " ++
    "¬ BizKitDispatchCoreLastMile.M.Obligation σ")
#guard (lastMile.certificate "witness").isNone

end BizKitDispatchCoreLastMile.Codec
