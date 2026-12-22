import Init

/-!
# membership_core.cooperative: platform membership derived from the cooperative

`MembershipCore.Cooperative.membership/2`
(docs/architecture/2026-12-22-membership-through-the-cooperative.md) derives a
home's platform membership from its entity's membership records on the
cooperative's Log. A record is a lifecycle state and, once dues are recorded,
a paid-through day and a number of grace days. The derived membership is
active before the latest paid-through day of any confirmed member, in grace
before the latest end of grace, and lapsed after; with no confirmed, paid-up
member it is lapsed on every day.

Days are natural numbers. Proved for every list of records and every day:

  * C1 `only_member_counts`: a record in any state but `member` grants
    nothing, so an entity none of whose records is a confirmed member is
    lapsed on every day (`no_member_lapsed`).
  * C3 `active_iff` and `live_iff`: the entity is active on a day exactly when
    one of its records alone would make it active, and not lapsed exactly when
    one of them alone would keep it not lapsed; so its status is the best of
    its members' statuses (`status_best`).

`Instances` shows the obligation is not vacuous (a confirmed member's dues
make the home active) and that a control which reads dues whatever the
state breaks C1 (a departed member with dues would stay active).
-/

namespace BizKitMembershipCooperative

/-- `CoopSubstrate.Membership.Lifecycle.states/0`. -/
inductive MState
  | invited | probationary | member | inCure | hardship
  | departed | retired | floorExited | deceased
  deriving DecidableEq, Repr

/-- A record: its state and, once dues are recorded, (paid-through day, grace days). -/
structure Record where
  state : MState
  dues : Option (Nat × Nat)
  deriving Repr

inductive Status | active | grace | lapsed
  deriving DecidableEq, Repr

/-- A derived membership: none, or (paid-through day, end of grace). -/
abbrev Derived := Option (Nat × Nat)

/-- `MembershipCore.Membership.status/2` of a derived membership. -/
def status : Derived → Nat → Status
  | none, _ => .lapsed
  | some (t, e), d => if d < t then .active else if d < e then .grace else .lapsed

/-- What one record grants: only a confirmed member's recorded dues (C1). -/
def counts : Record → Derived
  | ⟨.member, some (t, g)⟩ => some (t, t + g)
  | _ => none

/-- The latest paid-through day and the latest end of grace. -/
def join : Derived → Derived → Derived
  | none, b => b
  | a, none => a
  | some (t, e), some (t', e') => some (max t t', max e e')

/-- `MembershipCore.Cooperative.membership/2`. -/
def derive : List Record → Derived
  | [] => none
  | r :: rs => join (counts r) (derive rs)

def Active : Derived → Nat → Prop
  | none, _ => False
  | some (t, _), d => d < t

def Live : Derived → Nat → Prop
  | none, _ => False
  | some (_, e), d => d < e

/-- Grace never ends before payment does. -/
def Wf : Derived → Prop
  | none => True
  | some (t, e) => t ≤ e

theorem counts_wf (r : Record) : Wf (counts r) := by
  rcases r with ⟨s, _ | ⟨t, g⟩⟩ <;> cases s <;> simp [counts, Wf]

theorem join_wf {a b : Derived} (ha : Wf a) (hb : Wf b) : Wf (join a b) := by
  rcases a with _ | ⟨t, e⟩ <;> rcases b with _ | ⟨t', e'⟩ <;> simp_all [join, Wf] <;> omega

theorem derive_wf (rs : List Record) : Wf (derive rs) := by
  induction rs with
  | nil => simp [derive, Wf]
  | cons r rs ih => exact join_wf (counts_wf r) ih

theorem active_join (a b : Derived) (d : Nat) :
    Active (join a b) d ↔ Active a d ∨ Active b d := by
  rcases a with _ | ⟨t, e⟩ <;> rcases b with _ | ⟨t', e'⟩ <;> simp [join, Active] <;> omega

theorem live_join (a b : Derived) (d : Nat) :
    Live (join a b) d ↔ Live a d ∨ Live b d := by
  rcases a with _ | ⟨t, e⟩ <;> rcases b with _ | ⟨t', e'⟩ <;> simp [join, Live] <;> omega

/-- The status reads `Active` and `Live`, given `Wf`. -/
theorem status_active {o : Derived} (d : Nat) : status o d = .active ↔ Active o d := by
  rcases o with _ | ⟨t, e⟩ <;> simp only [status, Active]
  · simp
  · split
    · simp_all
    · split <;> simp_all

theorem status_live {o : Derived} (h : Wf o) (d : Nat) : status o d ≠ .lapsed ↔ Live o d := by
  rcases o with _ | ⟨t, e⟩ <;> simp [status, Live, Wf] at *
  split
  · simp; omega
  · split <;> simp <;> omega

/-- C1: only a confirmed member's record counts. -/
theorem only_member_counts (r : Record) (h : r.state ≠ .member) : counts r = none := by
  rcases r with ⟨s, _ | ⟨t, g⟩⟩ <;> cases s <;> simp_all [counts]

/-- C1, C2: with no confirmed member the home is lapsed on every day. -/
theorem no_member_lapsed (rs : List Record) (h : ∀ r ∈ rs, r.state ≠ .member) (d : Nat) :
    status (derive rs) d = .lapsed := by
  have : derive rs = none := by
    induction rs with
    | nil => rfl
    | cons r rs ih =>
      simp only [derive, only_member_counts r (h r (by simp))]
      exact ih (fun r' hr => h r' (by simp [hr]))
  simp [this, status]

/-- C3: active exactly when some record alone makes it active. -/
theorem active_iff (rs : List Record) (d : Nat) :
    Active (derive rs) d ↔ ∃ r ∈ rs, Active (counts r) d := by
  induction rs with
  | nil => simp [derive, Active]
  | cons r rs ih => simp [derive, active_join, ih]

/-- C3: not lapsed exactly when some record alone keeps it not lapsed. -/
theorem live_iff (rs : List Record) (d : Nat) :
    Live (derive rs) d ↔ ∃ r ∈ rs, Live (counts r) d := by
  induction rs with
  | nil => simp [derive, Live]
  | cons r rs ih => simp [derive, live_join, ih]

/-- C3 on statuses: the home's status is the best of its members' statuses. -/
theorem status_best (rs : List Record) (d : Nat) :
    (status (derive rs) d = .active ↔ ∃ r ∈ rs, status (derive [r]) d = .active) ∧
    (status (derive rs) d ≠ .lapsed ↔ ∃ r ∈ rs, status (derive [r]) d ≠ .lapsed) := by
  have one : ∀ r, derive [r] = counts r := by
    intro r; rcases r with ⟨s, _ | ⟨t, g⟩⟩ <;> cases s <;> rfl
  refine ⟨?_, ?_⟩
  · rw [status_active, active_iff]
    simp only [one, status_active]
  · rw [status_live (derive_wf rs), live_iff]
    simp only [one, status_live (counts_wf _)]

/-- The obligation: C1 and C3 for every list of records and every day. -/
theorem obligation :
    (∀ r : Record, r.state ≠ .member → counts r = none) ∧
    (∀ (rs : List Record) (d : Nat),
      (status (derive rs) d = .active ↔ ∃ r ∈ rs, status (derive [r]) d = .active) ∧
      (status (derive rs) d ≠ .lapsed ↔ ∃ r ∈ rs, status (derive [r]) d ≠ .lapsed)) :=
  ⟨only_member_counts, status_best⟩

namespace Instances

/-- Not vacuous: a confirmed member paid through day 10 is active on day 3. -/
theorem witness : status (derive [⟨.member, some (10, 5)⟩]) 3 = .active := by decide

/-- A departed member and a member in grace: the home is in grace, the better status. -/
theorem witness_best :
    status (derive [⟨.departed, some (99, 5)⟩, ⟨.member, some (10, 5)⟩]) 12 = .grace := by
  decide

/-- The control reads dues whatever the state. -/
def countsControl : Record → Derived
  | ⟨_, some (t, g)⟩ => some (t, t + g)
  | _ => none

/-- It breaks C1: a departed member with dues still counts. -/
theorem control_violates : ¬ ∀ r : Record, r.state ≠ .member → countsControl r = none := by
  intro h
  exact absurd (h ⟨.departed, some (10, 5)⟩ (by decide)) (by simp [countsControl])

end Instances

end BizKitMembershipCooperative
