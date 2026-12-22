import Init

/-!
# What a business domain is, whoever implements it

The vocabulary of the Ash Framework (domain, resource, action, policy, actor, tool) as a
specification, with the condition an implementation meets to satisfy it
(docs/architecture/2026-12-22-domain-specification.md). Nothing here runs Ash, Elixir or a
ledger: a `Domain` says which requests are admitted and what each does, and `Satisfies` says
when a machine with a `check` and a `fold` (the domain port's two callbacks) agrees with it.

* `Policy`, `authorized`: Ash's strict policy semantics, transcribed from
  `Ash.Policy.Policy.fold_policies/2` of ash 3.42.1. Nothing authorizes by default.
* `Domain`, `admits`, `next`: a request is admitted iff its resource has the action, its input
  is valid, the policies authorize it and the action's guard holds; a refused one changes nothing.
* `Satisfies`: an abstraction function under which the initial states, every verdict and every
  admitted step agree.
* `Satisfies.invariant`, `Satisfies.same_verdicts`: what is proved of the specification holds of
  every implementation, and no history tells two implementations apart.
* `tool_is_its_action`: a tool, an agent's way in, has exactly its action's authority.
* `beside_left`, `beside_right`: a domain added beside another changes nothing of it.
* `Oven`: a worked domain, two unlike implementations that satisfy it, and one that cannot.
-/

namespace BizKitDomainSpec

/-! ## Policies -/

section Policies
variable {Ctx : Type}

inductive Check (Ctx : Type)
  | authorizeIf (p : Ctx → Bool)
  | authorizeUnless (p : Ctx → Bool)
  | forbidIf (p : Ctx → Bool)
  | forbidUnless (p : Ctx → Bool)

/-- The first check that decides, decides. If none does, the answer is unknown: forbidden. -/
def passes : List (Check Ctx) → Ctx → Bool
  | [], _ => false
  | .authorizeIf p :: rest, c => p c || passes rest c
  | .authorizeUnless p :: rest, c => !p c || passes rest c
  | .forbidIf p :: rest, c => !p c && passes rest c
  | .forbidUnless p :: rest, c => p c && passes rest c

structure Policy (Ctx : Type) where
  applies : Ctx → Bool
  checks : List (Check Ctx)
  bypass : Bool := false

def Policy.holds (p : Policy Ctx) (c : Ctx) : Bool := p.applies c && passes p.checks c

/-- `fold_policies/2`: whether some policy applies, and whether all that apply pass. -/
def verdict (ps : List (Policy Ctx)) (c : Ctx) : Bool × Bool :=
  ps.foldr
    (fun p acc =>
      if p.bypass then (p.holds c || acc.1, p.holds c || acc.2)
      else (p.applies c || acc.1, (!p.applies c || p.holds c) && acc.2))
    (false, true)

def authorized (ps : List (Policy Ctx)) (c : Ctx) : Bool := (verdict ps c).1 && (verdict ps c).2

/-- No policy, no access. -/
theorem authorized_nil (c : Ctx) : authorized ([] : List (Policy Ctx)) c = false := rfl

/-- Policies that do not apply grant nothing. -/
theorem none_applies {ps : List (Policy Ctx)} {c : Ctx} (h : ∀ p ∈ ps, p.applies c = false) :
    authorized ps c = false := by
  suffices (verdict ps c).1 = false by simp [authorized, this]
  induction ps with
  | nil => rfl
  | cons p ps ih =>
    have hp := h p (by simp)
    have ih := ih (fun q hq => h q (by simp [hq]))
    have hh : p.holds c = false := by simp [Policy.holds, hp]
    unfold verdict at ih ⊢
    rw [List.foldr_cons]
    split <;> simp only [hh, hp, ih, Bool.or_self]

/-- A regular policy that applies must pass, whatever bypass comes after it. -/
theorem regular_must_pass {p : Policy Ctx} {ps : List (Policy Ctx)} {c : Ctx}
    (hr : p.bypass = false) (ha : p.applies c = true) (h : authorized (p :: ps) c = true) :
    passes p.checks c = true := by
  simp [authorized, verdict, hr, ha, Policy.holds] at h
  exact h.1

/-- A bypass that holds authorizes, whatever comes after it. -/
theorem bypass_authorizes {p : Policy Ctx} {ps : List (Policy Ctx)} {c : Ctx}
    (hb : p.bypass = true) (h : p.holds c = true) : authorized (p :: ps) c = true := by
  simp [authorized, verdict, hb, h]

/-- Without a bypass: some policy applies, and every one that applies passes. -/
theorem authorized_iff {ps : List (Policy Ctx)} {c : Ctx} (hr : ∀ p ∈ ps, p.bypass = false) :
    authorized ps c = true ↔
      (∃ p ∈ ps, p.applies c = true) ∧ ∀ p ∈ ps, p.applies c = true → passes p.checks c = true := by
  suffices ((verdict ps c).1 = true ↔ ∃ p ∈ ps, p.applies c = true) ∧
      ((verdict ps c).2 = true ↔ ∀ p ∈ ps, p.applies c = true → passes p.checks c = true) by
    simp only [authorized, Bool.and_eq_true, this.1, this.2]
  induction ps with
  | nil => simp [verdict]
  | cons p ps ih =>
    have hp := hr p (by simp)
    have ih := ih (fun q hq => hr q (by simp [hq]))
    simp only [verdict] at ih
    simp only [verdict, List.foldr_cons, hp, Bool.false_eq_true, ite_false, Bool.or_eq_true,
      Bool.and_eq_true, ih.1, ih.2, List.mem_cons, exists_eq_or_imp, forall_eq_or_imp, true_and]
    cases h : p.applies c <;> simp [Policy.holds, h]

end Policies

/-! ## Domains -/

/-- What a policy may read: who asks, for what, with which input, in which state. -/
structure Ctx (Actor Act In S : Type) where
  actor : Actor
  act : Act
  input : In
  state : S

structure Action (Actor In S : Type) where
  /-- Arguments and validations: a property of the input alone. -/
  valid : In → Bool
  /-- The business rule: may this happen now? -/
  guard : S → Actor → In → Bool
  change : S → Actor → In → S

structure Resource (Actor Act In S : Type) where
  action : Act → Option (Action Actor In S)
  policies : List (Policy (Ctx Actor Act In S))

/-- `S` is the state of all the domain's resources, `Tool` the names it gives its tools. -/
structure Domain (Actor Res Act In Tool S : Type) where
  init : S
  resource : Res → Resource Actor Act In S
  /-- Apply to every resource, and are judged before the resource's own. -/
  policies : List (Policy (Ctx Actor Act In S))
  tool : Tool → Option (Res × Act)

structure Request (Actor Res Act In : Type) where
  actor : Actor
  res : Res
  act : Act
  input : In

namespace Domain
variable {Actor Res Act In Tool S : Type} (D : Domain Actor Res Act In Tool S)

def allows (s : S) (r : Request Actor Res Act In) : Bool :=
  authorized (D.policies ++ (D.resource r.res).policies) ⟨r.actor, r.act, r.input, s⟩

def admits (s : S) (r : Request Actor Res Act In) : Bool :=
  match (D.resource r.res).action r.act with
  | none => false
  | some a => a.valid r.input && D.allows s r && a.guard s r.actor r.input

/-- The effect of an admitted request. -/
def effect (s : S) (r : Request Actor Res Act In) : S :=
  match (D.resource r.res).action r.act with
  | none => s
  | some a => a.change s r.actor r.input

def next (s : S) (r : Request Actor Res Act In) : S := if D.admits s r then D.effect s r else s

inductive Reachable : S → Prop
  | init : Reachable D.init
  | step {s : S} (r : Request Actor Res Act In) : Reachable s → Reachable (D.next s r)

theorem refused_changes_nothing {s : S} {r : Request Actor Res Act In}
    (h : D.admits s r = false) : D.next s r = s := by simp [next, h]

theorem admitted_is_authorized {s : S} {r : Request Actor Res Act In}
    (h : D.admits s r = true) : D.allows s r = true := by
  unfold admits at h
  split at h
  · cases h
  · simp at h; exact h.1.2

/-- A domain and resource without policies admit nobody. -/
theorem closed_by_default {s : S} {r : Request Actor Res Act In} (hd : D.policies = [])
    (hr : (D.resource r.res).policies = []) : D.admits s r = false := by
  cases h : D.admits s r with
  | false => rfl
  | true => have := D.admitted_is_authorized h; simp [allows, hd, hr, authorized_nil] at this

/-- An invariant: true at the start, and kept by every admitted request. -/
theorem invariant {P : S → Prop} (h0 : P D.init)
    (hs : ∀ s r, P s → D.admits s r = true → P (D.effect s r)) {s : S} (h : D.Reachable s) :
    P s := by
  induction h with
  | init => exact h0
  | step r _ ih =>
    unfold next
    split
    · exact hs _ _ ih ‹_›
    · exact ih

/-! ### Tools -/

/-- Calling a tool is requesting its action, as the caller. -/
def call (actor : Actor) (t : Tool) (i : In) : Option (Request Actor Res Act In) :=
  (D.tool t).map fun (res, act) => ⟨actor, res, act, i⟩

def toolAdmits (s : S) (actor : Actor) (t : Tool) (i : In) : Bool :=
  (D.call actor t i).any (D.admits s)

/-- A tool admits exactly what its action admits for the same actor: no authority is added. -/
theorem tool_is_its_action {s : S} {actor : Actor} {t : Tool} {i : In} :
    D.toolAdmits s actor t i = true ↔
      ∃ res act, D.tool t = some (res, act) ∧ D.admits s ⟨actor, res, act, i⟩ = true := by
  unfold toolAdmits call
  cases D.tool t with
  | none => simp
  | some p =>
    obtain ⟨res, act⟩ := p
    simp only [Option.map_some, Option.any_some, Option.some.injEq, Prod.mk.injEq]
    exact ⟨fun h => ⟨res, act, ⟨rfl, rfl⟩, h⟩, fun ⟨_, _, ⟨e, e'⟩, h⟩ => e ▸ e' ▸ h⟩

end Domain

/-! ## Implementations -/

/-- A machine that judges and applies requests: the domain port's `check/2` and `fold/2`. -/
structure Impl (Req : Type) where
  State : Type
  init : State
  check : State → Req → Bool
  fold : State → Req → State

namespace Impl
variable {Req : Type}

def next (I : Impl Req) (s : I.State) (r : Req) : I.State :=
  if I.check s r then I.fold s r else s

def run (I : Impl Req) (s : I.State) (h : List Req) : I.State := h.foldl I.next s

/-- What a caller sees of a history: the verdict on each request. -/
def verdicts (I : Impl Req) : I.State → List Req → List Bool
  | _, [] => []
  | s, r :: h => I.check s r :: I.verdicts (I.next s r) h

inductive Reachable (I : Impl Req) : I.State → Prop
  | init : Reachable I I.init
  | step {s : I.State} (r : Req) : Reachable I s → Reachable I (I.next s r)

end Impl

section Satisfaction
variable {Actor Res Act In Tool S : Type} {D : Domain Actor Res Act In Tool S}

/-- The conditions. `inv` is the implementation's own invariant, `fun _ => True` if it needs none. -/
structure Satisfies (I : Impl (Request Actor Res Act In)) (D : Domain Actor Res Act In Tool S) where
  abs : I.State → S
  inv : I.State → Prop
  inv_init : inv I.init
  inv_fold : ∀ s r, inv s → I.check s r = true → inv (I.fold s r)
  init : abs I.init = D.init
  check : ∀ s r, inv s → I.check s r = D.admits (abs s) r
  fold : ∀ s r, inv s → I.check s r = true → abs (I.fold s r) = D.effect (abs s) r

namespace Satisfies
variable {I J : Impl (Request Actor Res Act In)}

theorem inv_next (h : Satisfies I D) {s : I.State} (r) (hs : h.inv s) : h.inv (I.next s r) := by
  unfold Impl.next
  split
  · exact h.inv_fold _ _ hs ‹_›
  · exact hs

theorem abs_next (h : Satisfies I D) {s : I.State} (r) (hs : h.inv s) :
    h.abs (I.next s r) = D.next (h.abs s) r := by
  unfold Impl.next Domain.next
  rw [← h.check s r hs]
  split
  · exact h.fold _ _ hs ‹_›
  · rfl

theorem reachable (h : Satisfies I D) {s : I.State} (hr : I.Reachable s) :
    h.inv s ∧ D.Reachable (h.abs s) := by
  induction hr with
  | init => exact ⟨h.inv_init, h.init ▸ .init⟩
  | step r _ ih => exact ⟨h.inv_next r ih.1, h.abs_next r ih.1 ▸ .step r ih.2⟩

/-- Prove it once: an invariant of the specification holds of every implementation. -/
theorem invariant (h : Satisfies I D) {P : S → Prop} (hP : ∀ s, D.Reachable s → P s)
    {s : I.State} (hr : I.Reachable s) : P (h.abs s) := hP _ (h.reachable hr).2

theorem verdicts_eq (h : Satisfies I D) (k : Satisfies J D) (hist) {s : I.State} {t : J.State}
    (hs : h.inv s) (ht : k.inv t) (e : h.abs s = k.abs t) : I.verdicts s hist = J.verdicts t hist := by
  induction hist generalizing s t with
  | nil => rfl
  | cons r hist ih =>
    simp only [Impl.verdicts]
    rw [h.check s r hs, k.check t r ht, e,
      ih (h.inv_next r hs) (k.inv_next r ht) (by rw [h.abs_next r hs, k.abs_next r ht, e])]

/-- Two implementations of one specification answer every history alike. -/
theorem same_verdicts (h : Satisfies I D) (k : Satisfies J D) (hist) :
    I.verdicts I.init hist = J.verdicts J.init hist :=
  h.verdicts_eq k hist h.inv_init k.inv_init (h.init.trans k.init.symm)

end Satisfies

/-- The specification run as it stands. -/
def direct (D : Domain Actor Res Act In Tool S) : Impl (Request Actor Res Act In) :=
  ⟨S, D.init, D.admits, D.effect⟩

def direct_satisfies : Satisfies (direct D) D where
  abs := id
  inv _ := True
  inv_init := trivial
  inv_fold _ _ _ _ := trivial
  init := rfl
  check _ _ _ := rfl
  fold _ _ _ _ := rfl

/-- A ledger: its state is the admitted requests, newest first, replayed for each verdict. -/
def eventSourced (D : Domain Actor Res Act In Tool S) : Impl (Request Actor Res Act In) where
  State := List (Request Actor Res Act In)
  init := []
  check log r := D.admits (log.foldr (fun r s => D.effect s r) D.init) r
  fold log r := r :: log

def eventSourced_satisfies : Satisfies (eventSourced D) D where
  abs log := log.foldr (fun r s => D.effect s r) D.init
  inv _ := True
  inv_init := trivial
  inv_fold _ _ _ _ := trivial
  init := rfl
  check _ _ _ := rfl
  fold _ _ _ _ := rfl

end Satisfaction

/-! ## Domains side by side -/

/-- One appender, two domains: each request goes to its own domain's slot. -/
def beside {A B : Type} (I : Impl A) (J : Impl B) : Impl (A ⊕ B) where
  State := I.State × J.State
  init := (I.init, J.init)
  check s | .inl a => I.check s.1 a | .inr b => J.check s.2 b
  fold s | .inl a => (I.fold s.1 a, s.2) | .inr b => (s.1, J.fold s.2 b)

section Beside
variable {A B : Type} (I : Impl A) (J : Impl B)

theorem beside_next (s : (beside I J).State) (r : A ⊕ B) :
    (beside I J).next s r = match r with
      | .inl a => (I.next s.1 a, s.2)
      | .inr b => (s.1, J.next s.2 b) := by
  cases r <;> simp only [Impl.next, beside] <;> split <;> simp_all <;> rfl

/-- Installing a domain beside another leaves the first as its own requests alone would. -/
theorem beside_left (s : (beside I J).State) (h : List (A ⊕ B)) :
    ((beside I J).run s h).1 = I.run s.1 (h.filterMap Sum.getLeft?) := by
  induction h generalizing s with
  | nil => rfl
  | cons r h ih =>
    simp only [Impl.run, List.foldl_cons] at ih ⊢
    rw [ih, beside_next]
    cases r <;> simp [List.filterMap_cons]

theorem beside_right (s : (beside I J).State) (h : List (A ⊕ B)) :
    ((beside I J).run s h).2 = J.run s.2 (h.filterMap Sum.getRight?) := by
  induction h generalizing s with
  | nil => rfl
  | cons r h ih =>
    simp only [Impl.run, List.foldl_cons] at ih ⊢
    rw [ih, beside_next]
    cases r <;> simp [List.filterMap_cons]

end Beside

/-! ## A worked domain: the bakery of the port's contract tests

Governance grants a baker; a granted baker books an oven slot, once
(apps/coop_substrate/test/support/oven_domain.ex). -/

namespace Oven

inductive Actor | governance | baker (n : Nat)
  deriving DecidableEq, Repr

inductive Res | key | slot
  deriving DecidableEq, Repr

inductive Act | grant | reserve
  deriving DecidableEq, Repr

inductive Tool | bookOven | grantBaker
  deriving DecidableEq, Repr

/-- `subject` is the baker granted or the slot booked. -/
structure In where
  subject : Nat
  order : Nat
  deriving DecidableEq, Repr

structure State where
  granted : Nat → Bool
  /-- Who booked the slot, for which order. -/
  slots : Nat → Option (Nat × Nat)

abbrev Req := Request Actor Res Act In

def upd {β : Type} (f : Nat → β) (a : Nat) (b : β) : Nat → β := fun x => if x = a then b else f x

def isGranted (s : State) : Actor → Bool
  | .baker n => s.granted n
  | .governance => false

def grant : Action Actor In State where
  valid _ := true
  guard _ _ _ := true
  change s _ i := { s with granted := upd s.granted i.subject true }

def reserve : Action Actor In State where
  valid _ := true
  guard s _ i := (s.slots i.subject).isNone
  change s
    | .baker n, i => { s with slots := upd s.slots i.subject (some (n, i.order)) }
    | .governance, _ => s

/-- `grantBaker` is a name no tool answers to: an agent may book, never grant. -/
def domain : Domain Actor Res Act In Tool State where
  init := ⟨fun _ => false, fun _ => none⟩
  policies := []
  resource
    | .key =>
      { action := fun | .grant => some grant | .reserve => none
        policies := [{ applies := fun _ => true
                       checks := [.authorizeIf fun c => c.actor == .governance] }] }
    | .slot =>
      { action := fun | .reserve => some reserve | .grant => none
        policies := [{ applies := fun _ => true
                       checks := [.authorizeIf fun c => isGranted c.state c.actor] }] }
  tool | .bookOven => some (.slot, .reserve) | .grantBaker => none

theorem admits_grant (s : State) (a : Actor) (i : In) :
    domain.admits s ⟨a, .key, .grant, i⟩ = (a == .governance) := by
  simp [Domain.admits, Domain.allows, domain, grant, authorized, verdict, Policy.holds, passes]

theorem admits_reserve (s : State) (a : Actor) (i : In) :
    domain.admits s ⟨a, .slot, .reserve, i⟩ = (isGranted s a && (s.slots i.subject).isNone) := by
  simp [Domain.admits, Domain.allows, domain, reserve, authorized, verdict, Policy.holds, passes]

/-- Whoever holds a slot was granted. -/
def Obligation (s : State) : Prop := ∀ x n o, s.slots x = some (n, o) → s.granted n = true

theorem reachable_obligation {s : State} (h : domain.Reachable s) : Obligation s := by
  refine domain.invariant (P := Obligation) (fun _ _ _ h => by cases h) ?_ h
  rintro s ⟨a, res, act, i⟩ hs had x n o hx
  cases res <;> cases act
  · simp only [Domain.effect, domain, grant, upd] at hx ⊢
    split
    · rfl
    · exact hs x n o hx
  · exact hs x n o hx
  · exact hs x n o hx
  · rw [admits_reserve, Bool.and_eq_true] at had
    cases a with
    | governance => cases had.1
    | baker m =>
      simp only [Domain.effect, domain, reserve, upd] at hx ⊢
      split at hx
      · cases hx; exact had.1
      · exact hs x n o hx

/-- The first booking stands: no request changes a slot that is taken. -/
theorem booking_stands {s : State} {x : Nat} {b : Nat × Nat} (h : s.slots x = some b) (r : Req) :
    (domain.next s r).slots x = some b := by
  unfold Domain.next
  split
  · rename_i had
    obtain ⟨a, res, act, i⟩ := r
    cases res <;> cases act <;> try exact h
    rw [admits_reserve, Bool.and_eq_true] at had
    cases a with
    | governance => cases had.1
    | baker m =>
      simp only [Domain.effect, domain, reserve, upd]
      split
      · rename_i e; subst e; simp [h] at had
      · exact h
  · exact h

/-- An implementation shaped nothing like the specification: a list of names and a list of rows. -/
def rows : Impl Req where
  State := List Nat × List (Nat × Nat × Nat)
  init := ([], [])
  check
    | _, ⟨a, .key, .grant, _⟩ => a == .governance
    | (bakers, rows), ⟨.baker n, .slot, .reserve, i⟩ =>
      bakers.contains n && (rows.lookup i.subject).isNone
    | _, _ => false
  fold
    | (bakers, rows), ⟨_, .key, _, i⟩ => (i.subject :: bakers, rows)
    | (bakers, rows), ⟨.baker n, .slot, _, i⟩ => (bakers, (i.subject, n, i.order) :: rows)
    | s, _ => s

def rows_satisfies : Satisfies rows domain where
  abs s := ⟨s.1.contains, fun x => s.2.lookup x⟩
  inv _ := True
  inv_init := trivial
  inv_fold _ _ _ _ := trivial
  init := by simp only [rows, domain, State.mk.injEq]; exact ⟨by funext x; rfl, rfl⟩
  check := by
    rintro ⟨bakers, rs⟩ ⟨a, res, act, i⟩ -
    cases res <;> cases act
    · rw [admits_grant]; cases a <;> rfl
    · cases a <;> rfl
    · cases a <;> rfl
    · rw [admits_reserve]; cases a <;> rfl
  fold := by
    rintro ⟨bakers, rs⟩ ⟨a, res, act, i⟩ - h
    cases res <;> cases act <;> cases a <;> try cases h
    · simp only [rows, Domain.effect, domain, grant, State.mk.injEq, and_true]
      funext x
      by_cases e : x = i.subject <;> simp [upd, e]
    · simp only [rows, Domain.effect, domain, reserve, State.mk.injEq, true_and]
      funext x
      by_cases e : x = i.subject
      · simp [upd, List.lookup, e]
      · simp [upd, List.lookup, e, beq_false_of_ne e]

/-- The witness: a baker is granted, books, and a second booking of the slot is refused. -/
def day : List Req :=
  [⟨.governance, .key, .grant, 1, 0⟩, ⟨.baker 1, .slot, .reserve, 9, 7⟩,
   ⟨.baker 1, .slot, .reserve, 9, 8⟩, ⟨.baker 2, .slot, .reserve, 10, 8⟩]

theorem day_verdicts : rows.verdicts rows.init day = [true, true, false, false] := by decide

theorem ledger_agrees (h : List Req) :
    (eventSourced domain).verdicts [] h = rows.verdicts rows.init h :=
  eventSourced_satisfies.same_verdicts rows_satisfies h

/-- The control: the same rows without the check that a slot is free. -/
def careless : Impl Req :=
  { rows with
    check := fun
      | _, ⟨a, .key, .grant, _⟩ => a == .governance
      | (bakers, _), ⟨.baker n, .slot, .reserve, _⟩ => bakers.contains n
      | _, _ => false }

/-- No abstraction function, however chosen, makes it satisfy the specification. -/
theorem careless_cannot : ¬ Nonempty (Satisfies careless domain) := by
  rintro ⟨h⟩
  have e := h.same_verdicts rows_satisfies day
  rw [day_verdicts] at e
  exact absurd e (by decide)

/-- An agent has no way to grant itself a key. -/
theorem no_tool_grants (s : State) (a : Actor) (i : In) :
    domain.toolAdmits s a .grantBaker i = false := rfl

end Oven

end BizKitDomainSpec
