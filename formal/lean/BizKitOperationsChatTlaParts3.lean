import BizKitOperationsChatTlaParts2

/-! Kernel-checked definition certificates; split to bound reduction memory. -/
namespace BizKitOperationsChatTlaParts3
open BizKitOperationsChatTlaModel BizKitOperationsChatSourceText BizKitTlaRestrictedParser
open BizKitOperationsChatTlaParts1

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part13_cert : parseSingleText part13 = .ok expectedDefinitions[15] := by
  rw [parseSingleText, part13_lex]
  change parseSingle part13Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part14_cert : parseSingleText part14 = .ok expectedDefinitions[16] := by
  rw [parseSingleText, part14_lex]
  change parseSingle part14Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part15_cert : parseSingleText part15 = .ok expectedDefinitions[17] := by
  rw [parseSingleText, part15_lex]
  change parseSingle part15Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part16_cert : parseSingleText part16 = .ok expectedDefinitions[18] := by
  rw [parseSingleText, part16_lex]
  change parseSingle part16Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part17_cert : parseSingleText part17 = .ok expectedDefinitions[19] := by
  rw [parseSingleText, part17_lex]
  change parseSingle part17Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part18_cert : parseSingleText part18 = .ok expectedDefinitions[20] := by
  rw [parseSingleText, part18_lex]
  change parseSingle part18Tokens = _
  apply resultMatches_sound
  decide +kernel

theorem footer_cert : parseFooterText part19 = .ok () := by
  unfold parseFooterText
  rw [part19_lex]
  rfl

end BizKitOperationsChatTlaParts3
