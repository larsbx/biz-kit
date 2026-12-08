import BizKitQuintAssistantBodyExtract
import BizKitQuintAssistantSourceText

/-! Untrusted token witnesses for small kernel conversion receipts. Each
    is compared with the lexer on the exact source chunk from #502;
    the typed parser still consumes every token of each declaration. -/
namespace BizKitQuintAssistantBodyTokens
open BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBoundary (lexRows R)
open BizKitQuintAssistantSourceText

def get : DeclSource := inputDecl input
set_option maxRecDepth 4096
set_option maxHeartbeats 2000000

def tokens5 : List String := [
  "pure", "def", "reads", "(", "who", ":", "str", ",", "w", ":", "str", ")",
  ":", "bool", "=", "(", "who", "==", "\"p\"", "and", "w", "==", "\"w1\"", ")",
  "or", "(", "who", "==", "\"q\"", "and", "w", "==", "\"w2\"", ")"
]
theorem tokens5_checked : get 5 = .ok tokens5 := by
  change lexRows part6 = .ok tokens5
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens6 : List String := [
  "pure", "def", "tasksIn", "(", "w", ":", "str", ")", ":", "Set", "[", "str",
  "]", "=", "if", "(", "w", "==", "\"w1\"", ")", "Set", "(", "\"t1\"", ")",
  "else", "Set", "(", "\"t2\"", ")"
]
theorem tokens6_checked : get 6 = .ok tokens6 := by
  change lexRows part7 = .ok tokens6
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens7 : List String := [
  "pure", "def", "home", "(", "t", ":", "str", ")", ":", "str", "=", "if",
  "(", "t", "==", "\"t1\"", ")", "\"w1\"", "else", "\"w2\""
]
theorem tokens7_checked : get 7 = .ok tokens7 := by
  change lexRows part8 = .ok tokens7
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens8 : List String := stateDecls[0]!
theorem tokens8_checked : get 8 = .ok tokens8 := by
  change lexRows part9 = .ok tokens8
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens9 : List String := stateDecls[1]!
theorem tokens9_checked : get 9 = .ok tokens9 := by
  change lexRows part10 = .ok tokens9
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens10 : List String := stateDecls[2]!
theorem tokens10_checked : get 10 = .ok tokens10 := by
  change lexRows part11 = .ok tokens10
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens11 : List String := stateDecls[3]!
theorem tokens11_checked : get 11 = .ok tokens11 := by
  change lexRows part12 = .ok tokens11
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens12 : List String := stateDecls[4]!
theorem tokens12_checked : get 12 = .ok tokens12 := by
  change lexRows part13 = .ok tokens12
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens13 : List String := stateDecls[5]!
theorem tokens13_checked : get 13 = .ok tokens13 := by
  change lexRows part14 = .ok tokens13
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens14 : List String := stateDecls[6]!
theorem tokens14_checked : get 14 = .ok tokens14 := by
  change lexRows part15 = .ok tokens14
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens15 : List String := stateDecls[7]!
theorem tokens15_checked : get 15 = .ok tokens15 := by
  change lexRows part16 = .ok tokens15
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens16 : List String := stateDecls[8]!
theorem tokens16_checked : get 16 = .ok tokens16 := by
  change lexRows part17 = .ok tokens16
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens17 : List String := stateDecls[9]!
theorem tokens17_checked : get 17 = .ok tokens17 := by
  change lexRows part18 = .ok tokens17
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens18 : List String := stateDecls[10]!
theorem tokens18_checked : get 18 = .ok tokens18 := by
  change lexRows part19 = .ok tokens18
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens19 : List String := [
  "action", "init", "=", "all", "{", "live", "'", "=", "People", ".", "mapBy", "(",
  "_", "=>", "true", ")", ",", "answer", "'", "=", "{", "active", ":", "false",
  ",", "who", ":", "\"p\"", ",", "sel", ":", "\"w1\"", ",", "seen", ":", "Set",
  "(", ")", ",", "rounds", ":", "0", "}", ",", "shown", "'", "=", "Set",
  "(", ")", ",", "prefilled", "'", "=", "Set", "(", ")", ",", "appended", "'",
  "=", "0", ",", "leaked", "'", "=", "false", ",", "unverified", "'", "=", "false",
  ",", "stale", "'", "=", "false", ",", "unsigned", "'", "=", "false", ",", "refused",
  "'", "=", "false", ",", "label", "'", "=", "\"init\"", ",", "}"
]
theorem tokens19_checked : get 19 = .ok tokens19 := by
  change lexRows part20 = .ok tokens19
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens20 : List String := [
  "action", "ask", "(", "who", ":", "str", ",", "sel", ":", "str", ")", ":",
  "bool", "=", "all", "{", "not", "(", "answer", ".", "active", ")", ",", "live",
  ".", "get", "(", "who", ")", ",", "answer", "'", "=", "{", "active", ":",
  "true", ",", "who", ":", "who", ",", "sel", ":", "sel", ",", "seen", ":",
  "Set", "(", ")", ",", "rounds", ":", "0", "}", ",", "label", "'", "=",
  "if", "(", "reads", "(", "who", ",", "sel", ")", ")", "\"ask\"", "else", "\"ask_unreadable\"",
  ",", "live", "'", "=", "live", ",", "shown", "'", "=", "shown", ",", "prefilled",
  "'", "=", "prefilled", ",", "appended", "'", "=", "appended", ",", "leaked", "'", "=",
  "leaked", ",", "unverified", "'", "=", "unverified", ",", "stale", "'", "=", "stale", ",",
  "unsigned", "'", "=", "unsigned", ",", "refused", "'", "=", "refused", ",", "}"
]
theorem tokens20_checked : get 20 = .ok tokens20 := by
  change lexRows part21 = .ok tokens20
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens21 : List String := [
  "action", "tool", "(", "named", ":", "str", ")", ":", "bool", "=", "{", "val",
  "used", "=", "if", "(", "GUARDED", ")", "answer", ".", "sel", "else", "named", "val",
  "granted", "=", "if", "(", "GUARDED", ")", "reads", "(", "answer", ".", "who", ",",
  "used", ")", "and", "live", ".", "get", "(", "answer", ".", "who", ")", "else",
  "true", "all", "{", "answer", ".", "active", ",", "answer", ".", "rounds", "<", "MAX_ROUNDS",
  ",", "answer", "'", "=", "answer", ".", "with", "(", "\"rounds\"", ",", "answer", ".",
  "rounds", "+", "1", ")", ".", "with", "(", "\"seen\"", ",", "if", "(", "granted",
  ")", "answer", ".", "seen", ".", "union", "(", "tasksIn", "(", "used", ")", ")",
  "else", "answer", ".", "seen", ")", ",", "leaked", "'", "=", "(", "leaked", "or",
  "(", "granted", "and", "(", "used", "!=", "answer", ".", "sel", "or", "not", "(",
  "reads", "(", "answer", ".", "who", ",", "used", ")", ")", ")", ")", ")",
  ",", "refused", "'", "=", "(", "refused", "or", "not", "(", "granted", ")", ")",
  ",", "label", "'", "=", "if", "(", "not", "(", "live", ".", "get", "(",
  "answer", ".", "who", ")", ")", ")", "\"tool_denied_session\"", "else", "if", "(", "reads", "(",
  "answer", ".", "who", ",", "answer", ".", "sel", ")", ")", "\"tool_granted\"", "else", "\"tool_denied_acl\"",
  ",", "live", "'", "=", "live", ",", "shown", "'", "=", "shown", ",", "prefilled",
  "'", "=", "prefilled", ",", "appended", "'", "=", "appended", ",", "unverified", "'", "=",
  "unverified", ",", "stale", "'", "=", "stale", ",", "unsigned", "'", "=", "unsigned", ",",
  "}", "}"
]
theorem tokens21_checked : get 21 = .ok tokens21 := by
  change lexRows part22 = .ok tokens21
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens22 : List String := [
  "action", "finish", "(", "ids", ":", "Set", "[", "str", "]", ")", ":", "bool",
  "=", "{", "val", "release", "=", "if", "(", "GUARDED", ")", "ids", ".", "subseteq",
  "(", "answer", ".", "seen", ")", "and", "live", ".", "get", "(", "answer", ".",
  "who", ")", "else", "true", "all", "{", "answer", ".", "active", ",", "answer", "'",
  "=", "answer", ".", "with", "(", "\"active\"", ",", "false", ")", ",", "shown", "'",
  "=", "if", "(", "release", ")", "shown", ".", "union", "(", "ids", ")", "else",
  "shown", ",", "unverified", "'", "=", "(", "unverified", "or", "(", "release", "and", "not",
  "(", "ids", ".", "subseteq", "(", "answer", ".", "seen", ")", ")", ")", ")",
  ",", "stale", "'", "=", "(", "stale", "or", "(", "release", "and", "not", "(",
  "live", ".", "get", "(", "answer", ".", "who", ")", ")", ")", ")", ",",
  "refused", "'", "=", "(", "refused", "or", "not", "(", "release", ")", ")", ",",
  "label", "'", "=", "if", "(", "not", "(", "ids", ".", "subseteq", "(", "answer",
  ".", "seen", ")", ")", ")", "\"finish_refused_unverified\"", "else", "if", "(", "not", "(", "live",
  ".", "get", "(", "answer", ".", "who", ")", ")", ")", "\"finish_refused_session\"", "else", "if",
  "(", "ids", "==", "Set", "(", ")", ")", "\"finish_released_empty\"", "else", "\"finish_released\"", ",", "live",
  "'", "=", "live", ",", "prefilled", "'", "=", "prefilled", ",", "appended", "'", "=",
  "appended", ",", "leaked", "'", "=", "leaked", ",", "unsigned", "'", "=", "unsigned", ",",
  "}", "}"
]
theorem tokens22_checked : get 22 = .ok tokens22 := by
  change lexRows part23 = .ok tokens22
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens23 : List String := [
  "action", "revoke", "(", "who", ":", "str", ")", ":", "bool", "=", "all", "{",
  "live", "'", "=", "live", ".", "set", "(", "who", ",", "false", ")", ",",
  "label", "'", "=", "if", "(", "answer", ".", "active", "and", "answer", ".", "who",
  "==", "who", ")", "\"revoke_mid_answer\"", "else", "\"revoke\"", ",", "answer", "'", "=", "answer", ",",
  "shown", "'", "=", "shown", ",", "prefilled", "'", "=", "prefilled", ",", "appended", "'",
  "=", "appended", ",", "leaked", "'", "=", "leaked", ",", "unverified", "'", "=", "unverified",
  ",", "stale", "'", "=", "stale", ",", "unsigned", "'", "=", "unsigned", ",", "refused",
  "'", "=", "refused", ",", "}"
]
theorem tokens23_checked : get 23 = .ok tokens23 := by
  change lexRows part24 = .ok tokens23
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens24 : List String := [
  "action", "prefill", "(", "t", ":", "str", ")", ":", "bool", "=", "all", "{",
  "shown", ".", "contains", "(", "t", ")", ",", "prefilled", "'", "=", "prefilled", ".",
  "union", "(", "Set", "(", "t", ")", ")", ",", "appended", "'", "=", "if",
  "(", "GUARDED", ")", "appended", "else", "appended", "+", "1", ",", "unsigned", "'", "=",
  "(", "unsigned", "or", "not", "(", "GUARDED", ")", ")", ",", "label", "'", "=",
  "\"prefill\"", ",", "live", "'", "=", "live", ",", "answer", "'", "=", "answer", ",",
  "shown", "'", "=", "shown", ",", "leaked", "'", "=", "leaked", ",", "unverified", "'",
  "=", "unverified", ",", "stale", "'", "=", "stale", ",", "refused", "'", "=", "refused",
  ",", "}"
]
theorem tokens24_checked : get 24 = .ok tokens24 := by
  change lexRows part25 = .ok tokens24
  exact (agreesWith_iff _ _).mp (by decide +kernel)

def tokens25 : List String := [
  "action", "sign", "(", "who", ":", "str", ",", "t", ":", "str", ")", ":",
  "bool", "=", "all", "{", "live", ".", "get", "(", "who", ")", ",", "prefilled",
  ".", "contains", "(", "t", ")", ",", "reads", "(", "who", ",", "home", "(",
  "t", ")", ")", ",", "appended", "'", "=", "appended", "+", "1", ",", "prefilled",
  "'", "=", "prefilled", ".", "exclude", "(", "Set", "(", "t", ")", ")", ",",
  "label", "'", "=", "\"sign\"", ",", "live", "'", "=", "live", ",", "answer", "'",
  "=", "answer", ",", "shown", "'", "=", "shown", ",", "leaked", "'", "=", "leaked",
  ",", "unverified", "'", "=", "unverified", ",", "stale", "'", "=", "stale", ",", "unsigned",
  "'", "=", "unsigned", ",", "refused", "'", "=", "refused", ",", "}"
]
theorem tokens25_checked : get 25 = .ok tokens25 := by
  change lexRows part26 = .ok tokens25
  exact (agreesWith_iff _ _).mp (by decide +kernel)

end BizKitQuintAssistantBodyTokens
