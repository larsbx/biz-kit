import Init

/-!
# licence_core.verification: the Lean twin of formal/quint/obligations/licence_core_verification.qnt

The same homes, certificates, actions, guards and updates, and the same
obligation: a home installs only on a certificate signed by a pinned key,
unaltered, naming that home and line and not on a list it accepted as
revoked; it accepts only lists the vendor signed; and revocation, membership
and the network never stop a running home or decide its local commands.

`reachable_obligation` proves it for every reachable state of the guarded
system, for histories of any length, where Quint and Apalache check a bounded
depth. `Instances` proves the Quint witness reachable (a home whose licence it
knows is revoked, lapsed and offline, still served) and the unguarded control
broken three ways: phoning home, a kill switch, and a forged list.
`formal/link/lean/LicenceCoreVerificationAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitLicenceCoreVerification

inductive Home | acme | beta
  deriving DecidableEq, Repr

inductive Id | c1 | c2 | f1
  deriving DecidableEq, Repr

inductive Signer | vendor | rogue
  deriving DecidableEq, Repr

/-- The pinned keys: the vendor's only. -/
def pinned : Signer → Bool
  | .vendor => true
  | .rogue => false

/-- A certificate; a signature is abstracted to its signer and whether a field was altered. -/
structure Cert where
  id : Id
  holder : Home
  line : Nat
  signer : Signer
  tampered : Bool

inductive CertName | acme_l1 | beta_l2 | forged | tampered
  deriving DecidableEq, Repr

def cert : CertName → Cert
  | .acme_l1 => ⟨.c1, .acme, 1, .vendor, false⟩
  | .beta_l2 => ⟨.c2, .beta, 2, .vendor, false⟩
  | .forged => ⟨.f1, .beta, 1, .rogue, false⟩
  | .tampered => ⟨.c1, .beta, 1, .vendor, true⟩

/-- The outcome of `verify/4`; Quint's label is `install_<reason>`. -/
inductive Reason | forged | tampered | wrongHolder | wrongLine | revoked | ok
  deriving DecidableEq, Repr

def why (c : Cert) (h : Home) (l : Nat) (known : Id → Bool) : Reason :=
  if !pinned c.signer then .forged
  else if c.tampered then .tampered
  else if c.holder ≠ h then .wrongHolder
  else if c.line ≠ l then .wrongLine
  else if known c.id then .revoked
  else .ok

structure State where
  running : Home → Bool
  licence : Home → Option Id
  revoked : Id → Bool
  known : Home → Id → Bool
  member : Home → Bool
  online : Bool
  cutServed : Home → Bool
  violated : Bool

def upd {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

def init : State :=
  { running := fun _ => false, licence := fun _ => none, revoked := fun _ => false,
    known := fun _ _ => false, member := fun _ => true, online := true,
    cutServed := fun _ => false, violated := false }

inductive Action
  | install (h : Home) (k : CertName) (l : Nat)
  | revoke (i : Id)
  | deliver (h : Home)
  | forgeList (h : Home) (i : Id)
  | lapse (h : Home)
  | join (h : Home)
  | setOnline (b : Bool)
  | command (h : Home)

/-- Quint: every action is always enabled; a refused request changes nothing. -/
def enabled (_s : State) : Action → Bool
  | _ => true

/-- Whether the home's installed licence is in `ids`. -/
def holds (s : State) (h : Home) (ids : Id → Bool) : Bool :=
  match s.licence h with
  | some i => ids i
  | none => false

/-- Whether an install is admitted. Guarded: `verify/4` alone; the control phones home. -/
def installs (guarded : Bool) (s : State) (h : Home) (k : CertName) (l : Nat) : Bool :=
  if guarded then why (cert k) h l (s.known h) == .ok else s.online

/-- Whether a local command is admitted. Guarded: installed; the control also asks for
membership and the network. -/
def admits (guarded : Bool) (s : State) (h : Home) : Bool :=
  if guarded then s.running h else s.running h && s.member h && s.online

def next (guarded : Bool) (s : State) : Action → State
  | .install h k l =>
    let ok := why (cert k) h l (s.known h) == .ok
    let admitted := installs guarded s h k l
    { s with
      running := if admitted then upd s.running h true else s.running,
      licence := if admitted then upd s.licence h (some (cert k).id) else s.licence,
      violated := s.violated || admitted != ok }
  | .revoke i => { s with revoked := upd s.revoked i true }
  | .deliver h =>
    if s.online then
      let killed := !guarded && holds s h s.revoked && s.running h
      { s with
        running := if killed then upd s.running h false else s.running,
        known := upd s.known h s.revoked,
        violated := s.violated || killed }
    else s
  | .forgeList h i =>
    if guarded then s
    else { s with
      known := upd s.known h (upd (s.known h) i true),
      violated := s.violated || !(s.revoked i || s.known h i) }
  | .lapse h =>
    let killed := !guarded && s.running h
    { s with
      running := if killed then upd s.running h false else s.running,
      member := upd s.member h false,
      violated := s.violated || killed }
  | .join h => { s with member := upd s.member h true }
  | .setOnline b => { s with online := b }
  | .command h =>
    let installed := s.running h
    let admitted := admits guarded s h
    let cut := holds s h (s.known h) && !s.member h && !s.online
    { s with
      cutServed := if admitted && cut then upd s.cutServed h true else s.cutServed,
      violated := s.violated || admitted != installed }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken, and every accepted revocation is the vendor's. -/
def Obligation (s : State) : Prop :=
  s.violated = false ∧ ∀ h i, s.known h i = true → s.revoked i = true

theorem step_preserves {s : State} (a : Action) (h : Obligation s) :
    Obligation (next true s a) := by
  obtain ⟨hv, hk⟩ := h
  cases a with
  | install h k l =>
    refine ⟨by simp [next, installs, hv], fun h' i' hi => ?_⟩
    simp only [next] at hi ⊢
    exact hk h' i' hi
  | revoke i =>
    refine ⟨by simp [next, hv], fun h' i' hi => ?_⟩
    simp only [next, upd] at hi ⊢
    have := hk h' i' hi
    split <;> simp_all
  | deliver h =>
    by_cases ho : s.online = true
    · refine ⟨by simp [next, ho, hv], fun h' i' hi => ?_⟩
      simp only [next, ho, ite_true, upd] at hi ⊢
      by_cases e : h' = h
      · simpa [e] using hi
      · simp only [e, ite_false] at hi
        exact hk h' i' hi
    · simp only [next, ho]
      exact ⟨hv, hk⟩
  | forgeList h i => simp only [next, ite_true]; exact ⟨hv, hk⟩
  | lapse h =>
    refine ⟨by simp [next, hv], fun h' i' hi => ?_⟩
    simp only [next] at hi ⊢
    exact hk h' i' hi
  | join h => exact ⟨hv, hk⟩
  | setOnline b => exact ⟨hv, hk⟩
  | command h =>
    refine ⟨by simp [next, admits, hv], fun h' i' hi => ?_⟩
    simp only [next] at hi ⊢
    exact hk h' i' hi

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => exact ⟨rfl, fun _ _ h => by simp [init] at h⟩
  | step a _ _ ih => exact step_preserves a ih

theorem upd_keeps {f : Home → Bool} {x a : Home} (hx : f x = true) : upd f a true x = true := by
  unfold upd; split <;> simp_all

/-- O1 for any guarded history: a running home is never stopped, by any action. -/
theorem running_stays {s : State} (a : Action) (h : Home) (hr : s.running h = true) :
    (next true s a).running h = true := by
  cases a with
  | install h' k l =>
    simp only [next, installs, ite_true]
    split
    · exact upd_keeps hr
    · exact hr
  | deliver h' =>
    simp only [next]
    split <;> simp_all
  | lapse h' => simp [next, hr]
  | _ => simp [next, hr]

/-- R1-R5: a guarded install is admitted exactly on a certificate `verify/4` accepts. -/
theorem installs_iff_verified (s : State) (h : Home) (k : CertName) (l : Nat) :
    installs true s h k l = true ↔ why (cert k) h l (s.known h) = .ok := by
  simp [installs]

/-- R7 and M1: whether a guarded install is admitted depends neither on the network nor on
membership (nor on anything but the certificate, the home, the line and its accepted list). -/
theorem installs_offline (s : State) (h : Home) (k : CertName) (l : Nat) (b : Bool)
    (m : Home → Bool) : installs true { s with online := b, member := m } h k l = installs true s h k l :=
  rfl

/-- R9 and M1: a guarded home admits a local command exactly when it is installed, whatever
its membership, the network, the vendor's revocations or the lists it accepted. -/
theorem admits_iff_installed (s : State) (h : Home) (b : Bool) (m : Home → Bool)
    (r : Id → Bool) (k : Home → Id → Bool) :
    admits true { s with online := b, member := m, revoked := r, known := k } h = s.running h :=
  rfl

namespace Instances

/-- Quint `obligationWitness` is violated: acme installs, its licence is revoked and the
list reaches it, its membership lapses, it goes offline, and it is still served. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.cutServed .acme = true :=
  ⟨_, .step (.command .acme) (.step (.setOnline false) (.step (.lapse .acme)
      (.step (.deliver .acme) (.step (.revoke .c1) (.step (.install .acme .acme_l1 1)
        .init rfl) rfl) rfl) rfl) rfl) rfl, by decide⟩

/-- The control phones home: online, it installs a forged certificate. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.install .beta .forged 1) .init rfl, by simp [Obligation, next, installs, init, why, cert, pinned]⟩

/-- The control's kill switch: a lapsed membership stops a running home. -/
theorem control_kill_switch : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.lapse .acme) (.step (.install .acme .acme_l1 1) .init rfl) rfl,
    by simp [Obligation, next, installs, init, why, cert, pinned, upd]⟩

/-- The control accepts a list the rogue key signed. -/
theorem control_forged_list : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.forgeList .acme .c1) .init rfl, by simp [Obligation, next, init, upd]⟩

end Instances

end BizKitLicenceCoreVerification
