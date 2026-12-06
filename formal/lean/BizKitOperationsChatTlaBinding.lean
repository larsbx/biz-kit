import BizKitOperationsChatTlaParts3
import BizKitOperationsChatTlaSemantics

/-! Bind the parser result, exact configuration and extensional semantics. -/
namespace BizKitOperationsChatTlaBinding
open BizKitOperationsChatTlaModel BizKitOperationsChatSourceText BizKitTlaRestrictedParser
open BizKitOperationsChatTlaParts1 BizKitOperationsChatTlaParts2 BizKitOperationsChatTlaParts3

-- Compose definition proofs without reducing the entire source again.
inductive PartsCert : List (List String) → List Definition → Prop
  | nil : PartsCert [] []
  | cons {rows rest d ds} (h : parseSingleText rows = .ok d)
      (tail : PartsCert rest ds) : PartsCert (rows :: rest) (d :: ds)

theorem PartsCert.sound {rows ds} (h : PartsCert rows ds) :
    rows.mapM parseSingleText = .ok ds := by
  induction h with
  | nil => rfl
  | cons head _ ih =>
    simp only [List.mapM_cons, head, bind, Except.bind, ih, pure, Except.pure]

def expectedParts : List Definition :=
  [expectedDefinitions[3], expectedDefinitions[4], expectedDefinitions[5], expectedDefinitions[6], expectedDefinitions[7], expectedDefinitions[8], expectedDefinitions[9], expectedDefinitions[10], expectedDefinitions[11], expectedDefinitions[12], expectedDefinitions[13], expectedDefinitions[14], expectedDefinitions[15], expectedDefinitions[16], expectedDefinitions[17], expectedDefinitions[18], expectedDefinitions[19], expectedDefinitions[20]]

theorem parts_receipt : PartsCert source.definitions expectedParts :=
  .cons part1_cert <|
  .cons part2_cert <|
  .cons part3_cert <|
  .cons part4_cert <|
  .cons part5_cert <|
  .cons part6_cert <|
  .cons part7_cert <|
  .cons part8_cert <|
  .cons part9_cert <|
  .cons part10_cert <|
  .cons part11_cert <|
  .cons part12_cert <|
  .cons part13_cert <|
  .cons part14_cert <|
  .cons part15_cert <|
  .cons part16_cert <|
  .cons part17_cert <|
  .cons part18_cert <|
  .nil

theorem definitions_cert :
    source.definitions.mapM parseSingleText = .ok (expectedDefinitions.drop 3) := by
  have h := parts_receipt.sound
  exact h

theorem parse_of_parts (input : ModuleInput) (hs ds : List Definition)
    (hh : parseHeaderText input.header = .ok hs)
    (hd : input.definitions.mapM parseSingleText = .ok ds)
    (hf : parseFooterText input.footer = .ok ())
    (distinct : (((hs ++ ds).map Definition.name).eraseDups.length == (hs ++ ds).length) = true) :
    parseModule input = .ok (hs ++ ds) := by
  unfold parseModule
  simp only [hh, hd, hf, bind, Except.bind, pure, Except.pure, need, distinct, ite_true]

theorem expected_names_distinct :
    ((expectedDefinitions.map Definition.name).eraseDups.length == expectedDefinitions.length) = true := by
  decide +kernel

theorem source_parse_certificate :
    parseModule source = .ok expectedDefinitions := by
  have hh : parseHeaderText source.header = .ok (expectedDefinitions.take 3) := header_cert
  have hf : parseFooterText source.footer = .ok () := footer_cert
  have nd : ((((expectedDefinitions.take 3) ++ expectedDefinitions.drop 3).map Definition.name).eraseDups.length ==
      (expectedDefinitions.take 3 ++ expectedDefinitions.drop 3).length) = true := by
    rw [List.take_append_drop]
    exact expected_names_distinct
  have h := parse_of_parts source _ _ hh definitions_cert hf nd
  rwa [List.take_append_drop] at h

theorem accepted_complete (input : ModuleInput)
    (h : parseModule input = .ok expectedDefinitions) : accepted input = true := by
  unfold accepted
  rw [h]
  simp only [decide_true]

theorem exact_source_accepted : accepted source = true :=
  accepted_complete source source_parse_certificate

set_option maxRecDepth 32768 in
theorem exact_fair_config : configAccepted BizKitOperationsChatSourceText.fairConfig true = true := by decide +kernel

set_option maxRecDepth 32768 in
theorem exact_unfair_config : configAccepted BizKitOperationsChatSourceText.unfairConfig false = true := by decide +kernel

theorem fair_config_certificate :
    parseConfig BizKitOperationsChatSourceText.fairConfig = .ok expectedFairConfig :=
  configAccepted_sound _ true exact_fair_config

theorem unfair_config_certificate :
    parseConfig BizKitOperationsChatSourceText.unfairConfig = .ok expectedUnfairConfig :=
  configAccepted_sound _ false exact_unfair_config

end BizKitOperationsChatTlaBinding
