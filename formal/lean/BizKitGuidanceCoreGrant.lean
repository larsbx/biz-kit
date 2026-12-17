import Init

/-!
# guidance_core.grant: the Lean twin of formal/quint/obligations/guidance_core_grant.qnt

The same member, advisors, scopes, days, actions, guards and updates, and the
same obligation: an advisor reads a member's records only under a live grant
of that scope from the member (A1-A3); a revoked grant admits nothing (A4);
only the member grants (A6); and an advisor's own membership admits nothing
(A7). Every action but `tick` appends exactly one entry to the member's
ledger and none removes one (A5).

`reachable_obligation` proves the obligation for every reachable state of the
guarded system, for histories of any length, where Quint and Apalache check
a bounded depth. `read_iff_live`, `non_member_grants_nothing`,
`revoke_kills`, `ledger_appends` and `tick_keeps_ledger` state the rules for
any single step. `Instances` proves the Quint witness reachable and the
unguarded control broken two ways.
`formal/link/lean/GuidanceCoreGrantAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitGuidanceCoreGrant

inductive Principal | acme | ada | bob
  deriving DecidableEq, Repr

inductive Advisor | ada | bob
  deriving DecidableEq, Repr

inductive Scope | books | payroll
  deriving DecidableEq, Repr

inductive Kind | grant | revoke | read
  deriving DecidableEq, Repr

def term : Nat := 2

def Advisor.principal : Advisor → Principal
  | .ada => .ada
  | .bob => .bob

/-- Advisors holding a Biz-kit membership. -/
def Advisor.isMember : Advisor → Bool
  | .ada => false
  | .bob => true

structure Entry where
  kind : Kind
  by_ : Principal
  advisor : Advisor
  scope : Option Scope
  ok : Bool
  deriving DecidableEq, Repr

structure State where
  now : Nat
  scope : Advisor → Option Scope
  untilDay : Advisor → Nat
  ledger : List Entry
  hadRead : Advisor → Bool
  refusedAfterRead : Advisor → Bool
  violated : Bool

def upd {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

def init : State :=
  { now := 0, scope := fun _ => none, untilDay := fun _ => 0, ledger := [],
    hadRead := fun _ => false, refusedAfterRead := fun _ => false, violated := false }

inductive Action
  | tick
  | grant (p : Principal) (a : Advisor) (s : Scope)
  | revoke (a : Advisor)
  | read (a : Advisor) (s : Scope)

/-- Quint: every action is always enabled; a refused request changes no grant. -/
def enabled (_s : State) : Action → Bool
  | _ => true

/-- A1-A3: a live grant of exactly this scope, within its term. -/
def live (s : State) (a : Advisor) (sc : Scope) : Bool :=
  s.scope a == some sc && decide (s.now < s.untilDay a)

/-- A6. Guarded: only the member; the control lets anyone grant. -/
def grants (guarded : Bool) (p : Principal) : Bool :=
  if guarded then p == .acme else true

/-- A1-A3, A7. Guarded: a live grant; the control also admits a member advisor. -/
def admits (guarded : Bool) (s : State) (a : Advisor) (sc : Scope) : Bool :=
  if guarded then live s a sc else live s a sc || a.isMember

def next (guarded : Bool) (s : State) : Action → State
  | .tick => { s with now := s.now + 1 }
  | .grant p a sc =>
    let ok := grants guarded p
    { s with
      scope := if ok then upd s.scope a (some sc) else s.scope,
      untilDay := if ok then upd s.untilDay a (s.now + term) else s.untilDay,
      ledger := s.ledger ++ [⟨.grant, p, a, some sc, ok⟩],
      violated := s.violated || ok != (p == .acme) }
  | .revoke a =>
    { s with
      scope := upd s.scope a none,
      untilDay := upd s.untilDay a 0,
      ledger := s.ledger ++ [⟨.revoke, .acme, a, s.scope a, (s.scope a).isSome⟩] }
  | .read a sc =>
    let ok := admits guarded s a sc
    { s with
      ledger := s.ledger ++ [⟨.read, a.principal, a, some sc, ok⟩],
      hadRead := if ok then upd s.hadRead a true else s.hadRead,
      refusedAfterRead := if !ok && s.hadRead a then upd s.refusedAfterRead a true else s.refusedAfterRead,
      violated := s.violated || ok != live s a sc }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken. -/
def Obligation (s : State) : Prop := s.violated = false

theorem step_preserves {s : State} (a : Action) (h : Obligation s) :
    Obligation (next true s a) := by
  unfold Obligation at h ⊢
  cases a with
  | tick => exact h
  | grant p a sc => simp [next, grants, h]
  | revoke a => exact h
  | read a sc => simp [next, admits, h]

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => rfl
  | step a _ _ ih => exact step_preserves a ih

/-- A1-A3, A7: a guarded read is admitted exactly under a live grant of its scope, for
every advisor, so whether the advisor holds a membership changes nothing. -/
theorem read_iff_live (s : State) (a : Advisor) (sc : Scope) :
    admits true s a sc = live s a sc := rfl

/-- A6: a grant by anyone but the member changes no grant. -/
theorem non_member_grants_nothing (s : State) (p : Principal) (a : Advisor) (sc : Scope)
    (hp : p ≠ .acme) :
    (next true s (.grant p a sc)).scope = s.scope ∧ (next true s (.grant p a sc)).untilDay = s.untilDay := by
  simp [next, grants, hp]

/-- A4: once revoked, an advisor's grant admits no scope. -/
theorem revoke_kills (s : State) (a : Advisor) (sc : Scope) :
    live (next true s (.revoke a)) a sc = false := by
  simp [next, live, upd]

/-- A5: every action but `tick` appends exactly one entry and keeps the ledger before it. -/
theorem ledger_appends (g : Bool) (s : State) (a : Action) (ha : a ≠ .tick) :
    ∃ e, (next g s a).ledger = s.ledger ++ [e] := by
  cases a with
  | tick => exact absurd rfl ha
  | grant p a sc => exact ⟨_, rfl⟩
  | revoke a => exact ⟨_, rfl⟩
  | read a sc => exact ⟨_, rfl⟩

/-- A5: a `tick` leaves the ledger as it was. -/
theorem tick_keeps_ledger (g : Bool) (s : State) : (next g s .tick).ledger = s.ledger := rfl

namespace Instances

/-- Quint `obligationWitness` is violated: acme grants ada books, ada reads, acme revokes,
and ada's next read is refused. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.refusedAfterRead .ada = true :=
  ⟨_, .step (.read .ada .books) (.step (.revoke .ada) (.step (.read .ada .books)
      (.step (.grant .acme .ada .books) .init rfl) rfl) rfl) rfl, by decide⟩

/-- The control admits bob, a Biz-kit member, without any grant. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.read .bob .books) .init rfl, by unfold Obligation; decide⟩

/-- The control lets ada grant herself access. -/
theorem control_self_grant : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.grant .ada .ada .books) .init rfl, by unfold Obligation; decide⟩

end Instances

end BizKitGuidanceCoreGrant
