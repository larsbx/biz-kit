/-! Candidate admission safety; not registered or kernel-verified.
    A separate correspondence obligation is needed for the browser and ledger. -/
namespace AssistantScope
structure Scope where
  workspace : Nat
  chapter : Nat
  tenant : Nat
  project : Nat
  deriving DecidableEq, Repr

inductive Command where | addTodo | cancel | reopen
  deriving DecidableEq, Repr

structure Proposal where
  task : Nat
  command : Command
  text : Nat
  deriving DecidableEq, Repr

structure Receipt where
  id : Nat
  epoch : Nat
  scope : Scope
  allowed : List Proposal
  deriving DecidableEq, Repr

structure Click where
  answerId : Nat
  proposal : Proposal
  deriving DecidableEq, Repr

structure Handoff where
  scope : Scope
  proposal : Proposal
  deriving DecidableEq, Repr

def eligible (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) : Prop :=
  fresh = true ∧ r.epoch = epoch ∧ r.scope = current ∧
  r.id = c.answerId ∧ c.proposal ∈ r.allowed

instance (current : Scope) (epoch : Nat) (fresh : Bool) (r : Receipt) (c : Click) :
    Decidable (eligible current epoch fresh r c) := by
  unfold eligible
  infer_instance

def admit (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) : Option Handoff :=
  if eligible current epoch fresh r c then some ⟨r.scope, c.proposal⟩ else none

theorem admitted_provenance (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) (h : Handoff)
    (accepted : admit current epoch fresh r c = some h) :
    eligible current epoch fresh r c ∧ h.scope = current ∧
      h.proposal ∈ r.allowed := by
  unfold admit at accepted
  split at accepted
  next ok =>
    have he : (⟨r.scope, c.proposal⟩ : Handoff) = h := Option.some.inj accepted
    subst h
    exact ⟨ok, ok.2.2.1, ok.2.2.2.2⟩
  next no => simp at accepted

theorem wrong_scope_refused (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) (different : r.scope ≠ current) :
    admit current epoch fresh r c = none := by
  unfold admit
  split
  next ok => exact False.elim (different ok.2.2.1)
  next _ => rfl

theorem stale_epoch_refused (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) (different : r.epoch ≠ epoch) :
    admit current epoch fresh r c = none := by
  unfold admit
  split
  next ok => exact False.elim (different ok.2.1)
  next _ => rfl

theorem substituted_proposal_refused (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) (absent : c.proposal ∉ r.allowed) :
    admit current epoch fresh r c = none := by
  unfold admit
  split
  next ok => exact False.elim (absent ok.2.2.2.2)
  next _ => rfl

theorem substituted_answer_refused (current : Scope) (epoch : Nat) (fresh : Bool)
    (r : Receipt) (c : Click) (different : r.id ≠ c.answerId) :
    admit current epoch fresh r c = none := by
  unfold admit
  split
  next ok => exact False.elim (different ok.2.2.2.1)
  next _ => rfl

theorem expired_refused (current : Scope) (epoch : Nat) (r : Receipt) (c : Click) :
    admit current epoch false r c = none := by
  simp [admit, eligible]

def a : Scope := ⟨0, 0, 0, 0⟩
def b : Scope := ⟨1, 0, 0, 1⟩
def p : Proposal := ⟨0, .cancel, 0⟩
def r : Receipt := ⟨0, 1, a, [p]⟩
def c : Click := ⟨0, p⟩
example : admit a 1 true r c = some ⟨a, p⟩ := by decide
example : admit b 1 true r c = none := by decide
example : admit a 3 true r c = none := by decide
example : admit a 1 true r ⟨0, ⟨0, .reopen, 0⟩⟩ = none := by decide
example : admit a 1 true r ⟨1, p⟩ = none := by decide
end AssistantScope
