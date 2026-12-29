import BizKitDomainSpec

/-!
# `domain-spec.v1`: what a written specification means

A person approves a business domain as a document of a small, fixed vocabulary
(docs/architecture/2026-12-22-domain-spec-v1.md): resources with a key, fields and statuses;
actions that create a record or move it to another status; who may ask; and what may not be held
twice. `Spec` is that document and `Spec.domain` is its meaning, a `BizKitDomainSpec.Domain`.

There is no expression language, so the guarantees are proved here once, for every document:

* `identity`: a key names one record.
* `exclusive`: what a document says is held once is never held twice.
* `admitted_is_allowed`: nobody acts whom the action does not name.
* `final_stays`: a record in a status that no action leaves never changes.
* `others_stay`: a request changes no record but the one it names.
-/

namespace BizKitDomainSpecV1
open BizKitDomainSpec

/-! ## The document -/

/-- Who may ask. -/
inductive By
  /-- A signer the host says has this role. -/
  | role (name : String)
  /-- The signer named by a record of `res` that is in one of the statuses `during` and has the
  request's values in the fields `same`. -/
  | holder (res : String) (during same : List String)
  deriving DecidableEq, Repr

inductive Step
  | create (to : String)
  | move (leaves : List String) (to : String)
  deriving DecidableEq, Repr

structure ActionSpec where
  name : String
  /-- Any one of these suffices. -/
  by_ : List By
  step : Step
  deriving DecidableEq, Repr

/-- Among records with equal `within`, each field of `each` has a value on at most one record
whose status is in `during`. -/
structure Exclusive where
  each : List String
  within : List String
  during : List String
  deriving DecidableEq, Repr

structure ResourceSpec where
  name : String
  key : List String
  required : List String
  optional : List String
  /-- The fields that hold a signer's key id and public key, if a record names one. -/
  signer : Option (String × String)
  exclusive : List Exclusive
  actions : List ActionSpec
  deriving DecidableEq, Repr

structure Spec where
  resources : List ResourceSpec
  /-- A tool's name, and the resource and action it calls. -/
  tools : List (String × String × String)
  deriving DecidableEq, Repr

def Spec.resource? (D : Spec) (n : String) : Option ResourceSpec := D.resources.find? (·.name == n)
def ResourceSpec.action? (R : ResourceSpec) (n : String) : Option ActionSpec :=
  R.actions.find? (·.name == n)

/-! ## Its meaning -/

/-- A signer: the roles the host gives it, and the key it signed with. -/
structure Actor where
  roles : List String
  key : String
  pub : String
  deriving DecidableEq, Repr

abbrev Fields := List (String × String)

/-- `version` is the version a move expects, and absent when creating. -/
structure In where
  fields : Fields
  version : Option Nat
  deriving DecidableEq, Repr

structure Record where
  fields : Fields
  status : String
  version : Nat
  deriving DecidableEq, Repr

/-- Each resource's records. -/
abbrev State := String → List Record
abbrev Req := Request Actor String String In

/-- Two sets of values agree on the fields `fs`. -/
def agree (fs : List String) (a b : Fields) : Bool := fs.all fun f => a.lookup f == b.lookup f

/-- Every field of `must` once, and nothing but `must` and `may`. -/
def exactly (must may : List String) (v : Fields) : Bool :=
  must.all (fun f => (v.lookup f).isSome) && v.all (fun p => (must ++ may).contains p.1) &&
    decide (v.map Prod.fst).Nodup

def By.allows (D : Spec) (s : State) (a : Actor) (v : Fields) : By → Bool
  | .role n => a.roles.contains n
  | .holder res during same =>
    match (D.resource? res).bind (·.signer) with
    | none => false
    | some (k, p) => (s res).any fun h =>
      during.contains h.status && h.fields.lookup k == some a.key &&
        h.fields.lookup p == some a.pub && agree same h.fields v

/-- `o` holds something that `r` may not hold beside it. -/
def Exclusive.clash (e : Exclusive) (r o : Record) : Bool :=
  e.during.contains o.status && agree e.within o.fields r.fields &&
    e.each.any fun f => (r.fields.lookup f).isSome && o.fields.lookup f == r.fields.lookup f

/-- `r` may stand among the other records. -/
def ResourceSpec.fits (R : ResourceSpec) (rows : List Record) (r : Record) : Bool :=
  R.exclusive.all fun e => !e.during.contains r.status ||
    rows.all fun o => agree R.key o.fields r.fields || !e.clash r o

def ResourceSpec.row? (R : ResourceSpec) (rows : List Record) (v : Fields) : Option Record :=
  rows.find? fun r => agree R.key r.fields v

def Record.moved (r : Record) (to : String) : Record :=
  { r with status := to, version := r.version + 1 }

def put (s : State) (n : String) (rows : List Record) : State := fun m => if m = n then rows else s m

def ResourceSpec.moveRow (R : ResourceSpec) (v : Fields) (to : String) (r : Record) : Record :=
  if agree R.key r.fields v then r.moved to else r

def ResourceSpec.action (R : ResourceSpec) (n : String) : Step → Action Actor In State
  | .create to =>
    { valid := fun i => i.version.isNone && exactly (R.key ++ R.required) R.optional i.fields
      guard := fun s _ i => (R.row? (s n) i.fields).isNone && R.fits (s n) ⟨i.fields, to, 0⟩
      change := fun s _ i => put s n (⟨i.fields, to, 0⟩ :: s n) }
  | .move leaves to =>
    { valid := fun i => i.version.isSome && exactly R.key [] i.fields
      guard := fun s _ i => (R.row? (s n) i.fields).any fun r =>
        i.version == some r.version && leaves.contains r.status && R.fits (s n) (r.moved to)
      change := fun s _ i => put s n ((s n).map (R.moveRow i.fields to)) }

/-- The domain a document describes. -/
def Spec.domain (D : Spec) : Domain Actor String String In String State where
  init := fun _ => []
  policies := []
  resource n :=
    match D.resource? n with
    | none => { action := fun _ => none, policies := [] }
    | some R =>
      { action := fun a => (R.action? a).map fun A => R.action n A.step
        policies := [{ applies := fun _ => true
                       checks := [.authorizeIf fun c => (R.action? c.act).any fun A =>
                         A.by_.any (By.allows D c.state c.actor c.input.fields)] }] }
  tool n := D.tools.lookup n

/-! ## What an admitted request is -/

variable {D : Spec} {s : State} {r : Req}

/-- What a document says of a request for an action it has. -/
theorem admits_eq {R : ResourceSpec} {A : ActionSpec} (hR : D.resource? r.res = some R)
    (hA : R.action? r.act = some A) : D.domain.admits s r =
      ((R.action r.res A.step).valid r.input &&
        A.by_.any (By.allows D s r.actor r.input.fields) &&
        (R.action r.res A.step).guard s r.actor r.input) := by
  simp [Domain.admits, Domain.allows, Spec.domain, hR, hA, authorized, verdict, Policy.holds, passes]

theorem effect_eq {R : ResourceSpec} {A : ActionSpec} (hR : D.resource? r.res = some R)
    (hA : R.action? r.act = some A) :
    D.domain.effect s r = (R.action r.res A.step).change s r.actor r.input := by
  simp [Domain.effect, Spec.domain, hR, hA]

/-- What a document does not list is refused. -/
theorem unlisted (h : (D.resource? r.res).bind (·.action? r.act) = none) :
    D.domain.admits s r = false := by
  cases hR : D.resource? r.res with
  | none => simp [Domain.admits, Spec.domain, hR]
  | some R => simp [hR] at h; simp [Domain.admits, Spec.domain, hR, h]

/-- The request `r` creates `x`, or moves `x`. -/
inductive Effect (D : Spec) (s : State) (r : Req) (R : ResourceSpec) : Prop
  | create (to : String)
      (new : R.row? (s r.res) r.input.fields = none)
      (fits : R.fits (s r.res) ⟨r.input.fields, to, 0⟩ = true)
      (eff : D.domain.effect s r = put s r.res (⟨r.input.fields, to, 0⟩ :: s r.res))
  | move (A : ActionSpec) (leaves : List String) (to : String) (x : Record)
      (act : A ∈ R.actions) (step : A.step = .move leaves to)
      (row : R.row? (s r.res) r.input.fields = some x)
      (version : r.input.version = some x.version) (status : x.status ∈ leaves)
      (fits : R.fits (s r.res) (x.moved to) = true)
      (eff : D.domain.effect s r = put s r.res ((s r.res).map (R.moveRow r.input.fields to)))

theorem admitted (h : D.domain.admits s r = true) :
    ∃ R A, D.resource? r.res = some R ∧ R.action? r.act = some A ∧
      (∃ b ∈ A.by_, b.allows D s r.actor r.input.fields = true) ∧ Effect D s r R := by
  cases hR : D.resource? r.res with
  | none => rw [unlisted (by simp [hR])] at h; cases h
  | some R =>
    cases hA : R.action? r.act with
    | none => rw [unlisted (by simp [hR, hA])] at h; cases h
    | some A =>
      have heff := effect_eq (s := s) hR hA
      rw [admits_eq hR hA] at h
      simp only [Bool.and_eq_true, List.any_eq_true] at h
      obtain ⟨⟨-, ha⟩, hg⟩ := h
      refine ⟨R, A, rfl, hA, ha, ?_⟩
      cases hs : A.step with
      | create to =>
        simp only [hs, ResourceSpec.action, Bool.and_eq_true, Option.isNone_iff_eq_none] at hg heff
        exact .create to hg.1 hg.2 heff
      | move leaves to =>
        simp only [hs, ResourceSpec.action] at hg heff
        obtain ⟨x, hx, hg⟩ := (Option.any_eq_true _ _).1 hg
        simp only [Bool.and_eq_true, beq_iff_eq, List.contains_iff_mem] at hg
        exact .move A leaves to x (List.mem_of_find?_eq_some hA) hs hx hg.1.1 hg.1.2 hg.2 heff

/-- Nobody acts whom the action does not name. -/
theorem admitted_is_allowed (h : D.domain.admits s r = true) :
    ∃ R A, D.resource? r.res = some R ∧ R.action? r.act = some A ∧
      ∃ b ∈ A.by_, b.allows D s r.actor r.input.fields = true :=
  let ⟨R, A, hR, hA, hb, _⟩ := admitted h; ⟨R, A, hR, hA, hb⟩

/-! ## What holds after any history -/

theorem agree_iff {fs : List String} {a b : Fields} :
    agree fs a b = true ↔ ∀ f ∈ fs, a.lookup f = b.lookup f := by simp [agree]

theorem agree_symm {fs : List String} {a b : Fields} (h : agree fs a b = true) :
    agree fs b a = true := agree_iff.2 fun f hf => (agree_iff.1 h f hf).symm

theorem agree_trans {fs : List String} {a b c : Fields} (h : agree fs a b = true)
    (k : agree fs b c = true) : agree fs a c = true :=
  agree_iff.2 fun f hf => (agree_iff.1 h f hf).trans (agree_iff.1 k f hf)

/-- `x` and `y` hold the same thing, which `e` says one record holds at a time. -/
structure Both (e : Exclusive) (x y : Record) : Prop where
  left : x.status ∈ e.during
  right : y.status ∈ e.during
  within : agree e.within x.fields y.fields = true
  held : ∃ f ∈ e.each, ∃ v, x.fields.lookup f = some v ∧ y.fields.lookup f = some v

theorem Both.symm {e : Exclusive} {x y : Record} (h : Both e x y) : Both e y x :=
  ⟨h.right, h.left, agree_symm h.within, let ⟨f, hf, v, a, b⟩ := h.held; ⟨f, hf, v, b, a⟩⟩

theorem fits_apart {R : ResourceSpec} {rows : List Record} {x o : Record} {e : Exclusive}
    (h : R.fits rows x = true) (he : e ∈ R.exclusive) (ho : o ∈ rows) (b : Both e o x) :
    agree R.key o.fields x.fields = true := by
  obtain ⟨f, hf, v, hv, hv'⟩ := b.held
  have h := List.all_eq_true.1 h e he
  simp only [List.contains_iff_mem.2 b.right, Bool.not_true, Bool.false_or, List.all_eq_true] at h
  have h := h o ho
  have hc : e.clash x o = true := by
    simp only [Exclusive.clash, Bool.and_eq_true, List.contains_iff_mem, List.any_eq_true]
    exact ⟨⟨b.left, b.within⟩, f, hf, by simp [hv, hv']⟩
  simpa [hc] using h

/-- What a document promises of one resource's records. -/
structure Kept (R : ResourceSpec) (rows : List Record) : Prop where
  identity : ∀ x ∈ rows, ∀ y ∈ rows, agree R.key x.fields y.fields = true → x = y
  exclusive : ∀ e ∈ R.exclusive, ∀ x ∈ rows, ∀ y ∈ rows, Both e x y → x = y

@[simp] theorem moveRow_fields (R : ResourceSpec) (v to) (x : Record) :
    (R.moveRow v to x).fields = x.fields := by unfold ResourceSpec.moveRow; split <;> rfl

theorem row?_mem {R : ResourceSpec} {rows : List Record} {v : Fields} {x : Record}
    (h : R.row? rows v = some x) : x ∈ rows ∧ agree R.key x.fields v = true :=
  ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem Kept.create {R : ResourceSpec} {rows : List Record} (h : Kept R rows) {x : Record}
    (new : R.row? rows x.fields = none) (fits : R.fits rows x = true) : Kept R (x :: rows) := by
  have no {o} (ho : o ∈ rows) : ¬ agree R.key o.fields x.fields = true :=
    List.find?_eq_none.1 new o ho
  constructor
  · intro a ha b hb e
    rcases List.mem_cons.1 ha with rfl | ha' <;> rcases List.mem_cons.1 hb with rfl | hb'
    · rfl
    · exact absurd (agree_symm e) (no hb')
    · exact absurd e (no ha')
    · exact h.identity a ha' b hb' e
  · intro e he a ha b hb k
    rcases List.mem_cons.1 ha with rfl | ha' <;> rcases List.mem_cons.1 hb with rfl | hb'
    · rfl
    · exact absurd (fits_apart fits he hb' k.symm) (no hb')
    · exact absurd (fits_apart fits he ha' k) (no ha')
    · exact h.exclusive e he a ha' b hb' k

theorem Kept.move {R : ResourceSpec} {rows : List Record} (h : Kept R rows) {v : Fields}
    {to : String} {x : Record} (row : R.row? rows v = some x) (fits : R.fits rows (x.moved to) = true) :
    Kept R (rows.map (R.moveRow v to)) := by
  obtain ⟨hx, hxv⟩ := row?_mem row
  constructor
  · intro _ ma _ mb e
    obtain ⟨a, ha, rfl⟩ := List.mem_map.1 ma
    obtain ⟨b, hb, rfl⟩ := List.mem_map.1 mb
    rw [h.identity a ha b hb (by simpa using e)]
  · -- If one of the two is the record that moved, the other has its key.
    have one {a b} {e : Exclusive} (he : e ∈ R.exclusive) (ha : a ∈ rows) (hb : b ∈ rows)
        (hav : agree R.key a.fields v = true)
        (k : Both e (R.moveRow v to b) (R.moveRow v to a)) : a = b := by
      have := h.identity a ha x hx (agree_trans hav (agree_symm hxv))
      subst this
      by_cases hbv : agree R.key b.fields v = true
      · exact h.identity a ha b hb (agree_trans hav (agree_symm hbv))
      · have ea : R.moveRow v to a = a.moved to := by simp [ResourceSpec.moveRow, hav]
        have eb : R.moveRow v to b = b := by simp [ResourceSpec.moveRow, hbv]
        rw [ea, eb] at k
        exact (h.identity b hb a ha (fits_apart (x := a.moved to) fits he hb k)).symm
    intro e he _ ma _ mb k
    obtain ⟨a, ha, rfl⟩ := List.mem_map.1 ma
    obtain ⟨b, hb, rfl⟩ := List.mem_map.1 mb
    by_cases hav : agree R.key a.fields v = true
    · rw [one he ha hb hav k.symm]
    by_cases hbv : agree R.key b.fields v = true
    · rw [one he hb ha hbv k]
    have ea : R.moveRow v to a = a := by simp [ResourceSpec.moveRow, hav]
    have eb : R.moveRow v to b = b := by simp [ResourceSpec.moveRow, hbv]
    rw [ea, eb] at k ⊢
    exact h.exclusive e he a ha b hb k

/-- After any history, a key names one record, and what is held once is held once. -/
theorem kept (h : D.domain.Reachable s) {n : String} {R : ResourceSpec}
    (hR : D.resource? n = some R) : Kept R (s n) := by
  refine D.domain.invariant (P := fun s => ∀ n R, D.resource? n = some R → Kept R (s n))
    (fun _ _ _ => ⟨nofun, nofun⟩) ?_ h n R hR
  intro s r hs h n R hR
  obtain ⟨R', _, hR', -, -, heff⟩ := admitted h
  by_cases e : n = r.res
  · subst e
    cases hR.symm.trans hR'
    have hk := hs _ _ hR
    cases heff with
    | create to new fits eff => rw [eff]; simpa [put] using hk.create (x := ⟨_, to, 0⟩) new fits
    | move _ _ to x _ _ row _ _ fits eff => rw [eff]; simpa [put] using hk.move row fits
  · have : D.domain.effect s r n = s n := by
      cases heff with
      | create _ _ _ eff => simp [eff, put, e]
      | move _ _ _ _ _ _ _ _ _ _ eff => simp [eff, put, e]
    rw [this]; exact hs n R hR

theorem identity (h : D.domain.Reachable s) {n : String} {R : ResourceSpec}
    (hR : D.resource? n = some R) {x y : Record} (hx : x ∈ s n) (hy : y ∈ s n)
    (e : agree R.key x.fields y.fields = true) : x = y := (kept h hR).identity x hx y hy e

theorem exclusive (h : D.domain.Reachable s) {n : String} {R : ResourceSpec}
    (hR : D.resource? n = some R) {e : Exclusive} (he : e ∈ R.exclusive) {x y : Record}
    (hx : x ∈ s n) (hy : y ∈ s n) (b : Both e x y) : x = y := (kept h hR).exclusive e he x hx y hy b

/-- A request changes no record but the one it names. -/
theorem others_stay {n : String} {x : Record} (hx : x ∈ s n)
    (ho : ∀ R, D.resource? n = some R → n = r.res → ¬ agree R.key x.fields r.input.fields = true) :
    x ∈ D.domain.next s r n := by
  unfold Domain.next
  split
  · obtain ⟨R, _, hR, -, -, heff⟩ := admitted ‹_›
    by_cases e : n = r.res
    · subst e
      cases heff with
      | create _ _ _ eff => rw [eff]; simp [put, hx]
      | move _ _ to _ _ _ _ _ _ _ eff =>
        rw [eff]
        simp only [put, ite_true]
        exact List.mem_map.2 ⟨x, hx, by simp [ResourceSpec.moveRow, ho R hR rfl]⟩
    · cases heff with
      | create _ _ _ eff => simpa [eff, put, e] using hx
      | move _ _ _ _ _ _ _ _ _ _ eff => simpa [eff, put, e] using hx
  · exact hx

/-- No action moves a record of `R` out of `status`. -/
def ResourceSpec.final (R : ResourceSpec) (status : String) : Prop :=
  ∀ A ∈ R.actions, ∀ leaves to, A.step = .move leaves to → status ∉ leaves

theorem final_stays (h : D.domain.Reachable s) {n : String} {R : ResourceSpec}
    (hR : D.resource? n = some R) {x : Record} (hx : x ∈ s n) (hf : R.final x.status) :
    x ∈ D.domain.next s r n := by
  unfold Domain.next
  split
  · obtain ⟨R', _, hR', -, -, heff⟩ := admitted ‹_›
    by_cases e : n = r.res
    · subst e
      cases hR.symm.trans hR'
      cases heff with
      | create _ _ _ eff => rw [eff]; simp [put, hx]
      | move A leaves to y hA hs row _ hst _ eff =>
        rw [eff]
        simp only [put, ite_true]
        refine List.mem_map.2 ⟨x, hx, ?_⟩
        have : ¬ agree R.key x.fields r.input.fields = true := fun hk => by
          obtain ⟨hy, hyk⟩ := row?_mem row
          cases identity h hR hx hy (agree_trans hk (agree_symm hyk))
          exact hf A hA leaves to hs hst
        simp [ResourceSpec.moveRow, this]
    · cases heff with
      | create _ _ _ eff => simpa [eff, put, e] using hx
      | move _ _ _ _ _ _ _ _ _ _ eff => simpa [eff, put, e] using hx
  · exact hx

end BizKitDomainSpecV1
