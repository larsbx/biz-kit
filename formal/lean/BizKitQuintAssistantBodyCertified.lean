import BizKitQuintAssistantBodyReceipts
import BizKitQuintAssistantBodySemantics

/-! Source-bound public receipt. The executable checker is proof-producing:
    a successful bind requires equality of the entire extracted typed term.
    No caller can supply a different interpreter or action body under a
    boundary-only certificate. -/
namespace BizKitQuintAssistantBodyCertified
open BizKitQuintAssistantBodyAST
open BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBodyBinding
open BizKitQuintAssistantBodyReceipts
open BizKitQuintAssistantBodySemantics
open BizKitAssistantEffects
open BizKitAssistantEffectsCorrespondence (QState sourceInit sourceGuard sourceNext sourceLabel twin)
open BizKitRestrictedSemantics (System Certificate Reachable)
open BizKitQuintAssistantBoundary (Input selectedSystem selected_certificate)

def accepted (i : Input) : Bool := agreesWith (extractChecked i) program
def acceptedRows (rows : List String) : Bool := agreesWith (extractRows rows) program

structure CertifiedBody (i : Input) : Type where
  parsed : extractChecked i = .ok program

def bindCertificate (i : Input) : Option (CertifiedBody i) :=
  if h : accepted i = true then some ⟨(agreesWith_iff _ _).mp h⟩ else none

theorem accepted_iff (i : Input) : accepted i = true ↔ extractChecked i = .ok program :=
  agreesWith_iff _ _

def pinned : CertifiedBody BizKitQuintAssistantSourceText.input := ⟨pinned_extracted⟩

theorem pinned_accepted : accepted BizKitQuintAssistantSourceText.input = true :=
  (accepted_iff _).mpr pinned.parsed

theorem pinned_bound : bindCertificate BizKitQuintAssistantSourceText.input = some pinned := by
  simp [bindCertificate, pinned_accepted]

theorem unique_program {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) : p = program := by
  rw [c.parsed] at h
  exact (Except.ok.inj h).symm

theorem refused_substitution {i : Input} {p : Program}
    (h : extractChecked i = .ok p) (different : p ≠ program) : ¬ Nonempty (CertifiedBody i) := by
  rintro ⟨c⟩
  exact different (unique_program c h)

theorem certified_helpers {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) :
    p.helpers = ⟨BizKitAssistantEffectsCorrespondence.acl,
      BizKitAssistantEffectsCorrespondence.inWorkspace, BizKitAssistantEffectsCorrespondence.taskHome⟩ := by
  rw [unique_program c h]
  exact helpers_eq

theorem certified_assignment {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (s : QState) (a : Action) (f : Field) :
    f.get (p.runAction g (embed s) a).2 =
      f.get (embed ⟨sourceNext g s.data a, sourceLabel s.data a⟩) := by
  rw [unique_program c h]
  exact assignment_eq g s a f

/-- Event/label preservation on the exact extracted program, before the
    label-erasing projection of the reviewed model. -/
theorem certified_action {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (s : QState) (z : ZState) (a : Action) :
    p.runAction g (embed s) a = (true,z) ↔
      sourceGuard s.data a = true ∧ z = embed ⟨sourceNext g s.data a, sourceLabel s.data a⟩ := by
  rw [unique_program c h]
  exact action_holds g s z a

theorem certified_initial {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (s : QState) :
    (bodySystem p g).initial (embed s) ↔ (selectedSystem g).initial s := by
  rw [unique_program c h]
  exact labelled_initial_iff g s

theorem certified_step {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (s t : QState) :
    (bodySystem p g).step (embed s) (embed t) ↔ (selectedSystem g).step s t := by
  rw [unique_program c h]
  exact labelled_step_iff g s t

/-- Full integer relation: every enabled step from an admitted valuation
    stays in the nonnegative image, and every reviewed step lifts back. -/
theorem certified_int_step {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (s t : ZState) (hs : Nonnegative s) :
    (bodySystem p g).step s t ↔ Nonnegative t ∧ (selectedSystem g).step (decode s) (decode t) := by
  rw [unique_program c h]
  constructor
  · intro step
    have ht := step_nonnegative g hs step
    refine ⟨ht, (labelled_step_iff g (decode s) (decode t)).mp ?_⟩
    rwa [embed_decode s hs, embed_decode t ht]
  · rintro ⟨ht,step⟩
    have e := (labelled_step_iff g (decode s) (decode t)).mpr step
    rwa [embed_decode s hs, embed_decode t ht] at e

theorem certified_reachable {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) (z : ZState) :
    Reachable (bodySystem p g) z ↔ ∃ s, Reachable (selectedSystem g) s ∧ z = embed s := by
  rw [unique_program c h]
  exact reachable_image g z

theorem certified_nonnegative {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) {z : ZState}
    (r : Reachable (bodySystem p g) z) : Nonnegative z := by
  rw [unique_program c h] at r
  exact reachable_nonnegative g r

/-- Re-use the existing I6 simulation interface rather than changing its
    meaning or replacing the model/link registry. Its domain is the proven
    nonnegative image; the integer relation above justifies that restriction. -/
def natPullback (p : Program) (g : Bool) : System QState :=
  ⟨fun s => (bodySystem p g).initial (embed s), fun s t => (bodySystem p g).step (embed s) (embed t)⟩

theorem certified_twin {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) (g : Bool) :
    Certificate (natPullback p g) (twin g) QState.data := by
  let old := selected_certificate g
  constructor
  · intro s hs
    exact old.initial_forward s ((certified_initial c h g s).mp hs)
  · intro t ht
    obtain ⟨s,hs,he⟩ := old.initial_lift t ht
    exact ⟨s,(certified_initial c h g s).mpr hs,he⟩
  · intro s t hs
    exact old.step_forward s t ((certified_step c h g s t).mp hs)
  · intro s t ht
    obtain ⟨u,hu,he⟩ := old.step_lift s t ht
    exact ⟨u,(certified_step c h g s u).mpr hu,he⟩

theorem certified_safety {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) {z : ZState}
    (r : Reachable (bodySystem p true) z) : intObligation z := by
  rw [unique_program c h] at r
  exact body_safe r

theorem certified_witness {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) :
    ∃ z, Reachable (bodySystem p true) z ∧ ¬ intWitness z := by
  rw [unique_program c h]
  exact body_witness

theorem certified_control {i : Input} (c : CertifiedBody i) {p : Program}
    (h : extractChecked i = .ok p) :
    ∃ z, Reachable (bodySystem p false) z ∧ ¬ intObligation z := by
  rw [unique_program c h]
  exact body_control

end BizKitQuintAssistantBodyCertified
