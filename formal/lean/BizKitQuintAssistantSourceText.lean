import BizKitQuintAssistantBoundary

-- Generated exact source lines, no AST. SHA256 8f4a4a08516314591232dfbba80d944d78872f3b0d2f40e810034839243384da
namespace BizKitQuintAssistantSourceText
open BizKitQuintAssistantBoundary
def part0 : List String := [
  "// task_host.assistant_effects: \"The Operations assistant discloses only records",
  "// of the person's selected workspace that the person may read, shows only task",
  "// ids its tools returned while preparing that answer, releases no answer after",
  "// the session ends, and appends nothing itself: a command reaches the ledger",
  "// only by the person's own signature\" (docs/architecture/2026-12-02-operations-assistant.md).",
  "//",
  "// Rules modelled:",
  "// - TaskHost.Assistant.answer/2: every tool call runs with the session's",
  "//   selected workspace, whatever workspace the model asks for, and",
  "//   PluginBridge.Tools.call/5 checks the project ACL; at most MAX_ROUNDS",
  "//   model calls; a program naming a task id no tool returned is refused",
  "//   (:unverified_task).",
  "// - AssistantController.create: the session is checked again before the",
  "//   answer's first byte (`current/2`).",
  "// - assistant-host.js / prefill.js: a Prefill only fills the project page's",
  "//   prompt; the command is decoded, shown and signed by the person.",
  "// Tested by TaskHost.AssistantTest, TaskHost.Web.AssistantTest and the",
  "// browser acceptance in TaskHost.Web.AssistantBrowserTest.",
  "//",
  "// Abstracted: two people, two workspaces with one task each; p reads only w1,",
  "// q only w2. A tool call discloses its workspace's task ids; a program is the",
  "// set of task ids it names. The gate's grammar is outside this model (see",
  "// lang_test.exs and the differential corpus).",
  "module task_host_assistant_spec {"
]
def part1 : List String := [
  "  const GUARDED: bool"
]
def part2 : List String := [
  "  val MAX_ROUNDS = 3"
]
def part3 : List String := [
  "  val People = Set(\"p\", \"q\")"
]
def part4 : List String := [
  "  val Workspaces = Set(\"w1\", \"w2\")"
]
def part5 : List String := [
  "  val Tasks = Set(\"t1\", \"t2\")"
]
def part6 : List String := [
  "  pure def reads(who: str, w: str): bool = (who == \"p\" and w == \"w1\") or (who == \"q\" and w == \"w2\")"
]
def part7 : List String := [
  "  pure def tasksIn(w: str): Set[str] = if (w == \"w1\") Set(\"t1\") else Set(\"t2\")"
]
def part8 : List String := [
  "  pure def home(t: str): str = if (t == \"t1\") \"w1\" else \"w2\"",
  ""
]
def part9 : List String := [
  "  var live: str -> bool                 // the person's browser session"
]
def part10 : List String := [
  "  var answer: { active: bool, who: str, sel: str, seen: Set[str], rounds: int }"
]
def part11 : List String := [
  "  var shown: Set[str]                   // task ids in released answers"
]
def part12 : List String := [
  "  var prefilled: Set[str]               // tasks whose command text was handed over"
]
def part13 : List String := [
  "  var appended: int                     // commands on the ledger"
]
def part14 : List String := [
  "  var leaked: bool                      // ghost: a disclosure outside the selected, readable workspace"
]
def part15 : List String := [
  "  var unverified: bool                  // ghost: a shown task id no tool returned in that answer"
]
def part16 : List String := [
  "  var stale: bool                       // ghost: an answer released after its session ended"
]
def part17 : List String := [
  "  var unsigned: bool                    // ghost: a command appended without the person signing"
]
def part18 : List String := [
  "  var refused: bool",
  "  // Link label (formal/link): the behaviour the last step exercised."
]
def part19 : List String := [
  "  var label: str",
  ""
]
def part20 : List String := [
  "  action init = all {",
  "    live' = People.mapBy(_ => true),",
  "    answer' = { active: false, who: \"p\", sel: \"w1\", seen: Set(), rounds: 0 },",
  "    shown' = Set(), prefilled' = Set(), appended' = 0,",
  "    leaked' = false, unverified' = false, stale' = false, unsigned' = false, refused' = false,",
  "    label' = \"init\",",
  "  }",
  "",
  "  // The person asks, with the workspace selected on the page."
]
def part21 : List String := [
  "  action ask(who: str, sel: str): bool = all {",
  "    not(answer.active), live.get(who),",
  "    answer' = { active: true, who: who, sel: sel, seen: Set(), rounds: 0 },",
  "    label' = if (reads(who, sel)) \"ask\" else \"ask_unreadable\",",
  "    live' = live, shown' = shown, prefilled' = prefilled, appended' = appended,",
  "    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,",
  "  }",
  "",
  "  // The model calls a tool and names a workspace; the host decides which runs."
]
def part22 : List String := [
  "  action tool(named: str): bool = {",
  "    val used = if (GUARDED) answer.sel else named",
  "    // Tools.call/5 re-checks the session and the project ACL on every call.",
  "    val granted = if (GUARDED) reads(answer.who, used) and live.get(answer.who) else true",
  "    all {",
  "      answer.active, answer.rounds < MAX_ROUNDS,",
  "      answer' = answer.with(\"rounds\", answer.rounds + 1)",
  "                      .with(\"seen\", if (granted) answer.seen.union(tasksIn(used)) else answer.seen),",
  "      leaked' = (leaked or (granted and (used != answer.sel or not(reads(answer.who, used))))),",
  "      refused' = (refused or not(granted)),",
  "      label' = if (not(live.get(answer.who))) \"tool_denied_session\"",
  "               else if (reads(answer.who, answer.sel)) \"tool_granted\" else \"tool_denied_acl\",",
  "      live' = live, shown' = shown, prefilled' = prefilled, appended' = appended,",
  "      unverified' = unverified, stale' = stale, unsigned' = unsigned,",
  "    }",
  "  }",
  "",
  "  // The model's final program names `ids`; the host releases or refuses it."
]
def part23 : List String := [
  "  action finish(ids: Set[str]): bool = {",
  "    val release = if (GUARDED) ids.subseteq(answer.seen) and live.get(answer.who) else true",
  "    all {",
  "      answer.active,",
  "      answer' = answer.with(\"active\", false),",
  "      shown' = if (release) shown.union(ids) else shown,",
  "      unverified' = (unverified or (release and not(ids.subseteq(answer.seen)))),",
  "      stale' = (stale or (release and not(live.get(answer.who)))),",
  "      refused' = (refused or not(release)),",
  "      label' = if (not(ids.subseteq(answer.seen))) \"finish_refused_unverified\"",
  "               else if (not(live.get(answer.who))) \"finish_refused_session\"",
  "               else if (ids == Set()) \"finish_released_empty\" else \"finish_released\",",
  "      live' = live, prefilled' = prefilled, appended' = appended, leaked' = leaked, unsigned' = unsigned,",
  "    }",
  "  }",
  "",
  "  // The session ends, at any moment, mid-answer included."
]
def part24 : List String := [
  "  action revoke(who: str): bool = all {",
  "    live' = live.set(who, false),",
  "    label' = if (answer.active and answer.who == who) \"revoke_mid_answer\" else \"revoke\",",
  "    answer' = answer, shown' = shown, prefilled' = prefilled, appended' = appended,",
  "    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,",
  "  }",
  "",
  "  // A shown Prefill hands the command's text to the project page. The",
  "  // control models a chat that submits the command itself."
]
def part25 : List String := [
  "  action prefill(t: str): bool = all {",
  "    shown.contains(t),",
  "    prefilled' = prefilled.union(Set(t)),",
  "    appended' = if (GUARDED) appended else appended + 1,",
  "    unsigned' = (unsigned or not(GUARDED)),",
  "    label' = \"prefill\",",
  "    live' = live, answer' = answer, shown' = shown,",
  "    leaked' = leaked, unverified' = unverified, stale' = stale, refused' = refused,",
  "  }",
  "",
  "  // The person reviews the prefilled prompt and signs (CoopSubstrate.Commands)."
]
def part26 : List String := [
  "  action sign(who: str, t: str): bool = all {",
  "    live.get(who), prefilled.contains(t), reads(who, home(t)),",
  "    appended' = appended + 1,",
  "    prefilled' = prefilled.exclude(Set(t)),",
  "    label' = \"sign\",",
  "    live' = live, answer' = answer, shown' = shown,",
  "    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,",
  "  }",
  ""
]
def part27 : List String := [
  "  action step = any {",
  "    nondet who = People.oneOf()",
  "    nondet w = Workspaces.oneOf()",
  "    nondet t = Tasks.oneOf()",
  "    nondet ids = Tasks.powerset().oneOf()",
  "    any { ask(who, w), tool(w), finish(ids), revoke(who), prefill(t), sign(who, t) },",
  "  }",
  "",
  "  // No disclosure beyond the selected, readable workspace; no unverified task",
  "  // shown; no answer after its session; nothing appended without a signature;",
  "  // the loop stays bounded."
]
def part28 : List String := [
  "  val obligation = not(leaked) and not(unverified) and not(stale) and not(unsigned)",
  "    and answer.rounds <= MAX_ROUNDS",
  "  // An answer showed a task, its command was prefilled, and the person signed it."
]
def part29 : List String := [
  "  val obligationWitness = not(appended > 0)"
]
def part30 : List String := [
  "}",
  "module task_host_assistant { import task_host_assistant_spec(GUARDED = true).* }",
  "module task_host_assistant_control { import task_host_assistant_spec(GUARDED = false).* }",
  ""
]
def input : Input := ⟨part0, [part1, part2, part3, part4, part5, part6, part7, part8, part9, part10, part11, part12, part13, part14, part15, part16, part17, part18, part19, part20, part21, part22, part23, part24, part25, part26, part27, part28, part29], part30⟩
def rows : List String := input.rows
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked0 : headOK part0 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked1 : declOK 0 part1 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked2 : declOK 1 part2 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked3 : declOK 2 part3 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked4 : declOK 3 part4 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked5 : declOK 4 part5 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked6 : declOK 5 part6 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked7 : declOK 6 part7 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked8 : declOK 7 part8 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked9 : declOK 8 part9 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked10 : declOK 9 part10 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked11 : declOK 10 part11 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked12 : declOK 11 part12 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked13 : declOK 12 part13 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked14 : declOK 13 part14 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked15 : declOK 14 part15 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked16 : declOK 15 part16 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked17 : declOK 16 part17 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked18 : declOK 17 part18 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked19 : declOK 18 part19 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked20 : declOK 19 part20 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked21 : declOK 20 part21 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked22 : declOK 21 part22 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked23 : declOK 22 part23 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked24 : declOK 23 part24 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked25 : declOK 24 part25 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked26 : declOK 25 part26 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked27 : declOK 26 part27 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked28 : declOK 27 part28 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked29 : declOK 28 part29 = true := by decide +kernel
set_option maxRecDepth 4096 in
set_option maxHeartbeats 2000000 in
theorem checked30 : tailOK part30 = true := by decide +kernel
theorem input_checked : checkInput input = true := by
  simp only [checkInput, input, checkDecls, checked0, checked1, checked2, checked3, checked4, checked5, checked6, checked7, checked8, checked9, checked10, checked11, checked12, checked13, checked14, checked15, checked16, checked17, checked18, checked19, checked20, checked21, checked22, checked23, checked24, checked25, checked26, checked27, checked28, checked29, checked30, Bool.true_and, Nat.reduceAdd, names, List.length, BEq.beq, decide_true]
end BizKitQuintAssistantSourceText
