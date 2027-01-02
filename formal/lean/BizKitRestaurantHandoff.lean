import Init

/-!
One prepared restaurant order with a fixed planned Dispatch trip. The key
abstracts the chapter, merchant, order, tenant, load, assignment and courier.
Receipt inputs represent verified phase-specific proofs. Only the host
extends the history. SQL reconciliation may lag the host. Lost replies and
restarts erase knowledge of the outcome, never the durable prefix.

This models cancellation before custody, not a request to undo transport.
Stock is already committed. Neither authorization nor SQL atomicity is proved.
-/
namespace BizKitRestaurantHandoff

inductive Stage where
  | planned | cancelling | cancelled | accepted | active | moving | delivered | completed
  deriving DecidableEq, Repr

inductive Entry where
  | cancel | accept | pickup | dropoff
  deriving DecidableEq, Repr

inductive Action where
  | cancel | accept | pickup | dropoff | poll | restart
  deriving DecidableEq, Repr

structure State where
  key : Nat
  stage : Stage
  history : List Entry
  deriving DecidableEq, Repr

def initial (key : Nat) : State := ⟨key, .planned, []⟩

def prefixFor : Stage → List Entry
  | .planned => []
  | .cancelling | .cancelled => [.cancel]
  | .accepted | .active => [.accept]
  | .moving => [.accept, .pickup]
  | .delivered | .completed => [.accept, .pickup, .dropoff]

def Safe (key : Nat) (s : State) : Prop :=
  s.key = key ∧ s.history = prefixFor s.stage

def advance (s : State) (a : Action) : State :=
  match s.stage, a with
  | .planned, .cancel => { s with stage := .cancelling, history := s.history ++ [.cancel] }
  | .planned, .accept => { s with stage := .accepted, history := s.history ++ [.accept] }
  | .accepted, .poll => { s with stage := .active }
  | .active, .pickup => { s with stage := .moving, history := s.history ++ [.pickup] }
  | .moving, .dropoff => { s with stage := .delivered, history := s.history ++ [.dropoff] }
  | .delivered, .poll => { s with stage := .completed }
  | .cancelling, .poll => { s with stage := .cancelled }
  | _, _ => s

def step (s : State) (key : Nat) (a : Action) : State :=
  if key = s.key then advance s a else s

theorem preserves {k : Nat} {s : State} (h : Safe k s) (key : Nat) (a : Action) :
    Safe k (step s key a) := by
  unfold step
  split
  · obtain ⟨id, stage, log⟩ := s
    change id = k ∧ log = prefixFor stage at h
    obtain ⟨rfl, rfl⟩ := h
    cases stage <;> cases a <;> exact ⟨rfl, rfl⟩
  · exact h

def run (s : State) (xs : List (Nat × Action)) : State :=
  xs.foldl (fun t x => step t x.1 x.2) s

theorem history_safe (k : Nat) (xs : List (Nat × Action)) :
    Safe k (run (initial k) xs) := by
  suffices ∀ s, Safe k s → Safe k (run s xs) from this _ ⟨rfl, rfl⟩
  induction xs with
  | nil => exact fun _ h => h
  | cons x _ ih => exact fun _ h => ih _ (preserves h x.1 x.2)

theorem wrong_trip (s : State) (key : Nat) (a : Action) (h : key ≠ s.key) :
    step s key a = s := by simp [step, h]

theorem cancel_fences_pickup (s : State)
    (h : s.stage = .cancelling ∨ s.stage = .cancelled) (key : Nat) :
    step s key .pickup = s ∧ step (advance s .poll) key .pickup = advance s .poll := by
  obtain ⟨id, stage, log⟩ := s
  rcases h with h | h <;> simp at h <;> subst stage <;> by_cases e : key = id <;> simp [step, advance, e]

theorem custody_fences_cancel (s : State) (h : s.stage ≠ .planned) :
    advance s .cancel = s := by
  cases s with
  | mk k st log => cases st <;> first | rfl | exact (h rfl).elim

theorem restart_inert (s : State) : advance s .restart = s := by
  cases s with
  | mk k st log => cases st <;> rfl

theorem poll_preserves_history (s : State) :
    (advance s .poll).history = s.history := by
  cases s with
  | mk k st log => cases st <;> rfl

theorem duplicate_inert (s : State) (a : Action) :
    advance (advance s a) a = advance s a := by
  cases s with
  | mk k st log => cases st <;> cases a <;> rfl

-- The committed receipt loses its reply. Even a cold restart and a worker
-- poll before the retry cannot produce another custody event.
theorem interrupted_retry (s : State) (a : Action)
    (h : a = .pickup ∨ a = .dropoff)
    (committed : (advance s a).history ≠ s.history) :
    let recovered := advance (advance (advance s a) .restart) .poll
    advance recovered a = recovered := by
  cases s with
  | mk k st log =>
    rcases h with rfl | rfl <;> cases st <;> first | rfl | exact (committed rfl).elim

-- A poll may lag arbitrarily, and intervening inputs may belong to other
-- trips. No suffix can erase a committed event or revive a cancelled order.
theorem extends_history (s : State) (xs : List (Nat × Action)) :
    ∃ tail, (run s xs).history = s.history ++ tail := by
  induction xs generalizing s with
  | nil => exact ⟨[], (List.append_nil _).symm⟩
  | cons x xs ih =>
    obtain ⟨tail, h⟩ := ih (step s x.1 x.2)
    change ∃ t, (run (step s x.1 x.2) xs).history = s.history ++ t
    rw [h]
    unfold step
    split
    · cases s with
      | mk k st log =>
        cases x with
        | mk key a =>
          cases st <;> cases a <;>
            first | exact ⟨tail, rfl⟩ | exact ⟨_, List.append_assoc _ _ _⟩
    · exact ⟨tail, rfl⟩

theorem cancelled_suffix (s : State) (xs : List (Nat × Action))
    (h : s.stage = .cancelling ∨ s.stage = .cancelled) :
    (run s xs).history = s.history ∧
    ((run s xs).stage = .cancelling ∨ (run s xs).stage = .cancelled) := by
  induction xs generalizing s with
  | nil => exact ⟨rfl, h⟩
  | cons x xs ih =>
    have one : (step s x.1 x.2).history = s.history ∧
        ((step s x.1 x.2).stage = .cancelling ∨ (step s x.1 x.2).stage = .cancelled) := by
      unfold step
      split
      · obtain ⟨k, st, log⟩ := s
        obtain ⟨key, a⟩ := x
        rcases h with h | h <;> simp at h <;> subst st <;> cases a <;> simp [advance]
      · exact ⟨rfl, h⟩
    obtain ⟨eq, closed⟩ := ih _ one.2
    exact ⟨eq.trans one.1, closed⟩

theorem cancellation_trace :
    run (initial 1) [(1,.cancel), (1,.restart), (1,.pickup), (1,.poll), (1,.pickup), (1,.poll)] =
      ⟨1, .cancelled, [.cancel]⟩ := by decide

theorem delivery_trace :
    run (initial 1) [(1,.accept), (1,.poll), (1,.dropoff), (1,.restart), (1,.poll),
      (1,.pickup), (1,.restart), (1,.poll), (1,.pickup), (1,.pickup),
      (1,.dropoff), (1,.restart), (1,.poll), (1,.dropoff), (1,.dropoff)] =
      ⟨1, .completed, [.accept, .pickup, .dropoff]⟩ := by decide

end BizKitRestaurantHandoff
