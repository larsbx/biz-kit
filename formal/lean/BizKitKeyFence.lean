import BizKitSetModel

/-!
# BizKitKeyFence — the chapter key fence, unbounded

Three models, generic in every atom type (each with `DecidableEq`); a Quint set is a `List` read
up to set equality, `forall`/`exists` are bounded `∀ x ∈ l`/`∃ x ∈ l`, and Quint's `""` tenant is
`none`.

* `K` transliterates Quint `key_fence_spec` (formal/quint/obligations/coop_substrate.qnt): which
  holder binds a key in a chapter.
* `R` transliterates Quint `restaurant_key_fence_spec` (formal/quint/obligations/restaurant_core.qnt):
  RestaurantCore's relation between grants, which carry key ids, and declared role keys.
* `P` is the fence the append gate implements on its holders' key events, SCF accountant and
  merchant catalog grants included (the Log's live checks `Procurement.live_check`,
  `Scf.live_check` and `GroupBuys.live_check`, then `Validity.check`, folded by
  `AdmissionGate.handle_event`; the live checks' own refusals are not modelled): a domain refusal first, then RestaurantCore's most
  decisive rule, then `:holder_key_reuse`; frame events are envelopes the fence does not read.
  Every `P` step is a `K` step or stutter and an `R` step or stutter (`reachable_proj`), so both
  Quint obligations hold on every state the fenced gate reaches.

`Instances` proves, at Quint's instance ι₀, that each Quint witness is reached by the fenced model
and that each unfenced control breaks its obligation, each by an explicit action sequence checked
by `decide`. A model's `fence` lists the guard conjuncts only its fenced model has (`step_fence`),
and `fenceConjuncts` counts them for the registry audit (A9, through RegistryPins). No `sorry`,
no `native_decide`.
-/

set_option linter.unusedSectionVars false

namespace BizKitKeyFence

/-! ## Shape steps

`step_shape` of each model reduces to this: a step `if p then some x else none` agrees with a shape
whose guard holds iff `p` and whose successor is set-equal to `x`'s state. -/

section
variable {A B E : Type}

theorem optSetEq_ite {p : Prop} [Decidable p] {sh : BizKitSetModel.Shape A B} {τ : BizKitSetModel.St A B}
    {x : E} {f : E → BizKitSetModel.St A B} (hg : p ↔ sh.guard.holds τ = true)
    (hx : p → BizKitSetModel.SetEq (f x) (sh.next τ)) :
    BizKitSetModel.OptSetEq ((if p then some x else none).map f) (sh.step τ) := by
  by_cases hp : p
  · simp only [hp, ite_true, Option.map_some, BizKitSetModel.Shape.step, hg.mp hp]; exact hx hp
  · have hn : sh.guard.holds τ = false := by
      cases hh : sh.guard.holds τ
      · rfl
      · exact absurd (hg.mpr hh) hp
    simp only [hp, ite_false, Option.map_none, BizKitSetModel.Shape.step, hn]; trivial

/-- The guard, unfolded, for `simp`. -/
theorem holds {g : BizKitSetModel.Guard A B} {τ : BizKitSetModel.St A B} :
    g.holds τ = (τ.1.all g.pa && τ.2.all g.pb && match g.ex with
      | none => true | some (.inl q) => τ.1.any q | some (.inr q) => τ.2.any q) := rfl

/-- The successor, unfolded, for `simp`. -/
theorem next_apply {sh : BizKitSetModel.Shape A B} {τ : BizKitSetModel.St A B} :
    sh.next τ = (τ.1.filter sh.ua.keep ++ sh.ua.add, τ.2.filter sh.ub.keep ++ sh.ub.add) := rfl

end

/-! ## K ≙ `key_fence_spec` -/

namespace K

structure Bind (C Key H S : Type) where
  chapter : C
  key : Key
  holder : H
  slot : S
  fresh : Bool
  deriving DecidableEq, Repr

structure State (C Key H S : Type) where
  binds : List (Bind C Key H S)
  /-- Procurement slots deactivated, as `(chapter, slot)`. -/
  deactivated : List (C × S)
  /-- Ghost: the `(chapter, key)` whose role declaration was revoked; only `revocationWitness`
  reads it. -/
  revoked : List (C × Key)
  deriving DecidableEq, Repr

inductive Action (C Key H S : Type) where
  | bind (c : C) (k : Key) (h : H) (s : S)
  | revokeRole (c : C) (k : Key)
  | deactivate (c : C) (s : S)
  deriving DecidableEq, Repr

variable {C Key H S : Type} [DecidableEq C] [DecidableEq Key] [DecidableEq H] [DecidableEq S]

/-- Quint `free(c, k, h)`:
```quint
def free(c: str, k: str, h: str): bool =
  binds.forall(b => (b.chapter == c and b.key == k) implies b.holder == h)
``` -/
def Free (σ : State C Key H S) (c : C) (k : Key) (h : H) : Prop :=
  ∀ b ∈ σ.binds, (b.chapter = c ∧ b.key = k) → b.holder = h

instance (σ : State C Key H S) (c k h) : Decidable (Free σ c k h) := by unfold Free; infer_instance

/-- `revokeRole`'s guard: a role binding of `k` in `c`. -/
def RoleBound (role : S) (σ : State C Key H S) (c : C) (k : Key) : Prop :=
  ∃ b ∈ σ.binds, b.chapter = c ∧ b.key = k ∧ b.slot = role

instance (role : S) (σ : State C Key H S) (c k) : Decidable (RoleBound role σ c k) := by
  unfold RoleBound; infer_instance

/-- `deactivate`'s guard: a binding in slot `s` of `c`. -/
def SlotBound (σ : State C Key H S) (c : C) (s : S) : Prop :=
  ∃ b ∈ σ.binds, b.chapter = c ∧ b.slot = s

instance (σ : State C Key H S) (c s) : Decidable (SlotBound σ c s) := by unfold SlotBound; infer_instance

/-- One Quint action of `step`, `none` when its guard is false; `guarded` is `GUARDED`:
```quint
action bind(c: str, k: str, h: str, s: str): bool = all {
  not(GUARDED) or free(c, k, h),
  binds' = binds.union(Set({ chapter: c, key: k, holder: h, slot: s, fresh: true })),
  deactivated' = deactivated,
  revoked' = revoked,
}
```
```quint
action revokeRole(c: str, k: str): bool = all {
  binds.exists(b => b.chapter == c and b.key == k and b.slot == "role"),
  binds' = binds.filter(b => not(b.chapter == c and b.key == k and b.slot == "role")),
  deactivated' = deactivated,
  revoked' = revoked.union(Set((c, k))),
}
```
```quint
action deactivate(c: str, s: str): bool = all {
  binds.exists(b => b.chapter == c and b.slot == s),
  deactivated' = deactivated.union(Set((c, s))),
  binds' = binds,
  revoked' = revoked,
}
``` -/
def step (guarded : Bool) (role : S) (σ : State C Key H S) :
    Action C Key H S → Option (State C Key H S)
  | .bind c k h s =>
    if guarded = false ∨ Free σ c k h then
      some { σ with binds := σ.binds.insert ⟨c, k, h, s, true⟩ }
    else none
  | .revokeRole c k =>
    if RoleBound role σ c k then
      some { σ with
        binds := σ.binds.filter fun b => !decide (b.chapter = c ∧ b.key = k ∧ b.slot = role),
        revoked := σ.revoked.insert (c, k) }
    else none
  | .deactivate c s =>
    if SlotBound σ c s then some { σ with deactivated := σ.deactivated.insert (c, s) } else none

/-- Quint `val obligation`:
```quint
val obligation = binds.forall(b => b.fresh implies binds.forall(o =>
  (o.chapter == b.chapter and o.key == b.key) implies o.holder == b.holder))
``` -/
def Obligation (σ : State C Key H S) : Prop :=
  ∀ b ∈ σ.binds, b.fresh = true →
    ∀ o ∈ σ.binds, (o.chapter = b.chapter ∧ o.key = b.key) → o.holder = b.holder

instance (σ : State C Key H S) : Decidable (Obligation σ) := by unfold Obligation; infer_instance

/-- Quint `init`, for any seed: bindings admitted before the fence (`fresh` false), nothing
deactivated or revoked. -/
def Init (σ : State C Key H S) : Prop :=
  (∀ b ∈ σ.binds, b.fresh = false) ∧ σ.deactivated = [] ∧ σ.revoked = []

instance (σ : State C Key H S) : Decidable (Init σ) := by unfold Init; infer_instance

inductive Reachable (guarded : Bool) (role : S) : State C Key H S → Prop
  | init {σ} : Init σ → Reachable guarded role σ
  | step {σ σ' a} : Reachable guarded role σ → step guarded role σ a = some σ' →
      Reachable guarded role σ'

theorem init_obligation {σ : State C Key H S} (h : Init σ) : Obligation σ := by
  intro b hb hf
  simp [h.1 b hb] at hf

theorem step_obligation (role : S) {σ σ' : State C Key H S} {a : Action C Key H S}
    (hσ : Obligation σ) (hs : step true role σ a = some σ') : Obligation σ' := by
  cases a with
  | bind c k h s =>
    by_cases hfree : Free σ c k h
    · simp only [step, hfree, or_true, ite_true, Option.some.injEq] at hs
      subst hs
      intro b hb hfb o ho hco
      simp only [List.mem_insert_iff] at hb ho
      rcases hb with rfl | hb <;> rcases ho with rfl | ho
      · rfl
      · exact hfree o ho hco
      · exact (hfree b hb ⟨hco.1.symm, hco.2.symm⟩).symm
      · exact hσ b hb hfb o ho hco
    · simp [step, hfree] at hs
  | revokeRole c k =>
    by_cases hr : RoleBound role σ c k
    · simp only [step, hr, ite_true, Option.some.injEq] at hs
      subst hs
      intro b hb hfb o ho hco
      exact hσ b (List.mem_filter.mp hb).1 hfb o (List.mem_filter.mp ho).1 hco
    · simp [step, hr] at hs
  | deactivate c s =>
    by_cases hb : SlotBound σ c s
    · simp only [step, hb, ite_true, Option.some.injEq] at hs
      subst hs; exact hσ
    · simp [step, hb] at hs

/-- **K's obligation, unbounded**: every state the fenced model reaches satisfies Quint's
`obligation`, for every atom type, seed and history length. -/
theorem reachable_obligation (role : S) {σ : State C Key H S} (h : Reachable true role σ) :
    Obligation σ := by
  induction h with
  | init hi => exact init_obligation hi
  | step _ hs ih => exact step_obligation role ih hs

/-- The state after a sequence of actions, `none` once one is disabled. -/
def run (g : Bool) (role : S) : State C Key H S → List (Action C Key H S) → Option (State C Key H S)
  | σ, [] => some σ
  | σ, a :: as => (step g role σ a).bind (run g role · as)

theorem reachable_run {g : Bool} {role : S} {as : List (Action C Key H S)} :
    ∀ {σ τ}, Reachable g role σ → run g role σ as = some τ → Reachable g role τ := by
  induction as with
  | nil => intro σ τ h hr; cases hr; exact h
  | cons a as ih =>
    intro σ τ h hr
    simp only [run, Option.bind_eq_some_iff] at hr
    obtain ⟨σ', hs, hr⟩ := hr
    exact ih (.step h hs) hr

/-- A predicate some run from an initial state ends in holds of a reachable state. -/
theorem exists_run {g : Bool} {role : S} {p : State C Key H S → Prop} [DecidablePred p]
    (σ : State C Key H S) (as : List (Action C Key H S)) (hi : Init σ)
    (hp : (run g role σ as).any (fun τ => decide (p τ)) = true) :
    ∃ τ, Reachable g role τ ∧ p τ := by
  cases hr : run g role σ as with
  | none => simp [hr] at hp
  | some τ => exact ⟨τ, reachable_run (.init hi) hr, by simpa [hr] using hp⟩

/-- The guard conjuncts only the fenced model has (`not(GUARDED) or …`), each `true` of the
actions it does not guard. -/
def fence : List (State C Key H S → Action C Key H S → Bool) :=
  [fun σ a => match a with | .bind c k h _ => decide (Free σ c k h) | _ => true]

/-- How many fence conjuncts `K` has: RegistryPins checks the mutant file's guards against it. -/
def fenceConjuncts : Nat := (fence (C := Unit) (Key := Unit) (H := Unit) (S := Unit)).length

/-- The fenced step is the control step restricted by exactly the fence conjuncts. -/
theorem step_fence (role : S) (σ : State C Key H S) (a : Action C Key H S) :
    step true role σ a = if fence.all (· σ a) then step false role σ a else none := by
  cases a with
  | bind c k h s => by_cases hf : Free σ c k h <;> simp [step, fence, hf]
  | revokeRole c k => simp [step, fence]
  | deactivate c s => simp [step, fence]

/-! ### Locality, for the `local` sameness method -/

/-- The state as two set components; the ghost `revoked` is forgotten. -/
def toSt (σ : State C Key H S) : BizKitSetModel.St (Bind C Key H S) (C × S) :=
  (σ.binds, σ.deactivated)

/-- Each action as a shape of the §1.8 grammar. -/
def shape (guarded : Bool) (role : S) :
    Action C Key H S → BizKitSetModel.Shape (Bind C Key H S) (C × S)
  | .bind c k h s =>
    ⟨⟨fun b => !guarded || decide ((b.chapter = c ∧ b.key = k) → b.holder = h), fun _ => true,
        none⟩,
      ⟨fun _ => true, [⟨c, k, h, s, true⟩]⟩, ⟨fun _ => true, []⟩⟩
  | .revokeRole c k =>
    ⟨⟨fun _ => true, fun _ => true,
        some (.inl fun b => decide (b.chapter = c ∧ b.key = k ∧ b.slot = role))⟩,
      ⟨fun b => !decide (b.chapter = c ∧ b.key = k ∧ b.slot = role), []⟩, ⟨fun _ => true, []⟩⟩
  | .deactivate c s =>
    ⟨⟨fun _ => true, fun _ => true, some (.inl fun b => decide (b.chapter = c ∧ b.slot = s))⟩,
      ⟨fun _ => true, []⟩, ⟨fun _ => true, [(c, s)]⟩⟩

theorem step_shape (g : Bool) (role : S) (σ : State C Key H S) (a : Action C Key H S) :
    BizKitSetModel.OptSetEq ((step g role σ a).map toSt) ((shape g role a).step (toSt σ)) := by
  cases a with
  | bind c k h s =>
    refine optSetEq_ite ?_ fun _ => ⟨fun x => by simp [toSt, shape, next_apply, or_comm],
      fun y => by simp [toSt, shape, next_apply]⟩
    cases g
    · simp [shape, toSt, holds]
    · simp only [shape, toSt, Free, holds]
      simp
      exact forall₂_congr fun b _ => by
        by_cases h1 : b.chapter = c <;> by_cases h2 : b.key = k <;> simp [h1, h2]
  | revokeRole c k =>
    exact optSetEq_ite (by simp [shape, toSt, RoleBound, holds])
      fun _ => ⟨fun x => by simp [toSt, shape, next_apply], fun y => by simp [toSt, shape, next_apply]⟩
  | deactivate c s =>
    exact optSetEq_ite (by simp [shape, toSt, SlotBound, holds])
      fun _ => ⟨fun x => by simp [toSt, shape, next_apply], fun y => by simp [toSt, shape, next_apply, or_comm]⟩

/-- The obligation has width 2: it holds iff it holds of every pair of bindings. -/
theorem obligation_local (σ : State C Key H S) :
    Obligation σ ↔ ∀ b ∈ σ.binds, ∀ o ∈ σ.binds, Obligation ⟨[b, o], [], []⟩ := by
  constructor
  · intro h b hb o ho x hx hf y hy hc
    have mem : ∀ z ∈ [b, o], z ∈ σ.binds := by simp [hb, ho]
    exact h x (mem x hx) hf y (mem y hy) hc
  · intro h b hb hf o ho hc
    exact h b hb o ho b (by simp) hf o (by simp) hc

end K

/-! ## R ≙ `restaurant_key_fence_spec`, whose grants carry key ids (PF1) -/

namespace R

structure Grant (C M I Key T : Type) where
  chapter : C
  merchant : M
  keyId : I
  key : Key
  dispatch : Bool
  /-- Quint `tenant`, with a device grant's `""` as `none`. -/
  tenant : Option T
  deriving DecidableEq, Repr

structure State (C M I Key T Sl : Type) where
  grants : List (Grant C M I Key T)
  /-- Quint `roleKeys: Set[(chapter, slot, key)]`: the declared role keys. -/
  roleKeys : List (C × Sl × Key)
  /-- Ghost: the `(chapter, key)` whose role declaration was revoked; only `revocationWitness`
  reads it. -/
  revoked : List (C × Key)
  deriving DecidableEq, Repr

inductive Action (C M I Key T Sl : Type) where
  | grant (c : C) (m : M) (i : I) (k : Key) (d : Bool) (t : T)
  | declareRole (c : C) (s : Sl) (k : Key)
  | revokeRole (c : C) (s : Sl)
  deriving DecidableEq, Repr

variable {C M I Key T Sl : Type} [DecidableEq C] [DecidableEq M] [DecidableEq I] [DecidableEq Key]
  [DecidableEq T] [DecidableEq Sl]

/-- Quint `roleKey(c, k)`: `k` is a declared role key of `c`.
```quint
def roleKey(c: str, k: str): bool = roleKeys.exists(r => r._1 == c and r._3 == k)
``` -/
def RoleKey (σ : State C M I Key T Sl) (c : C) (k : Key) : Prop :=
  ∃ r ∈ σ.roleKeys, r.1 = c ∧ r.2.2 = k

instance (σ : State C M I Key T Sl) (c k) : Decidable (RoleKey σ c k) := by unfold RoleKey; infer_instance

/-- Quint `held`: the grants of `k` in `c`. -/
def held (σ : State C M I Key T Sl) (c : C) (k : Key) : List (Grant C M I Key T) :=
  σ.grants.filter fun h => decide (h.chapter = c ∧ h.key = k)

theorem mem_held {σ : State C M I Key T Sl} {c k h} :
    h ∈ held σ c k ↔ h ∈ σ.grants ∧ h.chapter = c ∧ h.key = k := by
  simp [held]

/-- `apart`'s side part: a Dispatch claim of tenant `t` needs every held grant a Dispatch grant
of `t`, a device claim every held grant a device grant. -/
def Side (σ : State C M I Key T Sl) (c : C) (k : Key) (d : Bool) (t : T) : Prop :=
  if d then ∀ h ∈ held σ c k, h.dispatch = true ∧ h.tenant = some t
  else ∀ h ∈ held σ c k, h.dispatch = false

instance (σ : State C M I Key T Sl) (c k d t) : Decidable (Side σ c k d t) := by
  unfold Side; split <;> infer_instance

/-- Quint `apart`:
```quint
val apart =
  not(roleKey(c, k)) and
    (if (d) held.forall(h => h.dispatch and h.tenant == t) else held.forall(h => not(h.dispatch)))
``` -/
def Apart (σ : State C M I Key T Sl) (c : C) (k : Key) (d : Bool) (t : T) : Prop :=
  ¬ RoleKey σ c k ∧ Side σ c k d t

instance (σ : State C M I Key T Sl) (c k d t) : Decidable (Apart σ c k d t) := by
  unfold Apart; infer_instance

/-- Quint `once`:
```quint
val once = held.forall(h => h.merchant != m)
``` -/
def Once (σ : State C M I Key T Sl) (c : C) (k : Key) (m : M) : Prop :=
  ∀ h ∈ held σ c k, h.merchant ≠ m

instance (σ : State C M I Key T Sl) (c k m) : Decidable (Once σ c k m) := by unfold Once; infer_instance

/-- `grant`'s unfenced conjunct, `admit/3`'s duplicate refusal: a grant of `(c, m, i)` exists. -/
def IdUsed (σ : State C M I Key T Sl) (c : C) (m : M) (i : I) : Prop :=
  ∃ g ∈ σ.grants, g.chapter = c ∧ g.merchant = m ∧ g.keyId = i

instance (σ : State C M I Key T Sl) (c m i) : Decidable (IdUsed σ c m i) := by unfold IdUsed; infer_instance

/-- A declaration in slot `s` of `c`. -/
def SlotUsed (σ : State C M I Key T Sl) (c : C) (s : Sl) : Prop :=
  ∃ r ∈ σ.roleKeys, r.1 = c ∧ r.2.1 = s

instance (σ : State C M I Key T Sl) (c s) : Decidable (SlotUsed σ c s) := by unfold SlotUsed; infer_instance

/-- A grant of `k` in `c`. -/
def GrantHolds (σ : State C M I Key T Sl) (c : C) (k : Key) : Prop :=
  ∃ g ∈ σ.grants, g.chapter = c ∧ g.key = k

instance (σ : State C M I Key T Sl) (c k) : Decidable (GrantHolds σ c k) := by
  unfold GrantHolds; infer_instance

/-- The grant `grant(c, m, i, k, d, t)` adds. -/
def mkGrant (c : C) (m : M) (i : I) (k : Key) (d : Bool) (t : T) : Grant C M I Key T :=
  ⟨c, m, i, k, d, if d then some t else none⟩

/-- One Quint action of `step`, `none` when its guard is false; `guarded` is `GUARDED`:
```quint
action grant(c: str, m: str, i: str, k: str, d: bool, t: str): bool = {
  val held = grants.filter(h => h.chapter == c and h.key == k)
  val apart =
    not(roleKey(c, k)) and
      (if (d) held.forall(h => h.dispatch and h.tenant == t) else held.forall(h => not(h.dispatch)))
  val once = held.forall(h => h.merchant != m)
  all {
    not(grants.exists(g => g.chapter == c and g.merchant == m and g.keyId == i)),
    not(GUARDED) or (apart and once),
    grants' = grants.union(Set({ chapter: c, merchant: m, keyId: i, key: k, dispatch: d,
                                 tenant: if (d) t else "" })),
    roleKeys' = roleKeys,
    revoked' = revoked,
  }
}
```
```quint
action declareRole(c: str, s: str, k: str): bool = all {
  not(roleKeys.exists(r => r._1 == c and r._2 == s)),
  not(GUARDED) or not(grants.exists(g => g.chapter == c and g.key == k)),
  roleKeys' = roleKeys.union(Set((c, s, k))),
  grants' = grants,
  revoked' = revoked,
}
```
```quint
action revokeRole(c: str, s: str): bool = all {
  roleKeys.exists(r => r._1 == c and r._2 == s),
  roleKeys' = roleKeys.filter(r => not(r._1 == c and r._2 == s)),
  grants' = grants,
  revoked' = revoked.union(roleKeys.filter(r => r._1 == c and r._2 == s).map(r => (c, r._3))),
}
``` -/
def step (guarded : Bool) (σ : State C M I Key T Sl) :
    Action C M I Key T Sl → Option (State C M I Key T Sl)
  | .grant c m i k d t =>
    if ¬ IdUsed σ c m i ∧ (guarded = false ∨ Apart σ c k d t ∧ Once σ c k m) then
      some { σ with grants := σ.grants.insert (mkGrant c m i k d t) }
    else none
  | .declareRole c s k =>
    if ¬ SlotUsed σ c s ∧ (guarded = false ∨ ¬ GrantHolds σ c k) then
      some { σ with roleKeys := σ.roleKeys.insert (c, s, k) }
    else none
  | .revokeRole c s =>
    if SlotUsed σ c s then
      some { σ with roleKeys := σ.roleKeys.filter (fun r => !decide (r.1 = c ∧ r.2.1 = s)),
                    revoked := (σ.roleKeys.filter fun r => decide (r.1 = c ∧ r.2.1 = s)).foldr
                      (fun r l => l.insert (c, r.2.2)) σ.revoked }
    else none

/-- Quint `val obligation`:
```quint
val obligation =
  grants.forall(g => grants.forall(h =>
    (g != h and g.chapter == h.chapter and g.key == h.key) implies
      (g.merchant != h.merchant and g.dispatch == h.dispatch and (not(g.dispatch) or g.tenant == h.tenant))))
  and grants.forall(g => not(roleKey(g.chapter, g.key)))
``` -/
def Obligation (σ : State C M I Key T Sl) : Prop :=
  (∀ g ∈ σ.grants, ∀ h ∈ σ.grants, (g ≠ h ∧ g.chapter = h.chapter ∧ g.key = h.key) →
     g.merchant ≠ h.merchant ∧ g.dispatch = h.dispatch ∧
       (g.dispatch = false ∨ g.tenant = h.tenant)) ∧
  (∀ g ∈ σ.grants, ¬ RoleKey σ g.chapter g.key)

instance (σ : State C M I Key T Sl) : Decidable (Obligation σ) := by unfold Obligation; infer_instance

/-- Quint `init`: nothing granted, declared or revoked. -/
def Init (σ : State C M I Key T Sl) : Prop := σ.grants = [] ∧ σ.roleKeys = [] ∧ σ.revoked = []

instance (σ : State C M I Key T Sl) : Decidable (Init σ) := by unfold Init; infer_instance

inductive Reachable (guarded : Bool) : State C M I Key T Sl → Prop
  | init {σ} : Init σ → Reachable guarded σ
  | step {σ σ' a} : Reachable guarded σ → step guarded σ a = some σ' → Reachable guarded σ'

theorem step_obligation {σ σ' : State C M I Key T Sl} {a : Action C M I Key T Sl}
    (hσ : Obligation σ) (hs : step true σ a = some σ') : Obligation σ' := by
  obtain ⟨hpair, hrole⟩ := hσ
  cases a with
  | grant c m i k d t =>
    by_cases hg : ¬ IdUsed σ c m i ∧ (Apart σ c k d t ∧ Once σ c k m)
    · simp only [step, hg, not_false_eq_true, Bool.true_eq_false, false_or, and_self, ite_true,
        Option.some.injEq] at hs
      subst hs
      obtain ⟨-, ⟨hnr, hside⟩, honce⟩ := hg
      have old : ∀ h ∈ σ.grants, h.chapter = c → h.key = k →
          h.merchant ≠ m ∧ h.dispatch = d ∧ (d = false ∨ h.tenant = some t) := by
        intro h hh hc hk
        have hm : h ∈ held σ c k := mem_held.mpr ⟨hh, hc, hk⟩
        refine ⟨honce h hm, ?_⟩
        cases d with
        | false => simp only [Side, Bool.false_eq_true, ite_false] at hside; exact ⟨hside h hm, .inl rfl⟩
        | true => simp only [Side, ite_true] at hside; exact ⟨(hside h hm).1, .inr (hside h hm).2⟩
      refine ⟨?_, ?_⟩
      · intro g hg h hh hne
        simp only [List.mem_insert_iff] at hg hh
        rcases hg with rfl | hg <;> rcases hh with rfl | hh
        · exact absurd rfl hne.1
        · obtain ⟨hm, hd, ht⟩ := old h hh hne.2.1.symm hne.2.2.symm
          refine ⟨Ne.symm hm, hd.symm, ?_⟩
          cases d with
          | false => exact .inl rfl
          | true => rcases ht with ht | ht
                    · cases ht
                    · exact .inr (by simp [mkGrant, ht])
        · obtain ⟨hm, hd, ht⟩ := old g hg hne.2.1 hne.2.2
          refine ⟨hm, by simp [mkGrant, hd], ?_⟩
          cases d with
          | false => exact .inl hd
          | true => rcases ht with ht | ht
                    · cases ht
                    · exact .inr (by simp [mkGrant, ht])
        · exact hpair g hg h hh hne
      · intro g hg
        simp only [List.mem_insert_iff] at hg
        rcases hg with rfl | hg
        · exact hnr
        · exact hrole g hg
    · simp only [step] at hs
      split at hs
      · next h => exact absurd ⟨h.1, h.2.resolve_left (by simp)⟩ hg
      · cases hs
  | declareRole c s k =>
    by_cases hg : ¬ SlotUsed σ c s ∧ ¬ GrantHolds σ c k
    · simp only [step, hg, not_false_eq_true, Bool.true_eq_false, false_or, and_self, ite_true,
        Option.some.injEq] at hs
      subst hs
      refine ⟨hpair, fun g hg' ⟨r, hr, hc, hk⟩ => ?_⟩
      simp only [List.mem_insert_iff] at hr
      rcases hr with rfl | hr
      · exact hg.2 ⟨g, hg', hc.symm, hk.symm⟩
      · exact hrole g hg' ⟨r, hr, hc, hk⟩
    · simp only [step] at hs
      split at hs
      · next h => exact absurd ⟨h.1, h.2.resolve_left (by simp)⟩ hg
      · cases hs
  | revokeRole c s =>
    by_cases hu : SlotUsed σ c s
    · simp only [step, hu, ite_true, Option.some.injEq] at hs
      subst hs
      exact ⟨hpair, fun g hg ⟨r, hr, hc, hk⟩ => hrole g hg ⟨r, (List.mem_filter.mp hr).1, hc, hk⟩⟩
    · simp [step, hu] at hs

theorem init_obligation {σ : State C M I Key T Sl} (h : Init σ) : Obligation σ := by
  simp [Obligation, h.1]

/-- **R's obligation, unbounded**: every state the fenced model reaches satisfies Quint's
`obligation`, for every atom type and history length. -/
theorem reachable_obligation {σ : State C M I Key T Sl} (h : Reachable true σ) : Obligation σ := by
  induction h with
  | init hi => exact init_obligation hi
  | step _ hs ih => exact step_obligation ih hs

/-- The state after a sequence of actions, `none` once one is disabled. -/
def run (g : Bool) : State C M I Key T Sl → List (Action C M I Key T Sl) → Option (State C M I Key T Sl)
  | σ, [] => some σ
  | σ, a :: as => (step g σ a).bind (run g · as)

theorem reachable_run {g : Bool} {as : List (Action C M I Key T Sl)} :
    ∀ {σ τ}, Reachable g σ → run g σ as = some τ → Reachable g τ := by
  induction as with
  | nil => intro σ τ h hr; cases hr; exact h
  | cons a as ih =>
    intro σ τ h hr
    simp only [run, Option.bind_eq_some_iff] at hr
    obtain ⟨σ', hs, hr⟩ := hr
    exact ih (.step h hs) hr

/-- A predicate some run from an initial state ends in holds of a reachable state. -/
theorem exists_run {g : Bool} {p : State C M I Key T Sl → Prop} [DecidablePred p]
    (σ : State C M I Key T Sl) (as : List (Action C M I Key T Sl)) (hi : Init σ)
    (hp : (run g σ as).any (fun τ => decide (p τ)) = true) : ∃ τ, Reachable g τ ∧ p τ := by
  cases hr : run g σ as with
  | none => simp [hr] at hp
  | some τ => exact ⟨τ, reachable_run (.init hi) hr, by simpa [hr] using hp⟩

/-- The guard conjuncts only the fenced model has (`not(GUARDED) or …`), in the order of the
mutant file's guards, each `true` of the actions it does not guard. -/
def fence : List (State C M I Key T Sl → Action C M I Key T Sl → Bool) :=
  [fun σ a => match a with | .grant c _ _ k _ _ => !decide (RoleKey σ c k) | _ => true,
   fun σ a => match a with | .grant c _ _ k d t => decide (Side σ c k d t) | _ => true,
   fun σ a => match a with | .grant c m _ k _ _ => decide (Once σ c k m) | _ => true,
   fun σ a => match a with | .declareRole c _ k => !decide (GrantHolds σ c k) | _ => true]

/-- How many fence conjuncts `R` has: RegistryPins checks the mutant file's guards against it. -/
def fenceConjuncts : Nat :=
  (fence (C := Unit) (M := Unit) (I := Unit) (Key := Unit) (T := Unit) (Sl := Unit)).length

/-- The fenced step is the control step restricted by exactly the fence conjuncts. -/
theorem step_fence (σ : State C M I Key T Sl) (a : Action C M I Key T Sl) :
    step true σ a = if fence.all (· σ a) then step false σ a else none := by
  cases a with
  | grant c m i k d t =>
    by_cases hr : RoleKey σ c k <;> by_cases hs : Side σ c k d t <;> by_cases ho : Once σ c k m <;>
      simp [step, fence, Apart, hr, hs, ho]
  | declareRole c s k => by_cases hg : GrantHolds σ c k <;> simp [step, fence, hg]
  | revokeRole c s => simp [step, fence]

/-! ### Locality, for the `local` sameness method -/

/-- The state as two set components; the ghost `revoked` is forgotten. -/
def toSt (σ : State C M I Key T Sl) : BizKitSetModel.St (Grant C M I Key T) (C × Sl × Key) :=
  (σ.grants, σ.roleKeys)

/-- `grant`'s per-grant guard: the key id unused and, fenced, a held grant on the claim's side and
of another merchant. -/
def grantOk (guarded : Bool) (c : C) (m : M) (i : I) (k : Key) (d : Bool) (t : T) (h : Grant C M I Key T) :
    Bool :=
  !decide (h.chapter = c ∧ h.merchant = m ∧ h.keyId = i) &&
    (!guarded || decide ((h.chapter = c ∧ h.key = k) →
      (if d then h.dispatch = true ∧ h.tenant = some t else h.dispatch = false) ∧ h.merchant ≠ m))

/-- Each action as a shape of the §1.8 grammar. -/
def shape (guarded : Bool) :
    Action C M I Key T Sl → BizKitSetModel.Shape (Grant C M I Key T) (C × Sl × Key)
  | .grant c m i k d t =>
    ⟨⟨grantOk guarded c m i k d t, fun r => !guarded || !decide (r.1 = c ∧ r.2.2 = k), none⟩,
      ⟨fun _ => true, [mkGrant c m i k d t]⟩, ⟨fun _ => true, []⟩⟩
  | .declareRole c s k =>
    ⟨⟨fun h => !guarded || !decide (h.chapter = c ∧ h.key = k),
        fun r => !decide (r.1 = c ∧ r.2.1 = s), none⟩,
      ⟨fun _ => true, []⟩, ⟨fun _ => true, [(c, s, k)]⟩⟩
  | .revokeRole c s =>
    ⟨⟨fun _ => true, fun _ => true, some (.inr fun r => decide (r.1 = c ∧ r.2.1 = s))⟩,
      ⟨fun _ => true, []⟩, ⟨fun r => !decide (r.1 = c ∧ r.2.1 = s), []⟩⟩

theorem grant_guard (g : Bool) (σ : State C M I Key T Sl) (c m i k d t) :
    (¬ IdUsed σ c m i ∧ (g = false ∨ Apart σ c k d t ∧ Once σ c k m)) ↔
      (shape g (.grant c m i k d t)).guard.holds (toSt σ) = true := by
  simp only [shape, toSt, holds, Bool.and_true, Bool.and_eq_true, List.all_eq_true, grantOk, Apart, Side,
    Once, RoleKey, IdUsed, mem_held]
  cases g <;> cases d <;> simp only [Bool.not_false, Bool.true_or, Bool.not_true, Bool.false_or,
    decide_eq_true_eq, Bool.not_eq_true', decide_eq_false_iff_not] <;>
    constructor <;> grind

theorem step_shape (g : Bool) (σ : State C M I Key T Sl) (a : Action C M I Key T Sl) :
    BizKitSetModel.OptSetEq ((step g σ a).map toSt) ((shape g a).step (toSt σ)) := by
  cases a with
  | grant c m i k d t =>
    exact optSetEq_ite (grant_guard g σ c m i k d t)
      fun _ => ⟨fun x => by simp [toSt, shape, next_apply, or_comm], fun y => by simp [toSt, shape, next_apply]⟩
  | declareRole c s k =>
    refine optSetEq_ite ?_
      fun _ => ⟨fun x => by simp [toSt, shape, next_apply], fun y => by simp [toSt, shape, next_apply, or_comm]⟩
    cases g <;> simp [shape, toSt, SlotUsed, GrantHolds, holds] <;> grind
  | revokeRole c s =>
    exact optSetEq_ite (by simp [shape, toSt, SlotUsed, holds])
      fun _ => ⟨fun x => by simp [toSt, shape, next_apply], fun y => by simp [toSt, shape, next_apply]⟩

/-- The obligation has width 2: it holds iff it holds of every pair of grants and of every grant
with every declared role key. -/
theorem obligation_local (σ : State C M I Key T Sl) :
    Obligation σ ↔
      (∀ g ∈ σ.grants, ∀ h ∈ σ.grants, Obligation (⟨[g, h], [], []⟩ : State C M I Key T Sl)) ∧
        ∀ g ∈ σ.grants, ∀ r ∈ σ.roleKeys, Obligation (⟨[g], [r], []⟩ : State C M I Key T Sl) := by
  constructor
  · intro ⟨hpair, hrole⟩
    refine ⟨fun g hg h hh => ⟨fun x hx y hy => ?_, by simp [RoleKey]⟩, fun g hg r hr => ⟨?_, ?_⟩⟩
    · have mem : ∀ z ∈ [g, h], z ∈ σ.grants := by simp [hg, hh]
      exact hpair x (mem x hx) y (mem y hy)
    · intro x hx y hy hne
      simp only [List.mem_singleton] at hx hy
      exact absurd (hx.trans hy.symm) hne.1
    · intro x hx ⟨r', hr', hc, hk⟩
      simp only [List.mem_singleton] at hx hr'
      subst hx hr'
      exact hrole x hg ⟨r', hr, hc, hk⟩
  · intro ⟨hpair, hrole⟩
    refine ⟨fun g hg h hh => (hpair g hg h hh).1 g (by simp) h (by simp), ?_⟩
    intro g hg ⟨r, hr, hc, hk⟩
    exact (hrole g hg r hr).2 g (by simp) ⟨r, by simp, hc, hk⟩

end R

/-! ## P — the fence the append gate implements on its holders' key events

Events are shaped like the envelopes `CoopSubstrate.KeyFence` judges, with the key ids, operator
ids, SCF entities and accountant ids, catalog merchants and envelope types it reads. `pstep`
decides as the Log's live checks (`Procurement.live_check`, `Scf.live_check`,
`GroupBuys.live_check`) then `Validity.check` do, the live checks' own refusals aside (a stale
version, an expiry, an SCF book not open: none is modelled): a domain refusal first
(`type_check`, `admit/3`), then RestaurantCore's most decisive rule
(`RestaurantCore.Admission.check/2` for grants, `role_key_conflicts/3` for role keys), then
`:holder_key_reuse`. An active accountant grant binds its key for its accountant id in its
entity's slot, and an active catalog grant its key for its merchant in the merchant's slot; an
inactive one deactivates the slot, as a procurement version does. A refused event does not fold;
`guarded = false` (an appender without the fence, or history before it) keeps the domain refusals
and drops the fence. -/

namespace P

/-- `accountant a`: an SCF accountant id: one holder in every entity of the chapter, so the id may
hold one key across the chapter's entities. `catalog n`: a merchant's standalone catalog key, one
holder across the merchant's own versions. -/
inductive Holder (X Pc A N : Type) where
  | core | dispatcher (x : X) | route (p : Pc) | operator | accountant (a : A) | catalog (n : N)
  deriving DecidableEq, Repr

/-- `accountant e a`: accountant `a`'s grant in entity `e`; `catalog n`: merchant `n`'s catalog
grant. -/
inductive Slot (X Pc E A N : Type) where
  | role | grant | dispatcher (x : X) | route (p : Pc) | operator (p : Pc) | accountant (e : E) (a : A)
  | catalog (n : N)
  deriving DecidableEq, Repr

/-- A dispatcher `x` names a (tenant, key id) of the instance; a cooperative `p` a route and an
operator slot; `o` an operator id; an SCF entity `e` and accountant id `a` an accountant grant
(`ScfAccountantGrantedV1`); a merchant `n` a catalog grant (`CommerceCatalogGrantedV1`); a frame
event is an envelope type the fence does not read. -/
inductive Event (C Key M I T Sl X Pc O E A N : Type) where
  | declare (c : C) (s : Sl) (k : Key)
  | revokeRole (c : C) (s : Sl)
  | device (c : C) (m : M) (i : I) (k : Key)
  | dispatch (c : C) (m : M) (i : I) (k : Key) (t : T)
  | revokeGrant (c : C) (m : M) (i : I)
  | dispatcher (c : C) (k : Key) (x : X)
  | route (c : C) (p : Pc) (k : Key) (active : Bool)
  | operator (c : C) (p : Pc) (o : O) (k : Key) (active : Bool)
  | accountant (c : C) (e : E) (a : A) (k : Key) (active : Bool)
  | catalog (c : C) (n : N) (k : Key) (active : Bool)
  | frame (f : Nat)
  deriving DecidableEq, Repr

def Event.isFrame {C Key M I T Sl X Pc O E A N : Type} : Event C Key M I T Sl X Pc O E A N → Bool
  | .frame _ => true
  | _ => false

/-- `RestaurantCore.Admission.key_rules/0` in rank order, then `:holder_key_reuse`. -/
inductive Rule where
  | deviceDispatch | deviceRole | dispatchRole | dispatchCrossTenant | merchantReuse | holderReuse
  deriving DecidableEq, Repr

/-- The `type_check` and `admit/3` refusals decided before the fence. -/
inductive Domain where
  | roleKeyAlreadyDeclared | unknownRoleKey | dispatcherKeyAlreadyGranted | deviceNotActive | grantKeyIdUsed
  deriving DecidableEq, Repr

/-- `frame`: an event the fence does not read, so no verdict is compared. -/
inductive Verdict where
  | ok
  | domain (d : Domain)
  | fence (r : Rule)
  | frame
  deriving DecidableEq, Repr

variable {C Key M I T Sl X Pc O E A N : Type} [DecidableEq C] [DecidableEq Key] [DecidableEq M] [DecidableEq I]
  [DecidableEq T] [DecidableEq Sl] [DecidableEq X] [DecidableEq Pc] [DecidableEq O] [DecidableEq E]
  [DecidableEq A] [DecidableEq N] [Inhabited T]

abbrev KS (C Key X Pc E A N : Type) := K.State C Key (Holder X Pc A N) (Slot X Pc E A N)
abbrev RS (C M I Key T Sl : Type) := R.State C M I Key T Sl

structure State (C Key M I T Sl X Pc O E A N : Type) where
  k : KS C Key X Pc E A N
  r : RS C M I Key T Sl
  /-- Ghost: the revoked grants, as `(chapter, merchant, key id)`; both models keep revoked
  grants, and only the domain refusal of a second revocation asks. -/
  revoked : List (C × M × I)
  deriving DecidableEq, Repr

/-- The key a slot declares. -/
def slotKey (σ : RS C M I Key T Sl) (c : C) (s : Sl) : Option Key :=
  (σ.roleKeys.find? fun r => decide (r.1 = c ∧ r.2.1 = s)).map (·.2.2)

/-- Another slot of `c` declares `k`. -/
def OtherSlot (σ : RS C M I Key T Sl) (c : C) (s : Sl) (k : Key) : Prop :=
  ∃ r ∈ σ.roleKeys, r.1 = c ∧ r.2.1 ≠ s ∧ r.2.2 = k

instance (σ : RS C M I Key T Sl) (c s k) : Decidable (OtherSlot σ c s k) := by
  unfold OtherSlot; infer_instance

/-- The `K` action an event is, `none` for a `K` stutter. Revoking one of two slots that declare
one key leaves its role binding: `K` forgets every role binding of a key, the code one
declaration. -/
def kproj (σ : State C Key M I T Sl X Pc O E A N) : Event C Key M I T Sl X Pc O E A N →
    Option (K.Action C Key (Holder X Pc A N) (Slot X Pc E A N))
  | .declare c _ k => some (.bind c k .core .role)
  | .revokeRole c s =>
    match slotKey σ.r c s with
    | some k => if OtherSlot σ.r c s k then none else some (.revokeRole c k)
    | none => none
  | .device c _ _ k => some (.bind c k .core .grant)
  | .dispatch c _ _ k _ => some (.bind c k .core .grant)
  | .revokeGrant .. => none
  | .dispatcher c k x => some (.bind c k (.dispatcher x) (.dispatcher x))
  | .route c p k true => some (.bind c k (.route p) (.route p))
  | .route c p _ false => if K.SlotBound σ.k c (.route p) then some (.deactivate c (.route p)) else none
  | .operator c p _ k true => some (.bind c k .operator (.operator p))
  | .operator c p _ _ false =>
    if K.SlotBound σ.k c (.operator p) then some (.deactivate c (.operator p)) else none
  | .accountant c e a k true => some (.bind c k (.accountant a) (.accountant e a))
  | .accountant c e a _ false =>
    if K.SlotBound σ.k c (.accountant e a) then some (.deactivate c (.accountant e a)) else none
  | .catalog c n k true => some (.bind c k (.catalog n) (.catalog n))
  | .catalog c n _ false =>
    if K.SlotBound σ.k c (.catalog n) then some (.deactivate c (.catalog n)) else none
  | .frame _ => none

/-- The `R` action an event is, `none` for an `R` stutter. -/
def rproj : Event C Key M I T Sl X Pc O E A N → Option (R.Action C M I Key T Sl)
  | .declare c s k => some (.declareRole c s k)
  | .revokeRole c s => some (.revokeRole c s)
  | .device c m i k => some (.grant c m i k false default)
  | .dispatch c m i k t => some (.grant c m i k true t)
  | _ => none

/-- A dispatcher `x` of `c` is granted (dispatchers are never revoked). -/
def DispatcherGranted (σ : KS C Key X Pc E A N) (c : C) (x : X) : Prop :=
  ∃ b ∈ σ.binds, b.chapter = c ∧ b.holder = .dispatcher x

instance (σ : KS C Key X Pc E A N) (c x) : Decidable (DispatcherGranted σ c x) := by
  unfold DispatcherGranted; infer_instance

/-- The domain refusals of key events, decided before the fence. -/
def domain (σ : State C Key M I T Sl X Pc O E A N) : Event C Key M I T Sl X Pc O E A N → Option Domain
  | .declare c s _ => if R.SlotUsed σ.r c s then some .roleKeyAlreadyDeclared else none
  | .revokeRole c s => if R.SlotUsed σ.r c s then none else some .unknownRoleKey
  | .device c m i _ => if R.IdUsed σ.r c m i then some .grantKeyIdUsed else none
  | .dispatch c m i _ _ => if R.IdUsed σ.r c m i then some .grantKeyIdUsed else none
  | .revokeGrant c m i =>
    if R.IdUsed σ.r c m i ∧ (c, m, i) ∉ σ.revoked then none else some .deviceNotActive
  | .dispatcher c _ x => if DispatcherGranted σ.k c x then some .dispatcherKeyAlreadyGranted else none
  | _ => none

/-- The first rule, in rank order, whose condition holds. -/
def firstRule : List (Bool × Rule) → Option Rule
  | [] => none
  | (b, r) :: rest => if b then some r else firstRule rest

/-- RestaurantCore's most decisive rule against a claim on `k` in `c` (`key_conflicts/2` and
`role_key_conflicts/3`, sorted by rank); `none` for an event it does not judge. -/
def rrule (σ : RS C M I Key T Sl) : Event C Key M I T Sl X Pc O E A N → Option Rule
  | .declare c _ k =>
    firstRule [(decide (∃ h ∈ R.held σ c k, h.dispatch = false), .deviceRole),
               (decide (∃ h ∈ R.held σ c k, h.dispatch = true), .dispatchRole)]
  | .device c m _ k =>
    firstRule [(decide (∃ h ∈ R.held σ c k, h.dispatch = true), .deviceDispatch),
               (decide (R.RoleKey σ c k), .deviceRole),
               (decide (∃ h ∈ R.held σ c k, h.merchant = m), .merchantReuse)]
  | .dispatch c m _ k t =>
    firstRule [(decide (∃ h ∈ R.held σ c k, h.dispatch = false), .deviceDispatch),
               (decide (R.RoleKey σ c k), .dispatchRole),
               (decide (∃ h ∈ R.held σ c k, h.dispatch = true ∧ h.tenant ≠ some t),
                 .dispatchCrossTenant),
               (decide (∃ h ∈ R.held σ c k, h.merchant = m), .merchantReuse)]
  | _ => none

def kstep (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    KS C Key X Pc E A N :=
  match kproj σ e with
  | some a => (K.step g .role σ.k a).getD σ.k
  | none => σ.k

def rstep (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    RS C M I Key T Sl :=
  match rproj e with
  | some a => (R.step g σ.r a).getD σ.r
  | none => σ.r

/-- The fenced `K` model refuses the event's `K` action. -/
def kRefuses (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) : Bool :=
  match kproj σ e with
  | some a => (K.step true .role σ.k a).isNone
  | none => false

/-- The fold of an admitted event. -/
def apply (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    State C Key M I T Sl X Pc O E A N :=
  { k := kstep g σ e, r := rstep g σ e,
    revoked := match e with
      | .revokeGrant c m i => σ.revoked.insert (c, m, i)
      | _ => σ.revoked }

/-- One append-gate decision and the state after it. -/
def pstep (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    Verdict × State C Key M I T Sl X Pc O E A N :=
  if e.isFrame then (.frame, σ) else
  match domain σ e with
  | some d => (.domain d, σ)
  | none =>
    match (if g then rrule σ.r e else none) with
    | some r => (.fence r, σ)
    | none => if g ∧ kRefuses σ e then (.fence .holderReuse, σ) else (.ok, apply g σ e)

def Init (σ : State C Key M I T Sl X Pc O E A N) : Prop := K.Init σ.k ∧ R.Init σ.r ∧ σ.revoked = []

inductive Reachable (g : Bool) : State C Key M I T Sl X Pc O E A N → Prop
  | init {σ} : Init σ → Reachable g σ
  | step {σ e} : Reachable g σ → Reachable g (pstep g σ e).2

/-- A refused event, and a frame event, leave the state unchanged. -/
theorem refused_stutters (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    (pstep g σ e).1 ≠ .ok → (pstep g σ e).2 = σ := by
  unfold pstep
  split
  · intro; rfl
  · split
    · intro; rfl
    · split
      · intro; rfl
      · split
        · intro; rfl
        · intro h; exact absurd rfl h

theorem frame_stutters (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (f : Nat) :
    pstep g σ (.frame f) = (.frame, σ) := by
  simp [pstep, Event.isFrame]

theorem kstep_is_step (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    kstep g σ e = σ.k ∨ ∃ a, K.step g .role σ.k a = some (kstep g σ e) := by
  unfold kstep
  split
  · next a _ =>
    cases h : K.step g .role σ.k a with
    | none => exact .inl rfl
    | some σ' => exact .inr ⟨a, by simp [h]⟩
  · exact .inl rfl

theorem rstep_is_step (g : Bool) (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    rstep g σ e = σ.r ∨ ∃ a, R.step g σ.r a = some (rstep g σ e) := by
  unfold rstep
  split
  · next a _ =>
    cases h : R.step g σ.r a with
    | none => exact .inl rfl
    | some σ' => exact .inr ⟨a, by simp [h]⟩
  · exact .inl rfl

/-- Every product step is a `K` step or stutter and an `R` step or stutter. -/
theorem reachable_proj {g : Bool} {σ : State C Key M I T Sl X Pc O E A N} (h : Reachable g σ) :
    K.Reachable g .role σ.k ∧ R.Reachable g σ.r := by
  induction h with
  | init hi => exact ⟨.init hi.1, .init hi.2.1⟩
  | @step σ e _ ih =>
    by_cases hs : (pstep g σ e).1 = .ok
    · have happ : (pstep g σ e).2 = apply g σ e := by
        revert hs; unfold pstep
        split
        · intro h; cases h
        · split
          · intro h; cases h
          · split
            · intro h; cases h
            · split
              · intro h; cases h
              · intro; rfl
      rw [happ]
      refine ⟨?_, ?_⟩
      · rcases kstep_is_step g σ e with h | ⟨a, h⟩
        · show K.Reachable g .role (kstep g σ e); rw [h]; exact ih.1
        · exact .step ih.1 h
      · rcases rstep_is_step g σ e with h | ⟨a, h⟩
        · show R.Reachable g (rstep g σ e); rw [h]; exact ih.2
        · exact .step ih.2 h
    · rw [refused_stutters g σ e hs]; exact ih

/-- **The pilot obligation, unbounded**: every state the fenced append gate reaches satisfies
`key_fence`'s obligation. -/
theorem reachable_key_fence {σ : State C Key M I T Sl X Pc O E A N} (h : Reachable true σ) : K.Obligation σ.k :=
  K.reachable_obligation .role (reachable_proj h).1

/-- … and `restaurant_key_fence`'s. -/
theorem reachable_restaurant_key_fence {σ : State C Key M I T Sl X Pc O E A N} (h : Reachable true σ) :
    R.Obligation σ.r :=
  R.reachable_obligation (reachable_proj h).2

/-! ### The product decides by exactly the two Quint guards

`rrule` is RestaurantCore's rule relation (the code's formulation); `R.step` carries the Quint
guard `apart and once` (the model's). They agree. -/

theorem firstRule_none {l : List (Bool × Rule)} : firstRule l = none ↔ ∀ p ∈ l, p.1 = false := by
  induction l with
  | nil => simp [firstRule]
  | cons p l ih => obtain ⟨b, r⟩ := p; cases b <;> simp [firstRule, ih]

section
variable (σ : RS C M I Key T Sl) (c : C) (m : M) (i : I) (k : Key) (t : T) (s : Sl)

theorem rrule_declare :
    rrule σ (.declare c s k : Event C Key M I T Sl X Pc O E A N) = none ↔ ¬ R.GrantHolds σ c k := by
  simp only [rrule, firstRule_none, List.mem_cons, List.mem_nil_iff, or_false, forall_eq_or_imp, forall_eq,
    decide_eq_false_iff_not]
  constructor
  · intro ⟨h1, h2⟩ ⟨g, hg, hc, hk⟩
    have hm : g ∈ R.held σ c k := R.mem_held.mpr ⟨hg, hc, hk⟩
    cases hgd : g.dispatch
    · exact h1 ⟨g, hm, hgd⟩
    · exact h2 ⟨g, hm, hgd⟩
  · intro hg
    have hnil : ∀ h ∈ R.held σ c k, False := fun h hm =>
      let ⟨hh, hc, hk⟩ := R.mem_held.mp hm; hg ⟨h, hh, hc, hk⟩
    exact ⟨fun ⟨h, hm, _⟩ => hnil h hm, fun ⟨h, hm, _⟩ => hnil h hm⟩

theorem rrule_device :
    rrule σ (.device c m i k : Event C Key M I T Sl X Pc O E A N) = none ↔
      (R.Apart σ c k false t ∧ R.Once σ c k m) := by
  simp only [rrule, firstRule_none, List.mem_cons, List.mem_nil_iff, or_false, forall_eq_or_imp, forall_eq,
    decide_eq_false_iff_not, R.Apart, R.Side, R.Once, Bool.false_eq_true, ite_false]
  constructor
  · intro ⟨h1, h2, h3⟩
    refine ⟨⟨h2, fun h hm => ?_⟩, fun h hm he => h3 ⟨h, hm, he⟩⟩
    cases hd : h.dispatch
    · rfl
    · exact absurd ⟨h, hm, hd⟩ h1
  · intro ⟨⟨h2, hside⟩, honce⟩
    refine ⟨fun ⟨h, hm, hd⟩ => ?_, h2, fun ⟨h, hm, he⟩ => honce h hm he⟩
    have := hside h hm
    simp [hd] at this

theorem rrule_dispatch :
    rrule σ (.dispatch c m i k t : Event C Key M I T Sl X Pc O E A N) = none ↔
      (R.Apart σ c k true t ∧ R.Once σ c k m) := by
  simp only [rrule, firstRule_none, List.mem_cons, List.mem_nil_iff, or_false, forall_eq_or_imp, forall_eq,
    decide_eq_false_iff_not, R.Apart, R.Side, R.Once, ite_true]
  constructor
  · intro ⟨h1, h2, h3, h4⟩
    refine ⟨⟨h2, fun h hm => ?_⟩, fun h hm he => h4 ⟨h, hm, he⟩⟩
    have hd : h.dispatch = true := by
      cases hh : h.dispatch
      · exact absurd ⟨h, hm, hh⟩ h1
      · rfl
    exact ⟨hd, Classical.byContradiction fun ht => h3 ⟨h, hm, hd, ht⟩⟩
  · intro ⟨⟨h2, hside⟩, honce⟩
    refine ⟨fun ⟨h, hm, hd⟩ => ?_, h2, fun ⟨h, hm, _, ht⟩ => ht (hside h hm).2,
      fun ⟨h, hm, he⟩ => honce h hm he⟩
    have := (hside h hm).1
    simp [hd] at this

end

theorem rrule_none_iff (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N)
    (a : R.Action C M I Key T Sl) (hd : domain σ e = none) (ha : rproj e = some a) :
    rrule σ.r e = none ↔ (R.step true σ.r a).isSome := by
  cases e with
  | declare c s k =>
    simp only [rproj, Option.some.injEq] at ha; subst ha
    have hs : ¬ R.SlotUsed σ.r c s := by simp only [domain] at hd; split at hd <;> simp_all
    rw [rrule_declare]
    by_cases hg : R.GrantHolds σ.r c k <;> simp [R.step, hs, hg]
  | revokeRole c s =>
    simp only [rproj, Option.some.injEq] at ha; subst ha
    have hs : R.SlotUsed σ.r c s := by simp only [domain] at hd; split at hd <;> simp_all
    simp [rrule, R.step, hs]
  | device c m i k =>
    simp only [rproj, Option.some.injEq] at ha; subst ha
    have hu : ¬ R.IdUsed σ.r c m i := by simp only [domain] at hd; split at hd <;> simp_all
    rw [rrule_device _ _ _ _ _ default]
    by_cases hg : R.Apart σ.r c k false default ∧ R.Once σ.r c k m <;> simp [R.step, hu, hg]
  | dispatch c m i k t =>
    simp only [rproj, Option.some.injEq] at ha; subst ha
    have hu : ¬ R.IdUsed σ.r c m i := by simp only [domain] at hd; split at hd <;> simp_all
    rw [rrule_dispatch]
    by_cases hg : R.Apart σ.r c k true t ∧ R.Once σ.r c k m <;> simp [R.step, hu, hg]
  | revokeGrant | dispatcher | route | operator | accountant | catalog | frame => simp [rproj] at ha

theorem rrule_none_of_rproj_none (σ : RS C M I Key T Sl) (e : Event C Key M I T Sl X Pc O E A N)
    (h : rproj e = none) : rrule σ e = none := by
  cases e <;> simp_all [rproj, rrule]

/-- **Exact composition**: the fenced gate admits an event iff it is no frame event, no domain
rule refuses it, and its `R` and `K` actions are enabled in the fenced Quint-transliterated
models. -/
theorem ok_iff (σ : State C Key M I T Sl X Pc O E A N) (e : Event C Key M I T Sl X Pc O E A N) :
    (pstep true σ e).1 = .ok ↔
      e.isFrame = false ∧ domain σ e = none ∧
      (∀ a, rproj e = some a → (R.step true σ.r a).isSome) ∧
      (∀ a, kproj σ e = some a → (K.step true .role σ.k a).isSome) := by
  unfold pstep
  cases hf : e.isFrame
  · simp only [Bool.false_eq_true, ite_false, true_and]
    cases hd : domain σ e with
    | some d => simp
    | none =>
      simp only [ite_true, true_and]
      have hk : kRefuses σ e = true ↔
          ¬ ∀ a, kproj σ e = some a → (K.step true .role σ.k a).isSome := by
        unfold kRefuses
        split
        · next a ha => simp [ha, Option.isNone_iff_eq_none, Option.isSome_iff_ne_none]
        · next ha => simp [ha]
      cases hr : rproj e with
      | none =>
        rw [rrule_none_of_rproj_none σ.r e hr]
        by_cases hkr : kRefuses σ e = true
        · simp [hkr, hk.mp hkr]
        · simpa [hkr] using Classical.not_not.mp (mt hk.mpr hkr)
      | some a =>
        have hiff := rrule_none_iff σ e a hd hr
        cases hrr : rrule σ.r e with
        | some r =>
          have : ¬ (R.step true σ.r a).isSome := fun h => by simp [hiff.mpr h] at hrr
          simp only [reduceCtorEq, false_iff, not_and, Option.some.injEq]
          intro h; exact absurd (h a rfl) this
        | none =>
          simp only [Option.some.injEq, forall_eq', hiff.mp hrr, true_and]
          by_cases hkr : kRefuses σ e = true
          · simp [hkr, hk.mp hkr]
          · simpa [hkr] using Classical.not_not.mp (mt hk.mpr hkr)
  · simp

end P

/-! ## The Quint witnesses and invariant conjuncts

A Quint witness is a negated `val`: it is found when it is false. Each predicate here is what
holds where it is found. -/

namespace KW

variable {C Key H S : Type} [DecidableEq C] [DecidableEq Key] [DecidableEq H] [DecidableEq S]

/-- `obligationWitness` found: one operator key serves two cooperatives, admitted by the fence.
```quint
val obligationWitness = not(binds.exists(b => binds.exists(o =>
  b.fresh and o.fresh and b.holder == "operator" and o.holder == "operator" and
    b.chapter == o.chapter and b.key == o.key and b.slot != o.slot)))
``` -/
def OperatorShare (operator : H) (σ : K.State C Key H S) : Prop :=
  ∃ b ∈ σ.binds, ∃ o ∈ σ.binds, b.fresh = true ∧ o.fresh = true ∧ b.holder = operator ∧
    o.holder = operator ∧ b.chapter = o.chapter ∧ b.key = o.key ∧ b.slot ≠ o.slot

/-- `crossChapterWitness` found: one key bound by two holders in two chapters, both admitted.
```quint
val crossChapterWitness = not(binds.exists(b => binds.exists(o =>
  b.fresh and o.fresh and b.key == o.key and b.chapter != o.chapter and
    b.holder != o.holder)))
``` -/
def CrossChapter (σ : K.State C Key H S) : Prop :=
  ∃ b ∈ σ.binds, ∃ o ∈ σ.binds, b.fresh = true ∧ o.fresh = true ∧ b.key = o.key ∧
    b.chapter ≠ o.chapter ∧ b.holder ≠ o.holder

/-- `remediationWitness` found: a slot whose key collides from before the fence is deactivated.
```quint
val remediationWitness = not(deactivated.exists(d => binds.exists(b => binds.exists(o =>
  b.chapter == d._1 and b.slot == d._2 and o.chapter == b.chapter and o.key == b.key and
    o.holder != b.holder))))
``` -/
def Remediation (σ : K.State C Key H S) : Prop :=
  ∃ d ∈ σ.deactivated, ∃ b ∈ σ.binds, ∃ o ∈ σ.binds, b.chapter = d.1 ∧ b.slot = d.2 ∧
    o.chapter = b.chapter ∧ o.key = b.key ∧ o.holder ≠ b.holder

/-- Quint `rotated(slots)`: a slot among `slots` rotated between two keys, both admitted.
```quint
def rotated(slots: Set[str]): bool = binds.exists(b => binds.exists(o =>
  b.fresh and o.fresh and slots.contains(b.slot) and b.chapter == o.chapter and
    b.slot == o.slot and b.key != o.key))
``` -/
def Rotated (slots : List S) (σ : K.State C Key H S) : Prop :=
  ∃ b ∈ σ.binds, ∃ o ∈ σ.binds, b.fresh = true ∧ o.fresh = true ∧ b.slot ∈ slots ∧
    b.chapter = o.chapter ∧ b.slot = o.slot ∧ b.key ≠ o.key

/-- `rotationWitness` found: a route and an operator slot each rotated.
```quint
val rotationWitness = not(rotated(ROUTE_SLOTS) and rotated(OPERATOR_SLOTS))
``` -/
def Rotation (routeSlots operatorSlots : List S) (σ : K.State C Key H S) : Prop :=
  Rotated routeSlots σ ∧ Rotated operatorSlots σ

/-- `revocationWitness` found: another holder binds a key whose role declaration was revoked.
```quint
val revocationWitness = not(binds.exists(b =>
  b.fresh and b.holder != "core" and revoked.contains((b.chapter, b.key))))
``` -/
def Revocation (core : H) (σ : K.State C Key H S) : Prop :=
  ∃ b ∈ σ.binds, b.fresh = true ∧ b.holder ≠ core ∧ (b.chapter, b.key) ∈ σ.revoked

instance (operator : H) (σ : K.State C Key H S) : Decidable (OperatorShare operator σ) := by
  unfold OperatorShare; infer_instance
instance (σ : K.State C Key H S) : Decidable (CrossChapter σ) := by unfold CrossChapter; infer_instance
instance (σ : K.State C Key H S) : Decidable (Remediation σ) := by unfold Remediation; infer_instance
instance (slots : List S) (σ : K.State C Key H S) : Decidable (Rotated slots σ) := by
  unfold Rotated; infer_instance
instance (rs os : List S) (σ : K.State C Key H S) : Decidable (Rotation rs os σ) := by
  unfold Rotation; infer_instance
instance (core : H) (σ : K.State C Key H S) : Decidable (Revocation core σ) := by
  unfold Revocation; infer_instance

end KW

namespace RW

variable {C M I Key T Sl : Type} [DecidableEq C] [DecidableEq M] [DecidableEq I] [DecidableEq Key]
  [DecidableEq T] [DecidableEq Sl]

/-- `obligationWitness` found: one Dispatch key serves two merchants of its tenant.
```quint
val obligationWitness = not(grants.exists(g => grants.exists(h =>
  g.dispatch and h.dispatch and g.chapter == h.chapter and g.key == h.key and g.merchant != h.merchant)))
``` -/
def DispatchShare (σ : R.State C M I Key T Sl) : Prop :=
  ∃ g ∈ σ.grants, ∃ h ∈ σ.grants, g.dispatch = true ∧ h.dispatch = true ∧
    g.chapter = h.chapter ∧ g.key = h.key ∧ g.merchant ≠ h.merchant

/-- `revocationWitness` found: a grant on a key whose role declaration was revoked in its chapter.
```quint
val revocationWitness = not(grants.exists(g => revoked.contains((g.chapter, g.key))))
``` -/
def Revocation (σ : R.State C M I Key T Sl) : Prop := ∃ g ∈ σ.grants, (g.chapter, g.key) ∈ σ.revoked

instance (σ : R.State C M I Key T Sl) : Decidable (DispatchShare σ) := by
  unfold DispatchShare; infer_instance
instance (σ : R.State C M I Key T Sl) : Decidable (Revocation σ) := by unfold Revocation; infer_instance

end RW

/-! `R.Obligation`'s three clauses, as the mutant file's N2 mutants split it: merchant, side
(`dispatch ==` with the tenant clause, which implies it) and role. -/

namespace RC

variable {C M I Key T Sl : Type} [DecidableEq C] [DecidableEq M] [DecidableEq I] [DecidableEq Key]
  [DecidableEq T] [DecidableEq Sl]

/-- Two grants of one key in a chapter are of two merchants. -/
def MerchantApart (σ : R.State C M I Key T Sl) : Prop :=
  ∀ g ∈ σ.grants, ∀ h ∈ σ.grants, (g ≠ h ∧ g.chapter = h.chapter ∧ g.key = h.key) →
    g.merchant ≠ h.merchant

/-- … on one side, and Dispatch grants of one tenant. -/
def SameSide (σ : R.State C M I Key T Sl) : Prop :=
  ∀ g ∈ σ.grants, ∀ h ∈ σ.grants, (g ≠ h ∧ g.chapter = h.chapter ∧ g.key = h.key) →
    g.dispatch = h.dispatch ∧ (g.dispatch = false ∨ g.tenant = h.tenant)

/-- No grant holds a declared role key. -/
def NoRoleKey (σ : R.State C M I Key T Sl) : Prop := ∀ g ∈ σ.grants, ¬ R.RoleKey σ g.chapter g.key

instance (σ : R.State C M I Key T Sl) : Decidable (MerchantApart σ) := by
  unfold MerchantApart; infer_instance
instance (σ : R.State C M I Key T Sl) : Decidable (SameSide σ) := by unfold SameSide; infer_instance
instance (σ : R.State C M I Key T Sl) : Decidable (NoRoleKey σ) := by unfold NoRoleKey; infer_instance

theorem obligation_iff (σ : R.State C M I Key T Sl) :
    R.Obligation σ ↔ MerchantApart σ ∧ SameSide σ ∧ NoRoleKey σ := by
  constructor
  · intro ⟨hp, hr⟩
    exact ⟨fun g hg h hh hne => (hp g hg h hh hne).1, fun g hg h hh hne => (hp g hg h hh hne).2, hr⟩
  · intro ⟨hm, hs, hr⟩
    exact ⟨fun g hg h hh hne => ⟨hm g hg h hh hne, hs g hg h hh hne⟩, hr⟩

end RC

/-! ## Instances: ι₀, Quint's constants

`key_fence_spec`: chapters a b; keys k1 k2; holders `core`, `dispatcher:t1:x1`, `dispatcher:t2:x2`,
`route:c1`, `route:c2`, `operator` at their slots; `PRE_FENCE`. `restaurant_key_fence_spec`:
chapters a b; merchants m1 m2; key ids i1 i2; keys k1 k2 k3; tenants t1 t2; slots governance
steward. Each witness and control theorem is an action sequence from Quint's `init`, its last
state checked by `decide`. -/

namespace Instances

abbrev KS := K.State String String String String
abbrev RS := R.State String String String String String String

/-- Quint `PRE_FENCE`: one key both a route and an operator key, before the fence. -/
def preFence : List (K.Bind String String String String) :=
  [⟨"a", "k1", "route:c1", "route:c1", false⟩, ⟨"a", "k1", "operator", "operator:c1", false⟩]

/-- Quint `init`, unseeded and seeded. -/
def kPlain : KS := ⟨[], [], []⟩
def kSeeded : KS := ⟨preFence, [], []⟩
def rInit : RS := ⟨[], [], []⟩

theorem k_operator_share_reachable :
    ∃ σ : KS, K.Reachable true "role" σ ∧ KW.OperatorShare "operator" σ := by
  exact K.exists_run kPlain
    [.bind "a" "k1" "operator" "operator:c1", .bind "a" "k1" "operator" "operator:c2"] (by decide) (by decide)

theorem k_cross_chapter_reachable : ∃ σ : KS, K.Reachable true "role" σ ∧ KW.CrossChapter σ := by
  exact K.exists_run kPlain
    [.bind "a" "k1" "core" "role", .bind "b" "k1" "dispatcher:t1:x1" "dispatcher:t1:x1"]
    (by decide) (by decide)

theorem k_remediation_reachable : ∃ σ : KS, K.Reachable true "role" σ ∧ KW.Remediation σ := by
  exact K.exists_run kSeeded [.deactivate "a" "route:c1"] (by decide) (by decide)

theorem k_rotation_reachable :
    ∃ σ : KS, K.Reachable true "role" σ ∧
      KW.Rotation ["route:c1", "route:c2"] ["operator:c1", "operator:c2"] σ := by
  exact K.exists_run kPlain [.bind "a" "k1" "route:c1" "route:c1", .bind "a" "k2" "route:c1" "route:c1",
    .bind "b" "k1" "operator" "operator:c1", .bind "b" "k2" "operator" "operator:c1"] (by decide) (by decide)

theorem k_revocation_reachable : ∃ σ : KS, K.Reachable true "role" σ ∧ KW.Revocation "core" σ := by
  exact K.exists_run kPlain [.bind "a" "k1" "core" "role", .revokeRole "a" "k1",
    .bind "a" "k1" "dispatcher:t1:x1" "dispatcher:t1:x1"] (by decide) (by decide)

theorem k_control_violates : ∃ σ : KS, K.Reachable false "role" σ ∧ ¬ K.Obligation σ := by
  exact K.exists_run kPlain [.bind "a" "k1" "core" "role", .bind "a" "k1" "route:c1" "route:c1"]
    (by decide) (by decide)

theorem r_dispatch_share_reachable : ∃ σ : RS, R.Reachable true σ ∧ RW.DispatchShare σ := by
  exact R.exists_run rInit [.grant "a" "m1" "i1" "k1" true "t1", .grant "a" "m2" "i1" "k1" true "t1"]
    (by decide) (by decide)

theorem r_revocation_reachable : ∃ σ : RS, R.Reachable true σ ∧ RW.Revocation σ := by
  exact R.exists_run rInit [.declareRole "a" "governance" "k1", .revokeRole "a" "governance",
    .grant "a" "m1" "i1" "k1" false "t1"] (by decide) (by decide)

theorem r_control_violates : ∃ σ : RS, R.Reachable false σ ∧ ¬ R.Obligation σ := by
  exact R.exists_run rInit [.declareRole "a" "governance" "k1", .grant "a" "m1" "i1" "k1" false "t1"]
    (by decide) (by decide)

/-- N2 in Lean: the control reaches, for each clause of the obligation, a state that breaks it
alone. -/
theorem r_control_violates_each :
    (∃ σ : RS, R.Reachable false σ ∧ ¬ RC.MerchantApart σ ∧ RC.SameSide σ ∧ RC.NoRoleKey σ) ∧
    (∃ σ : RS, R.Reachable false σ ∧ RC.MerchantApart σ ∧ ¬ RC.SameSide σ ∧ RC.NoRoleKey σ) ∧
    (∃ σ : RS, R.Reachable false σ ∧ RC.MerchantApart σ ∧ RC.SameSide σ ∧ ¬ RC.NoRoleKey σ) :=
  ⟨R.exists_run rInit [.grant "a" "m1" "i1" "k1" false "t1", .grant "a" "m1" "i2" "k1" false "t1"]
      (by decide) (by decide),
    R.exists_run rInit [.grant "a" "m1" "i1" "k1" true "t1", .grant "a" "m2" "i1" "k1" true "t2"]
      (by decide) (by decide),
    R.exists_run rInit [.declareRole "a" "governance" "k1", .grant "a" "m1" "i1" "k1" false "t1"]
      (by decide) (by decide)⟩

/-! Negative controls: an unfenced collision breaks each obligation. -/

/-- Two holders of `k1` in chapter `a`, both admitted by the fence. -/
def unfencedK : KS :=
  ⟨[⟨"a", "k1", "core", "role", true⟩, ⟨"a", "k1", "route:c1", "route:c1", true⟩], [], []⟩
example : ¬ K.Obligation unfencedK := by decide

/-- A device grant of a declared role key. -/
def unfencedR : RS := ⟨[⟨"a", "m1", "i1", "k1", false, none⟩], [("a", "governance", "k1")], []⟩
example : ¬ R.Obligation unfencedR := by decide

end Instances

end BizKitKeyFence
