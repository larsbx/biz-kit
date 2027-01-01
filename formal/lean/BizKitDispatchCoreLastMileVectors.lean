import BizKitDispatchCoreLastMile

/-!
# BizKitDispatchCoreLastMileVectors — the last mile's vectors and its twin's codec

`Conformance.lastMileSpec` is `P` (BizKitDispatchCoreLastMile), `LastMile.apply/4` with refs as
tokens, as a `BizKitVectors.VectorSpec` at the instance `I0`: its events, verdicts, state lines
and probe alphabet. `Conformance.lastMileLink` is the committed file
apps/dispatch_core/test/fixtures/formal/last_mile.vec (`formal_vectors gen
dispatch_core.last_mile`), which BizKitDispatchCoreLastMileCheck checks in the kernel and
DispatchCore's formal test replays through `apply/4`; `Conformance.projection` is how `M` reads
it for S1 (`sproj`, `eproj`). Its section's header says what is pinned there.

`Codec.lastMile` is `M` (BizKitDispatchCoreLastMile) at Quint's instance of `dispatch_core_spec`
(formal/quint/obligations/dispatch_core.qnt), as the sameness links read and write it: method
`reachable` (F2 plan D2), whose family formal_vectors writes with `quint-reach`, then S1, S2 and
S3 (formal/sameness/check.sh). Its state half is a field table (`BizKitVectors.Codec.Table`), a
row per Quint var in Quint's order: `phase`, an atom of the five phases, and the five booleans.
Every var is a component and none a ghost: every ghost var of the model is read by its
invariant, so the reachable family compares every var (D2), and `quint-reach` refuses a codec
that lists a ghost. The actions are nullary, so Quint calls each by its name alone. Its
`projection` is `Conformance.projection`: S1 checks every step of the committed file.

What is pinned in the codec follows from the registry's sameness block, not from findings. The block
names `M.initial`, `M.Open`, `M.step`, `M.Obligation` and `M.Witness` by their quotes; they and the
lean block's theorems are pinned whole, or restated, in BizKitDispatchCoreLastMile's `Pins`. The
block's links read the codec, so here each field of `lastMile` is pinned whole: by `rfl` where its
body is the definition (`step`, `inits`, `alphabet`, `call`, `vars`, `same`, `invariant`,
`witnesses`, `family`, `pairs`, `projection`, `decodeState`, `decodeAction`, `leanState` and
`leanAction`; `State` and `Action` are `M`'s, as the `rfl` on `step` needs), the text fields
(`obligation`, `model`, `file`, `spec`, `guard`, `components`, `ghosts`, `imports`, `stateType`,
`reachable`, `invariantProp` and `existsRun`) by `#guard`s that spell them out, and by a table where
the domain is finite: `call`, `leanAction` and `action` (`decodeAction`) at every constructor and
every Quint action name, `vars`, `table.lines`, `decodeState`, `leanState` and `same` at every state
of Quint's vars at the instance (`Pins.allM`, 160 states). The two certificates S3 writes, the
witness's and the control's, are spelled out. Nothing here pins `M`'s behaviour: a pin on it, such
as the reachable family's size, would fail this module's build under a recorded `M` mutant, which
run.py counts as a runner error, not as the kill of the link it names. No `sorry`, no
`native_decide`.
-/

open BizKitVectors

/-! ## P's vectors -/

namespace BizKitDispatchCoreLastMile.Conformance

/-- `P`'s events with refs as tokens; its states are `S` (BizKitDispatchCoreLastMile). -/
abbrev E := P.Event String

/-- A phase as `LastMile` names it: `exception` is a phase of its own, unlike in `M`. -/
def phaseTok : P.Phase → String
  | .awaitingReady => "awaiting_ready"
  | .readyForPickup => "ready_for_pickup"
  | .inTransit => "in_transit"
  | .exception => "exception"
  | .delivered => "delivered"
  | .cancelled => "cancelled"

def producerTok : P.Producer → String
  | .commerce => "commerce"
  | .dispatch => "dispatch"
  | .observer => "observer"

def producer? : String → Option P.Producer
  | "commerce" => some .commerce
  | "dispatch" => some .dispatch
  | "observer" => some .observer
  | _ => none

/-- The instance's references: one for each op that carries a ref, the pickup, reason, resolution
and delivery proof refs. -/
def refs : List String := ["p1", "x1", "x2", "d1"]

/-- A ref as a token: the reference, or `nil`, a value `reference/1` refuses in an event and an
unset field in a state. -/
def refTok : Option String → String
  | some r => r
  | none => "nil"

def ref? (t : String) : Option (Option String) :=
  if t == "nil" then some none else if refs.contains t then some (some t) else none

/-- An op as the event map's `op` and its ref. -/
def opToks : P.Op String → List String
  | .ready => ["ready"]
  | .pickedUp r => ["picked_up", refTok r]
  | .exception r => ["exception", refTok r]
  | .resolved r => ["resolved", refTok r]
  | .delivered r => ["delivered", refTok r]
  | .cancel => ["cancel"]
  | .cancelConfirmed => ["cancel_confirmed"]
  | .uncertain => ["uncertain"]

def op? : List String → Option (P.Op String)
  | ["ready"] => some .ready
  | ["picked_up", r] => (ref? r).map .pickedUp
  | ["exception", r] => (ref? r).map .exception
  | ["resolved", r] => (ref? r).map .resolved
  | ["delivered", r] => (ref? r).map .delivered
  | ["cancel"] => some .cancel
  | ["cancel_confirmed"] => some .cancelConfirmed
  | ["uncertain"] => some .uncertain
  | _ => none

/-- `yes` is true, `no` false. -/
def flag (yes no t : String) : Option Bool :=
  if t == yes then some true else if t == no then some false else none

/-- `send own|other id|noid current|stale <producer> <op> [<ref>]`, `resend own|other <producer>`,
`malformed`. -/
def eventToks : E → List String
  | .send own idOk current p op =>
    ["send", if own then "own" else "other", if idOk then "id" else "noid",
      if current then "current" else "stale", producerTok p] ++ opToks op
  | .resend own p => ["resend", if own then "own" else "other", producerTok p]
  | .malformed => ["malformed"]

/-- The event an instance's tokens name; every atom must be the instance's. -/
def decode : String → List String → Option E
  | "I0", "send" :: o :: i :: c :: p :: op => do
    return .send (← flag "own" "other" o) (← flag "id" "noid" i) (← flag "current" "stale" c) (← producer? p)
      (← op? op)
  | "I0", ["resend", o, p] => do return .resend (← flag "own" "other" o) (← producer? p)
  | "I0", ["malformed"] => some .malformed
  | _, _ => none

/-- A verdict as `apply/4`'s outcome: `ok` for `{:ok, _, :accepted}` (the reader's admitted
class), `duplicate` for `{:ok, _, :duplicate}`, else the error atom. -/
def verdictToks : P.Verdict → List String
  | .accepted => ["ok"]
  | .duplicate => ["duplicate"]
  | .wrongMerchant => ["wrong_merchant"]
  | .invalidReference => ["invalid_reference"]
  | .idempotencyConflict => ["idempotency_conflict"]
  | .staleLastMileVersion => ["stale_last_mile_version"]
  | .terminalDelivery => ["terminal_delivery"]
  | .requiresTransportResolution => ["requires_transport_resolution"]
  | .invalidTransitionOrAuthority => ["invalid_transition_or_authority"]
  | .invalidLastMileEvent => ["invalid_last_mile_event"]

/-- Every verdict of `P`, in `P.Verdict`'s order. -/
def classes : List P.Verdict :=
  [.accepted, .duplicate, .wrongMerchant, .invalidReference, .idempotencyConflict, .staleLastMileVersion,
   .terminalDelivery, .requiresTransportResolution, .invalidTransitionOrAuthority, .invalidLastMileEvent]

/-- A verdict's probe code. -/
def code : P.Verdict → String
  | .accepted => "ok"
  | .duplicate => "du"
  | .wrongMerchant => "wm"
  | .invalidReference => "ir"
  | .idempotencyConflict => "ic"
  | .staleLastMileVersion => "sv"
  | .terminalDelivery => "td"
  | .requiresTransportResolution => "rt"
  | .invalidTransitionOrAuthority => "ia"
  | .invalidLastMileEvent => "ie"

/-- The state as `LastMile`'s fields: the phase, the three refs, the cancel request, `held?`, the
version (how many events were admitted), and each admitted event with its admission index (its
`expected_version`), producer and op; then the ghosts of `M` the code does not hold, whether an
admitted `:picked_up` (`pickedUp`) or `:delivered` (`delivered`) is in `seen`, as `sproj` reads
them. -/
def render (σ : S) : Lines :=
  [["phase", phaseTok σ.phase], ["pickup_ref", refTok σ.pickupRef],
   ["delivery_proof_ref", refTok σ.deliveryProofRef], ["exception_ref", refTok σ.exceptionRef],
   ["cancel_requested?", boolTok σ.cancelRequested], ["held?", boolTok σ.held],
   ["version", toString σ.seen.length]] ++
  σ.seen.reverse.zipIdx.map (fun ((p, op), k) => "seen" :: toString k :: producerTok p :: opToks op) ++
  [["pickedUp", boolTok (σ.seen.any (·.2.isPickedUp))], ["delivered", boolTok (σ.seen.any (·.2.isDelivered))]]

/-- Every op, each op with a ref with its reference and with `nil`. -/
def ops : List (P.Op String) :=
  [.ready, .pickedUp (some "p1"), .pickedUp none, .exception (some "x1"), .exception none,
   .resolved (some "x2"), .resolved none, .delivered (some "d1"), .delivered none,
   .cancel, .cancelConfirmed, .uncertain]

/-- The instance's events, the probe alphabet: every producer's every op with a fresh id at the
state's version; the envelope refusals in `apply/4`'s order, each alone and with every later flag
also wrong (the merchant, then the id, then the version); every producer's resend, of the state's
merchant and not; and a map without an id. -/
def events : List E :=
  P.producers.flatMap (fun p => ops.map (.send true true true p)) ++
  [.send false true true .commerce .cancel, .send false false false .commerce .cancel,
   .send true false true .commerce .cancel, .send true false false .commerce .cancel,
   .send true true false .commerce .cancel] ++
  [true, false].flatMap (fun own => P.producers.map (.resend own)) ++ [.malformed]

/-- `P`, `LastMile.apply/4` with refs as tokens, at the instance `I0`; `plain` is `new/2`. -/
def lastMileSpec : VectorSpec where
  State := S
  Event := E
  Verdict := P.Verdict
  instances := ["I0"]
  init s i := if s == "plain" && i == "I0" then some P.initial else none
  step := P.step
  decode := decode
  encode := verdictToks
  classes := classes
  code := code
  render := render
  inv σ := [decide (M.Obligation (P.sproj σ))]
  alphabet i := if i == "I0" then events.map eventToks else []
  accepts v := v == .accepted

/-- Whether `P` admits the event at the state, fenced. -/
def takes (σ : S) (e : E) : Bool := (P.step true σ e).1 == .accepted

/-- The refusals a walk also draws from: one event per envelope check, every producer's resend of
the state's merchant, a map without an id, and three events `transition/3` refuses at most
states, dispatch's `:cancel_confirmed` (the fence's) and `:picked_up` without a reference, and
commerce's `:ready`. -/
def sample : List E :=
  [.send false true true .commerce .cancel, .send true false true .commerce .cancel,
   .send true true false .commerce .cancel, .resend true .commerce, .resend true .dispatch,
   .resend true .observer, .malformed, .send true true true .dispatch .cancelConfirmed,
   .send true true true .dispatch (.pickedUp none), .send true true true .commerce .ready]

/-- What a walk draws from at a state: the events of the alphabet `P` admits there, fenced, in
order, then the events of `sample` it refuses there, so that a walk moves on about one step in five. -/
def choices (σ : S) : List E := events.filter (takes σ) ++ sample.filter (!takes σ ·)

/-- A state's presence class for `cover`: its phase, cancel request, `held?` and exception ref. -/
def presence (σ : S) : String :=
  line [phaseTok σ.phase, boolTok σ.cancelRequested, boolTok σ.held, refTok σ.exceptionRef]

/-- The committed file: depth 1 from `new/2`, probed walks, and the shortest accepted path to each
presence class. Every vector is guarded but depth 1's control half, where the fence cannot yet
differ: `LastMile` has no unfenced appender to fold a step the fence refuses. -/
def lastMileLink : Link where
  obligation := "dispatch_core.last_mile"
  specName := ``lastMileSpec
  spec := lastMileSpec
  choices i σ := if i == "I0" then choices σ else []
  tokens := eventToks
  inits := ["plain"]
  parts := [.walks { name := "walks", count := 128, len := 20, probes := 64 }, .cover "I0" 7 29]
  required := classes
  presence := presence

/-- How `M` reads `P`'s vectors for S1: `sproj` and `eproj`, which `P.step` does not call (D3). -/
def projection : Projection M.State M.Action where
  vectors := lastMileSpec
  sproj σ := pure (P.sproj σ)
  eproj _ e := pure (P.eproj e)

/-! ### Pins

What is pinned follows from the registry's conformance block, which names this module's
`lastMileLink` by its generator (`formal_vectors gen dispatch_core.last_mile`) and
`last_mile_vectors_hold` (restated in BizKitDispatchCoreLastMileCheck), whose statement reads
`lastMileSpec`; and from the sameness block, whose S1 link now reads `projection` through
`Codec.lastMile`. Each definition of this section those read is pinned whole, by one rule: a
function whose domain is not finite by `rfl` on its body restated (`refTok`, `ref?`, `flag`,
`producer?`, `opToks`, `op?`, `eventToks`, `decode`, `render`, `presence`, `takes` and `choices`),
and so are `lastMileSpec`'s fields, `lastMileLink`'s functions and parts and `projection`'s
fields; a function on a finite domain by a table at every constructor (`phaseTok`, `producerTok`,
`verdictToks` and `code`); a list spelled out (`refs`, `classes`, `ops`, `events`, `sample`, and
`Pins.pPhases` and `P.producers`, which the tables and `events` read). The tables at the
instance's tokens and at states (refs, flags and ops with refusals; `decode` at every event of the
alphabet, at another instance and on refusals; `render` and `presence` at every phase and at
states with every field set) illustrate and are not the pin: a table cannot tell apart two fields
it sets alike. `P.step`, `P.sproj` and `P.eproj` are pinned in BizKitDispatchCoreLastMile's
`Pins`; nothing here evaluates `P.step`, `P.sproj`, `P.eproj` or `M`: a pin on them would fail
this module's build under a recorded mutant of BizKitDispatchCoreLastMile.lean, a runner error,
not the kill of the link it names.
-/

-- The spec's fields, whole.
example : lastMileSpec.State = S := rfl
example : lastMileSpec.Event = E := rfl
example : lastMileSpec.Verdict = P.Verdict := rfl
example : lastMileSpec.step = (P.step : Bool → S → E → P.Verdict × S) := rfl
example : lastMileSpec.decode = decode := rfl
example : lastMileSpec.encode = verdictToks := rfl
example : lastMileSpec.classes = classes := rfl
example : lastMileSpec.code = code := rfl
example : lastMileSpec.render = render := rfl
example : lastMileSpec.inv = fun σ => [decide (M.Obligation (P.sproj σ))] := rfl
example : lastMileSpec.init = fun s i => if s == "plain" && i == "I0" then some P.initial else none := rfl
example : lastMileSpec.alphabet = fun i => if i == "I0" then events.map eventToks else [] := rfl
example : lastMileSpec.accepts = fun (v : P.Verdict) => v == .accepted := rfl
#guard lastMileSpec.instances == ["I0"]
#guard (lastMileSpec.init "plain" "I1").isNone && (lastMileSpec.init "seeded" "I0").isNone
#guard lastMileSpec.alphabet "I1" == []

-- Each definition of this section whose domain is not finite, whole: its body restated. The
-- tables below pin the finite ones at every constructor; at tokens and states they illustrate.
-- A restated `fun` with alternatives is in parentheses: run.py's sorry pass ends a statement at
-- a line that opens with `|`.
example : refTok = (fun
    | some r => r
    | none => "nil") := rfl
example : ref? = fun t =>
    if t == "nil" then some none else if refs.contains t then some (some t) else none := rfl
example : flag = fun yes no t =>
    if t == yes then some true else if t == no then some false else none := rfl
example : producer? = (fun
    | "commerce" => some .commerce
    | "dispatch" => some .dispatch
    | "observer" => some .observer
    | _ => none) := rfl
example : opToks = (fun
    | .ready => ["ready"]
    | .pickedUp r => ["picked_up", refTok r]
    | .exception r => ["exception", refTok r]
    | .resolved r => ["resolved", refTok r]
    | .delivered r => ["delivered", refTok r]
    | .cancel => ["cancel"]
    | .cancelConfirmed => ["cancel_confirmed"]
    | .uncertain => ["uncertain"]) := rfl
example : op? = (fun
    | ["ready"] => some .ready
    | ["picked_up", r] => (ref? r).map .pickedUp
    | ["exception", r] => (ref? r).map .exception
    | ["resolved", r] => (ref? r).map .resolved
    | ["delivered", r] => (ref? r).map .delivered
    | ["cancel"] => some .cancel
    | ["cancel_confirmed"] => some .cancelConfirmed
    | ["uncertain"] => some .uncertain
    | _ => none) := rfl
example : eventToks = (fun
    | .send own idOk current p op =>
      ["send", if own then "own" else "other", if idOk then "id" else "noid",
        if current then "current" else "stale", producerTok p] ++ opToks op
    | .resend own p => ["resend", if own then "own" else "other", producerTok p]
    | .malformed => ["malformed"]) := rfl
example : decode = (fun
    | "I0", "send" :: o :: i :: c :: p :: op => do
      return .send (← flag "own" "other" o) (← flag "id" "noid" i) (← flag "current" "stale" c)
        (← producer? p) (← op? op)
    | "I0", ["resend", o, p] => do return .resend (← flag "own" "other" o) (← producer? p)
    | "I0", ["malformed"] => some .malformed
    | _, _ => none) := rfl
example : render = fun σ =>
    [["phase", phaseTok σ.phase], ["pickup_ref", refTok σ.pickupRef],
     ["delivery_proof_ref", refTok σ.deliveryProofRef], ["exception_ref", refTok σ.exceptionRef],
     ["cancel_requested?", boolTok σ.cancelRequested], ["held?", boolTok σ.held],
     ["version", toString σ.seen.length]] ++
    σ.seen.reverse.zipIdx.map (fun ((p, op), k) => "seen" :: toString k :: producerTok p :: opToks op) ++
    [["pickedUp", boolTok (σ.seen.any (·.2.isPickedUp))],
     ["delivered", boolTok (σ.seen.any (·.2.isDelivered))]] := rfl
example : presence = fun σ =>
    line [phaseTok σ.phase, boolTok σ.cancelRequested, boolTok σ.held, refTok σ.exceptionRef] := rfl

-- The constructors' tokens and codes, and every verdict once: the registry's verdict classes.
-- The lists the tables read are spelled out, so that each table is at every constructor.
example : Pins.pPhases =
    [.awaitingReady, .readyForPickup, .inTransit, .exception, .delivered, .cancelled] := rfl
example : P.producers = [.commerce, .dispatch, .observer] := rfl
#guard Pins.pPhases.map phaseTok ==
  ["awaiting_ready", "ready_for_pickup", "in_transit", "exception", "delivered", "cancelled"]
#guard P.producers.map producerTok == ["commerce", "dispatch", "observer"]
#guard ["commerce", "dispatch", "observer", "kitchen", ""].map producer? ==
  [some .commerce, some .dispatch, some .observer, none, none]
example : classes = [.accepted, .duplicate, .wrongMerchant, .invalidReference, .idempotencyConflict,
    .staleLastMileVersion, .terminalDelivery, .requiresTransportResolution, .invalidTransitionOrAuthority,
    .invalidLastMileEvent] := rfl
#guard classes.map verdictToks == [["ok"], ["duplicate"], ["wrong_merchant"], ["invalid_reference"],
  ["idempotency_conflict"], ["stale_last_mile_version"], ["terminal_delivery"],
  ["requires_transport_resolution"], ["invalid_transition_or_authority"], ["invalid_last_mile_event"]]
#guard classes.map code == ["ok", "du", "wm", "ir", "ic", "sv", "td", "rt", "ia", "ie"]

-- Refs, flags and ops at every token of the instance, with refusals.
example : refs = ["p1", "x1", "x2", "d1"] := rfl
#guard [none, some "p1", some "x1", some "x2", some "d1"].map refTok == ["nil", "p1", "x1", "x2", "d1"]
#guard ["nil", "p1", "x1", "x2", "d1", "p2", "", "none"].map ref? ==
  [some none, some (some "p1"), some (some "x1"), some (some "x2"), some (some "d1"), none, none, none]
#guard [("own", "other"), ("id", "noid"), ("current", "stale")].all fun (yes, no) =>
  [yes, no, "x"].map (flag yes no) == [some true, some false, none]
#guard ops.map opToks == [["ready"], ["picked_up", "p1"], ["picked_up", "nil"], ["exception", "x1"],
  ["exception", "nil"], ["resolved", "x2"], ["resolved", "nil"], ["delivered", "d1"], ["delivered", "nil"],
  ["cancel"], ["cancel_confirmed"], ["uncertain"]]
#guard ops.all fun op => op? (opToks op) == some op
#guard [["ready", "p1"], ["picked_up"], ["picked_up", "p2"], ["cancel", "nil"], ["held"], []].all
  (op? · |>.isNone)

-- The alphabet, the refusals a walk draws from, and `decode` at every event of the alphabet, at
-- another instance, and on events that are not the instance's.
#guard events.map (line ∘ eventToks) ==
  ["send own id current commerce ready", "send own id current commerce picked_up p1",
   "send own id current commerce picked_up nil", "send own id current commerce exception x1",
   "send own id current commerce exception nil", "send own id current commerce resolved x2",
   "send own id current commerce resolved nil", "send own id current commerce delivered d1",
   "send own id current commerce delivered nil", "send own id current commerce cancel",
   "send own id current commerce cancel_confirmed", "send own id current commerce uncertain",
   "send own id current dispatch ready", "send own id current dispatch picked_up p1",
   "send own id current dispatch picked_up nil", "send own id current dispatch exception x1",
   "send own id current dispatch exception nil", "send own id current dispatch resolved x2",
   "send own id current dispatch resolved nil", "send own id current dispatch delivered d1",
   "send own id current dispatch delivered nil", "send own id current dispatch cancel",
   "send own id current dispatch cancel_confirmed", "send own id current dispatch uncertain",
   "send own id current observer ready", "send own id current observer picked_up p1",
   "send own id current observer picked_up nil", "send own id current observer exception x1",
   "send own id current observer exception nil", "send own id current observer resolved x2",
   "send own id current observer resolved nil", "send own id current observer delivered d1",
   "send own id current observer delivered nil", "send own id current observer cancel",
   "send own id current observer cancel_confirmed", "send own id current observer uncertain",
   "send other id current commerce cancel", "send other noid stale commerce cancel",
   "send own noid current commerce cancel", "send own noid stale commerce cancel",
   "send own id stale commerce cancel", "resend own commerce", "resend own dispatch", "resend own observer",
   "resend other commerce", "resend other dispatch", "resend other observer", "malformed"]
#guard sample.map (line ∘ eventToks) ==
  ["send other id current commerce cancel", "send own noid current commerce cancel",
   "send own id stale commerce cancel", "resend own commerce", "resend own dispatch", "resend own observer",
   "malformed", "send own id current dispatch cancel_confirmed",
   "send own id current dispatch picked_up nil", "send own id current commerce ready"]
#guard events.all fun e => decode "I0" (eventToks e) == some e && decode "I1" (eventToks e) == none
#guard [["send", "own", "id", "current", "commerce"], ["send", "mine", "id", "current", "commerce", "ready"],
  ["send", "own", "ids", "current", "commerce", "ready"], ["send", "own", "id", "now", "commerce", "ready"],
  ["send", "own", "id", "current", "kitchen", "ready"],
  ["send", "own", "id", "current", "commerce", "picked_up", "p2"],
  ["resend", "own"], ["resend", "own", "commerce", "x"], ["resend", "mine", "commerce"], ["malformed", "x"],
  ["stutter"], []].all (decode "I0" · |>.isNone)

-- `render` and `presence` illustrated at a table of states: every phase with nothing set, and
-- states with every field set, in admission order, and each ghost.
#guard Pins.pPhases.all fun ph =>
  render ⟨ph, none, none, none, false, false, []⟩ == [["phase", phaseTok ph], ["pickup_ref", "nil"],
    ["delivery_proof_ref", "nil"], ["exception_ref", "nil"], ["cancel_requested?", "false"],
    ["held?", "false"], ["version", "0"], ["pickedUp", "false"], ["delivered", "false"]] &&
  presence ⟨ph, none, none, none, false, false, []⟩ == s!"{phaseTok ph} false false nil"
#guard
  let σ : S := ⟨.exception, some "p1", none, some "x2", true, true,
    [(.dispatch, .resolved (some "x2")), (.dispatch, .exception (some "x1")), (.observer, .uncertain),
     (.dispatch, .pickedUp (some "p1")), (.commerce, .cancel), (.commerce, .ready)]⟩
  render σ == [["phase", "exception"], ["pickup_ref", "p1"], ["delivery_proof_ref", "nil"],
    ["exception_ref", "x2"], ["cancel_requested?", "true"], ["held?", "true"], ["version", "6"],
    ["seen", "0", "commerce", "ready"], ["seen", "1", "commerce", "cancel"],
    ["seen", "2", "dispatch", "picked_up", "p1"], ["seen", "3", "observer", "uncertain"],
    ["seen", "4", "dispatch", "exception", "x1"], ["seen", "5", "dispatch", "resolved", "x2"],
    ["pickedUp", "true"], ["delivered", "false"]] &&
  presence σ == "exception true true x2"
#guard
  let σ : S := ⟨.delivered, some "p1", some "d1", none, false, false,
    [(.dispatch, .delivered (some "d1")), (.dispatch, .pickedUp (some "p1")), (.commerce, .ready)]⟩
  render σ == [["phase", "delivered"], ["pickup_ref", "p1"], ["delivery_proof_ref", "d1"],
    ["exception_ref", "nil"], ["cancel_requested?", "false"], ["held?", "false"], ["version", "3"],
    ["seen", "0", "commerce", "ready"], ["seen", "1", "dispatch", "picked_up", "p1"],
    ["seen", "2", "dispatch", "delivered", "d1"], ["pickedUp", "true"], ["delivered", "true"]] &&
  presence σ == "delivered false false nil"

-- The walks' choices and the link, whole.
example : takes = fun σ e => (P.step true σ e).1 == .accepted := rfl
example : choices = fun σ => events.filter (takes σ) ++ sample.filter (!takes σ ·) := rfl
example : lastMileLink.spec = lastMileSpec := rfl
example : lastMileLink.choices = fun i σ => if i == "I0" then choices σ else [] := rfl
example : lastMileLink.tokens = eventToks := rfl
example : lastMileLink.required = classes := rfl
example : lastMileLink.presence = presence := rfl
example : lastMileLink.twins = fun _ => [] := rfl
example : lastMileLink.parts =
    [.walks { name := "walks", count := 128, len := 20, probes := 64 }, .cover "I0" 7 29] := rfl
#guard (lastMileLink.obligation, lastMileLink.specName, lastMileLink.inits, lastMileLink.tables) ==
  ("dispatch_core.last_mile", `BizKitDispatchCoreLastMile.Conformance.lastMileSpec, ["plain"], [])
#guard lastMileLink.parts.map Part.plan == ["walks=128x20 probes=64", "cover=29x<=7"]

-- How S1 reads `P`'s vectors.
example : projection.vectors = lastMileSpec := rfl
example : projection.sproj = fun σ => pure (P.sproj σ) := rfl
example : projection.eproj = fun _ e => pure (P.eproj e) := rfl

end BizKitDispatchCoreLastMile.Conformance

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
  projection := some Conformance.projection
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
example : lastMile.projection = some Conformance.projection := rfl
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
