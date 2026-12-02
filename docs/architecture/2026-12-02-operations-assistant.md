# Operations assistant: an OpenUI chat beside the modules, on one page

Refs #460. The Operations page (`/operations`) gains an **Assistant** tile.
It is a chat built on [OpenUI](https://github.com/thesysdev/openui) (MIT) whose
answers render as biz-kit components, in the same tiling surface as the
page's own sections. The chat and the modules are one page: the chat can open
a section beside itself, and can hand one command's text to the task's
project page, where the person reviews and signs it.

## Decisions

| Question | Decision |
| --- | --- |
| Where the page lives | TaskHost's Operations page, so the desktop's Operations tile shows it too |
| Who runs the model | A port, `TaskHost.Assistant.Model`; Claude first (`TaskHost.Assistant.Claude`, raw HTTP Messages API), Hermes through AgentCore later |
| What the chat may do | Read (the plugin bridge's tools), compose (open a section), and **prefill**, never submit |
| Wire format | OpenUI Lang, restricted to a closed subset and a closed component library |
| Who decides what renders | The server's gate (`TaskHost.Assistant.Lang`), before the first byte is sent |

## Flow

1. The page asks `GET /api/v1/assistant`. If the response is 204, it shows the
   tile and loads the island (`assistant.js`). If it is 404, the island is
   never downloaded.
2. The island sends `POST /api/v1/assistant` with the conversation, as role
   and content, and the workspace the person selected (or the first one).
   The request carries the cookie session and must be `application/json`. It
   has its own rate bucket (`:assistant`, 20 a minute per client).
3. `TaskHost.Assistant.answer/2` runs a bounded tool loop (six rounds). It
   uses the plugin bridge's five read-only tools
   (`TaskHost.PluginBridge.Tools`), with `workspace_id` removed from their
   schemas and set from the person's selection on every call, so the model
   cannot choose a workspace. Each call re-checks the session and the
   project ACL, as the MCP bridge does.
4. The final text must pass the gate (below), and every `task_id` it names
   must have come from a tool result in this answer. A refused program gets
   one repair round that names the reason; a second refusal is a 422
   `answer_refused`.
5. The checked program, re-serialized canonically, goes out as one
   OpenAI-style SSE completion, which OpenUI's `openAIAdapter` reads. If the
   session ended while the answer was prepared, nothing is sent.

Nothing in this flow appends to the ledger. The tests assert `Log.head()`
is unchanged.

## The gate: a closed subset of OpenUI Lang

OpenUI drops what it cannot render and shows the rest. This gate refuses the
whole program instead, as the [composition decision](2026-11-28-ui-composition.md)
requires. It accepts only the following:

- statements `name = Expression`, one per line, with a required
  `root = Reply(...)`. Names are unique and every statement is used.
- component calls with positional arguments, JSON strings, `null` for an
  omitted optional argument, lists, and references (forward references are
  allowed, cycles are refused).

It refuses `@actions` (including `@OpenUrl`, `@Run`, `@ToAssistant`),
`$variables`, ternaries, objects, numbers, comments, Query and Mutation.
Bounds: 32 KiB of input, 50 items per list, 2,000 characters per string, and
500 nodes after references are expanded. Control characters are refused.

The library is `priv/assistant/library.json`. The server reads it, and so
does the browser's `buildLibrary`, so one file defines both halves. Its
components:

- `Reply`, `Text`, `Metric`, `TaskTable`, `TaskRow`, `References` and
  `Reference`: plain text and tables only. No prop becomes a URL, HTML or
  style.
- `OpenSection(label, section)`: `section` is an enumeration of the page's
  own section ids.
- `Prefill(label, task_id, action, text)`: `action` ∈ {`add_todo`, `cancel`,
  `reopen`}.

**Correspondence.** `test/fixtures/assistant-programs.json` holds programs
with their canonical form and tree. `lang_test.exs` requires them to be the
gate's own output, and a fixed point of it.
`assets/assistant/test/library.test.mjs` requires OpenUI's parser
(`@openuidev/react-lang` 1.2.0) to read each canonical program into the same
tree, with no errors, unresolved references or incomplete parts. This is
differential testing on a pinned corpus. It does not prove the two parsers
equivalent.

## Prefill, not submit

The island emits only two request shapes. `assistant-host.js` admits exactly
those, with exact keys and the same enumerations and identifier pattern, and
ignores anything else.

- **Open a section:** calls the tile surface's `open`.
- **Prefill:** stores `{chapter, tenant, project, task_id, action, text, at}`
  in `sessionStorage` and opens the task's project page. There, `prefill.js`
  takes the record once on load. It is used only for that project and only
  within ten minutes. The page shows a notice. When the person chooses the
  matching action on that task, its prompt opens with the text filled in.
  The command is still decoded, shown in the usual confirmation, and signed
  with the device key.

Today's project page has signed prompts only for an add-todo title and for a
cancel or send-back reason, so those are the prefill actions. A due-date
change has no direct signed form (reschedules go through suggestions). The
chat can show the bridge's unsigned due-date preview, but cannot prefill
one. That form is the next obligation if wanted.

## Click to expand

On the page and in the chat, numbers and tasks expand when clicked. The data
behind each expansion comes from the snapshot the page already holds
(`drilldown.js`); no endpoint is added.

- **Summary numbers** (On your radar today, Past due, Awaiting review) list
  the tasks they count. `metricMembers` uses the same rule (`METRICS`) as the
  count, so the list and the number always agree.
- **Task cards**, and tasks in those lists, open into:
  - facts (state, timing, stage, version, definition of done);
  - todos, with what each still waits on;
  - predecessors;
  - next actions: Open task, plus the project page's own Cancel…, Send
    back… and Add todo…, which are signed there;
  - **Ask the assistant**, which posts a question about the task to the
    chat as the person's next message.
- **Workflow cards** list their steps.
- **In the chat**, a `Metric` may carry the `TaskRow`s it counts (a new
  optional `tasks` prop, checked by the gate like any other list) and expands
  into them. A `TaskRow` expands into **Show on page**, which opens the
  task's card in the All work tile (a third admitted request, `focus-task`),
  and **Ask about this**.

What is open is a set kept across the page's 15-second refresh, and focus
returns to the toggle that was used.

**The chat opens where it is asked.** Choosing Ask on a task moves the
one conversation into that panel, under the task. The chat's root node is
moved, not re-created, so React keeps the thread. If the panel is too short,
it is zoomed (Esc restores). The chat stays through the 15-second refresh,
keeping its caret, and waits in its tile whenever the task is briefly
missing. × (back to the Assistant tile) and collapsing the task return it to
its tile, where it otherwise says "Open beside a task."

Copy is kept short. Toggles are chevrons with accessible names. Actions are
verbs (Open, Cancel…, Send back…, Add todo…, Ask, Show). An expansion shows
only what its card does not already show: a card's detail omits state,
timing and Open, while a task in a number's list adds its due date and Open.

## Browser island and supply chain

`assets/assistant` pins exact versions: `@openuidev/react-ui` and
`react-headless` 0.20.2, `react-lang` 1.2.0, React 19.3.1, zod 4.6.7, zustand
4.5.7 and esbuild 0.28.2. Install scripts are off (`.npmrc`), because
lang-core's `postinstall` sends install telemetry; set
`OPENUI_TELEMETRY_DISABLED=1` as well. OpenUI's hosted Gateway and Cloud are
not used.

`node build.mjs` writes `priv/static/app/assistant.js` (about 3.6 MB) and
`assistant.css`. They are committed because releases serve `priv/static`
without a Node step. The build is deterministic, and CI runs `npm run check`
to rebuild in memory and compare the bytes.

The page's CSP is unchanged (`script-src 'self'`), and the files are in
`AppController`'s allowlist. The stylesheet has no element-level selectors,
and the browser test fails on any request to another origin.

`npm audit` at this pin reports a high zod advisory (memory exhaustion on
oversized constrained collections, via `@ag-ui/core`) and low KaTeX
advisories (math rendering). Both run only in the browser, on programs the
gate has already bounded and on the person's own messages. Re-audit on each
pin bump.

## Not delivered

- A Hermes/AgentCore implementation of the model port.
- Streaming the answer token by token. The gate needs the whole program
  first, so a streamed draft would be rendered and then possibly refused.
- Persisting threads. OpenUI's in-memory storage resets on reload.
- A due-date prefill (see above).
- Connections between the assistant's components and the page's selection
  ports.
- Refinement for all histories. The links below are finite: committed
  traces and paths, replayed against the real code, with mutants.
- The liveness property `Returns` in Lean (TLC checks it under fairness).

## Formal models

Two models, each checked with a deliberately broken control that must fail
and a witness that must be reached, so that a pass is not vacuous.

| Model | Checker | Obligation | Controls |
| --- | --- | --- | --- |
| `formal/quint/obligations/task_host_assistant.qnt` (registry: `task_host.assistant_effects`) | Quint simulation and Apalache, bounded at 6 steps | Nothing is disclosed outside the selected, readable workspace; no shown task id that the answer's tools did not return; no answer released after its session ends; nothing appended without the person's signature; rounds bounded | `task_host_assistant_control` drops every host check and must violate it |
| `formal/tla/OperationsChat.tla` | TLC, exhaustive over two places (16 states) | After every render the chat is attached (`ChatAttached`), under the task it was asked from when that task is shown and otherwise in its tile (`ChatWhereAsked`), with no orphan slot (`NoOrphanSlot`); with the page's refresh fair, a waiting chat returns (`Returns`) | `BugLookup` (finding the chat by id) must violate `ChatAttached`; `BugEarlyReturn` (the no-snapshot render keeping drawers) must violate `NoOrphanSlot`; removing fairness must violate `Returns` |

Both models have Lean twins (stage I6). Each twin is the model as an
executable transition system, proved and kernel-checked:

- `BizKitAssistantEffects.reachable_obligation` proves the Quint obligation
  for every reachable state, with no step bound. The registry entry is at
  `dual`.
- `BizKitOperationsChat.reachable_placed` proves `ChatAttached`,
  `ChatWhereAsked` and `NoOrphanSlot` for any type of places, where TLC
  checks two.
- Each twin also proves the witness reachable and each control broken.
- `formal/link/lean/` replays the committed sequences through both twins.
  Lean agrees with Quint on 96 steps and with TLC on 99.

The two TLA+ controls are the two faults found while building the inline
chat. Each model is a stated abstraction: the program is the set of task
ids it names, and a render is one atomic step, as JavaScript runs it.

### Linking the code to the models

The idea is the same for both links. An abstraction function reads the real
system's state and reduces it to the model's variables. The real code is
driven through sequences the model generates, and after every step the
reduced state must equal the model's.

| Link | Sequences | Driven through | Compared each step | Mutants that must diverge |
| --- | --- | --- | --- | --- |
| Quint → Elixir: `TaskHost.Formal.AssistantEffectsReplayTest` (`task_host.assistant_effects`) | `link.py generate`: `quint run --mbt` with a fixed seed. Traces are kept until every link label (the model's `label` variable) occurs in at least three of them (granted and denied tools, released and refused answers, a session ended mid-answer, prefill, sign). | `POST /api/v1/assistant`. A scripted model plays `tool` and `finish`; real sessions are logged out; real signed appends. | `live`, `answer` (`seen` and `rounds` read from the tool results in the conversation), `shown`, `prefilled`, `appended` (ledger growth), and the ghosts `leaked`, `unverified`, `stale`, `unsigned`, `refused` | `link.py mutants`, four mutants: tools run on the workspace the model names; a program may name unreturned task ids; an answer is released after its session ended; tools keep disclosing after the session ended |
| TLA+ → browser: `TaskHost.Formal.ChatPlacementReplayTest` (`task_host.chat_placement`) | `link.py generate`: paths that take every edge of TLC's state graph (16 states, 62 edges, 99 steps). | The real Operations page. A refresh without a snapshot is a real failed `GET /api/v1/operations`. | where the chat's root node is (`parent`), which panels hold a chat slot (`slots`), `snapshot`, and which tasks are expanded (`expanded`) | `link.py mutants`, three mutants of `operations.js`: lookup by id; the no-snapshot early return; collapsing without docking |

Both links follow [module induction](../../formal/link/README.md) and are at stage I5.
Their sequences are committed, and `link.py check --fresh` regenerates them with
Quint and TLC and compares them. CI runs the replays and the
mutants in Operations workspace acceptance.

These links are finite. They show the code matches the model on every
replayed step, and the mutants show the replays depend on the rules they
check. They do not cover histories outside the committed set. `prefill` is
data on the Elixir side; the browser's hand-off is checked by
`test/js/assistant.test.mjs`.

```sh
bash formal/check_coverage.sh <(python3 -I scripts/formal_registry_audit.py --plan quint | grep task_host_assistant)
bash formal/tla/check.sh
cd apps/task_host && mix test test/task_host/formal
mix test test/task_host/formal/chat_placement_replay_test.exs --include browser
cd ../.. && python3 -I formal/link/link.py check --fresh
python3 -I formal/link/link.py agree
python3 -I formal/link/link.py mutants task_host.assistant_effects
python3 -I formal/link/link.py mutants task_host.chat_placement
```

## Verify

```sh
cd apps/task_host
mix test test/task_host/assistant test/task_host/assistant_test.exs test/task_host/web/assistant_test.exs
mix test test/task_host/web/assistant_browser_test.exs --include browser
node --test test/js/assistant.test.mjs
cd assets/assistant && npm ci --ignore-scripts && npm run check && npm test
```

Enable on a host with `TASK_HOST_ASSISTANT_API_KEY`, and optionally
`TASK_HOST_ASSISTANT_MODEL` (default `claude-opus-5-5`) and
`TASK_HOST_ASSISTANT_EFFORT` (default `medium`).
