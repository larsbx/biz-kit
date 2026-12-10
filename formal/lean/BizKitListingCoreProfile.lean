import Init

/-!
# listing_core.profile: the Lean twin of formal/quint/obligations/listing_core_profile.qnt

The same listing abstraction, verdict and obligation: a software listing is
admitted exactly when it is truthful (its release lock names the manifest it
ships at a full commit, its bundle matches its forms, it claims no more than
the verified stage and exactly the host's Proof Bank status, it carries a
custody receipt exactly when generated, and it is labelled unreviewed exactly
when generated and unreviewed).

`admits_iff_truthful` proves it for every listing, any stage numbers
included, so `reachable_obligation` holds for histories of any length.
`overclaim_refused`, `substitution_refused` and `unlabelled_refused` are S2
and P2 as the ADR states them. `Instances` proves the Quint witness
reachable (an unreviewed generated listing admitted because it says so) and
the control, which trusts the listing's claimed stage, broken.
`formal/link/lean/ListingCoreProfileAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitListingCoreProfile

inductive Lock | «match» | fingerprint | identity
  deriving DecidableEq, Repr

inductive Commit | full | short
  deriving DecidableEq, Repr

inductive Forms | extension | standalone | both
  deriving DecidableEq, Repr

inductive Bundle | none | exact | «partial»
  deriving DecidableEq, Repr

inductive PStatus | same | other
  deriving DecidableEq, Repr

/-- A listing, abstracted to the outcome of each check, with what the host verified. -/
structure Listing where
  lock : Lock
  commit : Commit
  forms : Forms
  bundle : Bundle
  claimed : Nat
  verified : Nat
  status : PStatus
  generated : Bool
  receipt : Bool
  reviewed : Bool
  unreviewed : Bool

inductive Verdict
  | refuseCommit | refuseIdentity | refuseFingerprint | refuseBundle | refuseOverclaim
  | refuseStatus | refuseReceipt | refuseLabel
  | admitUnreviewed | admitModest | admitExtension | admitStandalone | admitBoth
  deriving DecidableEq, Repr

def Verdict.admits : Verdict → Bool
  | .admitUnreviewed | .admitModest | .admitExtension | .admitStandalone | .admitBoth => true
  | _ => false

def bundleOk (f : Forms) (b : Bundle) : Bool :=
  if f = .extension then b = .none else b = .exact

def truthful (l : Listing) : Bool :=
  l.commit = .full && l.lock = .match && bundleOk l.forms l.bundle &&
    decide (l.claimed ≤ l.verified) && l.status = .same && l.receipt == l.generated &&
    l.unreviewed == (l.generated && !l.reviewed)

/-- Which admission: the label first, then a modest claim, then the forms. -/
def admission (l : Listing) : Verdict :=
  if l.unreviewed then .admitUnreviewed
  else if l.claimed < l.verified then .admitModest
  else match l.forms with
    | .extension => .admitExtension
    | .standalone => .admitStandalone
    | .both => .admitBoth

theorem admission_admits (l : Listing) : (admission l).admits = true := by
  unfold admission
  split
  · rfl
  · split
    · rfl
    · split <;> rfl

/-- `ListingCore.admit/3`: the first rule broken, or admission. The control
trusts the listing's claimed stage. -/
def verdict (guarded : Bool) (l : Listing) : Verdict :=
  if l.commit ≠ .full then .refuseCommit
  else if l.lock = .identity then .refuseIdentity
  else if l.lock = .fingerprint then .refuseFingerprint
  else if !bundleOk l.forms l.bundle then .refuseBundle
  else if guarded && decide (l.claimed > l.verified) then .refuseOverclaim
  else if l.status ≠ .same then .refuseStatus
  else if l.receipt != l.generated then .refuseReceipt
  else if l.unreviewed != (l.generated && !l.reviewed) then .refuseLabel
  else admission l

structure State where
  admitted : Nat
  refused : Nat
  honestGenerated : Bool
  violated : Bool

def init : State := { admitted := 0, refused := 0, honestGenerated := false, violated := false }

inductive Action
  | submit (l : Listing)

/-- Quint: `submit` is always enabled. -/
def enabled (_s : State) : Action → Bool
  | _ => true

def next (guarded : Bool) (s : State) : Action → State
  | .submit l =>
    let ok := (verdict guarded l).admits
    { admitted := if ok then s.admitted + 1 else s.admitted,
      refused := if ok then s.refused else s.refused + 1,
      honestGenerated := s.honestGenerated || (ok && l.generated && !l.reviewed),
      violated := s.violated || ok != truthful l }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: every admission truthful, every truthful listing admitted. -/
def Obligation (s : State) : Prop := s.violated = false

/-- The guarded verdict admits a listing exactly when it is truthful, for every listing. -/
theorem admits_iff_truthful (l : Listing) : (verdict true l).admits = truthful l := by
  obtain ⟨lock, commit, forms, bundle, c, v, status, g, r, rv, u⟩ := l
  by_cases hc : c ≤ v
  · have hn : ¬ c > v := by omega
    cases lock <;> cases commit <;> cases forms <;> cases bundle <;> cases status <;>
      cases g <;> cases r <;> cases rv <;> cases u <;>
      simp [verdict, truthful, bundleOk, hc, hn] <;> (try simp only [admission_admits]) <;>
      simp [Verdict.admits]
  · have hn : c > v := by omega
    cases lock <;> cases commit <;> cases forms <;> cases bundle <;> cases status <;>
      cases g <;> cases r <;> cases rv <;> cases u <;>
      simp [verdict, truthful, bundleOk, Verdict.admits, hc, hn]

theorem step_preserves {s : State} (a : Action) (h : Obligation s) :
    Obligation (next true s a) := by
  unfold Obligation at h ⊢
  cases a with
  | submit l => simp [next, h, admits_iff_truthful]

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => rfl
  | step a _ _ ih => exact step_preserves a ih

/-- L5, P2: a listing claiming more than the verified stage is never admitted. -/
theorem overclaim_refused (l : Listing) (h : l.claimed > l.verified) :
    (verdict true l).admits = false := by
  rw [admits_iff_truthful]; simp [truthful]; intros; omega

/-- L2, L3, S2: a release lock that does not name the shipped manifest is never admitted. -/
theorem substitution_refused (l : Listing) (h : l.lock ≠ .match) :
    (verdict true l).admits = false := by
  rw [admits_iff_truthful]; simp [truthful, h]

/-- L8, P2: a generated, unreviewed listing that does not say so is never admitted. -/
theorem unlabelled_refused (l : Listing) (hg : l.generated = true) (hr : l.reviewed = false)
    (hu : l.unreviewed = false) : (verdict true l).admits = false := by
  rw [admits_iff_truthful]; simp [truthful, hg, hr, hu]

namespace Instances

def honest : Listing :=
  { lock := .«match», commit := .full, forms := .extension, bundle := .none, claimed := 6,
    verified := 6, status := .same, generated := true, receipt := true, reviewed := false,
    unreviewed := true }

def overclaim : Listing :=
  { honest with
    generated := false
    receipt := false
    unreviewed := false
    verified := 4 }

/-- Quint `obligationWitness` is violated: a generated, unreviewed listing that says so is admitted. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.honestGenerated = true :=
  ⟨_, .step (.submit honest) .init rfl, by decide⟩

/-- The control trusts the claimed stage: it admits an over-claim. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.submit overclaim) .init rfl, by unfold Obligation; decide⟩

end Instances

end BizKitListingCoreProfile
