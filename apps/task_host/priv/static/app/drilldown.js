// Click-to-expand on the Operations page: what a task or workflow expands
// into, as data the page renders. Everything comes from the snapshot the page
// already holds; actions that change a record open the task's project page,
// where they are signed as before.
import { lifecycleLabel } from "./operations-view.js";
import { otherSteps } from "./view.js";

const terminal = new Set(["completed", "cancelled"]);

/** A new set with `key` added or removed; the original is left as it was. */
export function toggle(set, key) {
  const next = new Set(set);
  if (!next.delete(key)) next.add(key);
  return next;
}

/** The question "Ask the assistant" sends for a task. */
export const askAbout = (row) =>
  `Tell me about task ${row.id} (“${row.task.title || row.id}”) in ${row.workspace.label}: where it stands and what to do next.`;

/**
 * A task's expansion: what a card does not already show (due, where
 * `timingLabel(row)` is given, and done-when), todos with what each waits on,
 * predecessors, and next actions. `link(taskId)` comes from the page.
 */
export function taskDetail(row, { timingLabel = null, link }) {
  const { id, task, workspace } = row;
  const tasks = workspace.view?.tasks ?? {};
  const todos = Array.isArray(task.todos) ? task.todos : [];
  const titleOf = (todoId) => todos.find((t) => t.id === todoId)?.title ?? todoId;
  const openIds = new Set(todos.filter((t) => t.state === "open").map((t) => t.id));
  const predecessorIds = task.readiness?.predecessor_ids ?? task.blueprint?.predecessor_ids ?? [];
  const href = link(id);
  const live = !terminal.has(task.state);

  return {
    facts: [
      ["Due", timingLabel?.(row)],
      ["Done when", task.definition_of_done],
    ].filter(([, value]) => value),
    todos: todos.map((t) => ({
      title: t.title,
      state: t.state,
      waiting: (t.depends_on ?? []).filter((d) => openIds.has(d)).map(titleOf),
    })),
    predecessors: predecessorIds.map((p) => ({
      id: p,
      title: tasks[p]?.title || p,
      state: tasks[p] ? lifecycleLabel(tasks[p].state) : "Not visible",
    })),
    actions: [
      { label: "Open", href },
      ...otherSteps(id, { tasks: { [id]: task } }).map((s) => ({ label: s.label, href })),
      ...(live ? [{ label: "Add todo…", href }] : []),
    ],
    ask: askAbout(row),
  };
}

/** A workflow's expansion: its step names in order. */
export const workflowSteps = (workflow) =>
  (Array.isArray(workflow?.definitions) ? workflow.definitions : []).map((d) => d.title || d.name || d.id);
