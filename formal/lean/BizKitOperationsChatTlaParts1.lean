import BizKitOperationsChatTlaModel
import BizKitOperationsChatSourceText

/-! Kernel-checked definition certificates; split to bound reduction memory. -/
namespace BizKitOperationsChatTlaParts1
open BizKitOperationsChatTlaModel BizKitOperationsChatSourceText BizKitTlaRestrictedParser

def resultMatches [DecidableEq α] (r : Result α) (a : α) : Bool :=
  match r with
  | .ok x => decide (x = a)
  | .error _ => false

theorem resultMatches_sound [DecidableEq α] (r : Result α) (a : α)
    (h : resultMatches r a = true) : r = .ok a := by
  cases r with
  | error _ => contradiction
  | ok x =>
    have hx : x = a := of_decide_eq_true h
    rw [hx]


theorem header_cert : parseHeaderText part0 = .ok (expectedDefinitions.take 3) := by
  rw [parseHeaderText, part0_lex]
  change parseHeader part0Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part1_cert : parseSingleText part1 = .ok expectedDefinitions[3] := by
  rw [parseSingleText, part1_lex]
  change parseSingle part1Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part2_cert : parseSingleText part2 = .ok expectedDefinitions[4] := by
  rw [parseSingleText, part2_lex]
  change parseSingle part2Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part3_cert : parseSingleText part3 = .ok expectedDefinitions[5] := by
  rw [parseSingleText, part3_lex]
  change parseSingle part3Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part4_cert : parseSingleText part4 = .ok expectedDefinitions[6] := by
  rw [parseSingleText, part4_lex]
  change parseSingle part4Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part5_cert : parseSingleText part5 = .ok expectedDefinitions[7] := by
  rw [parseSingleText, part5_lex]
  change parseSingle part5Tokens = _
  apply resultMatches_sound
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem part6_cert : parseSingleText part6 = .ok expectedDefinitions[8] := by
  rw [parseSingleText, part6_lex]
  change parseSingle part6Tokens = _
  apply resultMatches_sound
  decide +kernel

end BizKitOperationsChatTlaParts1
