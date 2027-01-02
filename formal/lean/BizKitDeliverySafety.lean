import BizKitBundles
import BizKitLeases

/-!
# Post-commit delivery safety, with an explicit provider boundary

The local database and the external provider are separate transition systems.
`begin` records an ambiguous attempt before the network can accept it. A lease
expiry alone cannot restore pending work. `absent` trusts final, authoritative
provider evidence and fences every issued request before authorizing a retry.

`deduplicates = true` is the provider assumption: a durable linearizable ledger
for the immutable effect identity rejects concurrent and delayed duplicates for
the entire retry horizon. It is not derived from the database lease. With this
assumption removed, the same legal network request can be accepted twice.

This abstract model does not establish an SQL refinement, provider API fidelity,
cryptographic evidence authenticity, recipient delivery, or liveness.
-/

namespace BizKitDeliverySafety

open BizKitEventProofs

structure Identity where
  home : Nat
  tenant : Nat
  eventPosition : Nat
  effectId : Nat
  grantId : Nat
  provider : Nat
  account : Nat
  recipient : Nat
  payload : Nat
  schema : Nat
  definitionVersion : Nat
  idempotencyKey : Nat
  horizon : Nat
  deriving DecidableEq, Repr

inductive Phase where
  | pending | leased | unknown | providerAccepted | suppressed | confirmedNoEffect
  deriving DecidableEq, Repr

structure Dispatch where
  identity : Identity
  consent : Bool
  lease : Lease
  worker : Nat
  expectedVersion : Nat
  expectedEpoch : Nat
  now : Nat
  expiresAt : Nat

def Authorized (d : Dispatch) : Prop :=
  d.consent = true ∧ d.lease.version = d.expectedVersion ∧
  validReply d.lease d.worker d.expectedEpoch ∧
  d.now < d.expiresAt ∧ d.now < d.identity.horizon

structure State where
  identity : Identity
  phase : Phase
  consent : Bool
  lease : Lease
  expiresAt : Nat
  attempts : Nat
  fencedThrough : Nat
  journal : List Dispatch
  -- These fields are provider facts, not part of the worker's local observation.
  providerSeen : Bool
  physicalAccepts : Nat

def initial (identity : Identity) : State :=
  ⟨identity, .pending, true, leaseInitial, 0, 0, 0, [], false, 0⟩

def quiet (p : Phase) : Prop :=
  p = .pending ∨ p = .leased ∨ p = .suppressed ∨ p = .confirmedNoEffect

def Safe (origin : Identity) (deduplicates : Bool) (s : State) : Prop :=
  s.identity = origin ∧
  (∀ d ∈ s.journal, d.identity = origin ∧ Authorized d) ∧
  s.fencedThrough ≤ s.attempts ∧
  (quiet s.phase → s.fencedThrough = s.attempts ∧ s.providerSeen = false) ∧
  (s.providerSeen = false → s.physicalAccepts = 0) ∧
  (deduplicates = true → s.physicalAccepts ≤ 1)

def relinquish (l : Lease) : Lease :=
  { l with version := l.version + 1, epoch := l.epoch + 1, holder := none }

def withdrawal (s : State) : State :=
  { s with
    consent := false
    lease := cancelled s.lease
    phase := if s.phase = .pending ∨ s.phase = .leased then .suppressed else s.phase }

def dispatchRecord (s : State) (worker version epoch now : Nat) : Dispatch :=
  ⟨s.identity, s.consent, s.lease, worker, version, epoch, now, s.expiresAt⟩

def beginAttempt (s : State) (worker version epoch now : Nat) : State :=
  { s with
    phase := .unknown
    attempts := s.attempts + 1
    lease := {s.lease with version := s.lease.version + 1}
    journal := dispatchRecord s worker version epoch now :: s.journal }

/-- Provider assumption made executable. Without dedup, every receive accepts. -/
def providerReceive (deduplicates : Bool) (s : State) : State :=
  { s with
    providerSeen := true
    physicalAccepts := if deduplicates && s.providerSeen then
      s.physicalAccepts else s.physicalAccepts + 1 }

def resolveAbsent (s : State) (now : Nat) : State :=
  { s with
    fencedThrough := s.attempts
    lease := relinquish s.lease
    phase := if s.consent = true ∧ now < s.identity.horizon then
      .pending else .confirmedNoEffect }

/-- The host checks these transitions atomically under the grant and effect locks.
`receive` is an independent network event; consent is deliberately not its guard.
`absent` requires an oracle stronger than a timeout or eventual-consistency 404:
all earlier requests are closed and cannot later accept. -/
inductive Step (deduplicates : Bool) : State → State → Prop where
  | claim (s : State) (worker expected now leaseEnd : Nat)
      (available : s.phase = .pending ∨ (s.phase = .leased ∧ s.expiresAt ≤ now))
      (active : s.consent = true) (openLease : s.lease.cancelled = false)
      (cas : s.lease.version = expected) (future : now < leaseEnd) :
      Step deduplicates s
        {s with phase := .leased, lease := claimed s.lease worker, expiresAt := leaseEnd}
  | begin (s : State) (worker version epoch now : Nat)
      (leased : s.phase = .leased)
      (authorized : Authorized (dispatchRecord s worker version epoch now)) :
      Step deduplicates s (beginAttempt s worker version epoch now)
  | withdraw (s : State) : Step deduplicates s (withdrawal s)
  | receive (s : State) (request : Nat)
      (issued : request ≤ s.attempts) (unfenced : s.fencedThrough < request) :
      Step deduplicates s (providerReceive deduplicates s)
  | accepted (s : State) (expected : Nat)
      (uncertain : s.phase = .unknown) (cas : s.lease.version = expected)
      (trustedEvidence : s.providerSeen = true) :
      Step deduplicates s
        {s with phase := .providerAccepted, lease := relinquish s.lease}
  | absent (s : State) (expected covers now : Nat)
      (uncertain : s.phase = .unknown) (cas : s.lease.version = expected)
      (allAttemptsClosed : covers = s.attempts)
      (authoritativeAbsence : s.providerSeen = false) :
      Step deduplicates s (resolveAbsent s now)
  | idle (s : State) : Step deduplicates s s

theorem initial_safe (origin : Identity) (deduplicates : Bool) :
    Safe origin deduplicates (initial origin) := by
  simp [Safe, initial]

theorem step_preserves {origin : Identity} {deduplicates : Bool} {s t : State}
    (safe : Safe origin deduplicates s) (edge : Step deduplicates s t) :
    Safe origin deduplicates t := by
  rcases safe with ⟨identity, journal, fence, quietState, emptyCount, once⟩
  cases edge with
  | claim worker expected now leaseEnd available active openLease cas future =>
    refine ⟨identity, journal, fence, ?_, emptyCount, once⟩
    intro _
    apply quietState
    rcases available with h | h
    · exact Or.inl h
    · exact Or.inr (Or.inl h.1)
  | begin worker version epoch now leased authorized =>
    refine ⟨identity, ?_, Nat.le_trans fence (Nat.le_succ _), ?_, emptyCount, once⟩
    · intro d hd
      simp only [beginAttempt, List.mem_cons] at hd
      rcases hd with same | old
      · subst d
        exact ⟨identity, authorized⟩
      · exact journal d old
    · intro h
      simp [beginAttempt, quiet] at h
  | withdraw =>
    refine ⟨identity, journal, fence, ?_, emptyCount, once⟩
    intro h
    by_cases stopped : s.phase = .pending ∨ s.phase = .leased
    · apply quietState
      rcases stopped with hp | hl
      · exact Or.inl hp
      · exact Or.inr (Or.inl hl)
    · exact quietState (by simpa [withdrawal, stopped] using h)
  | receive request issued unfenced =>
    have notQuiet : ¬ quiet s.phase := by
      intro h
      have closed := (quietState h).1
      have impossible : s.attempts < request := by simpa [closed] using unfenced
      exact Nat.not_lt_of_ge issued impossible
    refine ⟨identity, journal, fence, ?_, ?_, ?_⟩
    · intro h
      exact False.elim (notQuiet h)
    · simp [providerReceive]
    · intro hd
      subst deduplicates
      cases seen : s.providerSeen with
      | false => simp [providerReceive, seen, emptyCount seen]
      | true => simpa [providerReceive, seen] using once rfl
  | accepted expected uncertain cas trustedEvidence =>
    refine ⟨identity, journal, fence, ?_, emptyCount, once⟩
    intro h
    simp [quiet] at h
  | absent expected covers now uncertain cas allAttemptsClosed authoritativeAbsence =>
    exact ⟨identity, journal, Nat.le_refl _,
      fun _ => ⟨rfl, authoritativeAbsence⟩, emptyCount, once⟩
  | idle => exact ⟨identity, journal, fence, quietState, emptyCount, once⟩

inductive History (deduplicates : Bool) : State → State → Prop where
  | nil (s : State) : History deduplicates s s
  | cons : Step deduplicates s t → History deduplicates t u → History deduplicates s u

theorem history_trans {deduplicates : Bool} {s t u : State}
    (first : History deduplicates s t) (second : History deduplicates t u) :
    History deduplicates s u := by
  induction first with
  | nil => exact second
  | cons edge _ ih => exact History.cons edge (ih second)

theorem histories_preserve {origin : Identity} {deduplicates : Bool} {s t : State}
    (h : History deduplicates s t) (safe : Safe origin deduplicates s) :
    Safe origin deduplicates t := by
  induction h with
  | nil => exact safe
  | cons edge _ ih => exact ih (step_preserves safe edge)

theorem reachable_safety (origin : Identity) (deduplicates : Bool) {t : State}
    (h : History deduplicates (initial origin) t) : Safe origin deduplicates t :=
  histories_preserve h (initial_safe origin deduplicates)

theorem immutable_identity (origin : Identity) (deduplicates : Bool) {t : State}
    (h : History deduplicates (initial origin) t) : t.identity = origin :=
  (reachable_safety origin deduplicates h).1

theorem all_begins_authorized (origin : Identity) (deduplicates : Bool) {t : State}
    (h : History deduplicates (initial origin) t) :
    ∀ d ∈ t.journal, d.identity = origin ∧ Authorized d :=
  (reachable_safety origin deduplicates h).2.1

theorem provider_at_most_once (origin : Identity) {t : State}
    (h : History true (initial origin) t) : t.physicalAccepts ≤ 1 :=
  (reachable_safety origin true h).2.2.2.2.2 rfl

theorem suppressed_has_no_outstanding_requests (origin : Identity) (deduplicates : Bool)
    {t : State} (h : History deduplicates (initial origin) t)
    (suppressed : t.phase = .suppressed) :
    t.fencedThrough = t.attempts ∧ t.providerSeen = false :=
  (reachable_safety origin deduplicates h).2.2.2.1 (Or.inr (Or.inr (Or.inl suppressed)))

theorem withdrawal_persists {deduplicates : Bool} {s t : State}
    (edge : Step deduplicates s t) (withdrawn : s.consent = false) : t.consent = false := by
  cases edge <;> try exact withdrawn
  rfl

theorem withdrawal_forbids_begin (s : State) (worker version epoch now : Nat)
    (withdrawn : s.consent = false) :
    ¬ Authorized (dispatchRecord s worker version epoch now) := by
  intro authorized
  have h := authorized.1
  simp [dispatchRecord, withdrawn] at h

/-- Reuse the existing cancellation fence; it invalidates every worker token. -/
theorem withdrawal_fences_lease (s : State) (worker epoch : Nat) :
    ¬ validReply (withdrawal s).lease worker epoch :=
  cancellation_fences s.lease worker epoch

theorem adoption_fences_previous_epoch (s : Lease) (newWorker oldWorker : Nat) :
    ¬ validReply (claimed s newWorker) oldWorker s.epoch := by
  simp [validReply, claimed]

theorem stale_epoch_forbids_begin (s : State) (worker version epoch now : Nat)
    (stale : s.lease.epoch ≠ epoch) :
    ¬ Authorized (dispatchRecord s worker version epoch now) := by
  intro authorized
  exact stale authorized.2.2.1.2.2

theorem stale_version_forbids_begin (s : State) (worker version epoch now : Nat)
    (stale : s.lease.version ≠ version) :
    ¬ Authorized (dispatchRecord s worker version epoch now) := by
  intro authorized
  exact stale authorized.2.1

theorem expired_lease_forbids_begin (s : State) (worker version epoch now : Nat)
    (expired : s.expiresAt ≤ now) :
    ¬ Authorized (dispatchRecord s worker version epoch now) := by
  intro authorized
  exact Nat.not_lt_of_ge expired authorized.2.2.2.1

/-- Recovery from unknown to pending necessarily uses authoritative absence and
closes every earlier request; expiry, deployment and restart cannot do it. -/
theorem unknown_retry_requires_fenced_absence {deduplicates : Bool} {s t : State}
    (edge : Step deduplicates s t) (unknown : s.phase = .unknown)
    (retry : t.phase = .pending) :
    s.providerSeen = false ∧ t.fencedThrough = s.attempts := by
  cases edge with
  | claim => simp_all
  | begin => simp [beginAttempt] at retry
  | withdraw => simp [withdrawal, unknown] at retry
  | receive => simp [providerReceive, unknown] at retry
  | accepted => simp at retry
  | absent expected covers now uncertain cas allAttemptsClosed authoritativeAbsence =>
    exact ⟨authoritativeAbsence, rfl⟩
  | idle => simp [unknown] at retry

theorem closed_request_cannot_receive (s : State) (request now : Nat)
    (issued : request ≤ s.attempts) :
    ¬ (resolveAbsent s now).fencedThrough < request :=
  Nat.not_lt_of_ge issued

/-- Once withdrawn, every later local action preserves the authorization journal.
Provider evidence may still be learned, and already issued requests may accept. -/
theorem no_new_begin_after_withdrawal {deduplicates : Bool} {s t : State}
    (edge : Step deduplicates s t) (withdrawn : s.consent = false) :
    t.journal = s.journal := by
  cases edge <;> try rfl
  rename_i worker version epoch now leased authorized
  exact False.elim (withdrawal_forbids_begin s worker version epoch now withdrawn authorized)

theorem withdrawal_fences_history {deduplicates : Bool} {s t : State}
    (h : History deduplicates s t) (withdrawn : s.consent = false) :
    t.journal = s.journal := by
  induction h with
  | nil => rfl
  | cons edge _ ih =>
    rw [ih (withdrawal_persists edge withdrawn)]
    exact no_new_begin_after_withdrawal edge withdrawn

/-- A host execution at its chosen observation boundaries. Host steps must
include every path that can change the committed grant or begin journal. -/
inductive HostHistory {Host : Type} (step : Host → Host → Prop) : Host → Host → Prop where
  | nil (s : Host) : HostHistory step s s
  | cons : step s t → HostHistory step t u → HostHistory step s u

/-- Proof obligations for a delivery host. Its independently observed
withdrawal and begin journal must agree with the projection. Every host step
must project to a delivery step or leave the entire projection unchanged. -/
structure HostRefinement (Host : Type) (step : Host → Host → Prop)
    (deduplicates : Bool) where
  project : Host → State
  withdrawn : Host → Prop
  committedBegins : Host → List Dispatch
  withdrawal_agrees : ∀ s, withdrawn s ↔ (project s).consent = false
  begins_agree : ∀ s, committedBegins s = (project s).journal
  step_agrees : ∀ {s t}, step s t →
    project s = project t ∨ Step deduplicates (project s) (project t)

theorem HostRefinement.project_history {Host : Type} {step : Host → Host → Prop}
    {deduplicates : Bool} (binding : HostRefinement Host step deduplicates)
    {s t : Host} (h : HostHistory step s t) :
    History deduplicates (binding.project s) (binding.project t) := by
  induction h with
  | nil => exact History.nil _
  | cons edge _ ih =>
    rcases binding.step_agrees edge with same | modeled
    · simpa only [same] using ih
    · exact History.cons modeled ih

theorem HostRefinement.reachable_safety {Host : Type} {step : Host → Host → Prop}
    {deduplicates : Bool} (binding : HostRefinement Host step deduplicates)
    (origin : Identity) {s t : Host} (started : binding.project s = initial origin)
    (h : HostHistory step s t) : Safe origin deduplicates (binding.project t) := by
  have projected := binding.project_history h
  rw [started] at projected
  exact BizKitDeliverySafety.reachable_safety origin deduplicates projected

/-- A host that discharges the refinement obligations cannot add a committed
begin after its scoped withdrawal is observed. Earlier begins remain visible. -/
theorem HostRefinement.withdrawal_fences_history {Host : Type} {step : Host → Host → Prop}
    {deduplicates : Bool} (binding : HostRefinement Host step deduplicates)
    {s t : Host} (h : HostHistory step s t) (withdrawn : binding.withdrawn s) :
    binding.committedBegins t = binding.committedBegins s := by
  rw [binding.begins_agree t, binding.begins_agree s]
  exact BizKitDeliverySafety.withdrawal_fences_history (binding.project_history h)
    ((binding.withdrawal_agrees s).mp withdrawn)

/-- The delivery identity remains the effect registered by the existing complete
bundle transaction. The bundle's source derivation and SQL atomicity remain
upstream obligations, exactly as in `BizKitBundles`. -/
theorem bundle_registration_survives_delivery (source : BundleConsumer)
    (origin : Identity) (deduplicates : Bool) {t : State}
    (ready : BundleReady source origin.eventPosition)
    (required : source.required origin.eventPosition origin.effectId)
    (h : History deduplicates (initial origin) t) :
    source.registered t.identity.eventPosition t.identity.effectId := by
  rw [immutable_identity origin deduplicates h]
  exact ready.2 origin.effectId required

theorem atomic_bundle_delivery_bridge (source : BundleConsumer) (origin : Identity)
    (safe : BundleSafe source) (within : source.cursor < source.head)
    (position : origin.eventPosition = source.cursor)
    (required : source.required origin.eventPosition origin.effectId) :
    BundleSafe (atomicBundleCommit source) ∧
    (atomicBundleCommit source).registered origin.eventPosition origin.effectId := by
  exact ⟨atomicBundleCommit_preserves source safe within, Or.inl ⟨position, required⟩⟩

-- A concrete, synthetic School Ops reminder, with no provider integration.
def schoolReminder : Identity := ⟨1, 1, 7, 11, 3, 1, 1, 101, 501, 1, 1, 11, 20⟩
def schoolInitial : State := initial schoolReminder
def schoolClaimed : State :=
  {schoolInitial with
    phase := .leased
    lease := claimed schoolInitial.lease 1
    expiresAt := 5}
def schoolUnknown : State := beginAttempt schoolClaimed 1 1 1 2
def schoolWithdrawn : State := withdrawal schoolUnknown
def schoolAcceptedAfterWithdrawal : State := providerReceive true schoolWithdrawn

theorem school_begin_authorized : Authorized (dispatchRecord schoolClaimed 1 1 1 2) := by
  simp [Authorized, dispatchRecord, schoolClaimed, schoolInitial, initial, claimed,
    leaseInitial, validReply, schoolReminder]

theorem school_unknown_reachable (deduplicates : Bool) :
    History deduplicates schoolInitial schoolUnknown := by
  apply History.cons (Step.claim schoolInitial 1 0 1 5 (Or.inl rfl) rfl rfl rfl (by decide))
  exact History.cons (Step.begin schoolClaimed 1 1 1 2 rfl school_begin_authorized)
    (History.nil _)

theorem school_post_withdrawal_acceptance :
    History true schoolInitial schoolAcceptedAfterWithdrawal ∧
    schoolAcceptedAfterWithdrawal.consent = false ∧
    schoolAcceptedAfterWithdrawal.phase = .unknown ∧
    schoolAcceptedAfterWithdrawal.physicalAccepts = 1 := by
  refine ⟨?_, rfl, rfl, rfl⟩
  apply History.cons (Step.claim schoolInitial 1 0 1 5 (Or.inl rfl) rfl rfl rfl (by decide))
  apply History.cons (Step.begin schoolClaimed 1 1 1 2 rfl school_begin_authorized)
  apply History.cons (Step.withdraw schoolUnknown)
  exact History.cons (Step.receive schoolWithdrawn 1 (by decide) (by decide)) (History.nil _)

/-- A complete local observation erases only the inaccessible provider facts. -/
def localView (s : State) : State := {s with providerSeen := false, physicalAccepts := 0}

theorem same_local_view_after_receive (deduplicates : Bool) (s : State) :
    localView (providerReceive deduplicates s) = localView s := rfl

/-- A constructive indistinguishability pair: not accepted versus accepted with
the response lost. It does not claim a general impossibility metatheorem. -/
theorem ambiguous_outcome_pair :
    localView schoolUnknown = localView (providerReceive true schoolUnknown) ∧
    schoolUnknown.physicalAccepts = 0 ∧
    (providerReceive true schoolUnknown).physicalAccepts = 1 ∧
    schoolUnknown.phase = .unknown ∧
    (providerReceive true schoolUnknown).phase = .unknown := by
  exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem ambiguous_outcome_pair_reachable :
    History true schoolInitial schoolUnknown ∧
    History true schoolInitial (providerReceive true schoolUnknown) ∧
    localView schoolUnknown = localView (providerReceive true schoolUnknown) ∧
    schoolUnknown.physicalAccepts = 0 ∧
    (providerReceive true schoolUnknown).physicalAccepts = 1 := by
  refine ⟨school_unknown_reachable true, ?_, rfl, rfl, rfl⟩
  exact history_trans (school_unknown_reachable true)
    (History.cons (Step.receive schoolUnknown 1 (by decide) (by decide)) (History.nil _))

def schoolReconciled : State :=
  {schoolAcceptedAfterWithdrawal with
    phase := .providerAccepted
    lease := relinquish schoolAcceptedAfterWithdrawal.lease}

/-- Positive evidence remains usable after withdrawal; it records an existing
acceptance and does not authorize another request. -/
theorem late_evidence_reconciles_after_withdrawal :
    Step true schoolAcceptedAfterWithdrawal schoolReconciled ∧
    schoolReconciled.consent = false ∧ schoolReconciled.physicalAccepts = 1 ∧
    schoolReconciled.journal = schoolWithdrawn.journal := by
  exact ⟨Step.accepted schoolAcceptedAfterWithdrawal 3 rfl rfl rfl, rfl, rfl, rfl⟩

theorem lost_response_is_not_authoritative_absence :
    ¬ (providerReceive true schoolUnknown).providerSeen = false := by decide

/-- A control that erases ambiguity without an absence fence violates safety. -/
theorem blind_retry_control :
    ¬ Safe schoolReminder true {schoolUnknown with phase := .pending} := by
  intro safe
  have closed := safe.2.2.2.1 (Or.inl rfl)
  have impossible : (0 : Nat) = 1 := closed.1
  cases impossible

/-- Removing the provider assumption permits the same issued request to accept
twice, even though the local protocol begins exactly one attempt. -/
theorem no_dedup_duplicate_witness :
    let once := providerReceive false schoolUnknown
    let twice := providerReceive false once
    Step false schoolUnknown once ∧ Step false once twice ∧
    twice.physicalAccepts = 2 ∧ twice.attempts = 1 := by
  exact ⟨Step.receive schoolUnknown 1 (by decide) (by decide),
    Step.receive (providerReceive false schoolUnknown) 1 (by decide) (by decide), rfl, rfl⟩

end BizKitDeliverySafety
