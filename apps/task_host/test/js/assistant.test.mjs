// The Operations assistant's page-side gate and prefill hand-off.
import test from "node:test";
import assert from "node:assert/strict";
import { admit, connect, share, beginAnswer, acceptAnswer, PREFILL_KEY, PREFILL_TTL_MS, ACTION_EVENT, CONTEXT_EVENT } from "../../priv/static/app/assistant-host.js";
import { takePrefill, prefilled } from "../../priv/static/app/prefill.js";

const workspace = { id: "w", label: "W", chapter_id: "c", tenant_id: "t", project_id: "p" };
const answerId = "a".repeat(32);
const receipt = (action = "cancel", text = "duplicate") => ({
  answer_id: answerId,
  answer_scope: { id: "w", chapter_id: "c", tenant_id: "t", project_id: "p" },
  prefills: [{ task_id: "t1", action, text }],
});
const bound = { answer_id: answerId, scope: workspace, at: 0, prefills: receipt().prefills };
const memory = (initial = {}) => {
  const data = new Map(Object.entries(initial));
  return { getItem: (k) => data.get(k) ?? null, setItem: (k, v) => data.set(k, v), removeItem: (k) => data.delete(k), data };
};

test("admits opening one of the page's own sections only", () => {
  assert.deepEqual(admit({ type: "open-section", section: "overdue" }, workspace, 0), { kind: "open", section: "overdue" });
  for (const detail of [
    { type: "open-section", section: "assistant" },
    { type: "open-section", section: "overdue", href: "https://x" },
    { type: "open-url", url: "https://x" },
    null,
    "open-section",
  ])
    assert.equal(admit(detail, workspace, 0), null);
});

test("admits focusing a task by its identifier only", () => {
  assert.deepEqual(admit({ type: "focus-task", task_id: "t1" }, workspace, 0), { kind: "focus", task_id: "t1" });
  assert.equal(admit({ type: "focus-task", task_id: "../t" }, workspace, 0), null);
  assert.equal(admit({ type: "focus-task", task_id: "t1", open: true }, workspace, 0), null);
});

test("admits an answer-bound prefill with bounded text", () => {
  assert.deepEqual(admit({ type: "prefill", answer_id: answerId, task_id: "t1", action: "cancel", text: "duplicate" }, workspace, 5, bound), {
    kind: "prefill",
    record: { chapter: "c", tenant: "t", project: "p", task_id: "t1", action: "cancel", text: "duplicate", at: 5 },
  });
  for (const detail of [
    { type: "prefill", task_id: "../t", action: "cancel", text: "x" },
    { type: "prefill", task_id: "t1", action: "complete", text: "x" },
    { type: "prefill", task_id: "t1", action: "cancel", text: " " },
    { type: "prefill", task_id: "t1", action: "cancel", text: "x".repeat(2001) },
    { type: "prefill", task_id: "t1", action: "cancel", text: "x", submit: true },
  ])
    assert.equal(admit({ ...detail, answer_id: answerId }, workspace, 0, bound), null);
  assert.equal(admit({ type: "prefill", answer_id: answerId, task_id: "t1", action: "cancel", text: "duplicate" }, null, 0, bound), null);
});

test("connect opens sections and hands prefills to the project page", () => {
  const root = new EventTarget();
  const opened = [], went = [], storage = memory();
  const focused = [];
  connect({ root, tiles: { open: (id) => opened.push(id) }, selected: () => workspace, storage, go: (h) => went.push(h), focusTask: (id) => focused.push(id), projectLink: (w, id) => `/app?project=${w.project_id}&focus=${id}` });
  root.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: { type: "focus-task", task_id: "t9" } }));
  root.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: { type: "open-section", section: "today" } }));
  const ticket = beginAnswer(root);
  assert.equal(acceptAnswer(root, ticket, receipt("add_todo", "Call the carrier")), true);
  root.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: { type: "prefill", answer_id: answerId, task_id: "t1", action: "add_todo", text: "Call the carrier" } }));
  root.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: { type: "submit", command: "cancel" } }));
  assert.deepEqual(opened, ["today"]);
  assert.deepEqual(focused, ["t9"]);
  assert.deepEqual(went, ["/app?project=p&focus=t1"]);
  assert.equal(JSON.parse(storage.data.get(PREFILL_KEY)).text, "Call the carrier");
});

test("share publishes only ids and labels", () => {
  const root = new EventTarget();
  root.dataset = {};
  let seen = null;
  root.addEventListener(CONTEXT_EVENT, (e) => { seen = e.detail; });
  share(root, [workspace], "w");
  assert.deepEqual(seen, { workspaces: [{ id: "w", label: "W" }], selected: "w" });
  assert.deepEqual(JSON.parse(root.dataset.context), seen);
});

test("a prefill is taken once, for its own project, while fresh", () => {
  const record = { chapter: "c", tenant: "t", project: "p", task_id: "t1", action: "cancel", text: "dup", at: 1000 };
  const scope = { chapter: "c", tenant: "t", project: "p" };
  const s = memory({ [PREFILL_KEY]: JSON.stringify(record) });
  assert.deepEqual(takePrefill(s, scope, 2000), { task_id: "t1", action: "cancel", text: "dup" });
  assert.equal(s.getItem(PREFILL_KEY), null);
  assert.equal(takePrefill(s, scope, 2000), null);

  for (const [stored, now] of [
    [{ ...record, project: "other" }, 2000],
    [record, 1000 + PREFILL_TTL_MS + 1],
    [{ ...record, action: "complete" }, 2000],
    ["not json", 2000],
  ]) {
    const s2 = memory({ [PREFILL_KEY]: typeof stored === "string" ? stored : JSON.stringify(stored) });
    assert.equal(takePrefill(s2, scope, now), null);
    assert.equal(s2.getItem(PREFILL_KEY), null);
  }

  const holder = { current: { task_id: "t1", action: "cancel", text: "dup" } };
  assert.equal(prefilled(holder, "t2", "cancel"), "");
  assert.equal(prefilled(holder, "t1", "reopen"), "");
  assert.equal(prefilled(holder, "t1", "cancel"), "dup");
  assert.equal(prefilled(holder, "t1", "cancel"), "");
});

test("scope switches invalidate pending and accepted answers, including round trips", () => {
  const root = new EventTarget();
  root.dataset = {};
  const other = { ...workspace, id: "other", project_id: "other" };
  let selected = workspace;
  const storage = memory(), went = [];
  connect({ root, tiles: { open() {} }, selected: () => selected, storage,
    go: (href) => went.push(href), projectLink: (w) => w.project_id });
  const select = (w) => { selected = w; share(root, [workspace, other], w.id); };
  const click = (patch = {}) => root.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: {
    type: "prefill", answer_id: answerId, ...receipt().prefills[0], ...patch } }));
  select(workspace);
  let ticket = beginAnswer(root);
  select(other);
  assert.equal(acceptAnswer(root, ticket, receipt()), false);
  click();
  select(workspace);
  ticket = beginAnswer(root);
  assert.equal(acceptAnswer(root, ticket, receipt()), true);
  select(other);
  select(workspace);
  click();
  assert.deepEqual(went, []);
  assert.equal(storage.getItem(PREFILL_KEY), null);
  ticket = beginAnswer(root);
  assert.equal(acceptAnswer(root, ticket, receipt()), true);
  for (const patch of [{ task_id: "t2" }, { action: "reopen" }, { text: "substituted" }, { answer_id: "b".repeat(32) }]) click(patch);
  assert.deepEqual(went, []);
  click();
  click();
  assert.deepEqual(went, ["p"]);
});
