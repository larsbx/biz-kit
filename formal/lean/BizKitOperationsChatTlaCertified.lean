import BizKitOperationsChatTlaBinding

/-! A proof-carrying gate from actual parsed module/configuration inputs to
    the certified typed model. Accepted source and config are not merely
    metadata alongside an unrelated theorem. -/
namespace BizKitOperationsChatTlaCertified
open BizKitTlaRestrictedParser BizKitOperationsChatSourceText
open BizKitOperationsChatTlaModel BizKitOperationsChatTlaBinding
open BizKitOperationsChatTlaSemantics
open BizKitOperationsChat BizKitRestrictedSemantics

structure CertifiedInput (input : ModuleInput) (cfg : String) where
  fair : Bool
  moduleParse : parseModule input = .ok expectedDefinitions
  configParse : parseConfig cfg = .ok (if fair then expectedFairConfig else expectedUnfairConfig)

def bindInput (input : ModuleInput) (cfg : String) : Result (CertifiedInput input cfg) :=
  if hm : accepted input = true then
    if hf : configAccepted cfg true = true then
      .ok ⟨true,accepted_sound input hm,configAccepted_sound cfg true hf⟩
    else if hu : configAccepted cfg false = true then
      .ok ⟨false,accepted_sound input hm,configAccepted_sound cfg false hu⟩
    else .error "configuration not certified"
  else .error "module not certified"

def CertifiedInput.config {m cfg} (i : CertifiedInput m cfg) : Config :=
  if i.fair then expectedFairConfig else expectedUnfairConfig

def CertifiedInput.bugs {m cfg} (i : CertifiedInput m cfg) : Bugs :=
  ⟨i.config.lookup,i.config.earlyReturn⟩

def CertifiedInput.specification {m cfg} (i : CertifiedInput m cfg) (σ : Behavior (State Bool)) : Prop :=
  parsedSpec (if i.fair then fairSpec else unfairSpec) i.bugs σ

def CertifiedInput.property {m cfg} (i : CertifiedInput m cfg) (σ : Behavior (State Bool)) : Prop :=
  parsedReturns i.bugs σ

-- A concrete carrier for exactly the two distinct configured place names.
-- The abstract semantic results above quantify over every P; the config
-- connection uses this explicit bijection, not an arbitrary domain.
def placeName (p : Bool) : String := if p then "work" else "overdue"

theorem place_names_injective (p q : Bool) : placeName p = placeName q → p = q := by
  cases p <;> cases q <;> decide

theorem places_disjoint (p : Bool) :
    placeName p ≠ "none" ∧ placeName p ≠ "tile" ∧ placeName p ≠ "detached" := by
  cases p <;> decide

theorem configured_places {m cfg} (i : CertifiedInput m cfg) :
    i.config.places = [false,true].map placeName := by
  cases h : i.fair <;> simp [CertifiedInput.config, h, expectedFairConfig, expectedUnfairConfig, placeName]

theorem configured_fixed {m cfg} (i : CertifiedInput m cfg) : i.bugs = fixed := by
  cases h : i.fair <;> simp [CertifiedInput.bugs, CertifiedInput.config, h,
    expectedFairConfig, expectedUnfairConfig, fixed]

theorem configured_returns_property {m cfg} (i : CertifiedInput m cfg) :
    i.config.property = "Returns" := by
  cases h : i.fair <;> simp [CertifiedInput.config,h,expectedFairConfig,expectedUnfairConfig]

theorem checked_fair_returns {m cfg} (i : CertifiedInput m cfg) (hf : i.fair = true)
    (σ : Behavior (State Bool)) (hs : i.specification σ) : i.property σ := by
  unfold CertifiedInput.specification at hs
  rw [hf,configured_fixed] at hs
  unfold CertifiedInput.property
  rw [configured_fixed]
  exact parsed_spec_returns σ hs

def fairInput : CertifiedInput source fairConfig :=
  ⟨true,source_parse_certificate,fair_config_certificate⟩

def unfairInput : CertifiedInput source unfairConfig :=
  ⟨false,source_parse_certificate,unfair_config_certificate⟩

-- The constructive gate is complete for the two exact pinned inputs.
-- Prove this with abstract input lemmas, avoiding re-normalizing the
-- entire module's parser computation during elaboration.
theorem bindInput_fair (m : ModuleInput) (cfg : String)
    (hm : accepted m = true) (hf : configAccepted cfg true = true) :
    bindInput m cfg = .ok ⟨true,accepted_sound m hm,configAccepted_sound cfg true hf⟩ := by
  unfold bindInput
  rw [dite_eq_left hm,dite_eq_left hf]

theorem bindInput_unfair (m : ModuleInput) (cfg : String)
    (hm : accepted m = true) (hf : configAccepted cfg true ≠ true)
    (hu : configAccepted cfg false = true) :
    bindInput m cfg = .ok ⟨false,accepted_sound m hm,configAccepted_sound cfg false hu⟩ := by
  unfold bindInput
  rw [dite_eq_left hm,dite_eq_right hf,dite_eq_left hu]

theorem config_not_fair (cfg : String) (hu : parseConfig cfg = .ok expectedUnfairConfig) :
    configAccepted cfg true ≠ true := by
  unfold configAccepted
  rw [hu]
  decide +kernel

theorem bound_pinned_fair : bindInput source fairConfig = .ok fairInput :=
  bindInput_fair source fairConfig exact_source_accepted exact_fair_config

theorem bound_pinned_unfair : bindInput source unfairConfig = .ok unfairInput :=
  bindInput_unfair source unfairConfig exact_source_accepted
    (config_not_fair unfairConfig unfair_config_certificate) exact_unfair_config

theorem config_binding {m cfg} (i : CertifiedInput m cfg) :
    parseConfig cfg = .ok i.config := i.configParse

theorem pinned_fair_returns (σ : Behavior (State Bool)) (h : fairInput.specification σ) :
    fairInput.property σ :=
  checked_fair_returns fairInput rfl σ h

theorem pinned_unfair_counterexample :
    unfairInput.specification BizKitOperationsChatReturns.Controls.unfair ∧
      ¬ unfairInput.property BizKitOperationsChatReturns.Controls.unfair := by
  exact unfair_counterexample

theorem pinned_fair_healthy_stutter :
    fairInput.specification (fun _ => (BizKitOperationsChatCorrespondence.sourceInit : State Bool)) :=
  healthy_stutter

theorem pinned_fair_safety (σ : Behavior (State Bool)) (h : fairInput.specification σ) (n : Nat) :
    stateFormula typeOK (σ n) ∧ stateFormula chatAttached (σ n) ∧
      stateFormula chatWhereAsked (σ n) ∧ stateFormula noOrphanSlot (σ n) :=
  parsed_safety σ h.1 n

theorem parsed_twin_certificate {P : Type} [DecidableEq P] (b : Bugs) :
    Certificate (parsedSystem (P := P) b) (BizKitOperationsChatCorrespondence.twin b) id := by
  rw [system_eq]
  exact BizKitOperationsChatCorrespondence.certificate b

end BizKitOperationsChatTlaCertified
