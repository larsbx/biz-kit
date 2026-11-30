import BizKitKeyFence
import BizKitVectors

/-!
# BizKitKeyFenceVectors — the key fence's codecs

`K` and `R` at Quint's instance ι₀, as `formal_vectors` compares them with `key_fence_spec` and
`restaurant_key_fence_spec` (formal_layer §1.7–1.8): the instance's constants, action alphabets
and initial states, the Quint literals of their states and actions, their `local` families, how
a history's tokens read back into them, and the propositions S3 certifies. Both twins forget
Quint's ghost `revoked`, which no guard and not the invariant reads (`toSt`).

The `#guard`s check what the `local` argument needs of the instance: every element an action
instance adds, and every element of an initial state, lies within the universes the families
range over, so `BizKitSetModel.determined` covers every state Quint or Lean can reach from ι₀.
The `example`s pin, at ι₀, the statements of the registered `lean.locality` theorems that the
families and the pairs rest on: RegistryPins checks those theorems' names only.
-/

namespace BizKitKeyFence.Codec

open BizKitSetModel BizKitVectors Instances

/-! ## Literals and tokens -/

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

/-- The codecs `formal_vectors` knows. -/
def all : List SamenessSpec := [coop, restaurant]

end BizKitKeyFence.Codec
