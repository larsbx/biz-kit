import BizKitOperationsChatTlaParts1

/-! Kernel-checked definition certificates; split to bound reduction memory. -/
namespace BizKitOperationsChatTlaParts2
open BizKitOperationsChatTlaModel BizKitOperationsChatSourceText BizKitTlaRestrictedParser
open BizKitOperationsChatTlaParts1

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part7_cert : parseSingleText part7 = .ok expectedDefinitions[9] := by
  rw [parseSingleText, part7_lex]
  change parseSingle part7Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part8_cert : parseSingleText part8 = .ok expectedDefinitions[10] := by
  rw [parseSingleText, part8_lex]
  change parseSingle part8Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part9_cert : parseSingleText part9 = .ok expectedDefinitions[11] := by
  rw [parseSingleText, part9_lex]
  change parseSingle part9Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part10_cert : parseSingleText part10 = .ok expectedDefinitions[12] := by
  rw [parseSingleText, part10_lex]
  change parseSingle part10Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part11_cert : parseSingleText part11 = .ok expectedDefinitions[13] := by
  rw [parseSingleText, part11_lex]
  change parseSingle part11Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part12_cert : parseSingleText part12 = .ok expectedDefinitions[14] := by
  rw [parseSingleText, part12_lex]
  change parseSingle part12Tokens = _
  apply resultMatches_sound
  decide +kernel

end BizKitOperationsChatTlaParts2
