// Click-to-expand on the Operations page: what each number, task and
// workflow expands into, as data (drilldown.js).
import test from "node:test";
import assert from "node:assert/strict";
import { metricMembers, metrics, METRICS } from "../../priv/static/app/operations-view.js";
import { taskDetail, workflowSteps, askAbout, toggle } from "../../priv/static/app/drilldown.js";

const ws = (tasks) => ({ id: "w", label: "W", category: "c", chapter_id: "c", tenant_id: "t", project_id: "p", view: { tasks } });
const row = (id, task, flags = {}, w = ws({ [id]: task })) => ({
  id, task, workspace: w, key: `["w","${id}"]`, stage: flags.stage ?? null, needsReview: !!flags.review,
  timing: { today: !!flags.today, overdue: !!flags.overdue, active: true, upcoming: false },
});

test("a metric expands into exactly the rows it counts", () => {
  const rows = [row("a", { state: "queued" }, { today: true }), row("b", { state: "ready" }, { overdue: true, today: true }), row("c", { state: "in_progress" }, { review: true })];
  for (const id of Object.keys(METRICS)) assert.equal(metricMembers(rows, id).length, metrics(rows)[id]);
  assert.deepEqual(metricMembers(rows, "today").map((r) => r.id), ["a", "b"]);
  assert.deepEqual(metricMembers(rows, "overdue").map((r) => r.id), ["b"]);
  assert.deepEqual(metricMembers(rows, "nope"), []);
});

test("a task expands into facts, todos, predecessors and its next actions", () => {
  const tasks = {
    ship: { state: "queued", version: 4, title: "Ship", definition_of_done: "Signed POD", timing: { due_ms: null },
      readiness: { predecessor_ids: ["pack", "gone"] },
      todos: [{ id: "a", title: "Call", state: "done", depends_on: [] }, { id: "b", title: "Load", state: "open", depends_on: ["c"] }, { id: "c", title: "Weigh", state: "open", depends_on: [] }] },
    pack: { state: "in_progress", title: "Pack" },
  };
  const d = taskDetail(row("ship", tasks.ship, { stage: "Queued for work" }, ws(tasks)), { timingLabel: () => "No date", link: (id) => `/app?focus=${id}` });
  // Only what a card does not already show: due (where asked for) and done-when.
  assert.deepEqual(d.facts, [["Due", "No date"], ["Done when", "Signed POD"]]);
  assert.deepEqual(taskDetail(row("ship", tasks.ship, {}, ws(tasks)), { link: () => "" }).facts, [["Done when", "Signed POD"]]);
  assert.deepEqual(d.todos, [{ title: "Call", state: "done", waiting: [] }, { title: "Load", state: "open", waiting: ["Weigh"] }, { title: "Weigh", state: "open", waiting: [] }]);
  assert.deepEqual(d.predecessors, [{ id: "pack", title: "Pack", state: "In progress" }, { id: "gone", title: "gone", state: "Not visible" }]);
  assert.deepEqual(d.actions, [
    { label: "Open", href: "/app?focus=ship" },
    { label: "Cancel…", href: "/app?focus=ship" },
    { label: "Add todo…", href: "/app?focus=ship" },
  ]);
  assert.match(d.ask, /ship/);
  assert.match(d.ask, /Ship/);
});

test("finished tasks offer only opening, and in-progress ones send back", () => {
  const opts = { timingLabel: () => "", link: () => "/x" };
  assert.deepEqual(taskDetail(row("t", { state: "completed", title: "T" }), opts).actions.map((a) => a.label), ["Open"]);
  assert.deepEqual(taskDetail(row("t", { state: "in_progress", title: "T" }), opts).actions.map((a) => a.label), ["Open", "Send back…", "Add todo…"]);
});

test("a workflow expands into its steps, and toggling is a pure set change", () => {
  assert.deepEqual(workflowSteps({ definitions: [{ id: "a", title: "Book" }, { id: "b" }] }), ["Book", "b"]);
  assert.deepEqual(workflowSteps({}), []);
  const s = new Set(["x"]);
  assert.deepEqual([...toggle(s, "y")], ["x", "y"]);
  assert.deepEqual([...toggle(toggle(s, "y"), "y")], ["x"]);
  assert.deepEqual([...s], ["x"]);
  assert.equal(askAbout({ id: "t1", task: { title: "Ship" }, workspace: { label: "W" } }), "Tell me about task t1 (“Ship”) in W: where it stands and what to do next.");
});
