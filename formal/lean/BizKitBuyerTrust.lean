import BizKitPackageCoreStandalone

/-!
Additional preconditions on the existing guarded K2–K7 machine.
Numbers denote identities or UTC day numbers. Equality of identifiers,
correct decoding, signature checks, private retained inputs and the
correspondence of the JS checks to these facts are external assumptions.
The vendor's membership statement has no cooperative decision power.
-/
namespace BizKitBuyerTrust
open BizKitPackageCoreStandalone

structure Purchase where
  verifier : Nat
  archive : Nat
  vendor : Nat
  actor : Nat
  key : Nat
  order : Nat
  observed : Nat
  buyer : Buyer
  product : Product

structure Evidence where
  code : Nat
  archive : Nat
  issuer : Nat
  certifiedActor : Nat
  certifiedKey : Nat
  certificateOK : Bool
  oneKey : Bool
  receiptKey : Nat
  licenceKey : Nat
  receiptActor : Nat
  licenceActor : Nat
  receiptOrder : Nat
  licenceOrder : Nat
  certDay : Nat
  paid : Nat
  grace : Nat
  sale : Nat
  licenceDay : Nat
  retainedReceipt : Bool
  safeNames : Bool
  lock : Lock
  components : Components
  entitlement : Ent
  licence : Lic

/-- Only authenticated bytes can be handed to the interpreter. -/
def loadCode (p : Purchase) (e : Evidence) : Option Nat :=
  if e.code = p.verifier then some e.code else none

def check (p : Purchase) (e : Evidence) : Bool :=
  loadCode p e == some p.verifier && e.archive == p.archive &&
  e.certificateOK && e.issuer == p.vendor && e.certifiedActor == p.actor &&
  e.certifiedKey == p.key && e.oneKey && e.receiptKey == e.certifiedKey &&
  e.licenceKey == e.receiptKey && e.receiptActor == p.actor &&
  e.licenceActor == e.receiptActor && e.receiptOrder == p.order &&
  e.licenceOrder == e.receiptOrder && e.licenceDay == e.sale &&
  decide (e.certDay ≤ p.observed) && decide (e.sale ≤ p.observed) &&
  decide (e.sale < e.paid + e.grace) && e.retainedReceipt && e.safeNames &&
  genuine e.lock e.components e.entitlement e.licence

structure Home where
  core : State
  cooperative : Nat

def action (p : Purchase) (e : Evidence) : Action :=
  .install p.buyer p.product e.lock e.components e.entitlement e.licence

def applyInstall (s : Home) (p : Purchase) (e : Evidence) : Home :=
  if check p e then {s with core := next true s.core (action p e)} else s

theorem substituted_code (p : Purchase) (e : Evidence) (h : e.code ≠ p.verifier) :
    loadCode p e = none ∧ check p e = false := by
  simp [loadCode, check, h]

theorem provenance (p : Purchase) (e : Evidence) (h : check p e = true) :
    e.code = p.verifier ∧ e.archive = p.archive ∧ e.issuer = p.vendor ∧
    e.certifiedActor = p.actor ∧ e.certifiedKey = p.key ∧
    e.receiptKey = p.key ∧ e.licenceKey = p.key ∧
    e.licenceActor = p.actor ∧ e.licenceOrder = p.order ∧
    e.licenceDay = e.sale ∧ e.sale ≤ p.observed ∧ e.sale < e.paid + e.grace ∧
    genuine e.lock e.components e.entitlement e.licence = true := by
  have hc : e.code = p.verifier := by
    by_cases eq : e.code = p.verifier
    · exact eq
    · rw [(substituted_code p e eq).2] at h
      contradiction
  simp only [check, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
  grind

theorem refused_stutters (s : Home) (p : Purchase) (e : Evidence)
    (h : check p e = false) : applyInstall s p e = s := by
  simp [applyInstall, h]

theorem substituted_key (s : Home) (p : Purchase) (e : Evidence)
    (bad : e.receiptKey ≠ p.key ∨ e.licenceKey ≠ p.key) : applyInstall s p e = s := by
  cases h : check p e with
  | false => exact refused_stutters s p e h
  | true =>
    obtain ⟨_, _, _, _, _, hr, hl, _⟩ := provenance p e h
    exact False.elim (bad.elim (fun ne => ne hr) (fun ne => ne hl))

theorem cooperative_frame (s : Home) (p : Purchase) (e : Evidence) :
    (applyInstall s p e).cooperative = s.cooperative := by
  unfold applyInstall
  split <;> rfl

/-- The original model requires that an own receipt/licence came from a sale.
    A signature by itself is not proof of that premise. -/
theorem preserves_K (s : Home) (p : Purchase) (e : Evidence)
    (prior : Obligation s.core) (sale : enabled s.core (action p e) = true) :
    Obligation (applyInstall s p e).core := by
  unfold applyInstall
  split
  · exact step_preserves _ sale prior
  · exact prior

/-- The same evidence installs from ANY current guarded state, including
    after lapse. The model's sale premise above is needed for safety. -/
theorem replay_runs (s : Home) (p : Purchase) (e : Evidence) (h : check p e = true) :
    permitted true (applyInstall s p e).core p.buyer p.product .run = true ∧
    permitted true (applyInstall s p e).core p.buyer p.product .build = false := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, hg⟩ := provenance p e h
  simp [applyInstall, h, action, next, hg, permitted, set2]

theorem never_removed (s : State) (b : Buyer) (p : Product)
    (h : s.installed b p = true) (xs : List Action) :
    (xs.foldl (next true) s).installed b p = true := by
  induction xs generalizing s with
  | nil => exact h
  | cons a xs ih => exact ih _ (installed_stays a b p h)

namespace Controls

def kept : Purchase := ⟨7, 8, 9, 10, 11, 12, 35, .b1, .p1⟩

def good : Evidence where
  code := 7
  archive := 8
  issuer := 9
  certifiedActor := 10
  certifiedKey := 11
  certificateOK := true
  oneKey := true
  receiptKey := 11
  licenceKey := 11
  receiptActor := 10
  licenceActor := 10
  receiptOrder := 12
  licenceOrder := 12
  certDay := 1
  paid := 30
  grace := 2
  sale := 31
  licenceDay := 31
  retainedReceipt := true
  safeNames := true
  lock := .«match»
  components := .genuine
  entitlement := .own
  licence := .own

def sold := next true (next true init (.build .p1 .exact)) (.sell .b1 .p1)
def lapsed : Home := ⟨next true sold .lapse, 99⟩

theorem witness :
    enabled lapsed.core (action kept good) = true ∧ check kept good = true ∧
    lapsed.core.active = false ∧
    (applyInstall lapsed kept good).core.installed .b1 .p1 = true := by decide

/-- Even a consistent replacement with the same actor and a genuine-looking
    package fails against the retained purchase. -/
theorem controls :
    check kept { good with code := 13 } = false ∧
    check kept { good with archive := 13 } = false ∧
    check kept { good with issuer := 13 } = false ∧
    check kept { good with certifiedKey := 13, receiptKey := 13, licenceKey := 13 } = false ∧
    check kept { good with licenceKey := 13 } = false ∧
    check kept { good with sale := 32, licenceDay := 32 } = false := by decide
end Controls

end BizKitBuyerTrust
