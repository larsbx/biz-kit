# TaskHost section tiling is desktop-only

## Decision

TaskHost's Operations and project pages tile their sections only inside the
desktop app. In a browser they keep their plain, summary-first layout: one
column of workspace, overview, summary readouts, search and work, opened
progressively. The desktop shell already tiles whole pages; a second tiling
surface in a browser tab added controls (pickers, split, zoom, close, layout
reset) on every section without serving the person's task, contrary to the
motivated-interfaces rules (`.agents/skills/motivated-interfaces/SKILL.md`).

## Mechanism

The desktop's child webviews run `SHELL_SCRIPT`
(`desktop/src-tauri/src/operations.rs`), `window.bizkitShell = "desktop"`,
before each page's scripts, on every navigation, on both the Tauri and the
Linux GTK-overlay paths. `tiles.js` exports `tiled` from that flag.
`operations-tiles.js` and `project-tiles.js` mount the tiling surface only when
it is set; otherwise `inPlace` gives the same `open`/`reveal`/`zoom`/`refresh`
API over the page as it is (opening a section scrolls to it; zoom does
nothing).

The flag is presentation only. It grants nothing: authority, signing, sessions
and the host's checks are unchanged, and a page that sets it itself only gets
the tiled layout.

## Verification

- `desktop/ui/lib/shell-flag.test.js`: the Rust script sets exactly what
  `tiles.js` tests, and nothing else does.
- `apps/task_host/test/browser/tiles.cjs`: the tiled cases run with the flag
  (`test/browser/shell.cjs`); a new case checks that the plain page has no
  tiles, no theme switch, Today/Review tabs, idle Refresh or idle workspace cards,
  and that a summary readout opens in place.
- The assistant browser test and the chat-placement replay run with the flag,
  because their model places the chat in tiles. `operations.cjs` now checks the
  administrator section in the plain page.

## Purpose audit of the plain Operations page

With the page untiled, every remaining element was checked against the
person's intents on it: see what needs them now, find a task, act on it, ask
the assistant about it, choose a workspace, open a workspace's project, consult
the reference library, and sign in or out
(`.agents/skills/motivated-interfaces/SKILL.md`, review gate).

| Element | Intent served | Decision |
| --- | --- | --- |
| Brand mark and "OPERATIONS" sub-label | none; the top bar names the desk | removed |
| "Your workspaces" heading | none; the list is labelled for assistive tech | removed |
| "Workspace settings" (sidebar) and "Settings" (top bar), with their dialog | none; read-only configuration and internal chapter/tenant/project IDs no one acts on here | removed |
| "Signed in" | none; Sign out already shows the state | removed |
| View description under the heading | none; repeats the view's name and the readouts | removed |
| Readout notes ("Unfinished work with a deadline" …) | none; repeat each readout's label | removed |
| "Choose a work view or search …" | none; the tabs and search are the instruction | removed |
| Footer ("Biz-kit Operations", refresh interval) | none | removed |
| Outer frame around each readout | decoration; the readout is the card (tiles already dropped it) | removed |
| Time zone label | evidence for deadlines only when the desk's zone differs from the device's | shown only then |
| Category filter | choose work by category, only when there is more than one | shown only then |
| "Today" heading over the overview | named a view that was not open | removed; the date is the heading, and each open list names itself |
| Today and Review tabs | the same records as the "On your radar today" and "Awaiting review" readouts | removed; `?tab=today` and `?tab=review` links still open them |
| Refresh | the page refreshes itself; needed only to recover | shown only after a failed refresh |
| A card per workspace with "Open workspace →" | a second control per workspace beside the sidebar's | a card for the chosen workspace (open it), or for one with work waiting (knowledge approvals, evidence review) |
| Theme switch | no task on this page | removed in the browser; same-origin preference or OS (presentation decision amended) |
| Assistant header, history, new-chat and sidebar controls, starter chips | the panel is the chat; history and starters served no task here | hidden / removed (`assets/assistant/src`) |
| Desk title, date, "Updated …" | orientation and freshness of the record | kept |
| Workspace list, readouts, search, work views, task detail, reference library, assistant composer, Sign in/out | the intents above | kept |

Verified in a browser at 900px and 390px (no overflow, no page errors) and by
the TaskHost browser suites. Not checked: assistive-technology output beyond
the existing labelled controls.
