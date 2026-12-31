import BizKitKeyFence
import BizKitVectors

/-!
# BizKitKeyFenceVectors — the key fence's vector specs, links and codecs

* `Conformance`: `P` at the conformance instances ι₀ and ι₁ as the two links' `VectorSpec`s,
  `coopSpec` (every event kind of `P`) and `restaurantSpec` (the events
  RestaurantCore judges), and their links, `coop` and `restaurant`: the generic generator's
  (`BizKitVectors.Link`, `formal_vectors gen`, formal_layer §4.1) with the key fence's hooks,
  the ι₁ `twins` and the dispatcher tables. BizKitKeyFenceCheck proves by `decide +kernel` that
  each committed file is a run of `P`; its `example`s, and RegistryPins from the registry, pin
  the `inv` tokens to the two Quint obligations, which `P.reachable_key_fence` and
  `P.reachable_restaurant_key_fence` prove.
* `Codec`: `K` and `R` at Quint's instance ι₀, as `formal_vectors` compares them with
  `key_fence_spec` and `restaurant_key_fence_spec` (formal_layer §1.7–1.8): the instance's
  constants, action alphabets and initial states, the Quint literals of their states and
  actions, their `local` families, how a history's tokens read back into them, the edges a
  committed vector file's projections traverse (S1), and the propositions S3 certifies, built
  on the literal and token helpers of `BizKitVectors.Codec`. Both twins forget Quint's ghost
  `revoked`, which no guard and not the invariant reads (`toSt`).

The `#guard`s check what the `local` argument needs of the instance: every element an action
instance adds, and every element of an initial state, lies within the universes the families
range over, so `BizKitSetModel.determined` covers every state Quint or Lean can reach from ι₀.
The `example`s pin, at ι₀, the statements of the registered `lean.locality` theorems that the
families and the pairs rest on: RegistryPins checks those theorems' names only. `#guard`s check
that S1 runs each edge of a committed file in its step's mode, from the whole state before it.
-/

namespace BizKitKeyFence.Conformance

open BizKitVectors

/-! ## P at ι₀ and ι₁

The kernel compares string literals cheaply and builds strings slowly, so every token the specs
return is a literal: a holder or slot with atoms is a token for its kind and one per atom (`route
c1`, `accountant e1 a1`, `catalog n1`), never one built from them. -/

abbrev PS := P.State String String String String String String String String String String String String
abbrev PE := P.Event String String String String String String String String String String String String

/-- An instance of `P`'s atoms, each its own token. A dispatcher names the (tenant, key id) whose
`DispatchDispatcherGrantedV1` the adapter builds for it; an entity an SCF book, open in both
chapters from the adapter's genesis; a catalog merchant the `merchant_id` of a
`CommerceCatalogGrantedV1`. -/
structure Inst where
  name : String
  chapters : List String
  keys : List String
  merchants : List String
  keyIds : List String
  tenants : List String
  slots : List String
  dispatchers : List (String × String × String)
  coops : List String
  operators : List String
  entities : List String
  accountants : List String
  catalogs : List String

/-- ι₀: Quint's constants, with a third key, two SCF entities with one accountant id, and one
catalog merchant. -/
def i0 : Inst :=
  ⟨"I0", ["a", "b"], ["k1", "k2", "k3"], ["m1", "m2"], ["i1", "i2"], ["t1", "t2"], ["governance", "steward"],
   [("x1", "t1", "x1"), ("x2", "t2", "x2")], ["c1", "c2"], ["o1"], ["e1", "e2"], ["a1"], ["n1"]⟩

/-- ι₁: ι₀ with a fourth key, a second key id of tenant t1's dispatchers and a second operator id,
which the code tells apart from ι₀'s and `P` does not, and a second accountant id and a second
catalog merchant, which both tell apart. -/
def i1 : Inst :=
  { i0 with name := "I1", keys := i0.keys ++ ["k4"], dispatchers := i0.dispatchers ++ [("x3", "t1", "x3")],
            operators := ["o1", "o2"], accountants := ["a1", "a2"], catalogs := ["n1", "n2"] }

def inst? (name : String) : Option Inst := [i0, i1].find? (·.name == name)

def Inst.xs (i : Inst) : List String := i.dispatchers.map (·.1)

def onOff (b : Bool) : String := if b then "on" else "off"

def onOff? : String → Option Bool
  | "on" => some true
  | "off" => some false
  | _ => none

/-- The frame event types, by index: two envelope types the fence does not read. -/
def frames : List String := ["0", "1"]

def frame? : String → Option Nat
  | "0" => some 0
  | "1" => some 1
  | _ => none

def eventToks : PE → List String
  | .declare c s k => ["declare", c, s, k]
  | .revokeRole c s => ["revoke_role", c, s]
  | .device c m i k => ["device", c, m, i, k]
  | .dispatch c m i k t => ["dispatch", c, m, i, k, t]
  | .revokeGrant c m i => ["revoke_grant", c, m, i]
  | .dispatcher c k x => ["dispatcher", c, k, x]
  | .route c p k a => ["route", c, p, k, onOff a]
  | .operator c p o k a => ["operator", c, p, o, k, onOff a]
  | .accountant c e a k b => ["accountant", c, e, a, k, onOff b]
  | .catalog c n k b => ["catalog", c, n, k, onOff b]
  | .frame f => ["frame", frames.getD f "?"]

/-- The event an instance's tokens name; every atom must be the instance's. -/
def decode (i : Inst) : List String → Option PE
  | ["declare", c, s, k] =>
    if i.chapters.contains c && i.slots.contains s && i.keys.contains k then some (.declare c s k) else none
  | ["revoke_role", c, s] => if i.chapters.contains c && i.slots.contains s then some (.revokeRole c s) else none
  | ["device", c, m, n, k] =>
    if i.chapters.contains c && i.merchants.contains m && i.keyIds.contains n && i.keys.contains k then
      some (.device c m n k) else none
  | ["dispatch", c, m, n, k, t] =>
    if i.chapters.contains c && i.merchants.contains m && i.keyIds.contains n && i.keys.contains k &&
      i.tenants.contains t then some (.dispatch c m n k t) else none
  | ["revoke_grant", c, m, n] =>
    if i.chapters.contains c && i.merchants.contains m && i.keyIds.contains n then some (.revokeGrant c m n)
    else none
  | ["dispatcher", c, k, x] =>
    if i.chapters.contains c && i.keys.contains k && i.xs.contains x then some (.dispatcher c k x) else none
  | ["route", c, p, k, a] =>
    (onOff? a).bind fun b =>
      if i.chapters.contains c && i.coops.contains p && i.keys.contains k then some (.route c p k b) else none
  | ["operator", c, p, o, k, a] =>
    (onOff? a).bind fun b =>
      if i.chapters.contains c && i.coops.contains p && i.operators.contains o && i.keys.contains k then
        some (.operator c p o k b) else none
  | ["accountant", c, e, a, k, on] =>
    (onOff? on).bind fun b =>
      if i.chapters.contains c && i.entities.contains e && i.accountants.contains a && i.keys.contains k then
        some (.accountant c e a k b) else none
  | ["catalog", c, n, k, on] =>
    (onOff? on).bind fun b =>
      if i.chapters.contains c && i.catalogs.contains n && i.keys.contains k then some (.catalog c n k b) else none
  | ["frame", f] => (frame? f).map .frame
  | _ => none

/-- The instance's events but the frames, in canonical order: the coop link's probe alphabet. The
accountant grants come after every other kind, and the catalog grants after them, so every
earlier event keeps its index. -/
def events (i : Inst) : List PE :=
  (i.chapters.flatMap fun c => i.slots.flatMap fun s => i.keys.map (.declare c s ·)) ++
    (i.chapters.flatMap fun c => i.slots.map (.revokeRole c ·)) ++
    (i.chapters.flatMap fun c => i.merchants.flatMap fun m => i.keyIds.flatMap fun n => i.keys.map (.device c m n ·)) ++
    (i.chapters.flatMap fun c => i.merchants.flatMap fun m => i.keyIds.flatMap fun n => i.keys.flatMap fun k =>
      i.tenants.map (.dispatch c m n k ·)) ++
    (i.chapters.flatMap fun c => i.merchants.flatMap fun m => i.keyIds.map (.revokeGrant c m ·)) ++
    (i.chapters.flatMap fun c => i.keys.flatMap fun k => i.xs.map (.dispatcher c k ·)) ++
    (i.chapters.flatMap fun c => i.coops.flatMap fun p => i.keys.flatMap fun k => [true, false].map (.route c p k ·)) ++
    (i.chapters.flatMap fun c => i.coops.flatMap fun p => i.operators.flatMap fun o => i.keys.flatMap fun k =>
      [true, false].map (.operator c p o k ·)) ++
    (i.chapters.flatMap fun c => i.entities.flatMap fun e => i.accountants.flatMap fun a => i.keys.flatMap fun k =>
      [true, false].map (.accountant c e a k ·)) ++
    (i.chapters.flatMap fun c => i.catalogs.flatMap fun n => i.keys.flatMap fun k =>
      [true, false].map (.catalog c n k ·))

def frameEvents : List PE := [.frame 0, .frame 1]

/-- An event RestaurantCore judges: `Admission.check/2` a grant or its revocation,
`role_key_conflicts/3` a role declaration; a role revocation only changes its environment. -/
def restaurantEvent : PE → Bool
  | .declare .. | .revokeRole .. | .device .. | .dispatch .. | .revokeGrant .. => true
  | _ => false

/-- An event `Admission.check/2` judges in every state: the restaurant link's probe alphabet. -/
def grantEvent : PE → Bool
  | .device .. | .dispatch .. | .revokeGrant .. => true
  | _ => false

def ruleTok : P.Rule → String
  | .deviceDispatch => "device_dispatch_key_reuse"
  | .deviceRole => "device_role_key_reuse"
  | .dispatchRole => "dispatch_role_key_reuse"
  | .dispatchCrossTenant => "dispatch_cross_tenant_key_reuse"
  | .merchantReuse => "merchant_key_reuse"
  | .holderReuse => "holder_key_reuse"

/-- The code's refusal atoms, but `admit/3`'s duplicate key id, which shares its atom with
`merchant_key_reuse`'s refusal. -/
def domainTok : P.Domain → String
  | .roleKeyAlreadyDeclared => "role_key_already_declared"
  | .unknownRoleKey => "unknown_role_key"
  | .dispatcherKeyAlreadyGranted => "dispatcher_key_already_granted"
  | .deviceNotActive => "restaurant_device_not_active"
  | .grantKeyIdUsed => "grant_key_id_used"

def encode : P.Verdict → List String
  | .ok => ["ok"]
  | .frame => ["frame"]
  | .domain d => ["domain", domainTok d]
  | .fence r => ["fence", ruleTok r]

def classes : List P.Verdict :=
  [.ok, .fence .holderReuse, .fence .deviceDispatch, .fence .deviceRole, .fence .dispatchRole,
   .fence .dispatchCrossTenant, .fence .merchantReuse, .domain .roleKeyAlreadyDeclared, .domain .unknownRoleKey,
   .domain .dispatcherKeyAlreadyGranted, .domain .deviceNotActive, .domain .grantKeyIdUsed, .frame]

def code : P.Verdict → String
  | .ok => "o"
  | .frame => "f"
  | .fence .holderReuse => "h"
  | .fence .deviceDispatch => "d"
  | .fence .deviceRole => "e"
  | .fence .dispatchRole => "p"
  | .fence .dispatchCrossTenant => "t"
  | .fence .merchantReuse => "m"
  | .domain .roleKeyAlreadyDeclared => "R"
  | .domain .unknownRoleKey => "U"
  | .domain .dispatcherKeyAlreadyGranted => "X"
  | .domain .deviceNotActive => "N"
  | .domain .grantKeyIdUsed => "I"

def holderToks : P.Holder String String String String → List String
  | .core => ["core"]
  | .dispatcher x => ["dispatcher", x]
  | .route p => ["route", p]
  | .operator => ["operator"]
  | .accountant a => ["accountant", a]
  | .catalog n => ["catalog", n]

def slotToks : P.Slot String String String String String → List String
  | .role => ["role"]
  | .grant => ["grant"]
  | .dispatcher x => ["dispatcher", x]
  | .route p => ["route", p]
  | .operator p => ["operator", p]
  | .accountant e a => ["accountant", e, a]
  | .catalog n => ["catalog", n]

/-- `K`'s lines: `k <chapter> <key> <holder> <slot> fresh|seed`, the ghosts `d <chapter> <slot>`
(deactivated) and `kx <chapter> <key>` (revoked role keys). -/
def renderK (σ : PS) : Lines :=
  σ.k.binds.map (fun b => "k" :: b.chapter :: b.key :: holderToks b.holder ++ slotToks b.slot ++
      [if b.fresh then "fresh" else "seed"]) ++
    σ.k.deactivated.map (fun (c, s) => "d" :: c :: slotToks s) ++
    σ.k.revoked.map fun (c, k) => ["kx", c, k]

/-- `R`'s lines and the revoked grants: `r grant <chapter> <merchant> <key id> <key> device|dispatch
<tenant>|-`, `r role <chapter> <slot> <key>`, the ghost `rx <chapter> <key>` (revoked role keys)
and `x revoked <chapter> <merchant> <key id>`. -/
def renderR (σ : PS) : Lines :=
  σ.r.grants.map (fun g => ["r", "grant", g.chapter, g.merchant, g.keyId, g.key,
      if g.dispatch then "dispatch" else "device", g.tenant.getD "-"]) ++
    σ.r.roleKeys.map (fun (c, s, k) => ["r", "role", c, s, k]) ++
    σ.r.revoked.map (fun (c, k) => ["rx", c, k]) ++
    σ.revoked.map fun (c, m, n) => ["x", "revoked", c, m, n]

/-- Quint `PRE_FENCE` in `P`'s holders: chapter a's k1 is route c1's and an operator's of c1. -/
def preFence :
    List (K.Bind String String (P.Holder String String String String) (P.Slot String String String String String)) :=
  [⟨"a", "k1", .route "c1", .route "c1", false⟩, ⟨"a", "k1", .operator, .operator "c1", false⟩]

def plain : PS := ⟨⟨[], [], []⟩, ⟨[], [], []⟩, []⟩
def seeded : PS := { plain with k := ⟨preFence, [], []⟩ }

example : P.Init plain := ⟨by decide, by decide, rfl⟩
example : P.Init seeded := ⟨by decide, by decide, rfl⟩

/-- The coop link: `P` on every event the Log's live checks and `Validity.check` judge, from both
initial states, probed on every event but the frames. -/
def coopSpec : VectorSpec where
  State := PS
  Event := PE
  Verdict := P.Verdict
  instances := ["I0", "I1"]
  init
    | "plain", _ => some plain
    | "seeded", _ => some seeded
    | _, _ => none
  step := P.pstep
  decode i toks := (inst? i).bind (decode · toks)
  encode := encode
  classes := classes
  code := code
  render σ := renderK σ ++ renderR σ
  inv σ := [decide (K.Obligation σ.k), decide (R.Obligation σ.r)]
  alphabet i := ((inst? i).map fun i => (events i).map eventToks).getD []
  accepts v := v == .ok

/-- The restaurant link: `P` on the events RestaurantCore judges, from no history, probed on the
grant events; the state is `R`'s and the revoked grants. -/
def restaurantSpec : VectorSpec where
  State := PS
  Event := PE
  Verdict := P.Verdict
  instances := ["I0", "I1"]
  init
    | "plain", _ => some plain
    | _, _ => none
  step := P.pstep
  decode i toks := ((inst? i).bind (decode · toks)).filter restaurantEvent
  encode := encode
  classes := classes
  code := code
  render := renderR
  inv σ := [decide (K.Obligation σ.k), decide (R.Obligation σ.r)]
  alphabet i := ((inst? i).map fun i => ((events i).filter grantEvent).map eventToks).getD []
  accepts v := v == .ok

-- The `inv` tokens are the two Quint obligations, which `P.reachable_key_fence` and
-- `P.reachable_restaurant_key_fence` prove of every state the fenced gate reaches. RegistryPins
-- states the same of each spec its file's header names, from the registry's bridge theorems (A12).
example : ∀ σ : PS, coopSpec.inv σ = [decide (K.Obligation σ.k), decide (R.Obligation σ.r)] := fun _ => rfl
example : ∀ σ : PS, restaurantSpec.inv σ = [decide (K.Obligation σ.k), decide (R.Obligation σ.r)] := fun _ => rfl

#guard (events i0).length == 192 && (events i1).length == 340
#guard [i0, i1].all fun i => (events i ++ frameEvents).all fun e => decode i (eventToks e) == some e
-- An accountant event's atoms are the instance's: ι₀ has no chapter c, entity e3, id a2 or key k4;
-- atoms keep their positions and the flag is on or off.
#guard [["accountant", "c", "e1", "a1", "k1", "on"], ["accountant", "a", "e3", "a1", "k1", "on"],
  ["accountant", "a", "e1", "a2", "k1", "on"], ["accountant", "a", "e1", "a1", "k4", "on"],
  ["accountant", "a", "a1", "e1", "k1", "on"], ["accountant", "a", "e1", "a1", "k1", "of"]].all
  fun t => (decode i0 t).isNone
-- So are a catalog event's: ι₀ has no chapter c, merchant n2 or key k4.
#guard [["catalog", "c", "n1", "k1", "on"], ["catalog", "a", "n2", "k1", "on"], ["catalog", "a", "n1", "k4", "on"],
  ["catalog", "a", "k1", "n1", "on"], ["catalog", "a", "n1", "k1", "of"], ["catalog", "a", "n1", "k1"]].all
  fun t => (decode i0 t).isNone

/-! ## The generator's links (compiled; `formal_vectors gen`)

The two links of the generic generator (`BizKitVectors.Link`), with the pilots' hooks: the coop
link's ι₁ walks each take a pair of `twins`, and its header lists the dispatcher tables. Their
files are byte for byte those of the generator this module held before it was generic. -/

/-- Claims the code tells apart by an atom of ι₁ and `P` does not, or the converse: one chapter's
two operator ids on one key, or two key ids of one tenant's dispatchers on one key; two active
accountant grants on one key, of one accountant id in two entities (one holder) or of two ids in
one entity (two holders); and two merchants' active catalog grants on one key (two holders). -/
def twins (i : Inst) : List (PE × PE) :=
  i.chapters.flatMap fun c => i.keys.flatMap fun k =>
    (i.operators.flatMap fun o => i.operators.flatMap fun o' => i.coops.flatMap fun p => i.coops.filterMap fun p' =>
      if o != o' then some (.operator c p o k true, .operator c p' o' k true) else none) ++
    (i.dispatchers.flatMap fun (x, t, _) => i.dispatchers.filterMap fun (x', t', _) =>
      if x != x' && t == t' then some (.dispatcher c k x, .dispatcher c k x') else none) ++
    (i.accountants.flatMap fun a => (i.entities.zip i.entities.tail).map fun (e, e') =>
      (.accountant c e a k true, .accountant c e' a k true)) ++
    ((i.accountants.zip i.accountants.tail).flatMap fun (a, a') => i.entities.map fun e =>
      (.accountant c e a k true, .accountant c e a' k true)) ++
    ((i.catalogs.zip i.catalogs.tail).map fun (n, n') => (.catalog c n k true, .catalog c n' k true))

-- ι₁'s 120 twins are distinct and hold 32 accountant pairs, each two active grants on one chapter's
-- key: 16 of one id in two entities, 16 of two ids in one entity; and 8 catalog pairs, each two
-- merchants' active grants on one chapter's key. This pins the list only: that the ι₁ walks draw
-- from it (`paired`), the coop adapter's test (key_fence_vectors_test.exs) pins by counting the ι₁
-- vectors that hold each shape, which random walks hold a few of as well.
#guard
  let acct := (twins i1).filterMap fun
    | (.accountant c e a k true, .accountant c' e' a' k' true) =>
      if c == c' && k == k' then some (e != e', a != a') else none
    | _ => none
  let cat := (twins i1).filterMap fun
    | (.catalog c n k true, .catalog c' n' k' true) => if c == c' && k == k' then some (n != n') else none
    | _ => none
  (twins i1).length == 120 && (twins i1).eraseDups.length == 120 && acct.length == 32 &&
    acct.count (true, false) == 16 && acct.count (false, true) == 16 && cat.length == 8 && cat.all id

/-- The instance table of each instance whose probe alphabet names a dispatcher: the (tenant, key
id) each dispatcher atom stands for, which the adapter's `DispatchDispatcherGrantedV1` carries
and `P` does not read. The header lists it so that the adapter's table is this one: `twins`
pairs dispatchers by tenant. -/
def dispatcherTables (spec : VectorSpec) : List String :=
  (spec.instances.filterMap inst?).filter (fun i => (spec.alphabet i.name).any (·.head? == some "dispatcher"))
    |>.flatMap fun i => i.dispatchers.map fun (x, t, k) => s!"# dispatcher {i.name} {x} tenant={t} key_id={k}"

/-- The coop link draws every event and frame. Its ι₁ walks each take a pair of `twins`. -/
def coop : Link where
  obligation := "coop_substrate.key_fence"
  specName := ``coopSpec
  spec := coopSpec
  choices i _ := ((inst? i).map fun i => events i ++ frameEvents).getD []
  tokens := eventToks
  inits := ["plain", "seeded"]
  parts := [.walks { name := "walks", count := 200, probes := 64 },
            .walks { name := "control", count := 100, guarded := false },
            .walks { name := "prefixed", count := 100, pre := 12 },
            .walks { name := "i1", count := 150, inst := "I1", twins := true }]
  required := (classes.filter (· != .frame) : List P.Verdict)
  twins i := ((inst? i).map twins).getD []
  tables := dispatcherTables coopSpec

/-- The restaurant link draws role declarations on free slots, role revocations of declared ones,
grants and their revocations: RestaurantCore judges each but a role revocation, which only changes
its environment. -/
def restaurant : Link where
  obligation := "restaurant_core.key_fence"
  specName := ``restaurantSpec
  spec := restaurantSpec
  choices i σ := ((inst? i).map fun i => (events i).filter fun e => match e with
    | .declare c s _ => !decide (R.SlotUsed σ.r c s)
    | .revokeRole c s => decide (R.SlotUsed σ.r c s)
    | e => restaurantEvent e).getD []
  tokens := eventToks
  inits := ["plain"]
  parts := [.walks { name := "walks", count := 96, probes := 32 },
            .walks { name := "control", count := 40, guarded := false },
            .walks { name := "prefixed", count := 40, pre := 12 },
            .walks { name := "i1", count := 40, inst := "I1" }]
  required := [.ok, .fence .deviceDispatch, .fence .deviceRole, .fence .dispatchRole, .fence .dispatchCrossTenant,
               .fence .merchantReuse, .domain .grantKeyIdUsed, .domain .deviceNotActive]
  tables := dispatcherTables restaurantSpec

-- The coop link's header gives every dispatcher of ι₀ and ι₁; the restaurant link's events name none.
#guard coop.tables.length == (i0.dispatchers ++ i1.dispatchers).length && restaurant.tables.isEmpty

-- The generator fails closed: depth 1 alone takes no fence class of the restaurant link, nor the
-- domain refusal of a reused grant key id.
#guard ({ restaurant with parts := [] } : Link).text matches .error
  "restaurant_core.key_fence: no fenced step takes fence device_dispatch_key_reuse, fence device_role_key_reuse, \
  fence dispatch_role_key_reuse, fence dispatch_cross_tenant_key_reuse, fence merchant_key_reuse, domain grant_key_id_used"
-- Nor does an unfenced step count: control walks alone, and unfenced prefixes alone, refuse reused
-- grant key ids, and no fenced step of theirs does.
#guard [Part.walks { name := "control", count := 20, guarded := false },
    .walks { name := "prefixed", count := 20, pre := 12, len := 0 }].all fun p =>
  let l : Link := { restaurant with parts := [p], required := [.domain .grantKeyIdUsed] }
  l.text matches .error "restaurant_core.key_fence: no fenced step takes domain grant_key_id_used" &&
    ({ l with required := [] }.text.toOption.any fun (text : String) =>
      (text.splitOn "\n").any (·.endsWith "=> domain grant_key_id_used"))

end BizKitKeyFence.Conformance

namespace BizKitKeyFence.Codec

open BizKitSetModel Instances
open BizKitVectors hiding record
open BizKitVectors.Codec

/-! ## K at ι₀: `key_fence_spec` -/

abbrev KA := K.Action String String String String
abbrev KB := K.Bind String String String String

def kChapters : List String := ["a", "b"]
def kKeys : List String := ["k1", "k2"]
/-- Quint `PLACES`: each holder with its slot. -/
def kPlaces : List (String × String) :=
  [("core", "role"), ("core", "grant"), ("dispatcher:t1:x1", "dispatcher:t1:x1"),
   ("dispatcher:t2:x2", "dispatcher:t2:x2"), ("route:c1", "route:c1"), ("route:c2", "route:c2"),
   ("operator", "operator:c1"), ("operator", "operator:c2")]
def kRoutes : List String := ["route:c1", "route:c2"]
def kOperators : List String := ["operator:c1", "operator:c2"]

/-- Quint `step`'s action instances: `bind(c, k, p._1, p._2)`, `revokeRole(c, k)`,
`deactivate(c, s)` over its nondet choices. -/
def kAlphabet : List KA :=
  (kChapters.flatMap fun c => kKeys.flatMap fun k => kPlaces.map fun (h, s) => .bind c k h s) ++
    (kChapters.flatMap fun c => kKeys.map (.revokeRole c)) ++
    (kChapters.flatMap fun c => (kRoutes ++ kOperators).map (.deactivate c))

/-- The universes: every bind of a place, fresh or not, and every procurement slot. -/
def kBinds : List KB :=
  kChapters.flatMap fun c => kKeys.flatMap fun k => kPlaces.flatMap fun (h, s) => [⟨c, k, h, s, false⟩, ⟨c, k, h, s, true⟩]
def kDeactivated : List (String × String) := kChapters.flatMap fun c => (kRoutes ++ kOperators).map (c, ·)

def kOf (σ : St KB (String × String)) : KS := ⟨σ.1, σ.2, []⟩

def kCall : KA → String × List String
  | .bind c k h s => ("bind", [str c, str k, str h, str s])
  | .revokeRole c k => ("revokeRole", [str c, str k])
  | .deactivate c s => ("deactivate", [str c, str s])

def kBind (b : KB) : String :=
  record [("chapter", str b.chapter), ("key", str b.key), ("holder", str b.holder), ("slot", str b.slot),
          ("fresh", bool b.fresh)]

def kVars (σ : KS) : List (String × String) :=
  [("binds", set (σ.binds.map kBind)), ("deactivated", set (σ.deactivated.map fun (c, s) => tuple [str c, str s])),
   ("revoked", set (σ.revoked.map fun (c, k) => tuple [str c, str k]))]

def kSame (all : Bool) (σ τ : KS) : Bool :=
  sameList σ.binds τ.binds && sameList σ.deactivated τ.deactivated && (!all || sameList σ.revoked τ.revoked)

/-- What holds where each Quint witness of `key_fence_spec` is found, as the `Instances`
theorems state it. -/
def kWitnesses : List (String × String × (KS → Bool)) :=
  [("obligationWitness", "BizKitKeyFence.KW.OperatorShare \"operator\"", fun σ => decide (KW.OperatorShare "operator" σ)),
   ("remediationWitness", "BizKitKeyFence.KW.Remediation", fun σ => decide (KW.Remediation σ)),
   ("crossChapterWitness", "BizKitKeyFence.KW.CrossChapter", fun σ => decide (KW.CrossChapter σ)),
   ("rotationWitness", "BizKitKeyFence.KW.Rotation [\"route:c1\", \"route:c2\"] [\"operator:c1\", \"operator:c2\"]",
    fun σ => decide (KW.Rotation kRoutes kOperators σ)),
   ("revocationWitness", "BizKitKeyFence.KW.Revocation \"core\"", fun σ => decide (KW.Revocation "core" σ))]

def kDecode (lines : List (List String)) : Except String KS :=
  lines.foldlM (init := ⟨[], [], []⟩) fun σ line => match line with
    | "binds" :: toks => do
      match ← exactly toks ["chapter", "key", "holder", "slot", "fresh"] with
      | [c, k, h, s, f] => pure { σ with binds := σ.binds ++ [⟨c, k, h, s, ← boolOf f⟩] }
      | _ => throw "unreachable"
    | "deactivated" :: toks => return { σ with deactivated := σ.deactivated ++ [← pairOf toks] }
    | "revoked" :: toks => return { σ with revoked := σ.revoked ++ [← pairOf toks] }
    | v :: _ => throw s!"key_fence_spec has no var {v}"
    | [] => throw "an empty state line"

/-- `step`'s action from Quint's name for it and its nondet picks `c k p s`. -/
def kAction (name : String) (toks : List String) : Except String KA := do
  let ps ← fields toks
  match name with
  | "bind" => return .bind (← pick ps "c") (← pick ps "k") (← pick ps "p._1") (← pick ps "p._2")
  | "revokeRole" => return .revokeRole (← pick ps "c") (← pick ps "k")
  | "deactivate" => return .deactivate (← pick ps "c") (← pick ps "s")
  | _ => throw s!"key_fence_spec's step takes no action {name}"

def kLeanBind (b : KB) : String := lean [str b.chapter, str b.key, str b.holder, str b.slot, bool b.fresh]

def kLean (σ : KS) : String :=
  lean [leanList (σ.binds.map kLeanBind), leanList (σ.deactivated.map fun (c, s) => s!"({str c}, {str s})"),
        leanList (σ.revoked.map fun (c, k) => s!"({str c}, {str k})")]

def kLeanAction (a : KA) : String :=
  let (name, args) := kCall a
  " ".intercalate (s!"BizKitKeyFence.K.Action.{name}" :: args)

/-- A holder or slot of `P` as Quint names it: a dispatcher by its tenant and key id (the
instance tables), a route and an operator slot by the cooperative, an accountant's slot by its
entity and accountant id and its holder by the id, a catalog grant's slot and holder by its
merchant. -/
def kPlace : P.Slot String String String String String → Except String String
  | .role => pure "role"
  | .grant => pure "grant"
  | .dispatcher x => match Conformance.i1.dispatchers.find? (·.1 == x) with
    | some (_, t, n) => pure s!"dispatcher:{t}:{n}"
    | none => throw s!"no instance names the dispatcher {x}"
  | .route p => pure s!"route:{p}"
  | .operator p => pure s!"operator:{p}"
  | .accountant e a => pure s!"accountant:{e}:{a}"
  | .catalog n => pure s!"catalog:{n}"

def kHolder : P.Holder String String String String → Except String String
  | .core => pure "core"
  | .dispatcher x => kPlace (.dispatcher x)
  | .route p => kPlace (.route p)
  | .operator => pure "operator"
  | .accountant a => pure s!"accountant:{a}"
  | .catalog n => pure s!"catalog:{n}"

-- The accountant's strings, pinned without `P`: a `#guard` here or in `kProjection`'s pin that
-- applied `P.kproj` to an accountant event would turn a Lean mutant of that projection into a
-- runner error of the kernel link (this module is in its import closure), not a kill. The kernel
-- check and S1 check the projection on the committed vectors' accountant events instead.
#guard match kPlace (.accountant "e1" "a1"), kPlace (.accountant "e2" "a1"), kHolder (.accountant "a1") with
  | .ok s, .ok s', .ok h => s == "accountant:e1:a1" && s' == "accountant:e2:a1" && h == "accountant:a1"
  | _, _, _ => false
-- … and a catalog grant's, likewise.
#guard match kPlace (.catalog "n1"), kHolder (.catalog "n1"), kHolder (.catalog "n2") with
  | .ok s, .ok h, .ok h' => s == "catalog:n1" && h == "catalog:n1" && h' == "catalog:n2"
  | _, _, _ => false

/-- `P`'s `K` component as the codec's state. -/
def kOfP (σ : P.KS String String String String String String String) : Except String KS := do
  let binds ← σ.binds.mapM fun b => return ⟨b.chapter, b.key, ← kHolder b.holder, ← kPlace b.slot, b.fresh⟩
  let deactivated ← σ.deactivated.mapM fun (c, s) => return (c, ← kPlace s)
  return ⟨binds, deactivated, σ.revoked⟩

def kActOfP :
    K.Action String String (P.Holder String String String String) (P.Slot String String String String String) →
    Except String KA
  | .bind c k h s => return .bind c k (← kHolder h) (← kPlace s)
  | .revokeRole c k => pure (.revokeRole c k)
  | .deactivate c s => return .deactivate c (← kPlace s)

/-- How `K` reads the coop link's committed vectors: `P`'s `K` component and `kproj`. -/
def kProjection : Projection KS KA where
  vectors := Conformance.coopSpec
  sproj (σ : Conformance.PS) := kOfP σ.k
  eproj (σ : Conformance.PS) (e : Conformance.PE) := (P.kproj σ e).mapM kActOfP

/-- `K` at ι₀, the twin of `key_fence_spec` in coop_substrate.qnt. -/
def coop : SamenessSpec where
  obligation := "coop_substrate.key_fence"
  model := "K"
  file := "coop_substrate"
  spec := "key_fence_spec"
  guard := "GUARDED"
  State := KS
  Action := KA
  components := ["binds", "deactivated"]
  ghosts := ["revoked"]
  inits := [kPlain, kSeeded]
  alphabet := kAlphabet
  step g := K.step g "role"
  call := kCall
  vars := kVars
  same := kSame
  invariant := ("obligation", fun σ => decide (K.Obligation σ))
  witnesses := kWitnesses
  family g a := (family (K.shape g "role" a) kBinds kDeactivated).map kOf
  pairs := (upToTwo kBinds kDeactivated).map kOf
  projection := some kProjection
  decodeState := kDecode
  decodeAction := kAction
  imports := ["BizKitKeyFence"]
  stateType := "BizKitKeyFence.Instances.KS"
  reachable g := s!"BizKitKeyFence.K.Reachable {bool g} \"role\""
  invariantProp := "BizKitKeyFence.K.Obligation"
  existsRun := "BizKitKeyFence.K.exists_run"
  leanState := kLean
  leanAction := kLeanAction

#guard kAlphabet.length == 44 && kBinds.length == 64 && kDeactivated.length == 8
#guard [kPlain, kSeeded].all fun σ => decide (K.Init σ) && σ.binds.all kBinds.contains
#guard kAlphabet.all fun a => [true, false].all fun g =>
  (K.shape g "role" a).ua.add.all kBinds.contains && (K.shape g "role" a).ub.add.all kDeactivated.contains
#guard (kVars kPlain).map (·.1) == coop.components ++ coop.ghosts
#guard (upToTwo kBinds kDeactivated).length == 1 + 64 + 64 * 63 / 2 + 64 * 8 + 8 + 8 * 7 / 2

/-- The families are of `K.shape`, which is `K.step`'s shape, and the pairs decide the obligation. -/
example (g : Bool) (σ : KS) (a : KA) :
    OptSetEq ((K.step g "role" σ a).map K.toSt) ((K.shape g "role" a).step (K.toSt σ)) :=
  K.step_shape g "role" σ a
example (σ : KS) : K.Obligation σ ↔ ∀ b ∈ σ.binds, ∀ o ∈ σ.binds, K.Obligation (⟨[b, o], [], []⟩ : KS) :=
  K.obligation_local σ

/-! ## R at ι₀: `restaurant_key_fence_spec` -/

abbrev RA := R.Action String String String String String String
abbrev RG := R.Grant String String String String String

def rChapters : List String := ["a", "b"]
def rMerchants : List String := ["m1", "m2"]
def rKeyIds : List String := ["i1", "i2"]
def rKeys : List String := ["k1", "k2", "k3"]
def rTenants : List String := ["t1", "t2"]
def rSlots : List String := ["governance", "steward"]

/-- Quint `step`'s action instances: `grant(c, m, i, k, d, t)`, `declareRole(c, s, k)`,
`revokeRole(c, s)` over its nondet choices. -/
def rAlphabet : List RA :=
  (rChapters.flatMap fun c => rMerchants.flatMap fun m => rKeyIds.flatMap fun i => rKeys.flatMap fun k =>
    [true, false].flatMap fun d => rTenants.map (.grant c m i k d ·)) ++
    (rChapters.flatMap fun c => rSlots.flatMap fun s => rKeys.map (.declareRole c s)) ++
    (rChapters.flatMap fun c => rSlots.map (.revokeRole c))

/-- The universes: every grant `grant` adds (a device grant has no tenant) and every declaration. -/
def rGrants : List RG :=
  rChapters.flatMap fun c => rMerchants.flatMap fun m => rKeyIds.flatMap fun i => rKeys.flatMap fun k =>
    R.mkGrant c m i k false "t1" :: rTenants.map (R.mkGrant c m i k true)
def rRoleKeys : List (String × String × String) :=
  rChapters.flatMap fun c => rSlots.flatMap fun s => rKeys.map ((c, s, ·))

def rOf (σ : St RG (String × String × String)) : RS := ⟨σ.1, σ.2, []⟩

def rCall : RA → String × List String
  | .grant c m i k d t => ("grant", [str c, str m, str i, str k, bool d, str t])
  | .declareRole c s k => ("declareRole", [str c, str s, str k])
  | .revokeRole c s => ("revokeRole", [str c, str s])

def rGrant (g : RG) : String :=
  record [("chapter", str g.chapter), ("merchant", str g.merchant), ("keyId", str g.keyId), ("key", str g.key),
          ("dispatch", bool g.dispatch), ("tenant", str (g.tenant.getD ""))]

def rVars (σ : RS) : List (String × String) :=
  [("grants", set (σ.grants.map rGrant)),
   ("roleKeys", set (σ.roleKeys.map fun (c, s, k) => tuple [str c, str s, str k])),
   ("revoked", set (σ.revoked.map fun (c, k) => tuple [str c, str k]))]

def rSame (all : Bool) (σ τ : RS) : Bool :=
  sameList σ.grants τ.grants && sameList σ.roleKeys τ.roleKeys && (!all || sameList σ.revoked τ.revoked)

/-- What holds where each Quint witness of `restaurant_key_fence_spec` is found. -/
def rWitnesses : List (String × String × (RS → Bool)) :=
  [("obligationWitness", "BizKitKeyFence.RW.DispatchShare", fun σ => decide (RW.DispatchShare σ)),
   ("revocationWitness", "BizKitKeyFence.RW.Revocation", fun σ => decide (RW.Revocation σ))]

def rDecode (lines : List (List String)) : Except String RS :=
  lines.foldlM (init := ⟨[], [], []⟩) fun σ line => match line with
    | "grants" :: toks => do
      match ← exactly toks ["chapter", "merchant", "keyId", "key", "dispatch", "tenant"] with
      | [c, m, i, k, d, t] =>
        pure { σ with grants := σ.grants ++ [⟨c, m, i, k, ← boolOf d, if t == "\"\"" then none else some t⟩] }
      | _ => throw "unreachable"
    | "roleKeys" :: toks => do
      match ← exactly toks ["_1", "_2", "_3"] with
      | [c, s, k] => pure { σ with roleKeys := σ.roleKeys ++ [(c, s, k)] }
      | _ => throw "unreachable"
    | "revoked" :: toks => return { σ with revoked := σ.revoked ++ [← pairOf toks] }
    | v :: _ => throw s!"restaurant_key_fence_spec has no var {v}"
    | [] => throw "an empty state line"

/-- `step`'s action from Quint's name for it and its nondet picks `c m i k d t s`. -/
def rAction (name : String) (toks : List String) : Except String RA := do
  let ps ← fields toks
  match name with
  | "grant" =>
    return .grant (← pick ps "c") (← pick ps "m") (← pick ps "i") (← pick ps "k") (← boolOf (← pick ps "d"))
      (← pick ps "t")
  | "declareRole" => return .declareRole (← pick ps "c") (← pick ps "s") (← pick ps "k")
  | "revokeRole" => return .revokeRole (← pick ps "c") (← pick ps "s")
  | _ => throw s!"restaurant_key_fence_spec's step takes no action {name}"

def rLeanGrant (g : RG) : String :=
  lean [str g.chapter, str g.merchant, str g.keyId, str g.key, bool g.dispatch,
        match g.tenant with | some t => s!"some {str t}" | none => "none"]

def rLean (σ : RS) : String :=
  lean [leanList (σ.grants.map rLeanGrant), leanList (σ.roleKeys.map fun (c, s, k) => s!"({str c}, {str s}, {str k})"),
        leanList (σ.revoked.map fun (c, k) => s!"({str c}, {str k})")]

def rLeanAction (a : RA) : String :=
  let (name, args) := rCall a
  " ".intercalate (s!"BizKitKeyFence.R.Action.{name}" :: args)

/-- How `R` reads the restaurant link's committed vectors: `P`'s `R` component, the codec's state,
and `rproj`. -/
def rProjection : Projection RS RA where
  vectors := Conformance.restaurantSpec
  sproj σ := pure σ.r
  eproj _ (e : Conformance.PE) := pure (P.rproj e)

/-- The vectors of the edge files, at ι₀, each claim `device <c> m1 <i> <k>`. Two claim k1 in a
chapter under key id i1, then i2, which the fence refuses (merchant reuse) and the unfenced gate
takes, then i1 on k2, a key id in use: the guarded vector claims i2 twice, judged with the fence and
then without it; the control vector judges every claim without it. No claim reuses a holder, so no
mutant of the unfenced gate's `K` check sees one. The third declares k2 for a slot, revokes the slot,
a `K` action only while the slot declares k2, and claims k2. -/
def edgeVectors : List History :=
  let claim (c i k : String) := ["device", c, "m1", i, k]
  [⟨"v0", true, "plain", "I0", [(false, claim "a" "i1" "k1", false), (true, claim "a" "i2" "k1", false),
     (false, claim "a" "i2" "k1", false), (true, claim "a" "i1" "k2", false)]⟩,
   ⟨"v1", false, "plain", "I0",
     [(true, claim "b" "i1" "k1", false), (true, claim "b" "i2" "k1", false), (true, claim "b" "i1" "k2", false)]⟩,
   ⟨"v2", true, "plain", "I0", [(true, ["declare", "a", "governance", "k2"], false),
     (true, ["revoke_role", "a", "governance"], false), (true, claim "a" "i1" "k2", false)]⟩]

/-- An edge vector of the coop link's events alone, at ι₁: `PRE_FENCE`'s operator slot
deactivated, then its route slot, then ι₁'s dispatcher x3 (tenant t1's second key id) claiming k3,
then a role declaration, then dispatcher x2 (tenant t2's) claiming k4 in chapter b, then the role's
revocation: one prior state holds the operator slot alone, the last four both, the last three x3's
bind as well, the last two the declaration's, and the last x2's. No other bind holds k4, so no
pinned state turns on whether `K` reads a key's binds in other chapters (mutant L2). -/
def slotVector : History :=
  ⟨"v3", true, "seeded", "I1",
    [(true, ["operator", "a", "c1", "o1", "k1", "off"], false), (true, ["route", "a", "c1", "k1", "off"], false),
     (true, ["dispatcher", "a", "k3", "x3"], false), (true, ["declare", "a", "governance", "k2"], false),
     (true, ["dispatcher", "b", "k4", "x2"], false), (true, ["revoke_role", "a", "governance"], false)]⟩

/-- The file of `spec` holding these vectors. -/
def edgeFile (spec : VectorSpec) (vectors : List History) : Except String Lines := do
  let written ← vectors.mapM spec.write
  tokenize ("\n".intercalate (spec.headerLines ++ written.flatMap (·.1)) ++ "\n")

/-! S1 runs each edge in its step's mode (§1.7) from the state before it, and `trace` steps each in
that mode, not in the vector's. The #guards pin each edge's mode, whole prior state, ghost included,
and action: the fence refuses the guarded vector's first i2 claim, and the unfenced gate takes its
second and the control vector's; the revocation fills `K`'s and `R`'s `revoked`, the deactivations
`K`'s `deactivated`; the dispatcher's claim binds, and the declaration's prior state holds, x3 as
Quint names it, holder and slot: `dispatcher:t1:x3`, its tenant and key id; x2's claim binds, and
the revocation's prior state holds, `dispatcher:t2:x2`, under its own tenant t2, not t1. Every step
of these files commutes with the projection: the rule refutes none. -/
#guard
  let held (c k : String) : KS := ⟨[⟨c, k, "core", "grant", true⟩], [], []⟩
  let claim (c k : String) : KA := .bind c k "core" "grant"
  let off : List (String × String) := [("a", "route:c1"), ("a", "operator:c1")]
  let x3 := "dispatcher:t1:x3"
  let x2 := "dispatcher:t2:x2"
  match edgeFile Conformance.coopSpec (edgeVectors ++ [slotVector]) >>= kProjection.edges (K.step · "role") kSame with
  | .ok (fails, es) => fails.isEmpty && es ==
    [(false, kPlain, claim "a" "k1"), (true, held "a" "k1", claim "a" "k1"), (false, held "a" "k1", claim "a" "k1"),
     (true, held "a" "k1", claim "a" "k2"), (false, kPlain, claim "b" "k1"), (false, held "b" "k1", claim "b" "k1"),
     (false, held "b" "k1", claim "b" "k2"), (true, kPlain, .bind "a" "k2" "core" "role"),
     (true, ⟨[⟨"a", "k2", "core", "role", true⟩], [], []⟩, .revokeRole "a" "k2"),
     (true, ⟨[], [], [("a", "k2")]⟩, claim "a" "k2"), (true, kSeeded, .deactivate "a" "operator:c1"),
     (true, { kSeeded with deactivated := [("a", "operator:c1")] }, .deactivate "a" "route:c1"),
     (true, { kSeeded with deactivated := off }, .bind "a" "k3" x3 x3),
     (true, ⟨⟨"a", "k3", x3, x3, true⟩ :: kSeeded.binds, off, []⟩, .bind "a" "k2" "core" "role"),
     (true, ⟨⟨"a", "k2", "core", "role", true⟩ :: ⟨"a", "k3", x3, x3, true⟩ :: kSeeded.binds, off, []⟩,
      .bind "b" "k4" x2 x2),
     (true, ⟨⟨"b", "k4", x2, x2, true⟩ :: ⟨"a", "k2", "core", "role", true⟩ :: ⟨"a", "k3", x3, x3, true⟩ :: kSeeded.binds,
       off, []⟩, .revokeRole "a" "k2")]
  | .error _ => false
#guard match edgeFile Conformance.coopSpec (edgeVectors ++ [slotVector]) >>= Conformance.coopSpec.trace with
  | .ok steps => steps.map (fun (s : Conformance.coopSpec.Replayed) => (s.fenced, (s.pre : Conformance.PS).r.grants.length)) ==
    [(false, 0), (true, 1), (false, 1), (true, 2), (false, 0), (false, 1), (false, 2), (true, 0), (true, 0),
     (true, 0), (true, 0), (true, 0), (true, 0), (true, 0), (true, 0), (true, 0)]
  | .error _ => false
#guard
  let held (c : String) (ids : List String) : RS := ⟨ids.map (⟨c, "m1", ·, "k1", false, none⟩), [], []⟩
  let claim (c i k : String) : RA := .grant c "m1" i k false ""
  match edgeFile Conformance.restaurantSpec edgeVectors >>= rProjection.edges R.step rSame with
  | .ok (fails, es) => fails.isEmpty && es ==
    [(false, rInit, claim "a" "i1" "k1"), (true, held "a" ["i1"], claim "a" "i2" "k1"),
     (false, held "a" ["i1"], claim "a" "i2" "k1"), (true, held "a" ["i2", "i1"], claim "a" "i1" "k2"),
     (false, rInit, claim "b" "i1" "k1"), (false, held "b" ["i1"], claim "b" "i2" "k1"),
     (false, held "b" ["i2", "i1"], claim "b" "i1" "k2"), (true, rInit, .declareRole "a" "governance" "k2"),
     (true, ⟨[], [("a", "governance", "k2")], []⟩, .revokeRole "a" "governance"),
     (true, ⟨[], [], [("a", "k2")]⟩, claim "a" "i1" "k2")]
  | .error _ => false

/-- `R` at ι₀, the twin of `restaurant_key_fence_spec` in restaurant_core.qnt. -/
def restaurant : SamenessSpec where
  obligation := "restaurant_core.key_fence"
  model := "R"
  file := "restaurant_core"
  spec := "restaurant_key_fence_spec"
  guard := "GUARDED"
  State := RS
  Action := RA
  components := ["grants", "roleKeys"]
  ghosts := ["revoked"]
  inits := [rInit]
  alphabet := rAlphabet
  step := R.step
  call := rCall
  vars := rVars
  same := rSame
  invariant := ("obligation", fun σ => decide (R.Obligation σ))
  witnesses := rWitnesses
  family g a := (family (R.shape g a) rGrants rRoleKeys).map rOf
  pairs := (upToTwo rGrants rRoleKeys).map rOf
  projection := some rProjection
  decodeState := rDecode
  decodeAction := rAction
  imports := ["BizKitKeyFence"]
  stateType := "BizKitKeyFence.Instances.RS"
  reachable g := s!"BizKitKeyFence.R.Reachable {bool g}"
  invariantProp := "BizKitKeyFence.R.Obligation"
  existsRun := "BizKitKeyFence.R.exists_run"
  leanState := rLean
  leanAction := rLeanAction

#guard rAlphabet.length == 112 && rGrants.length == 72 && rRoleKeys.length == 12
#guard decide (R.Init rInit)
#guard rAlphabet.all fun a => [true, false].all fun g =>
  (R.shape g a).ua.add.all rGrants.contains && (R.shape g a).ub.add.all rRoleKeys.contains
#guard (rVars rInit).map (·.1) == restaurant.components ++ restaurant.ghosts
#guard (upToTwo rGrants rRoleKeys).length == 1 + 72 + 72 * 71 / 2 + 72 * 12 + 12 + 12 * 11 / 2

/-- The families are of `R.shape`, which is `R.step`'s shape, and the pairs decide the obligation. -/
example (g : Bool) (σ : RS) (a : RA) : OptSetEq ((R.step g σ a).map R.toSt) ((R.shape g a).step (R.toSt σ)) :=
  R.step_shape g σ a
example (σ : RS) :
    R.Obligation σ ↔ (∀ g ∈ σ.grants, ∀ h ∈ σ.grants, R.Obligation (⟨[g, h], [], []⟩ : RS)) ∧
      ∀ g ∈ σ.grants, ∀ r ∈ σ.roleKeys, R.Obligation (⟨[g], [r], []⟩ : RS) :=
  R.obligation_local σ

end BizKitKeyFence.Codec
