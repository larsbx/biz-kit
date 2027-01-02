import Std

/- A pending slot and an open slot are both stored as active. A token
   represents the unique worker monitor for that attempt. Time is expressed
   in one ordered scale after converting the exclusive wall deadlines. -/
namespace SchoolOps

inductive Phase where
  | assigned | pending | sitting | closed | submitted
  deriving DecidableEq

structure Slot where
  attempt : Nat
  token : Nat
  owner : Nat
  latest : Nat
  endTime : Nat
  cutoff : Nat
  phase : Phase
  used : List Nat

def reserve (s : Slot) (worker caller now budget : Nat) (capacity : Bool) : Slot :=
  if s.phase = .assigned ∧ capacity = true ∧ now < s.latest ∧ now < s.endTime then
    { s with phase := .pending, token := worker, owner := caller,
             cutoff := min (now + budget) (min s.latest s.endTime) }
  else s

def matchesJob (s : Slot) (a w : Nat) : Prop :=
  s.phase = .pending ∧ a = s.attempt ∧ w = s.token

instance (s : Slot) (a w : Nat) : Decidable (matchesJob s a w) := by
  unfold matchesJob
  infer_instance

def finish (s : Slot) (a w now : Nat) (connected valid ok : Bool) : Slot × Bool :=
  if matchesJob s a w then
    if connected = true ∧ valid = true ∧ ok = true ∧ now < s.latest ∧
        now < s.endTime ∧ now < s.cutoff then
      ({ s with phase := .sitting }, true)
    else ({ s with phase := .closed }, false)
  else (s, false)

def recover (s : Slot) : Slot :=
  if s.phase = .pending ∨ s.phase = .sitting then { s with phase := .closed } else s

def submit (s : Slot) (a caller now : Nat) (valid : Bool) : Slot :=
  if s.phase = .sitting ∧ s.attempt = a ∧ s.owner = caller ∧
      valid = true ∧ now < s.endTime then
    { s with phase := .submitted }
  else s

-- The new attempt gets the next generation. A new window is abstracted away.
def retest (s : Slot) (prior digest : Nat) (teacher sameScope : Bool) : Slot :=
  if (s.phase = .closed ∨ s.phase = .submitted) ∧ prior = s.attempt ∧
      teacher = true ∧ sameScope = true ∧ digest ∉ s.used then
    { s with phase := .assigned, attempt := s.attempt + 1, used := digest :: s.used }
  else s

theorem full_does_not_consume (s : Slot) (w p t b : Nat) :
    reserve s w p t b false = s := by simp [reserve]

theorem release_iff (s : Slot) (a w t : Nat) (alive auth ok : Bool) :
    (finish s a w t alive auth ok).2 = true ↔
      matchesJob s a w ∧ alive = true ∧ auth = true ∧ ok = true ∧
      t < s.latest ∧ t < s.endTime ∧ t < s.cutoff := by
  unfold finish
  split
  · split <;> simp_all
  · simp_all

theorem completion_cannot_release_twice (s : Slot) (a w t u : Nat)
    (alive auth ok : Bool) (pending : matchesJob s a w) :
    (finish (finish s a w t alive auth ok).1 a w u true true true).2 = false := by
  have doneOnce : (finish s a w t alive auth ok).1.phase ≠ .pending := by
    unfold finish
    rw [ite_eq_left pending]
    split <;> simp
  generalize (finish s a w t alive auth ok).1 = nextSlot at doneOnce ⊢
  simp [finish, matchesJob, doneOnce]

theorem stale_ignored (s : Slot) (a w t : Nat) (alive auth ok : Bool)
    (h : a ≠ s.attempt ∨ w ≠ s.token) :
    finish s a w t alive auth ok = (s, false) := by
  have hn : ¬ matchesJob s a w := by
    rintro ⟨_, ha, hw⟩
    exact h.elim (fun ne => ne ha) (fun ne => ne hw)
  simp [finish, hn]

theorem timeout_terminal (s : Slot) (t : Nat) (alive auth ok : Bool)
    (h : s.phase = .pending) (late : s.cutoff ≤ t) :
    finish s s.attempt s.token t alive auth ok = ({ s with phase := .closed }, false) := by
  simp [finish, matchesJob, h, Nat.not_lt.mpr late]

theorem recovery_no_retry (s : Slot) (w p t b : Nat) (capacity : Bool)
    (h : s.phase = .pending ∨ s.phase = .sitting) :
    (reserve (recover s) w p t b capacity).phase = .closed := by
  simp [recover, h, reserve]

theorem pending_no_submit (s : Slot) (a p t : Nat) (auth : Bool) (h : s.phase = .pending) :
    submit s a p t auth = s := by simp [submit, h]

theorem wrong_owner_no_submit (s : Slot) (a p t : Nat) (auth : Bool) (h : s.owner ≠ p) :
    submit s a p t auth = s := by simp [submit, h]

theorem retest_requires_fresh_authority (s : Slot) (a d : Nat) (staff scope : Bool)
    (h : (retest s a d staff scope).attempt ≠ s.attempt) :
    (s.phase = .closed ∨ s.phase = .submitted) ∧ a = s.attempt ∧
      staff = true ∧ scope = true ∧ d ∉ s.used := by
  unfold retest at h
  split at h
  · assumption
  · exact False.elim (h rfl)

def update (slots : Nat → Slot) (i : Nat) (f : Slot → Slot) : Nat → Slot :=
  fun k => if k = i then f (slots k) else slots k

-- Any local transition (including delayed completion) commutes with
-- a different learner's submission at the same observation time.
theorem independent_submit (slots : Nat → Slot) (i j a p t : Nat)
    (auth : Bool) (f : Slot → Slot) (ne : i ≠ j) :
    update (update slots i f) j (fun s => submit s a p t auth) =
    update (update slots j (fun s => submit s a p t auth)) i f := by
  funext k
  by_cases hi : k = i
  · subst k
    simp [update, ne]
  · simp [update, hi]

theorem peer_can_submit (slots : Nat → Slot) (i j t : Nat) (f : Slot → Slot)
    (ne : j ≠ i) (active : (slots j).phase = .sitting) (early : t < (slots j).endTime) :
    (submit (update slots i f j) (slots j).attempt (slots j).owner t true).phase =
      .submitted := by
  simp [update, ne, submit, active, early]

#print axioms full_does_not_consume
#print axioms stale_ignored
#print axioms recovery_no_retry
#print axioms pending_no_submit
#print axioms wrong_owner_no_submit
#print axioms peer_can_submit
#print axioms completion_cannot_release_twice
#print axioms release_iff
#print axioms timeout_terminal
#print axioms retest_requires_fresh_authority
#print axioms independent_submit
end SchoolOps
