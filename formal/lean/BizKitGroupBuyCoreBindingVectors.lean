import BizKitGroupBuyCoreBinding

/-!
# BizKitGroupBuyCoreBindingVectors — the binding round's vectors and its twin's codec

`Conformance.bindingSpec` is `P` (BizKitGroupBuyCoreBinding), `BindingRound.apply/4` at the
instance offer and `now` with buyers and pledge ids as tokens, as a `BizKitVectors.VectorSpec` at
the instance `I0`: its events, verdicts, state lines and probe alphabet. `Conformance.bindingLink`
is the committed file apps/group_buy_core/test/fixtures/formal/binding.vec (`formal_vectors gen
group_buy_core.binding`), which BizKitGroupBuyCoreBindingCheck checks in the kernel and
GroupBuyCore's formal test replays through `apply/4`; `Conformance.projection` is how `M` reads
it for S1 (`sproj`, `eproj`). Its section's header says what is pinned there.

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
buyer's literal, `pledgeCross("a")`, and itf.py writes the pick as `b=a`. Its `projection` is
`Conformance.projection`: S1 checks every step of the committed file.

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
  `pairs`, `projection` (`Conformance.projection`, whose fields that section pins),
  `decodeState`, `decodeAction`, `leanState` and `leanAction`; the predicates the links read
  (`SamenessSpec.predicates`), `obligation` and the negated witness.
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

/-! ## P's vectors -/

namespace BizKitGroupBuyCoreBinding.Conformance

/-- `P`'s states and events. -/
abbrev S := P.State
abbrev E := P.Event

/-- The instance's buyers: Quint's `BUYERS` and a fourth, `d`, whose pledge can find the round
full (the instance offer's capacity is 3 units, one a pledge). -/
def buyers : List String := ["a", "b", "c", "d"]

/-- The instance's pledge ids, one a buyer's own. -/
def ids : List String := ["pa", "pb", "pc", "pd"]

-- The event helpers are the ones BizKitGroupBuyCoreBinding's `Pins` writes its runs with: a
-- buyer's own pledge id (`idOf`), its pledge with every check passed (`okPledge`), and a command
-- under a fresh identifier, with exactly its op's keys, at the state's version (`ok`).
open Pins (idOf okPledge ok)

/-- A token that is one of `among`. -/
def atom (among : List String) (t : String) : Option String := if among.contains t then some t else none

/-- `yes` is true, `no` false. -/
def flag (yes no t : String) : Option Bool :=
  if t == yes then some true else if t == no then some false else none

/-- A price ceiling as a token: at least the first tier's price, below it, or no valid ceiling. -/
def capTok : P.Cap → String
  | .ok => "ok"
  | .below => "below"
  | .invalid => "nocap"

def cap? : String → Option P.Cap
  | "ok" => some .ok
  | "below" => some .below
  | "nocap" => some .invalid
  | _ => none

/-- `pledge <buyer> <id> ev|noev <cap> live|expired valid|invalid`, `withdraw <buyer> <id> ev|noev`. -/
def cmdToks : P.Cmd → List String
  | .pledge b i ev cap live valid =>
    ["pledge", b, i, if ev then "ev" else "noev", capTok cap, if live then "live" else "expired",
     if valid then "valid" else "invalid"]
  | .withdraw b i ev => ["withdraw", b, i, if ev then "ev" else "noev"]

/-- The command the tokens name; its buyer and id must be the instance's. -/
def cmd? : List String → Option P.Cmd
  | ["pledge", b, i, ev, c, l, v] => do
    return .pledge (← atom buyers b) (← atom ids i) (← flag "ev" "noev" ev) (← cap? c)
      (← flag "live" "expired" l) (← flag "valid" "invalid" v)
  | ["withdraw", b, i, ev] => do return .withdraw (← atom buyers b) (← atom ids i) (← flag "ev" "noev" ev)
  | _ => none

/-- `send <actor> id|noid exact|loose current|stale <command>`, `resend <actor> same|other`,
`malformed`. -/
def eventToks : E → List String
  | .send a idOk exact current c =>
    ["send", a, if idOk then "id" else "noid", if exact then "exact" else "loose",
     if current then "current" else "stale"] ++ cmdToks c
  | .resend a same => ["resend", a, if same then "same" else "other"]
  | .malformed => ["malformed"]

/-- The event an instance's tokens name; every atom must be the instance's. -/
def decode : String → List String → Option E
  | "I0", "send" :: a :: i :: x :: c :: cmd => do
    return .send (← atom buyers a) (← flag "id" "noid" i) (← flag "exact" "loose" x)
      (← flag "current" "stale" c) (← cmd? cmd)
  | "I0", ["resend", a, s] => do return .resend (← atom buyers a) (← flag "same" "other" s)
  | "I0", ["malformed"] => some .malformed
  | _, _ => none

/-- A verdict as `apply/4`'s outcome: `ok` for `{:ok, _, :accepted}` (the reader's admitted
class), `duplicate` for `{:ok, _, :duplicate}`, else the error atom. -/
def verdictToks : P.Verdict → List String
  | .accepted => ["ok"]
  | .duplicate => ["duplicate"]
  | .invalidBindingCommand => ["invalid_binding_command"]
  | .invalidIdentifier => ["invalid_identifier"]
  | .idempotencyConflict => ["idempotency_conflict"]
  | .staleBindingVersion => ["stale_binding_version"]
  | .unauthorizedOrExpiredPledge => ["unauthorized_or_expired_pledge"]
  | .invalidPledge => ["invalid_pledge"]
  | .priceCeilingBelowActivationTier => ["price_ceiling_below_activation_tier"]
  | .expiredPledge => ["expired_pledge"]
  | .alreadyBinding => ["already_binding"]
  | .duplicateMemberPledge => ["duplicate_member_pledge"]
  | .invalidPledges => ["invalid_pledges"]
  | .duplicatePledge => ["duplicate_pledge"]
  | .oversubscribed => ["oversubscribed"]
  | .bindingPledgeCannotBeWithdrawn => ["binding_pledge_cannot_be_withdrawn"]
  | .unknownOrUnauthorizedPledge => ["unknown_or_unauthorized_pledge"]

/-- Every verdict of `P`, in `P.Verdict`'s order. -/
def classes : List P.Verdict :=
  [.accepted, .duplicate, .invalidBindingCommand, .invalidIdentifier, .idempotencyConflict,
   .staleBindingVersion, .unauthorizedOrExpiredPledge, .invalidPledge, .priceCeilingBelowActivationTier,
   .expiredPledge, .alreadyBinding, .duplicateMemberPledge, .invalidPledges, .duplicatePledge,
   .oversubscribed, .bindingPledgeCannotBeWithdrawn, .unknownOrUnauthorizedPledge]

/-- A verdict's probe code. -/
def code : P.Verdict → String
  | .accepted => "ok"
  | .duplicate => "du"
  | .invalidBindingCommand => "bc"
  | .invalidIdentifier => "ii"
  | .idempotencyConflict => "ic"
  | .staleBindingVersion => "sv"
  | .unauthorizedOrExpiredPledge => "ue"
  | .invalidPledge => "ip"
  | .priceCeilingBelowActivationTier => "pc"
  | .expiredPledge => "ep"
  | .alreadyBinding => "ab"
  | .duplicateMemberPledge => "dm"
  | .invalidPledges => "is"
  | .duplicatePledge => "dp"
  | .oversubscribed => "os"
  | .bindingPledgeCannotBeWithdrawn => "bw"
  | .unknownOrUnauthorizedPledge => "uu"

/-- The state as `BindingRound`'s fields: whether it is activated, the version (how many commands
were admitted), each pledge's buyer and id, and each admitted command with its admission index
(its `expected_version`) and actor; then the ghost `boundAtActivation`, the pledges the activating
quote covered, of which the code keeps only the quote's hash. -/
def render (σ : S) : Lines :=
  [["activated", boolTok σ.activated.isSome], ["version", toString σ.seen.length]] ++
  σ.pledges.map (fun p => ["pledges", p.buyer, p.id]) ++
  σ.seen.reverse.zipIdx.map (fun ((a, c), k) => "seen" :: toString k :: a :: cmdToks c) ++
  (σ.activated.getD []).map (fun p => ["boundAtActivation", p.buyer, p.id])

/-- Each buyer's own pledge and own withdrawal. -/
def moves : List E :=
  buyers.map (fun b => ok b (okPledge b)) ++ buyers.map (fun b => ok b (.withdraw b (idOf b) true))

/-- a's own pledge where the checks of `apply/4`'s envelope that `fails` names fail, in its order:
the id (0), the keys (1), the version (2). -/
def envelopeFailing (fails : Nat → Bool) : E := .send "a" (!fails 0) (!fails 1) (!fails 2) (okPledge "a")

/-- A pledge a sends, where the pledge checks of `transition/4` that `fails` names fail, in its
order: the evidence (0), the buyer (1: b's pledge, not a's), the ceiling, invalid (2) or below
(3), the expiry (4) and the pledge's validity (5). Its id is its buyer's own. -/
def pledgeFailing (fails : Nat → Bool) : E :=
  let b := if fails 1 then "b" else "a"
  ok "a" (.pledge b (idOf b) (!fails 0) (if fails 2 then .invalid else if fails 3 then .below else .ok)
    (!fails 4) (!fails 5))

/-- Of a chain of `n` checks, the events `failing` gives with each check failing alone, in order. -/
def alone (n : Nat) (failing : (Nat → Bool) → E) : List E := (List.range n).map fun i => failing (· == i)

/-- Of a chain of `n` checks, the events `failing` gives with each check failing alone and then
with every later check failing too, in order; the last check has no later one. -/
def chain (n : Nat) (failing : (Nat → Bool) → E) : List E :=
  (List.range n).flatMap fun i => failing (· == i) :: if i + 1 < n then [failing (i ≤ ·)] else []

/-- a's own pledge under b's id, valid or not. -/
def underOthersId (valid : Bool) : E := ok "a" (.pledge "a" (idOf "b") true .ok true valid)

/-- a's withdrawals of b's pledge, of its own under b's id, and of its own without evidence. -/
def withdrawals : List E :=
  [ok "a" (.withdraw "b" (idOf "b") true), ok "a" (.withdraw "a" (idOf "b") true),
   ok "a" (.withdraw "a" (idOf "a") false)]

/-- Each buyer's resend, of the stored command and of another. -/
def resends : List E := buyers.flatMap fun b => [.resend b true, .resend b false]

/-- The instance's events, the probe alphabet: `moves`; `apply/4`'s envelope refusals and
`transition/4`'s pledge refusals, each in its order, alone and with every later check also
failing (`chain`); a's pledge under b's id, invalid and valid; a's `withdrawals`; `resends`; and
an empty map. -/
def events : List E :=
  moves ++ chain 3 envelopeFailing ++ chain 6 pledgeFailing ++ [false, true].map underOthersId ++
    withdrawals ++ resends ++ [.malformed]

/-- `P`, `BindingRound.apply/4` at the instance offer and `now`, at the instance `I0`; `plain`
is `new/2`. -/
def bindingSpec : VectorSpec where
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

/-- What a walk draws from besides what it takes, each a member of `events`: `moves`; each
envelope check and each pledge check failing alone (`alone`); a's pledge under b's id, valid;
a's withdrawal of b's pledge, the first of `withdrawals`; each buyer's resend of the stored
command, then a's of another; and an empty map. -/
def sample : List E :=
  moves ++ alone 3 envelopeFailing ++ alone 6 pledgeFailing ++ [underOthersId true] ++
    withdrawals.take 1 ++ buyers.map (.resend · true) ++ [.resend "a" false, .malformed]

/-- What a walk draws from at a state: the events of the alphabet `P` admits there, fenced, in
order, then the events of `sample` it refuses there. -/
def choices (σ : S) : List E := events.filter (takes σ) ++ sample.filter (!takes σ ·)

/-- A state's presence class for `cover`: each buyer's standing, bound at activation, pledged, or
neither. -/
def presence (σ : S) : String :=
  line (buyers.map fun b =>
    if ((σ.activated.getD []).map (·.buyer)).contains b then "bound"
    else if (σ.pledges.map (·.buyer)).contains b then "pledged" else "none")

/-- The committed file: depth 1 from `new/2`, probed walks, and the shortest accepted path to each
presence class. Every vector is guarded but depth 1's control half, where the fence cannot yet
differ: `BindingRound` has no unfenced appender to fold a step the fence refuses. -/
def bindingLink : Link where
  obligation := "group_buy_core.binding"
  specName := ``bindingSpec
  spec := bindingSpec
  choices i σ := if i == "I0" then choices σ else []
  tokens := eventToks
  inits := ["plain"]
  parts := [.walks { name := "walks", count := 128, len := 20, probes := 64 }, .cover "I0" 3 22]
  required := classes
  presence := presence

/-- How `M` reads `P`'s vectors for S1: `sproj` and `eproj`, which `P.step` does not call (D3). -/
def projection : Projection M.State M.Action where
  vectors := bindingSpec
  sproj σ := pure (P.sproj σ)
  eproj σ e := pure (P.eproj σ e)

/-! ### Pins

What is pinned follows from the registry blocks this commit adds or changes, not from findings:
the conformance block, which names this section's `bindingLink` by its generator (`formal_vectors
gen group_buy_core.binding`) and `binding_vectors_hold` (restated in
BizKitGroupBuyCoreBindingCheck), whose statement reads `bindingSpec`; and the sameness block,
whose S1 link now reads `projection` through `Codec.binding`. Each definition those read,
transitively, of this section or of the helpers it takes from BizKitGroupBuyCoreBinding's `Pins`
(`idOf`, `okPledge`, `ok`), is pinned whole, by the rule of that `Pins`:

* A definition over a finite domain, by a table at every point of it: `capTok` at every `P.Cap`,
  `verdictToks` and `code` at every `P.Verdict`, each list of constructors shown to hold every
  one; `underOthersId` at both booleans, by its tokens.
* A definition over an infinite domain (any string is a buyer, an id or a token, any list a
  history, any set of checks the ones that fail), by a theorem over every argument that equates
  it with a second transcription: `rfl` against its body restated (`idOf`, `okPledge`, `ok`,
  `atom`, `flag`, `cap?`, `cmdToks`, `cmd?`, `eventToks`, `decode`, `render`, `presence`,
  `envelopeFailing`, `pledgeFailing`, `alone`, `chain`, `takes` and `choices`), and so
  `bindingSpec`'s fields, `bindingLink`'s functions and parts and `projection`'s fields.
* A list, spelled out: `buyers`, `ids` and `classes`; the alphabet's groups by their tokens, each
  once (`moves`, the chains of envelope and pledge checks, `withdrawals`, `resends`); `events`
  and `sample` by `rfl` against their compositions of those groups, and `decode` reads each event
  back.

The tables at tokens and states (`flag`, `cap?`, `cmd?` and `decode` with refusals, `decode` at
every event of the alphabet and at another instance, `render` and `presence` at states) are
checks on top, not the pin: a table over part of an infinite domain pins nothing whole.
`P.step`, `P.sproj` and `P.eproj` are pinned in BizKitGroupBuyCoreBinding's `Pins` (`step` by
`Code.step_oracle`, `sproj` and `eproj` by `rfl`). Nothing here evaluates `P.step`, `P.sproj`,
`P.eproj` or `M`: a pin on them would fail this module's build under a recorded mutant of
BizKitGroupBuyCoreBinding.lean, a runner error, not the kill of the link it names.
-/

-- The spec's fields, whole.
example : bindingSpec.State = S := rfl
example : bindingSpec.Event = E := rfl
example : bindingSpec.Verdict = P.Verdict := rfl
example : bindingSpec.step = (P.step : Bool → S → E → P.Verdict × S) := rfl
example : bindingSpec.decode = decode := rfl
example : bindingSpec.encode = verdictToks := rfl
example : bindingSpec.classes = classes := rfl
example : bindingSpec.code = code := rfl
example : bindingSpec.render = render := rfl
example : bindingSpec.inv = fun σ => [decide (M.Obligation (P.sproj σ))] := rfl
example : bindingSpec.init = fun s i => if s == "plain" && i == "I0" then some P.initial else none := rfl
example : bindingSpec.alphabet = fun i => if i == "I0" then events.map eventToks else [] := rfl
example : bindingSpec.accepts = fun (v : P.Verdict) => v == .accepted := rfl
#guard bindingSpec.instances == ["I0"]
#guard (bindingSpec.init "plain" "I1").isNone && (bindingSpec.init "seeded" "I0").isNone
#guard bindingSpec.alphabet "I1" == []

-- Each definition of this section whose domain is not finite, and each helper it takes from
-- `Pins`, whole: its body restated; then `events` and `sample`, whole, as their compositions of
-- the groups. The tables below pin the finite ones at every constructor and the groups by their
-- tokens; at tokens and states they are checks.
-- A restated `fun` with alternatives is in parentheses: run.py's sorry pass ends a statement at
-- a line that opens with `|`.
example : idOf = (fun
    | "a" => "pa"
    | "b" => "pb"
    | "c" => "pc"
    | "d" => "pd"
    | _ => "px") := rfl
example : atom = fun among t => if among.contains t then some t else none := rfl
example : flag = fun yes no t => if t == yes then some true else if t == no then some false else none := rfl
example : cap? = (fun
    | "ok" => some .ok
    | "below" => some .below
    | "nocap" => some .invalid
    | _ => none) := rfl
example : cmdToks = (fun
    | .pledge b i ev cap live valid =>
      ["pledge", b, i, if ev then "ev" else "noev", capTok cap, if live then "live" else "expired",
       if valid then "valid" else "invalid"]
    | .withdraw b i ev => ["withdraw", b, i, if ev then "ev" else "noev"]) := rfl
example : cmd? = (fun
    | ["pledge", b, i, ev, c, l, v] => do
      return .pledge (← atom buyers b) (← atom ids i) (← flag "ev" "noev" ev) (← cap? c)
        (← flag "live" "expired" l) (← flag "valid" "invalid" v)
    | ["withdraw", b, i, ev] => do return .withdraw (← atom buyers b) (← atom ids i) (← flag "ev" "noev" ev)
    | _ => none) := rfl
example : eventToks = (fun
    | .send a idOk exact current c =>
      ["send", a, if idOk then "id" else "noid", if exact then "exact" else "loose",
       if current then "current" else "stale"] ++ cmdToks c
    | .resend a same => ["resend", a, if same then "same" else "other"]
    | .malformed => ["malformed"]) := rfl
example : decode = (fun
    | "I0", "send" :: a :: i :: x :: c :: cmd => do
      return .send (← atom buyers a) (← flag "id" "noid" i) (← flag "exact" "loose" x)
        (← flag "current" "stale" c) (← cmd? cmd)
    | "I0", ["resend", a, s] => do return .resend (← atom buyers a) (← flag "same" "other" s)
    | "I0", ["malformed"] => some .malformed
    | _, _ => none) := rfl
example : render = fun σ =>
    [["activated", boolTok σ.activated.isSome], ["version", toString σ.seen.length]] ++
    σ.pledges.map (fun p => ["pledges", p.buyer, p.id]) ++
    σ.seen.reverse.zipIdx.map (fun ((a, c), k) => "seen" :: toString k :: a :: cmdToks c) ++
    (σ.activated.getD []).map (fun p => ["boundAtActivation", p.buyer, p.id]) := rfl
example : presence = fun σ =>
    line (buyers.map fun b =>
      if ((σ.activated.getD []).map (·.buyer)).contains b then "bound"
      else if (σ.pledges.map (·.buyer)).contains b then "pledged" else "none") := rfl
example : okPledge = fun b => .pledge b (idOf b) true .ok true true := rfl
example : ok = fun a c => .send a true true true c := rfl
example : envelopeFailing = fun fails => .send "a" (!fails 0) (!fails 1) (!fails 2) (okPledge "a") := rfl
example : pledgeFailing = fun fails =>
    let b := if fails 1 then "b" else "a"
    ok "a" (.pledge b (idOf b) (!fails 0) (if fails 2 then .invalid else if fails 3 then .below else .ok)
      (!fails 4) (!fails 5)) := rfl
example : alone = fun n failing => (List.range n).map fun i => failing (· == i) := rfl
example : chain = fun n failing =>
    (List.range n).flatMap fun i => failing (· == i) :: if i + 1 < n then [failing (i ≤ ·)] else [] := rfl
example : events = moves ++ chain 3 envelopeFailing ++ chain 6 pledgeFailing ++
    [false, true].map underOthersId ++ withdrawals ++ resends ++ [.malformed] := rfl
example : sample = moves ++ alone 3 envelopeFailing ++ alone 6 pledgeFailing ++ [underOthersId true] ++
    withdrawals.take 1 ++ buyers.map (.resend · true) ++ [.resend "a" false, .malformed] := rfl

-- The constructors' tokens and codes, and every verdict once: the registry's verdict classes.
-- Each list a table reads holds every constructor, so that each table is at every one.
example (c : P.Cap) : c ∈ [P.Cap.ok, .below, .invalid] := by cases c <;> simp
#guard [P.Cap.ok, .below, .invalid].map capTok == ["ok", "below", "nocap"]
#guard ["ok", "below", "nocap", "invalid", "", "OK"].map cap? ==
  [some .ok, some .below, some .invalid, none, none, none]
example : classes = [.accepted, .duplicate, .invalidBindingCommand, .invalidIdentifier, .idempotencyConflict,
    .staleBindingVersion, .unauthorizedOrExpiredPledge, .invalidPledge, .priceCeilingBelowActivationTier,
    .expiredPledge, .alreadyBinding, .duplicateMemberPledge, .invalidPledges, .duplicatePledge,
    .oversubscribed, .bindingPledgeCannotBeWithdrawn, .unknownOrUnauthorizedPledge] := rfl
example (v : P.Verdict) : v ∈ classes := by cases v <;> simp [classes]
#guard classes.map verdictToks == [["ok"], ["duplicate"], ["invalid_binding_command"], ["invalid_identifier"],
  ["idempotency_conflict"], ["stale_binding_version"], ["unauthorized_or_expired_pledge"], ["invalid_pledge"],
  ["price_ceiling_below_activation_tier"], ["expired_pledge"], ["already_binding"], ["duplicate_member_pledge"],
  ["invalid_pledges"], ["duplicate_pledge"], ["oversubscribed"], ["binding_pledge_cannot_be_withdrawn"],
  ["unknown_or_unauthorized_pledge"]]
#guard classes.map code ==
  ["ok", "du", "bc", "ii", "ic", "sv", "ue", "ip", "pc", "ep", "ab", "dm", "is", "dp", "os", "bw", "uu"]

-- Buyers, ids, flags and commands at every token of the instance, with refusals.
example : buyers = ["a", "b", "c", "d"] := rfl
example : ids = ["pa", "pb", "pc", "pd"] := rfl
#guard buyers.map idOf == ids
#guard ["a", "b", "c", "d", "e", "", "A", "pa"].map (atom buyers) ==
  [some "a", some "b", some "c", some "d", none, none, none, none]
#guard ["pa", "pb", "pc", "pd", "pe", "", "a"].map (atom ids) ==
  [some "pa", some "pb", some "pc", some "pd", none, none, none]
#guard [("ev", "noev"), ("live", "expired"), ("valid", "invalid"), ("id", "noid"), ("exact", "loose"),
    ("current", "stale"), ("same", "other")].all fun (yes, no) =>
  [yes, no, "x"].map (flag yes no) == [some true, some false, none]
#guard [P.Cmd.pledge "a" "pb" false .below false true, .withdraw "d" "pc" false].map cmdToks ==
  [["pledge", "a", "pb", "noev", "below", "expired", "valid"], ["withdraw", "d", "pc", "noev"]]
#guard [["pledge", "a", "pa", "ev", "ok", "live"], ["pledge", "e", "pa", "ev", "ok", "live", "valid"],
  ["pledge", "a", "px", "ev", "ok", "live", "valid"], ["pledge", "a", "pa", "yes", "ok", "live", "valid"],
  ["pledge", "a", "pa", "ev", "high", "live", "valid"], ["pledge", "a", "pa", "ev", "ok", "now", "valid"],
  ["pledge", "a", "pa", "ev", "ok", "live", "signed"], ["withdraw", "a", "pa"], ["withdraw", "e", "pa", "ev"],
  ["withdraw", "a", "pa", "ev", "x"], ["cancel", "a", "pa", "ev"], []].all (cmd? · |>.isNone)

-- The alphabet's groups by their tokens, each once; `events` and `sample` are their compositions
-- above. Then `sample` within `events`, and `decode` at every event of the alphabet, at another
-- instance, and on events that are not the instance's.
#guard moves.map (line ∘ eventToks) ==
  ["send a id exact current pledge a pa ev ok live valid", "send b id exact current pledge b pb ev ok live valid",
   "send c id exact current pledge c pc ev ok live valid", "send d id exact current pledge d pd ev ok live valid",
   "send a id exact current withdraw a pa ev", "send b id exact current withdraw b pb ev",
   "send c id exact current withdraw c pc ev", "send d id exact current withdraw d pd ev"]
#guard (chain 3 envelopeFailing).map (line ∘ eventToks) ==
  ["send a noid exact current pledge a pa ev ok live valid", "send a noid loose stale pledge a pa ev ok live valid",
   "send a id loose current pledge a pa ev ok live valid", "send a id loose stale pledge a pa ev ok live valid",
   "send a id exact stale pledge a pa ev ok live valid"]
#guard (chain 6 pledgeFailing).map (line ∘ eventToks) ==
  ["send a id exact current pledge a pa noev ok live valid",
   "send a id exact current pledge b pb noev nocap expired invalid",
   "send a id exact current pledge b pb ev ok live valid",
   "send a id exact current pledge b pb ev nocap expired invalid",
   "send a id exact current pledge a pa ev nocap live valid",
   "send a id exact current pledge a pa ev nocap expired invalid",
   "send a id exact current pledge a pa ev below live valid",
   "send a id exact current pledge a pa ev below expired invalid",
   "send a id exact current pledge a pa ev ok expired valid",
   "send a id exact current pledge a pa ev ok expired invalid",
   "send a id exact current pledge a pa ev ok live invalid"]
#guard ([false, true].map underOthersId).map (line ∘ eventToks) ==
  ["send a id exact current pledge a pb ev ok live invalid", "send a id exact current pledge a pb ev ok live valid"]
#guard withdrawals.map (line ∘ eventToks) ==
  ["send a id exact current withdraw b pb ev", "send a id exact current withdraw a pb ev",
   "send a id exact current withdraw a pa noev"]
#guard resends.map (line ∘ eventToks) ==
  ["resend a same", "resend a other", "resend b same", "resend b other", "resend c same", "resend c other",
   "resend d same", "resend d other"]
#guard events.length == 38 && sample.length == 25 && sample.all events.contains
#guard events.all fun e => decode "I0" (eventToks e) == some e && decode "I1" (eventToks e) == none
#guard [["send", "a", "id", "exact", "current"], ["send", "e", "id", "exact", "current", "withdraw", "a", "pa", "ev"],
  ["send", "a", "ids", "exact", "current", "withdraw", "a", "pa", "ev"],
  ["send", "a", "id", "strict", "current", "withdraw", "a", "pa", "ev"],
  ["send", "a", "id", "exact", "now", "withdraw", "a", "pa", "ev"],
  ["send", "a", "id", "exact", "current", "withdraw", "a", "pe", "ev"],
  ["resend", "a"], ["resend", "a", "same", "x"], ["resend", "e", "same"], ["resend", "a", "again"],
  ["malformed", "x"], ["stutter"], []].all (decode "I0" · |>.isNone)

-- `render` and `presence` illustrated at a table of states: the initial state, a state with a
-- pledge and its command, and an activated state with a pledge after activation and a withdrawal.
#guard render P.initial == [["activated", "false"], ["version", "0"]] && presence P.initial == "none none none none"
#guard
  let σ : S := ⟨[⟨"b", "pb"⟩], none, [("b", okPledge "b")]⟩
  render σ == [["activated", "false"], ["version", "1"], ["pledges", "b", "pb"],
    ["seen", "0", "b", "pledge", "b", "pb", "ev", "ok", "live", "valid"]] &&
  presence σ == "none pledged none none"
#guard
  let σ : S := ⟨[⟨"a", "pa"⟩, ⟨"b", "pb"⟩, ⟨"d", "pd"⟩], some [⟨"a", "pa"⟩, ⟨"b", "pb"⟩],
    [("d", okPledge "d"), ("c", .withdraw "c" "pc" true), ("b", okPledge "b"), ("c", okPledge "c"),
     ("a", okPledge "a")]⟩
  render σ == [["activated", "true"], ["version", "5"], ["pledges", "a", "pa"], ["pledges", "b", "pb"],
    ["pledges", "d", "pd"], ["seen", "0", "a", "pledge", "a", "pa", "ev", "ok", "live", "valid"],
    ["seen", "1", "c", "pledge", "c", "pc", "ev", "ok", "live", "valid"],
    ["seen", "2", "b", "pledge", "b", "pb", "ev", "ok", "live", "valid"],
    ["seen", "3", "c", "withdraw", "c", "pc", "ev"],
    ["seen", "4", "d", "pledge", "d", "pd", "ev", "ok", "live", "valid"],
    ["boundAtActivation", "a", "pa"], ["boundAtActivation", "b", "pb"]] &&
  presence σ == "bound bound none pledged"

-- The walks' choices and the link, whole.
example : takes = fun σ e => (P.step true σ e).1 == .accepted := rfl
example : choices = fun σ => events.filter (takes σ) ++ sample.filter (!takes σ ·) := rfl
example : bindingLink.spec = bindingSpec := rfl
example : bindingLink.choices = fun i σ => if i == "I0" then choices σ else [] := rfl
example : bindingLink.tokens = eventToks := rfl
example : bindingLink.required = classes := rfl
example : bindingLink.presence = presence := rfl
example : bindingLink.twins = fun _ => [] := rfl
example : bindingLink.parts =
    [.walks { name := "walks", count := 128, len := 20, probes := 64 }, .cover "I0" 3 22] := rfl
#guard (bindingLink.obligation, bindingLink.specName, bindingLink.inits, bindingLink.tables) ==
  ("group_buy_core.binding", `BizKitGroupBuyCoreBinding.Conformance.bindingSpec, ["plain"], [])
#guard bindingLink.parts.map Part.plan == ["walks=128x20 probes=64", "cover=22x<=3"]

-- How S1 reads `P`'s vectors.
example : projection.vectors = bindingSpec := rfl
example : projection.sproj = fun σ => pure (P.sproj σ) := rfl
example : projection.eproj = fun σ e => pure (P.eproj σ e) := rfl

end BizKitGroupBuyCoreBinding.Conformance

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
  projection := some Conformance.projection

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
example : binding.projection = some Conformance.projection := rfl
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
