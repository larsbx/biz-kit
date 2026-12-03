// The Operations page's side of the assistant (docs/architecture/2026-12-02-operations-assistant.md).
// The chat island asks; this module decides. It admits two requests that act:
// open one of the page's own sections, or hand one command's text to the
// task's project page, where the person reviews and signs it. Nothing here
// submits a command, and a request of any other shape is ignored. A third,
// focus-task, expands a task's card on the page (drilldown.js).
export const ACTION_EVENT = "bizkit:assistant-action";
export const CONTEXT_EVENT = "bizkit:assistant-context";
export const PREFILL_KEY = "biz-kit.assistant.prefill.v1";
export const PREFILL_TTL_MS = 10 * 60 * 1000;

export const SECTIONS = new Set([
  "today", "overdue", "review", "work", "filters", "projects", "workspaces", "status",
  "view-today", "view-upcoming", "view-all", "view-review", "view-unscheduled",
  "view-completed", "view-workflows",
]);
export const PREFILL_ACTIONS = new Set(["add_todo", "cancel", "reopen"]);
const IDENTIFIER = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/;
const ANSWER_ID = /^[a-f0-9]{32}$/;
const SCOPE_KEYS = ["id", "chapter_id", "tenant_id", "project_id"];
const ACTION_KEYS = ["task_id", "action", "text"];
const exact = (o, keys) => o && typeof o === "object" && !Array.isArray(o) &&
  Object.keys(o).length === keys.length && keys.every((k) => Object.hasOwn(o, k));
const segment = (s) => typeof s === "string" && IDENTIFIER.test(s);
const scopeOf = (w) => w && SCOPE_KEYS.every((k) => segment(w[k]))
  ? Object.freeze(Object.fromEntries(SCOPE_KEYS.map((k) => [k, w[k]]))) : null;
const sameScope = (a, b) => !!a && !!b && SCOPE_KEYS.every((k) => a[k] === b[k]);
const sameAction = (a, b) => ACTION_KEYS.every((k) => a[k] === b[k]);
const validAction = (a) => exact(a, ACTION_KEYS) && segment(a.task_id) && PREFILL_ACTIONS.has(a.action) &&
  typeof a.text === "string" && !!a.text.trim() && a.text.length <= 2000;

// Private custody, shared by the host and island through the same ES module.
const custody = new WeakMap();
function state(root) {
  if (!custody.has(root)) custody.set(root, { scope: null, ticket: null, answer: null });
  return custody.get(root);
}
function updateScope(root, workspace) {
  const s = state(root), next = scopeOf(workspace);
  if (!(sameScope(s.scope, next) || (!s.scope && !next))) {
    s.scope = next;
    s.ticket = null;
    s.answer = null;
  }
  return s;
}

export function beginAnswer(root, now = Date.now()) {
  const s = state(root);
  s.answer = null;
  s.ticket = s.scope ? Object.freeze({ scope: s.scope, at: now }) : null;
  return s.ticket;
}
const fresh = (at, now) => Number.isFinite(at) && Number.isFinite(now) && now >= at && now - at <= PREFILL_TTL_MS;

export function acceptAnswer(root, ticket, receipt, now = Date.now()) {
  const s = state(root);
  if (!ticket || ticket !== s.ticket) return false;
  s.ticket = null;
  s.answer = null;
  if (!fresh(ticket.at, now) || !sameScope(s.scope, ticket.scope) ||
      !exact(receipt, ["answer_id", "answer_scope", "prefills"]) ||
      typeof receipt.answer_id !== "string" || !ANSWER_ID.test(receipt.answer_id) ||
      !exact(receipt.answer_scope, SCOPE_KEYS) || !sameScope(receipt.answer_scope, ticket.scope) ||
      !Array.isArray(receipt.prefills) || receipt.prefills.length > 50 ||
      !receipt.prefills.every(validAction)) return false;
  s.answer = Object.freeze({ answer_id: receipt.answer_id, scope: ticket.scope, at: ticket.at,
    prefills: Object.freeze(receipt.prefills.map((p) => Object.freeze({ ...p }))) });
  return true;
}

export async function acceptResponse(root, ticket, response) {
  if (!response.ok || !response.headers.get("content-type")?.startsWith("text/event-stream")) return false;
  try {
    const body = await response.clone().text();
    const first = body.split("\n\n", 1)[0];
    if (!first.startsWith("data: ")) return false;
    return acceptAnswer(root, ticket, JSON.parse(first.slice(6)).bizkit_answer);
  } catch { return false; }
}

/**
 * The admitted form of a chat request, or null.
 * `workspace` is the selected workspace descriptor (chapter, tenant, project).
 */
export function admit(detail, workspace, now, answer = null) {
  if (exact(detail, ["type", "section"]) && detail.type === "open-section" && SECTIONS.has(detail.section))
    return { kind: "open", section: detail.section };
  if (exact(detail, ["type", "task_id"]) && detail.type === "focus-task" &&
      typeof detail.task_id === "string" && IDENTIFIER.test(detail.task_id))
    return { kind: "focus", task_id: detail.task_id };
  if (!exact(detail, ["type", "answer_id", ...ACTION_KEYS]) || detail.type !== "prefill" || !answer ||
      detail.answer_id !== answer.answer_id || !fresh(answer.at, now) || !sameScope(answer.scope, scopeOf(workspace)) ||
      !validAction({ task_id: detail.task_id, action: detail.action, text: detail.text }) ||
      !answer.prefills.some((p) => sameAction(p, detail))) return null;
  const scope = answer.scope;
  return { kind: "prefill", record: {
    chapter: scope.chapter_id, tenant: scope.tenant_id, project: scope.project_id,
    task_id: detail.task_id, action: detail.action, text: detail.text, at: now,
  } };
}

/** Wires the island's requests to the page. */
export function connect({ root, tiles, selected, projectLink, focusTask = () => false, storage = sessionStorage, go = (href) => location.assign(href) }) {
  updateScope(root, selected());
  root.addEventListener(ACTION_EVENT, (event) => {
    const workspace = selected();
    const s = updateScope(root, workspace);
    const admitted = admit(event.detail, workspace, Date.now(), s.answer);
    if (admitted?.kind === "open") tiles.open(admitted.section);
    if (admitted?.kind === "focus") focusTask(admitted.task_id);
    if (admitted?.kind === "prefill") {
      s.answer = null;
      storage.setItem(PREFILL_KEY, JSON.stringify(admitted.record));
      go(projectLink(workspace, admitted.record.task_id));
    }
  });
}

/** The workspace the assistant answers about: the selection, or else the first. */
export function effectiveWorkspace(workspaces, selected) {
  return workspaces.find((w) => w.id === selected) ?? workspaces[0] ?? null;
}

/** Shares the workspace selection with the island. */
export function share(root, workspaces, selected) {
  const workspace = effectiveWorkspace(workspaces, selected);
  updateScope(root, workspace);
  const detail = {
    workspaces: workspaces.map(({ id, label }) => ({ id, label })),
    selected: workspace?.id ?? "",
  };
  root.dataset.context = JSON.stringify(detail);
  root.dispatchEvent(new CustomEvent(CONTEXT_EVENT, { detail }));
}
