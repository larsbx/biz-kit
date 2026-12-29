import BizKitDomainSpec

/-!
# Dispatch's assignments, as a domain

The first real module written as a `BizKitDomainSpec.Domain`
(docs/architecture/2026-12-22-dispatch-assignments-specification.md), and the Lean twin of
formal/quint/obligations/dispatch_core_assignments.qnt. It says what `DispatchCore.Admission`
admits and does: the rules D1-D7, over any number of tenants, keys, assignments and things.

* `domain`: two resources. A dispatcher is granted by governance; an assignment is planned,
  activated, completed and cancelled by a dispatcher of its tenant. Whether a thing is busy
  is read from the table of assignments. `domain false` is the control.
* `reachable_obligation`: what holds after any history.
* `indexed`: the machine the Elixir code is, which never scans the table but keeps an index of
  who holds what. `indexed_satisfies` proves it meets the conditions S1-S4.
-/

namespace BizKitDispatchCoreAssignments
open BizKitDomainSpec

inductive Actor
  /-- A signer with a governance key the chapter declared. -/
  | governance
  /-- Any other signer: a key id and the public key it signed with. -/
  | key (id pub : Nat)
  deriving DecidableEq, Repr

inductive Res | dispatcher | assignment
  deriving DecidableEq, Repr

inductive Act | grant | plan | activate | complete | cancel
  /-- Any other action name a payload may carry. -/
  | unknown
  deriving DecidableEq, Repr

inductive Status | planned | active | completed | cancelled
  deriving DecidableEq, Repr

inductive Thing | operator (n : Nat) | vehicle (n : Nat) | trailer (n : Nat)
  deriving DecidableEq, Repr

structure Holds where
  operator : Nat
  vehicle : Option Nat
  trailer : Option Nat
  deriving DecidableEq, Repr

def Holds.things (h : Holds) : List Thing :=
  .operator h.operator :: ((h.vehicle.map .vehicle).toList ++ (h.trailer.map .trailer).toList)

inductive In
  | grant (tenant key pub : Nat)
  | plan (tenant id load : Nat) (holds : Holds)
  | move (tenant id version : Nat)
  deriving DecidableEq, Repr

def In.tenant : In → Nat | .grant t _ _ | .plan t _ _ _ | .move t _ _ => t

structure Grant where
  tenant : Nat
  key : Nat
  pub : Nat
  deriving DecidableEq, Repr

structure Row where
  tenant : Nat
  id : Nat
  load : Nat
  holds : Holds
  status : Status
  version : Nat
  deriving DecidableEq, Repr

structure State where
  grants : List Grant
  rows : List Row
  deriving DecidableEq, Repr

abbrev Req := Request Actor Res Act In

def Row.is (t a : Nat) (r : Row) : Bool := r.tenant == t && r.id == a

def State.row? (s : State) (t a : Nat) : Option Row := s.rows.find? (Row.is t a)

/-- The actor's key was granted for the tenant, with this public key. -/
def State.dispatches (s : State) (t : Nat) : Actor → Bool
  | .governance => false
  | .key k p => s.grants.contains ⟨t, k, p⟩

/-- No ACTIVE assignment of the tenant holds the thing. -/
def State.free (s : State) (t : Nat) (x : Thing) : Bool :=
  !s.rows.any fun r => r.tenant == t && r.status == .active && r.holds.things.contains x

/-! ## The domain -/

/-- D4: each move, the statuses it leaves and the one it reaches. -/
def moves : Act → Option (List Status × Status)
  | .activate => some ([.planned], .active)
  | .complete => some ([.active], .completed)
  | .cancel => some ([.planned, .active], .cancelled)
  | _ => none

def grant : Action Actor In State where
  valid | .grant .. => true | _ => false
  guard
    | s, _, .grant t k _ => !s.grants.any fun g => g.tenant == t && g.key == k
    | _, _, _ => false
  change
    | s, _, .grant t k p => { s with grants := ⟨t, k, p⟩ :: s.grants }
    | s, _, _ => s

def plan : Action Actor In State where
  valid | .plan .. => true | _ => false
  guard
    | s, _, .plan t a _ _ => (s.row? t a).isNone
    | _, _, _ => false
  change
    | s, _, .plan t a l h => { s with rows := ⟨t, a, l, h, .planned, 0⟩ :: s.rows }
    | s, _, _ => s

def Row.moveTo (t a : Nat) (to : Status) (r : Row) : Row :=
  if r.is t a then { r with status := to, version := r.version + 1 } else r

def move (guarded : Bool) (from_ : List Status) (to : Status) : Action Actor In State where
  valid | .move .. => true | _ => false
  guard
    | s, _, .move t a v => (s.row? t a).any fun r =>
      r.version == v && from_.contains r.status &&
        (to != .active || !guarded || r.holds.things.all (s.free t))
    | _, _, _ => false
  change
    | s, _, .move t a _ => { s with rows := s.rows.map (Row.moveTo t a to) }
    | s, _, _ => s

/-- Dispatch gives an agent no tool today, so none is specified. -/
def domain (guarded : Bool) : Domain Actor Res Act In Empty State where
  init := ⟨[], []⟩
  policies := []
  resource
    | .dispatcher =>
      { action := fun | .grant => some grant | _ => none
        policies := [{ applies := fun _ => true
                       checks := [.authorizeIf fun c => c.actor == .governance] }] }
    | .assignment =>
      { action := fun
          | .plan => some plan
          | act => (moves act).map fun (from_, to) => move guarded from_ to
        policies := [{ applies := fun _ => true
                       checks := [.authorizeIf fun c =>
                         !guarded || c.state.dispatches c.input.tenant c.actor] }] }
  tool := nofun

/-! ## What it admits, rule by rule -/

theorem admits_grant {s : State} {a : Actor} {i : In} :
    (domain true).admits s ⟨a, .dispatcher, .grant, i⟩ = true ↔
      a = .governance ∧ ∃ t k p, i = .grant t k p ∧ ∀ g ∈ s.grants, ¬ (g.tenant = t ∧ g.key = k) := by
  cases i <;>
    simp [Domain.admits, Domain.allows, domain, grant, authorized, verdict, Policy.holds, passes]
  exact fun _ => ⟨fun h => ⟨_, _, ⟨rfl, rfl⟩, h⟩, by rintro ⟨_, _, ⟨rfl, rfl⟩, h⟩; exact h⟩

theorem admits_plan {s : State} {a : Actor} {i : In} :
    (domain true).admits s ⟨a, .assignment, .plan, i⟩ = true ↔
      s.dispatches i.tenant a = true ∧ ∃ t id l h, i = .plan t id l h ∧ s.row? t id = none := by
  cases i <;>
    simp [Domain.admits, Domain.allows, domain, plan, authorized, verdict, Policy.holds, passes,
      In.tenant]
  exact fun _ => ⟨fun h => ⟨_, _, ⟨rfl, rfl⟩, h⟩, by rintro ⟨_, _, ⟨rfl, rfl⟩, h⟩; exact h⟩

theorem admits_move {s : State} {a : Actor} {act : Act} {i : In} (hp : act ≠ .plan) :
    (domain true).admits s ⟨a, .assignment, act, i⟩ = true ↔
      s.dispatches i.tenant a = true ∧ ∃ from_ to t id v r, moves act = some (from_, to) ∧
        i = .move t id v ∧ s.row? t id = some r ∧ r.version = v ∧ r.status ∈ from_ ∧
        (to = .active → ∀ x ∈ r.holds.things, s.free t x = true) := by
  have e : ((domain true).resource .assignment).action act =
      (moves act).map fun (from_, to) => move true from_ to := by cases act <;> first | rfl | exact absurd rfl hp
  unfold Domain.admits
  simp only [e]
  cases hm : moves act with
  | none => simp
  | some m =>
    obtain ⟨from_, to⟩ := m
    cases i with
    | grant t k p => simp [move]
    | plan t id l h => simp [move]
    | move t id v =>
      cases hr : s.row? t id with
      | none => simp [move, hr]
      | some r =>
        simp [Domain.allows, domain, move, authorized, verdict, Policy.holds, passes, In.tenant, hr,
          and_assoc, Decidable.imp_iff_not_or]

theorem effect_move {s : State} {a : Actor} {act : Act} {t id v : Nat} {from_ : List Status}
    {to : Status} {g : Bool} (hm : moves act = some (from_, to)) :
    (domain g).effect s ⟨a, .assignment, act, .move t id v⟩ =
      { s with rows := s.rows.map (Row.moveTo t id to) } := by
  cases act <;> simp [moves] at hm <;> obtain ⟨_, rfl⟩ := hm <;> rfl

/-- D1: only governance grants. -/
theorem only_governance_grants {s : State} {r : Req} (hr : r.res = .dispatcher)
    (h : (domain true).admits s r = true) : r.actor = .governance := by
  obtain ⟨a, res, act, i⟩ := r
  cases hr
  cases act <;> first | exact (admits_grant.1 h).1 | cases h

/-- D2: whoever plans or moves an assignment holds a key granted for its tenant. -/
theorem only_dispatchers_act {s : State} {r : Req} (hr : r.res = .assignment)
    (h : (domain true).admits s r = true) :
    ∃ k p, r.actor = .key k p ∧ ⟨r.input.tenant, k, p⟩ ∈ s.grants := by
  obtain ⟨a, res, act, i⟩ := r
  cases hr
  have hd : s.dispatches i.tenant a = true := by
    by_cases hp : act = .plan
    · subst hp; exact (admits_plan.1 h).1
    · exact ((admits_move hp).1 h).1
  cases a with
  | governance => cases hd
  | key k p => exact ⟨k, p, rfl, by simpa [State.dispatches] using hd⟩

/-! ## What holds after any history -/

/-- D4: the version counts the moves the status took. -/
def Row.counted (r : Row) : Prop :=
  match r.status with
  | .planned => r.version = 0
  | .active => r.version = 1
  | .completed => r.version = 2
  | .cancelled => r.version = 1 ∨ r.version = 2

structure Obligation (s : State) : Prop where
  /-- D5: two ACTIVE assignments of a tenant that hold the same thing are one. -/
  exclusive : ∀ x ∈ s.rows, ∀ y ∈ s.rows, x.status = .active → y.status = .active →
    x.tenant = y.tenant → ∀ k ∈ x.holds.things, k ∈ y.holds.things → x = y
  /-- D3: a tenant's assignment id names one assignment. -/
  identity : ∀ x ∈ s.rows, ∀ y ∈ s.rows, x.tenant = y.tenant → x.id = y.id → x = y
  /-- D1: a tenant's key id names one public key. -/
  keys : ∀ g ∈ s.grants, ∀ h ∈ s.grants, g.tenant = h.tenant → g.key = h.key → g = h
  /-- D2: nothing is planned for a tenant that was granted no dispatcher. -/
  authorized : ∀ x ∈ s.rows, ∃ g ∈ s.grants, g.tenant = x.tenant
  counted : ∀ x ∈ s.rows, x.counted

theorem row?_none {s : State} {t a : Nat} (h : s.row? t a = none) {r : Row} (hr : r ∈ s.rows) :
    ¬ (r.tenant = t ∧ r.id = a) := by
  have := List.find?_eq_none.1 h r hr
  simpa [Row.is] using this

theorem row?_some {s : State} {t a : Nat} {r : Row} (h : s.row? t a = some r) :
    r ∈ s.rows ∧ r.tenant = t ∧ r.id = a :=
  ⟨List.mem_of_find?_eq_some h, by simpa [Row.is] using List.find?_some h⟩

theorem free_iff {s : State} {t : Nat} {x : Thing} :
    s.free t x = true ↔ ∀ r ∈ s.rows, r.tenant = t → r.status = .active → x ∉ r.holds.things := by
  simp [State.free]

@[simp] theorem moveTo_tenant (t a to) (r : Row) : (r.moveTo t a to).tenant = r.tenant := by
  unfold Row.moveTo; split <;> rfl
@[simp] theorem moveTo_id (t a to) (r : Row) : (r.moveTo t a to).id = r.id := by
  unfold Row.moveTo; split <;> rfl
@[simp] theorem moveTo_holds (t a to) (r : Row) : (r.moveTo t a to).holds = r.holds := by
  unfold Row.moveTo; split <;> rfl

theorem moveTo_hit {t a to} {r : Row} (h : r.tenant = t ∧ r.id = a) :
    r.moveTo t a to = { r with status := to, version := r.version + 1 } := by
  simp [Row.moveTo, Row.is, h.1, h.2]
theorem moveTo_miss {t a to} {r : Row} (h : ¬ (r.tenant = t ∧ r.id = a)) : r.moveTo t a to = r := by
  simp [Row.moveTo, Row.is, h]

theorem counted_move {act : Act} {from_ to} (hm : moves act = some (from_, to)) {r : Row}
    (hs : r.status ∈ from_) (hc : r.counted) :
    Row.counted { r with status := to, version := r.version + 1 } := by
  cases act <;> simp [moves] at hm <;> obtain ⟨rfl, rfl⟩ := hm <;>
    simp at hs <;> (try rcases hs with hs | hs) <;> simp_all [Row.counted]

theorem step_preserves (s : State) (r : Req) (ho : Obligation s)
    (h : (domain true).admits s r = true) : Obligation ((domain true).effect s r) := by
  obtain ⟨a, res, act, i⟩ := r
  cases res with
  | dispatcher =>
    cases act <;> try cases h
    obtain ⟨-, t, k, p, rfl, hn⟩ := admits_grant.1 h
    refine ⟨ho.exclusive, ho.identity, ?_, ?_, ho.counted⟩
    · intro g hg g' hg' ht hk
      rcases List.mem_cons.1 hg with rfl | hg <;> rcases List.mem_cons.1 hg' with rfl | hg'
      · rfl
      · exact absurd ⟨ht.symm, hk.symm⟩ (hn _ hg')
      · exact absurd ⟨ht, hk⟩ (hn _ hg)
      · exact ho.keys _ hg _ hg' ht hk
    · intro x hx
      obtain ⟨g, hg, e⟩ := ho.authorized x hx
      exact ⟨g, List.mem_cons_of_mem _ hg, e⟩
  | assignment =>
    obtain ⟨k, p, rfl, hg⟩ := only_dispatchers_act rfl h
    by_cases hp : act = .plan
    · subst hp
      obtain ⟨-, t, id, l, hs, rfl, hn⟩ := admits_plan.1 h
      refine ⟨?_, ?_, ho.keys, ?_, ?_⟩
      · intro x hx y hy ax ay ht z hz hz'
        rcases List.mem_cons.1 hx with rfl | hx
        · cases ax
        rcases List.mem_cons.1 hy with rfl | hy
        · cases ay
        exact ho.exclusive x hx y hy ax ay ht z hz hz'
      · intro x hx y hy ht hi
        rcases List.mem_cons.1 hx with rfl | hx <;> rcases List.mem_cons.1 hy with rfl | hy
        · rfl
        · exact absurd ⟨ht.symm, hi.symm⟩ (row?_none hn hy)
        · exact absurd ⟨ht, hi⟩ (row?_none hn hx)
        · exact ho.identity x hx y hy ht hi
      · intro x hx
        rcases List.mem_cons.1 hx with rfl | hx
        · exact ⟨_, hg, rfl⟩
        · exact ho.authorized x hx
      · intro x hx
        rcases List.mem_cons.1 hx with rfl | hx
        · rfl
        · exact ho.counted x hx
    · obtain ⟨-, from_, to, t, id, v, r, hm, rfl, hr, -, hst, hfree⟩ := (admits_move hp).1 h
      obtain ⟨hrm, hrt, hri⟩ := row?_some hr
      rw [effect_move hm]
      have one {x} (hx : x ∈ s.rows) (e : x.tenant = t ∧ x.id = id) : x = r :=
        ho.identity x hx r hrm (e.1.trans hrt.symm) (e.2.trans hri.symm)
      refine ⟨?_, ?_, ho.keys, ?_, ?_⟩
      · intro _ mx _ my ax ay ht z hz hz'
        obtain ⟨x, hx, rfl⟩ := List.mem_map.1 mx
        obtain ⟨y, hy, rfl⟩ := List.mem_map.1 my
        simp only [moveTo_tenant, moveTo_holds] at ht hz hz'
        by_cases ex : x.tenant = t ∧ x.id = id <;> by_cases ey : y.tenant = t ∧ y.id = id
        · rw [one hx ex, one hy ey]
        · rw [moveTo_hit ex] at ax
          rw [moveTo_miss ey] at ay
          have := one hx ex; subst this
          exact absurd hz' (free_iff.1 (hfree ax z hz) y hy (ht.symm.trans ex.1) ay)
        · rw [moveTo_miss ex] at ax
          rw [moveTo_hit ey] at ay
          have := one hy ey; subst this
          exact absurd hz (free_iff.1 (hfree ay z hz') x hx (ht.trans ey.1) ax)
        · rw [moveTo_miss ex] at ax
          rw [moveTo_miss ey] at ay
          rw [ho.exclusive x hx y hy ax ay ht z hz hz']
      · intro _ mx _ my ht hi
        obtain ⟨x, hx, rfl⟩ := List.mem_map.1 mx
        obtain ⟨y, hy, rfl⟩ := List.mem_map.1 my
        simp only [moveTo_tenant, moveTo_id] at ht hi
        rw [ho.identity x hx y hy ht hi]
      · intro _ mx
        obtain ⟨x, hx, rfl⟩ := List.mem_map.1 mx
        simpa using ho.authorized x hx
      · intro _ mx
        obtain ⟨x, hx, rfl⟩ := List.mem_map.1 mx
        by_cases ex : x.tenant = t ∧ x.id = id
        · rw [moveTo_hit ex]
          have := one hx ex; subst this
          exact counted_move hm hst (ho.counted x hx)
        · rw [moveTo_miss ex]; exact ho.counted x hx

theorem reachable_obligation {s : State} (h : (domain true).Reachable s) : Obligation s :=
  (domain true).invariant ⟨nofun, nofun, nofun, nofun, nofun⟩ step_preserves h

/-- What an admitted request does: at most one new grant, one new row or one row moved. -/
theorem effect_cases {s : State} {r : Req} (h : (domain true).admits s r = true) :
    (∃ g, g.tenant = r.input.tenant ∧
      (domain true).effect s r = { s with grants := g :: s.grants }) ∨
    (∃ x, x.tenant = r.input.tenant ∧ (domain true).effect s r = { s with rows := x :: s.rows }) ∨
    (∃ id to x, s.row? r.input.tenant id = some x ∧ (x.status = .planned ∨ x.status = .active) ∧
      (domain true).effect s r =
        { s with rows := s.rows.map (Row.moveTo r.input.tenant id to) }) := by
  obtain ⟨a, res, act, i⟩ := r
  cases res with
  | dispatcher =>
    cases act <;> try cases h
    obtain ⟨-, t, k, p, rfl, -⟩ := admits_grant.1 h
    exact .inl ⟨⟨t, k, p⟩, rfl, rfl⟩
  | assignment =>
    by_cases hp : act = .plan
    · subst hp
      obtain ⟨-, t, id, l, hs, rfl, -⟩ := admits_plan.1 h
      exact .inr (.inl ⟨⟨t, id, l, hs, .planned, 0⟩, rfl, rfl⟩)
    · obtain ⟨-, from_, to, t, id, v, x, hm, rfl, hx, -, hst, -⟩ := (admits_move hp).1 h
      refine .inr (.inr ⟨id, to, x, hx, ?_, effect_move hm⟩)
      cases act <;> simp [moves] at hm <;> obtain ⟨rfl, rfl⟩ := hm <;> simp at hst <;> simp [hst]

/-- D1: a grant is never revoked or changed. -/
theorem grant_stays {s : State} {g : Grant} (hg : g ∈ s.grants) (r : Req) :
    g ∈ ((domain true).next s r).grants := by
  unfold Domain.next
  split
  · rcases effect_cases ‹_› with ⟨_, _, e⟩ | ⟨_, _, e⟩ | ⟨_, _, _, _, _, e⟩ <;> rw [e] <;> simp [hg]
  · exact hg

/-- D4: a COMPLETED or CANCELLED assignment never changes again. -/
theorem finished_stays {s : State} (hs : (domain true).Reachable s) {x : Row} (hx : x ∈ s.rows)
    (hf : x.status = .completed ∨ x.status = .cancelled) (r : Req) :
    x ∈ ((domain true).next s r).rows := by
  unfold Domain.next
  split
  · rcases effect_cases ‹_› with ⟨_, _, e⟩ | ⟨_, _, e⟩ | ⟨id, to, y, hy, hst, e⟩ <;> rw [e]
    · exact hx
    · exact List.mem_cons_of_mem _ hx
    · obtain ⟨hym, hyt, hyi⟩ := row?_some hy
      refine List.mem_map.2 ⟨x, hx, moveTo_miss fun ex => ?_⟩
      have := (reachable_obligation hs).identity x hx y hym (ex.1.trans hyt.symm) (ex.2.trans hyi.symm)
      subst this
      rcases hf with hf | hf <;> simp [hf] at hst
  · exact hx

/-- D7: a request changes no other tenant's assignments. -/
theorem tenants_apart {s : State} {r : Req} {t : Nat} (ht : r.input.tenant ≠ t) :
    ((domain true).next s r).rows.filter (·.tenant == t) = s.rows.filter (·.tenant == t) := by
  unfold Domain.next
  split
  · rcases effect_cases ‹_› with ⟨_, _, e⟩ | ⟨x, hx, e⟩ | ⟨id, to, _, _, _, e⟩ <;> rw [e]
    · simp [hx, ht]
    · induction s.rows with
      | nil => rfl
      | cons y ys ih =>
        simp only [List.map_cons, List.filter_cons, moveTo_tenant, ih]
        split
        · rename_i hy
          rw [moveTo_miss fun ey => ht (ey.1.symm.trans (by simpa using hy))]
        · rfl
  · rfl

/-! ## The implementation -/

/-- `tenant.active` in the Elixir code: which assignment holds the thing ACTIVE. -/
abbrev Index := Nat → Thing → Option Nat

def reindex (ix : Index) (t : Nat) (xs : List Thing) (v : Option Nat) : Index :=
  fun t' x => if t' = t ∧ x ∈ xs then v else ix t' x

/-- `DispatchCore.Admission`, as a machine: `check/2` and `fold/2` over the grants and
assignments and the index. It asks the index, never the other assignments, who is busy. -/
def indexed : Impl Req where
  State := State × Index
  init := (⟨[], []⟩, fun _ _ => none)
  check
    | (s, _), ⟨a, .dispatcher, .grant, .grant t k _⟩ =>
      a == .governance && !s.grants.any fun g => g.tenant == t && g.key == k
    | (s, _), ⟨a, .assignment, .plan, .plan t id _ _⟩ => s.dispatches t a && (s.row? t id).isNone
    | (s, ix), ⟨a, .assignment, act, .move t id v⟩ =>
      s.dispatches t a && match moves act, s.row? t id with
        | some (from_, to), some r =>
          v == r.version && from_.contains r.status &&
            (to != .active || r.holds.things.all fun x => (ix t x).isNone)
        | _, _ => false
    | _, _ => false
  fold
    | (s, ix), ⟨_, .dispatcher, _, .grant t k p⟩ => ({ s with grants := ⟨t, k, p⟩ :: s.grants }, ix)
    | (s, ix), ⟨_, .assignment, _, .plan t id l h⟩ =>
      ({ s with rows := ⟨t, id, l, h, .planned, 0⟩ :: s.rows }, ix)
    | (s, ix), ⟨_, .assignment, act, .move t id _⟩ =>
      match moves act, s.row? t id with
      | some (_, to), some r =>
        ({ s with rows := s.rows.map (Row.moveTo t id to) },
         if to = .active then reindex ix t r.holds.things (some id)
         else if r.status = .active then reindex ix t r.holds.things none
         else ix)
      | _, _ => (s, ix)
    | s, _ => s

/-- The index says exactly what the assignments say. -/
def Indexes (s : State) (ix : Index) : Prop :=
  ∀ t x id, ix t x = some id ↔
    ∃ r ∈ s.rows, r.tenant = t ∧ r.id = id ∧ r.status = .active ∧ x ∈ r.holds.things

theorem Indexes.free {s : State} {ix : Index} (h : Indexes s ix) (t : Nat) (x : Thing) :
    (ix t x).isNone = s.free t x := by
  rw [Bool.eq_iff_iff, free_iff, Option.isNone_iff_eq_none, Option.eq_none_iff_forall_ne_some]
  constructor
  · intro hn r hr ht ha hx
    exact hn r.id ((h t x r.id).2 ⟨r, hr, ht, rfl, ha, hx⟩)
  · intro hf id e
    obtain ⟨r, hr, ht, -, ha, hx⟩ := (h t x id).1 e
    exact hf r hr ht ha hx

theorem indexed_check (s : State) (ix : Index) (h : Indexes s ix) (r : Req) :
    indexed.check (s, ix) r = (domain true).admits s r := by
  obtain ⟨a, res, act, i⟩ := r
  have hf := h.free
  cases res <;> cases act <;> cases i <;>
    simp [indexed, Domain.admits, Domain.allows, domain, grant, plan, move, moves, authorized,
      verdict, Policy.holds, passes, In.tenant, hf] <;>
    (rename_i t id v; cases s.row? t id <;> simp [Bool.beq_comm (a := v)])

theorem Indexes.moved {s : State} {ix : Index} (h : Indexes s ix) (ho : Obligation s) {t id : Nat}
    {r : Row} (hr : s.row? t id = some r) {act : Act} {from_ to} (hm : moves act = some (from_, to))
    (hst : r.status ∈ from_) (hfree : to = .active → ∀ x ∈ r.holds.things, s.free t x = true) :
    Indexes { s with rows := s.rows.map (Row.moveTo t id to) }
      (if to = .active then reindex ix t r.holds.things (some id)
       else if r.status = .active then reindex ix t r.holds.things none else ix) := by
  obtain ⟨hrm, hrt, hri⟩ := row?_some hr
  have one {x} (hx : x ∈ s.rows) (e : x.tenant = t ∧ x.id = id) : x = r :=
    ho.identity x hx r hrm (e.1.trans hrt.symm) (e.2.trans hri.symm)
  intro t' x id'
  -- The rows after the move: the moved one, and the others as they were.
  have after : (∃ y ∈ s.rows.map (Row.moveTo t id to), y.tenant = t' ∧ y.id = id' ∧
        y.status = .active ∧ x ∈ y.holds.things) ↔
      (to = .active ∧ t = t' ∧ id = id' ∧ x ∈ r.holds.things) ∨
      (∃ y ∈ s.rows, ¬ (y.tenant = t ∧ y.id = id) ∧ y.tenant = t' ∧ y.id = id' ∧
        y.status = .active ∧ x ∈ y.holds.things) := by
    constructor
    · rintro ⟨_, my, ht, hi, ha, hx⟩
      obtain ⟨y, hy, rfl⟩ := List.mem_map.1 my
      simp only [moveTo_tenant, moveTo_id, moveTo_holds] at ht hi hx
      by_cases e : y.tenant = t ∧ y.id = id
      · rw [moveTo_hit e] at ha
        exact .inl ⟨ha, e.1.symm.trans ht, e.2.symm.trans hi, one hy e ▸ hx⟩
      · rw [moveTo_miss e] at ha
        exact .inr ⟨y, hy, e, ht, hi, ha, hx⟩
    · rintro (⟨ha, rfl, rfl, hx⟩ | ⟨y, hy, e, ht, hi, ha, hx⟩)
      · exact ⟨_, List.mem_map_of_mem hrm, by simp [hrt], by simp [hri],
          by simp [moveTo_hit ⟨hrt, hri⟩, ha], by simpa using hx⟩
      · exact ⟨y, List.mem_map.2 ⟨y, hy, moveTo_miss e⟩, ht, hi, ha, hx⟩
  show _ ↔ ∃ y ∈ s.rows.map (Row.moveTo t id to), _
  rw [after]
  -- Another row that holds `x` ACTIVE.
  have other : (∃ y ∈ s.rows, ¬ (y.tenant = t ∧ y.id = id) ∧ y.tenant = t' ∧ y.id = id' ∧
      y.status = .active ∧ x ∈ y.holds.things) ↔
      ix t' x = some id' ∧ ¬ (t' = t ∧ id' = id) := by
    rw [h t' x id']
    constructor
    · rintro ⟨y, hy, e, rfl, rfl, ha, hx⟩; exact ⟨⟨y, hy, rfl, rfl, ha, hx⟩, e⟩
    · rintro ⟨⟨y, hy, rfl, rfl, ha, hx⟩, e⟩; exact ⟨y, hy, e, rfl, rfl, ha, hx⟩
  rw [other]
  -- What the moved row held before.
  have mine (e : t' = t ∧ id' = id) (hs : ix t' x = some id') :
      r.status = .active ∧ x ∈ r.holds.things := by
    obtain ⟨y, hy, ht, hi, ha, hx⟩ := (h _ _ _).1 hs
    have := one hy ⟨ht.trans e.1, hi.trans e.2⟩
    subst this; exact ⟨ha, hx⟩
  by_cases ha : to = .active
  · subst ha
    have hnot : r.status ≠ .active := by
      cases act <;> simp [moves] at hm
      subst hm; simp at hst; simp [hst]
    simp only [ite_true, reindex, true_and]
    by_cases c : t' = t ∧ x ∈ r.holds.things
    · have hno : ix t' x = none := by
        have := hfree rfl x c.2
        rw [← h.free, Option.isNone_iff_eq_none] at this
        rw [c.1]; exact this
      simp [c.1, c.2, c.1 ▸ hno]
    · rw [ite_eq_right c]
      constructor
      · intro hs; exact .inr ⟨hs, fun e => hnot (mine e hs).1⟩
      · rintro (⟨e, -, hx⟩ | ⟨hs, -⟩)
        · exact absurd ⟨e.symm, hx⟩ c
        · exact hs
  · rw [ite_eq_right ha]
    by_cases hact : r.status = .active
    · rw [ite_eq_left hact]
      simp only [ha, false_and, false_or, reindex]
      by_cases c : t' = t ∧ x ∈ r.holds.things
      · rw [ite_eq_left c]
        constructor
        · nofun
        · rintro ⟨hs, e⟩
          obtain ⟨y, hy, ht, hi, hya, hx⟩ := (h _ _ _).1 hs
          have := ho.exclusive y hy r hrm hya hact (ht.trans (c.1.trans hrt.symm)) x hx c.2
          subst this
          exact absurd ⟨c.1, hi.symm.trans hri⟩ e
      · rw [ite_eq_right c]
        exact ⟨fun hs => ⟨hs, fun e => c ⟨e.1, (mine e hs).2⟩⟩, And.left⟩
    · rw [ite_eq_right hact]
      simp only [ha, false_and, false_or]
      exact ⟨fun hs => ⟨hs, fun e => hact (mine e hs).1⟩, And.left⟩

theorem indexed_step {s : State} {ix : Index} (h : Indexes s ix) (ho : Obligation s) {r : Req}
    (hc : (domain true).admits s r = true) :
    (indexed.fold (s, ix) r).1 = (domain true).effect s r ∧
      Indexes (indexed.fold (s, ix) r).1 (indexed.fold (s, ix) r).2 := by
  obtain ⟨a, res, act, i⟩ := r
  cases res with
  | dispatcher =>
    cases act <;> try cases hc
    obtain ⟨-, t, k, p, rfl, -⟩ := admits_grant.1 hc
    exact ⟨rfl, h⟩
  | assignment =>
    by_cases hp : act = .plan
    · subst hp
      obtain ⟨-, t, id, l, hs, rfl, -⟩ := admits_plan.1 hc
      refine ⟨rfl, fun t' x id' => (h t' x id').trans ?_⟩
      simp [indexed]
    · obtain ⟨-, from_, to, t, id, v, x, hm, rfl, hx, -, hst, hfree⟩ := (admits_move hp).1 hc
      rw [effect_move hm]
      simp only [indexed, hm, hx]
      exact ⟨trivial, h.moved ho hx hm hst hfree⟩

/-- S1-S4: the machine that keeps an index is an implementation of the domain that has none. -/
def indexed_satisfies : Satisfies indexed (domain true) where
  abs := Prod.fst
  inv s := (domain true).Reachable s.1 ∧ Indexes s.1 s.2
  inv_init := ⟨.init, fun _ _ _ => ⟨nofun, nofun⟩⟩
  inv_fold := by
    rintro ⟨s, ix⟩ r ⟨hs, h⟩ hc
    rw [indexed_check s ix h] at hc
    have e := indexed_step h (reachable_obligation hs) hc
    refine ⟨?_, e.2⟩
    have := Domain.Reachable.step r hs
    rw [Domain.next, ite_eq_left hc] at this
    exact e.1 ▸ this
  init := rfl
  check := fun ⟨s, ix⟩ r ⟨_, h⟩ => indexed_check s ix h r
  fold := by
    rintro ⟨s, ix⟩ r ⟨hs, h⟩ hc
    rw [indexed_check s ix h] at hc
    exact (indexed_step h (reachable_obligation hs) hc).1

/-- So what is proved of the specification holds of it, after any history. -/
theorem indexed_obligation {s : indexed.State} (h : indexed.Reachable s) : Obligation s.1 :=
  indexed_satisfies.invariant (fun _ => reachable_obligation) h

namespace Instances

def disp : Actor := .key 1 1
def grantT1 : Req := ⟨.governance, .dispatcher, .grant, .grant 1 1 1⟩
def planned (who : Actor) (id : Nat) : Req := ⟨who, .assignment, .plan, .plan 1 id 0 ⟨7, none, none⟩⟩
def moved (who : Actor) (act : Act) (id v : Nat) : Req := ⟨who, .assignment, act, .move 1 id v⟩

def after (g : Bool) (h : List Req) : State := h.foldl (domain g).next (domain g).init

theorem reachable_after (g : Bool) (h : List Req) : (domain g).Reachable (after g h) := by
  suffices ∀ s, (domain g).Reachable s → (domain g).Reachable (h.foldl (domain g).next s) from
    this _ .init
  induction h with
  | nil => exact fun _ hs => hs
  | cons r h ih => exact fun _ hs => ih _ (.step r hs)

/-- Quint `obligationWitness` is violated: the operator of a COMPLETED assignment is ACTIVE on another. -/
theorem witness_reachable : ∃ s, (domain true).Reachable s ∧ ∃ x ∈ s.rows, ∃ y ∈ s.rows,
    x.status = .completed ∧ y.status = .active ∧ x.holds.operator = y.holds.operator :=
  ⟨_, reachable_after true [grantT1, planned disp 1, planned disp 2, moved disp .activate 1 0,
    moved disp .complete 1 1, moved disp .activate 2 0], by decide⟩

/-- The control activates without looking: one operator, two ACTIVE assignments. -/
theorem control_violates : ∃ s, (domain false).Reachable s ∧ ¬ Obligation s :=
  ⟨_, reachable_after false [grantT1, planned disp 1, planned disp 2, moved disp .activate 1 0,
    moved disp .activate 2 0], fun h => absurd (h.exclusive
      ⟨1, 2, 0, ⟨7, none, none⟩, .active, 1⟩ (by decide) ⟨1, 1, 0, ⟨7, none, none⟩, .active, 1⟩
      (by decide) rfl rfl rfl (.operator 7) (by decide) (by decide)) (by decide)⟩

/-- The control lets a key nobody granted plan. -/
theorem control_plans_ungranted : ∃ s, (domain false).Reachable s ∧ ¬ Obligation s :=
  ⟨_, reachable_after false [planned disp 1], fun h => by
    obtain ⟨g, hg, -⟩ := h.authorized ⟨1, 1, 0, ⟨7, none, none⟩, .planned, 0⟩ (by decide)
    exact absurd hg (by simp [after, domain, Domain.next, Domain.admits, Domain.effect, planned, plan]; split <;> simp)⟩

end Instances

end BizKitDispatchCoreAssignments
