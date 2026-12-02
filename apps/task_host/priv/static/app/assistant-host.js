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
const exact = (o, keys) => o && typeof o === "object" && Object.keys(o).sort().join() === [...keys].sort().join();

/**
 * The admitted form of a chat request, or null.
 * `workspace` is the selected workspace descriptor (chapter, tenant, project).
 */
export function admit(detail, workspace, now) {
  if (exact(detail, ["type", "section"]) && detail.type === "open-section" && SECTIONS.has(detail.section))
    return { kind: "open", section: detail.section };
  if (exact(detail, ["type", "task_id"]) && detail.type === "focus-task" &&
      typeof detail.task_id === "string" && IDENTIFIER.test(detail.task_id))
    return { kind: "focus", task_id: detail.task_id };
  if (
    exact(detail, ["type", "task_id", "action", "text"]) && detail.type === "prefill" &&
    typeof detail.task_id === "string" && IDENTIFIER.test(detail.task_id) &&
    PREFILL_ACTIONS.has(detail.action) &&
    typeof detail.text === "string" && detail.text.trim() && detail.text.length <= 2000 &&
    workspace
  )
    return {
      kind: "prefill",
      record: {
        chapter: workspace.chapter_id, tenant: workspace.tenant_id, project: workspace.project_id,
        task_id: detail.task_id, action: detail.action, text: detail.text, at: now,
      },
    };
  return null;
}

/** Wires the island's requests to the page. */
export function connect({ root, tiles, selected, projectLink, focusTask = () => false, storage = sessionStorage, go = (href) => location.assign(href) }) {
  root.addEventListener(ACTION_EVENT, (event) => {
    const workspace = selected();
    const admitted = admit(event.detail, workspace, Date.now());
    if (admitted?.kind === "open") tiles.open(admitted.section);
    if (admitted?.kind === "focus") focusTask(admitted.task_id);
    if (admitted?.kind === "prefill") {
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
  const detail = {
    workspaces: workspaces.map(({ id, label }) => ({ id, label })),
    selected: effectiveWorkspace(workspaces, selected)?.id ?? "",
  };
  root.dataset.context = JSON.stringify(detail);
  root.dispatchEvent(new CustomEvent(CONTEXT_EVENT, { detail }));
}
