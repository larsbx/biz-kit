import BizKitWaitPostgres

namespace BizKitWaitConsentGrant

open BizKitWaitPostgres

/-- The grant identity includes its home and tenant. The host fixes each wait's
binding at creation. Natural numbers abstract identities within that map. -/
abbrev Binding := Nat → Nat

structure State where
  rows : Nat → Option Row
  revoked : Nat → Bool
  held : Nat → Bool

def setAt (f : Nat → α) (key : Nat) (value : α) : Nat → α :=
  fun k => if k = key then value else f k

@[simp] theorem set_same (f : Nat → α) (k : Nat) (v : α) : setAt f k v k = v := by
  simp [setAt]

@[simp] theorem set_other (f : Nat → α) (k j : Nat) (v : α) (different : j ≠ k) :
    setAt f k v j = f j := by simp [setAt, different]

def initial : State := ⟨fun _ => none, fun _ => false, fun _ => false⟩

def Safe (bind : Binding) (s : State) : Prop :=
  (∀ w r, s.rows w = some r → BizKitWaitPostgres.Safe r) ∧
  ∀ w, s.held w = true → s.revoked (bind w) = false

/-- Distinct waits may hold shared locks for the same grant. Each wait is
exclusive at its own row. A withdrawal cannot commit while a shared lock is
held. Commit reads the locked wait and uses the single-wait decision. -/
inductive Step (bind : Binding) : State → State → Prop where
  | openWait (s : State) (w : Nat) (d : Definition)
      (active : s.revoked (bind w) = false) (empty : s.rows w = none) :
      Step bind s {s with rows := setAt s.rows w (some ⟨d, none, none, none⟩)}
  | acquire (s : State) (w : Nat) (r : Row)
      (active : s.revoked (bind w) = false) (idle : s.held w = false)
      (present : s.rows w = some r) :
      Step bind s {s with held := setAt s.held w true}
  | commit (s : State) (w : Nat) (r : Row) (i : Input) (clock : Nat)
      (locked : s.held w = true) (present : s.rows w = some r) :
      Step bind s {s with rows := setAt s.rows w (some (decide r i clock).1),
                          held := setAt s.held w false}
  | rollback (s : State) (w : Nat) (locked : s.held w = true) :
      Step bind s {s with held := setAt s.held w false}
  | revoke (s : State) (g : Nat)
      (exclusive : ∀ w, bind w = g → s.held w = false) :
      Step bind s {s with revoked := setAt s.revoked g true}
  | refused (s : State) : Step bind s s

theorem step_preserves {bind : Binding} {s t : State}
    (safe : Safe bind s) (edge : Step bind s t) : Safe bind t := by
  rcases safe with ⟨rows, leases⟩
  cases edge with
  | openWait w d _ _ =>
    refine ⟨?_, leases⟩
    intro j r h
    by_cases same : j = w
    · subst j
      simp at h
      subst r
      simp [BizKitWaitPostgres.Safe, Eligible, CancelBound]
    · exact rows j r (by simpa [same] using h)
  | acquire w r active _ _ =>
    refine ⟨rows, ?_⟩
    intro j h
    by_cases same : j = w
    · simpa [same] using active
    · exact leases j (by simpa [same] using h)
  | commit w r i clock _ present =>
    constructor
    · intro j out h
      by_cases same : j = w
      · subst j
        simp at h
        subst out
        exact (decision_preserves r i clock (rows w r present)).1
      · exact rows j out (by simpa [same] using h)
    · intro j h
      by_cases same : j = w
      · subst j
        simp at h
      · exact leases j (by simpa [same] using h)
  | rollback w _ =>
    refine ⟨rows, ?_⟩
    intro j h
    by_cases same : j = w
    · subst j
      simp at h
    · exact leases j (by simpa [same] using h)
  | revoke g exclusive =>
    refine ⟨rows, ?_⟩
    intro w h
    by_cases same : bind w = g
    · have impossible := exclusive w same
      simp [impossible] at h
    · simpa [same] using leases w h
  | refused => exact ⟨rows, leases⟩

theorem withdrawal_persists {bind : Binding} {s t : State}
    (edge : Step bind s t) (g : Nat) (withdrawn : s.revoked g = true) :
    t.revoked g = true := by
  cases edge <;> try exact withdrawn
  rename_i target _
  by_cases same : g = target <;> simp [same, withdrawn]

theorem no_post_withdrawal_write {bind : Binding} {s t : State}
    (safe : Safe bind s) (edge : Step bind s t) (w : Nat)
    (withdrawn : s.revoked (bind w) = true) :
    t.rows w = s.rows w := by
  cases edge <;> try rfl
  · rename_i target _ active _
    by_cases same : w = target
    · subst target
      simp [withdrawn] at active
    · simp [same]
  · rename_i target _ _ _ locked _
    by_cases same : w = target
    · subst target
      have active := safe.2 w locked
      simp [withdrawn] at active
    · simp [same]

theorem revoke_preserves_receipts (s : State) (g : Nat) :
    (fun w => ({s with revoked := setAt s.revoked g true} : State).rows w) = s.rows := rfl

inductive History (bind : Binding) : State → State → Prop where
  | nil (s : State) : History bind s s
  | cons : Step bind s t → History bind t u → History bind s u

theorem histories_preserve (bind : Binding) {s t : State}
    (h : History bind s t) (safe : Safe bind s) : Safe bind t := by
  induction h with
  | nil => exact safe
  | cons edge _ ih => exact ih (step_preserves safe edge)

theorem reachable_safety (bind : Binding) {t : State} (h : History bind initial t) :
    Safe bind t := by
  apply histories_preserve bind h
  simp [Safe, initial]

theorem withdrawal_fences_history (bind : Binding) {s t : State}
    (h : History bind s t) (safe : Safe bind s) :
    ∀ w, s.revoked (bind w) = true → t.rows w = s.rows w := by
  induction h with
  | nil => intro w _; rfl
  | cons edge _ ih =>
    intro w revoked
    rw [ih (step_preserves safe edge) w (withdrawal_persists edge (bind w) revoked)]
    exact no_post_withdrawal_write safe edge w revoked

def exampleBinding : Binding := fun w => if w ≤ 1 then 0 else 1
def exampleRow : Row := ⟨⟨1, 3, 1⟩, none, none, none⟩
def oneOpen : State := {initial with rows := setAt initial.rows 0 (some exampleRow)}
def twoOpen : State := {oneOpen with rows := setAt oneOpen.rows 1 (some exampleRow)}
def bothWithdrawn : State := {twoOpen with revoked := setAt twoOpen.revoked 0 true}

theorem sibling_fence_witness :
    History exampleBinding initial bothWithdrawn ∧
    bothWithdrawn.revoked (exampleBinding 0) = true ∧
    bothWithdrawn.revoked (exampleBinding 1) = true ∧
    bothWithdrawn.rows 0 = some exampleRow ∧ bothWithdrawn.rows 1 = some exampleRow := by
  refine ⟨History.cons (Step.openWait initial 0 exampleRow.definition rfl rfl)
    (History.cons (Step.openWait oneOpen 1 exampleRow.definition rfl rfl)
      (History.cons (Step.revoke twoOpen 0 (by intro w _; rfl)) (History.nil _))),
    rfl, rfl, rfl, rfl⟩

def oneHeld : State := {twoOpen with held := setAt twoOpen.held 0 true}
def twoHeld : State := {oneHeld with held := setAt oneHeld.held 1 true}

theorem parallel_witness :
    History exampleBinding twoOpen twoHeld ∧ twoHeld.held 0 = true ∧ twoHeld.held 1 = true := by
  exact ⟨History.cons (Step.acquire twoOpen 0 exampleRow rfl rfl rfl)
    (History.cons (Step.acquire oneHeld 1 exampleRow rfl rfl rfl) (History.nil _)), rfl, rfl⟩

theorem stale_grant_control :
    let next := {bothWithdrawn with held := setAt bothWithdrawn.held 1 true}
    ¬ Safe exampleBinding next := by
  change ¬ Safe exampleBinding {bothWithdrawn with held := setAt bothWithdrawn.held 1 true}
  intro invalid
  have impossible : true = false := invalid.2 1 rfl
  contradiction

end BizKitWaitConsentGrant
