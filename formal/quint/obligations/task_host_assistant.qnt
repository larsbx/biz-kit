// task_host.assistant_effects: "The Operations assistant discloses only records
// of the person's selected workspace that the person may read, shows only task
// ids its tools returned while preparing that answer, releases no answer after
// the session ends, and appends nothing itself: a command reaches the ledger
// only by the person's own signature" (docs/architecture/2026-12-02-operations-assistant.md).
//
// Rules modelled:
// - TaskHost.Assistant.answer/2: every tool call runs with the session's
//   selected workspace, whatever workspace the model asks for, and
//   PluginBridge.Tools.call/5 checks the project ACL; at most MAX_ROUNDS
//   model calls; a program naming a task id no tool returned is refused
//   (:unverified_task).
// - AssistantController.create: the session is checked again before the
//   answer's first byte (`current/2`).
// - assistant-host.js / prefill.js: a Prefill only fills the project page's
//   prompt; the command is decoded, shown and signed by the person.
// Tested by TaskHost.AssistantTest, TaskHost.Web.AssistantTest and the
// browser acceptance in TaskHost.Web.AssistantBrowserTest.
//
// Abstracted: two people, two workspaces with one task each; p reads only w1,
// q only w2. A tool call discloses its workspace's task ids; a program is the
// set of task ids it names. The gate's grammar is outside this model (see
// lang_test.exs and the differential corpus).
module task_host_assistant_spec {
  const GUARDED: bool
  val MAX_ROUNDS = 3
  val People = Set("p", "q")
  val Workspaces = Set("w1", "w2")
  val Tasks = Set("t1", "t2")
  pure def reads(who: str, w: str): bool = (who == "p" and w == "w1") or (who == "q" and w == "w2")
  pure def tasksIn(w: str): Set[str] = if (w == "w1") Set("t1") else Set("t2")
  pure def home(t: str): str = if (t == "t1") "w1" else "w2"

  var live: str -> bool                 // the person's browser session
  var answer: { active: bool, who: str, sel: str, seen: Set[str], rounds: int }
  var shown: Set[str]                   // task ids in released answers
  var prefilled: Set[str]               // tasks whose command text was handed over
  var appended: int                     // commands on the ledger
  var leaked: bool                      // ghost: a disclosure outside the selected, readable workspace
  var unverified: bool                  // ghost: a shown task id no tool returned in that answer
  var stale: bool                       // ghost: an answer released after its session ended
  var unsigned: bool                    // ghost: a command appended without the person signing
  var refused: bool
  // Link label (formal/link): the behaviour the last step exercised.
  var label: str

  action init = all {
    live' = People.mapBy(_ => true),
    answer' = { active: false, who: "p", sel: "w1", seen: Set(), rounds: 0 },
    shown' = Set(), prefilled' = Set(), appended' = 0,
    leaked' = false, unverified' = false, stale' = false, unsigned' = false, refused' = false,
    label' = "init",
  }

  // The person asks, with the workspace selected on the page.
  action ask(who: str, sel: str): bool = all {
    not(answer.active), live.get(who),
    answer' = { active: true, who: who, sel: sel, seen: Set(), rounds: 0 },
    label' = if (reads(who, sel)) "ask" else "ask_unreadable",
    live' = live, shown' = shown, prefilled' = prefilled, appended' = appended,
    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,
  }

  // The model calls a tool and names a workspace; the host decides which runs.
  action tool(named: str): bool = {
    val used = if (GUARDED) answer.sel else named
    // Tools.call/5 re-checks the session and the project ACL on every call.
    val granted = if (GUARDED) reads(answer.who, used) and live.get(answer.who) else true
    all {
      answer.active, answer.rounds < MAX_ROUNDS,
      answer' = answer.with("rounds", answer.rounds + 1)
                      .with("seen", if (granted) answer.seen.union(tasksIn(used)) else answer.seen),
      leaked' = (leaked or (granted and (used != answer.sel or not(reads(answer.who, used))))),
      refused' = (refused or not(granted)),
      label' = if (not(live.get(answer.who))) "tool_denied_session"
               else if (reads(answer.who, answer.sel)) "tool_granted" else "tool_denied_acl",
      live' = live, shown' = shown, prefilled' = prefilled, appended' = appended,
      unverified' = unverified, stale' = stale, unsigned' = unsigned,
    }
  }

  // The model's final program names `ids`; the host releases or refuses it.
  action finish(ids: Set[str]): bool = {
    val release = if (GUARDED) ids.subseteq(answer.seen) and live.get(answer.who) else true
    all {
      answer.active,
      answer' = answer.with("active", false),
      shown' = if (release) shown.union(ids) else shown,
      unverified' = (unverified or (release and not(ids.subseteq(answer.seen)))),
      stale' = (stale or (release and not(live.get(answer.who)))),
      refused' = (refused or not(release)),
      label' = if (not(ids.subseteq(answer.seen))) "finish_refused_unverified"
               else if (not(live.get(answer.who))) "finish_refused_session"
               else if (ids == Set()) "finish_released_empty" else "finish_released",
      live' = live, prefilled' = prefilled, appended' = appended, leaked' = leaked, unsigned' = unsigned,
    }
  }

  // The session ends, at any moment, mid-answer included.
  action revoke(who: str): bool = all {
    live' = live.set(who, false),
    label' = if (answer.active and answer.who == who) "revoke_mid_answer" else "revoke",
    answer' = answer, shown' = shown, prefilled' = prefilled, appended' = appended,
    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,
  }

  // A shown Prefill hands the command's text to the project page. The
  // control models a chat that submits the command itself.
  action prefill(t: str): bool = all {
    shown.contains(t),
    prefilled' = prefilled.union(Set(t)),
    appended' = if (GUARDED) appended else appended + 1,
    unsigned' = (unsigned or not(GUARDED)),
    label' = "prefill",
    live' = live, answer' = answer, shown' = shown,
    leaked' = leaked, unverified' = unverified, stale' = stale, refused' = refused,
  }

  // The person reviews the prefilled prompt and signs (CoopSubstrate.Commands).
  action sign(who: str, t: str): bool = all {
    live.get(who), prefilled.contains(t), reads(who, home(t)),
    appended' = appended + 1,
    prefilled' = prefilled.exclude(Set(t)),
    label' = "sign",
    live' = live, answer' = answer, shown' = shown,
    leaked' = leaked, unverified' = unverified, stale' = stale, unsigned' = unsigned, refused' = refused,
  }

  action step = any {
    nondet who = People.oneOf()
    nondet w = Workspaces.oneOf()
    nondet t = Tasks.oneOf()
    nondet ids = Tasks.powerset().oneOf()
    any { ask(who, w), tool(w), finish(ids), revoke(who), prefill(t), sign(who, t) },
  }

  // No disclosure beyond the selected, readable workspace; no unverified task
  // shown; no answer after its session; nothing appended without a signature;
  // the loop stays bounded.
  val obligation = not(leaked) and not(unverified) and not(stale) and not(unsigned)
    and answer.rounds <= MAX_ROUNDS
  // An answer showed a task, its command was prefilled, and the person signed it.
  val obligationWitness = not(appended > 0)
}
module task_host_assistant { import task_host_assistant_spec(GUARDED = true).* }
module task_host_assistant_control { import task_host_assistant_spec(GUARDED = false).* }
