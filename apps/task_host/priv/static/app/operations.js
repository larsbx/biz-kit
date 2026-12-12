import { workViews, operationsTiles } from "./operations-tiles.js";
import { connect, share, effectiveWorkspace } from "./assistant-host.js";
import { status as uiStatus, adopt } from "./components.js";
import {
  SnapshotState,
  taskRows,
  selectRows,
  metrics,
  lifecycleLabel,
  projectLink,
  timingLabel,
  workflowRows,
  metricMembers,
} from "./operations-view.js";
import { KnowledgeSuggestions, projectKnowledgeLink } from "./project-knowledge.js";
import { taskDetail, workflowSteps, toggle } from "./drilldown.js";

const $ = (id) => document.getElementById(id);
const state = new SnapshotState();
const params = new URLSearchParams(location.search);
const provider = params.get("provider") || "workos";
const options = {
  workspace: params.get("workspace") || "",
  category: params.get("category") || "",
  query: params.get("q") || "",
  tab: ["today", "upcoming", "all", "review", "unscheduled", "completed", "workflows"].includes(params.get("tab")) ? params.get("tab") : "today",
};
// A URL naming a work view or a search is itself an explicit request.
let workRequested = (params.has("tab") && params.get("tab") === options.tab) || Boolean(options.query);
let focusedTaskKey = null;
$("search").value = options.query;
let request = null;
let poll = null;
let signedOut = false;
let logoutPending = false;
let previousPrincipal = null;
let lastUpdated = null;
let unavailable = "Connecting to your workspaces…";
const knowledgeSuggestions = new KnowledgeSuggestions({ principal: () => state.value?.principal, provider });

const tabs = {
  today: [
    "Today",
    "Overdue, due today, scheduled today, or in progress.",
    "Today’s work",
  ],
  upcoming: [
    "Upcoming",
    "Scheduled work and deadlines in the next seven days.",
    "Next seven days",
  ],
  all: [
    "All work",
    "Everything still open across your selected workspaces.",
    "Active work",
  ],
  review: [
    "Review",
    "Submitted evidence waiting for a review. Open the task to see your available actions.",
    "Awaiting evidence review",
  ],
  unscheduled: [
    "Unscheduled",
    "Active work without a schedule or due date.",
    "Work to plan",
  ],
  completed: [
    "Closed work",
    "Completed and cancelled tasks, with their recorded lifecycle states.",
    "Closed work",
  ],
  workflows: [
    "Workflows",
    "Reusable workflows available in your projects. Open a project to start a run.",
    "Workflow templates",
  ],
};

function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  Object.assign(node, attrs);
  node.append(
    ...children.filter((child) => child !== null && child !== undefined),
  );
  return node;
}

// -- click to expand (drilldown.js) ----------------------------------------
// Which numbers, tasks and workflows are open. Kept across the 15-second
// refresh, which rebuilds the cards; focus returns to the toggle used.
let expanded = new Set();
let chatAt = null; // where the chat is open: { place, key } (placeChat)
let refocus = null;

function flip(key) {
  expanded = toggle(expanded, key);
  if (chatAt?.key === key && !expanded.has(key)) chatAt = null; // collapsing the task docks its chat
  refocus = key;
  render();
}

// A chevron; `label` is its accessible name. Rows pass their visible text.
function toggleButton(key, label, className = "drill-toggle", text = "") {
  const button = el("button", { type: "button", className, textContent: text, title: label });
  if (!text) button.setAttribute("aria-label", label);
  button.dataset.toggle = key;
  button.setAttribute("aria-expanded", String(expanded.has(key)));
  button.addEventListener("click", () => flip(key));
  return button;
}

// The chat opens in the panel it is asked from: one conversation, moved
// under the task that asked (`chatAt`), until it is docked back in its tile
// or that task is collapsed.
// Held directly: a re-render detaches it, and lookup by id would then miss it.
const chatRootNode = $("assistant-root");
const chatRoot = () => chatRootNode;

function askAssistant(text, place, key) {
  chatAt = { place, key };
  render();
  // A panel too short for the chat is zoomed to fill the page (Esc restores).
  const slot = chatRoot().closest("[data-chat-slot]");
  const panel = slot?.closest(".section-tile-body");
  if (panel && panel.clientHeight < slot.offsetHeight + 80) operationsTiles.zoom(panelOf(place));
  slot?.scrollIntoView({ block: "nearest" });
  chatRoot().dispatchEvent(new CustomEvent("bizkit:assistant-ask", { detail: { text } }));
}

const panelOf = (place) => (place.startsWith("metric-") ? place.slice("metric-".length) : place);

function dockChat() {
  chatAt = null;
  operationsTiles.zoom(null);
  render();
  operationsTiles.open("assistant");
}

function chatSlot() {
  const close = el("button", { type: "button", className: "drill-toggle chat-dock", title: "Back to the Assistant tile" });
  close.setAttribute("aria-label", "Back to the Assistant tile");
  close.addEventListener("click", dockChat);
  const slot = el("div", { className: "inline-chat" }, el("div", { className: "inline-chat-bar" }, el("span", { textContent: "Assistant" }), close));
  slot.dataset.chatSlot = "";
  return slot;
}

// Moves the chat's root node (React keeps its state) and keeps the caret
// where it was, so the 15-second refresh never interrupts typing.
function placeChat() {
  const root = chatRoot();
  // Without its slot (a refresh in flight, a filter hiding the task) the chat
  // waits in its tile and returns when the slot does.
  const slot = chatAt && document.querySelector("[data-chat-slot]");
  const home = slot ?? $("assistant-panel");
  $("assistant-away").hidden = !slot;
  if (root.parentElement === home) return;
  const active = root.contains(document.activeElement) ? document.activeElement : null;
  const range = active && "selectionStart" in active ? [active.selectionStart, active.selectionEnd] : null;
  home.append(root);
  if (active) {
    active.focus({ preventScroll: true });
    if (range) active.setSelectionRange(...range);
  }
}

// In a list, a task also gets its due and "Open"; a card shows both already.
function detailNode(row, timeZone, { inList = false, place } = {}) {
  const d = taskDetail(row, {
    timingLabel: inList ? (r) => timingLabel(r, timeZone) : null,
    link: (taskId) => projectLink(row.workspace, { taskId, provider }),
  });
  const list = (title, items) =>
    items.length ? el("section", {}, el("h4", { textContent: title }), el("ul", {}, ...items)) : null;
  return el(
    "div",
    { className: "drill" },
    row.task.description ? el("p", { className: "task-description", textContent: row.task.description }) : null,
    row.stage ? el("p", { className: "stage", textContent: row.stage }) : null,
    el("dl", {}, ...d.facts.flatMap(([k, v]) => [el("dt", { textContent: k }), el("dd", { textContent: v })])),
    list("Todos", d.todos.map((t) =>
      el("li", { className: t.state === "open" ? "" : "muted", textContent:
        `${t.state === "done" ? "✓" : t.state === "open" ? "○" : "–"} ${t.title}${t.waiting.length ? ` (after ${t.waiting.join(", ")})` : ""}` }))),
    list("After", d.predecessors.map((p) => el("li", { textContent: `${p.title} (${p.state})` }))),
    el(
      "div",
      { className: "drill-actions" },
      ...d.actions.slice(inList ? 0 : 1).map((a) => el("a", { className: "button quiet", href: a.href, textContent: a.label })),
      $("assistant-panel").hidden
        ? null
        : Object.assign(el("button", { type: "button", className: "button quiet", textContent: "Ask", title: "Ask the assistant about this task" }), {
            onclick: () => askAssistant(d.ask, place, `task:${row.key}`),
          }),
    ),
    chatAt?.place === place && chatAt.key === `task:${row.key}` ? chatSlot() : null,
  );
}

/** A specific task request opens that record alone, never an All work listing. */
export function focusTask(taskId) {
  const matches = taskRows(state.value).filter(
    (r) => r.id === taskId &&
      (!options.workspace || r.workspace.id === options.workspace) &&
      (!options.category || r.workspace.category === options.category),
  );
  if (matches.length !== 1) return false;
  const [row] = matches;
  return focusRecord(row.key);
}

// Direct UI selections carry the full scoped record key, never a bare task ID.
function focusRecord(key) {
  const row = taskRows(state.value).find((r) => r.key === key &&
    (!options.workspace || r.workspace.id === options.workspace) &&
    (!options.category || r.workspace.category === options.category));
  if (!row) return false;
  focusedTaskKey = row.key;
  if (chatAt?.place === "task-detail" && chatAt.key !== `task:${row.key}`) chatAt = null;
  render();
  operationsTiles.open("task-detail");
  $("focused-task").querySelector("h3")?.focus();
  return true;
}

function clearFocusedTask() {
  focusedTaskKey = null;
  if (chatAt?.place === "task-detail") chatAt = null;
  $("focused-task").hidden = true;
  $("focused-task").replaceChildren();
}

function renderFocusedTask(rows, timeZone) {
  const row = rows.find((r) => r.key === focusedTaskKey);
  if (!row) {
    // Remove only the focused task; shared chat cleanup is handled by placeChat.
    clearFocusedTask();
    return;
  }
  const target = $("focused-task");
  const title = el("h3", { textContent: row.task.title || row.id, tabIndex: -1 });
  const close = el("button", { type: "button", className: "bk-button", textContent: "Close task" });
  close.addEventListener("click", () => { clearFocusedTask(); render(); operationsTiles.refresh(); $("view-tabs").querySelector("button")?.focus(); });
  target.replaceChildren(
    el("div", { className: "list-heading" }, title, close),
    el("p", { className: "task-meta", textContent: row.workspace.label }),
    uiStatus(lifecycleLabel(row.task.state)),
    detailNode(row, timeZone, { inList: true, place: "task-detail" }),
  );
  target.hidden = false;
}

function renderMetricDrills(rows, timeZone) {
  for (const id of ["today", "overdue", "review"]) {
    const box = $(`metric-${id}`).closest(".metric");
    const trigger = box.querySelector(".bk-readout-action");
    const results = $(`metric-${id}-results`);
    results.querySelector(".metric-drill")?.remove();
    const members = metricMembers(rows, id);
    const key = `metric:${id}`;
    const open = expanded.has(key);
    trigger.disabled = false;
    trigger.setAttribute("aria-expanded", String(open));
    trigger.querySelector(".bk-readout-link").textContent = open ? "Hide tasks" : "View tasks";
    const drill = el("div", { className: "metric-drill" });
    if (open) {
      drill.append(members.length
        ? el("ul", { className: "metric-list" }, ...members.map((row) => {
            const taskKey = `task:${row.key}`;
            return el("li", {},
              toggleButton(taskKey, "Details", "drill-row", row.task.title || row.id),
              expanded.has(taskKey) ? detailNode(row, timeZone, { inList: true, place: `metric-${id}` }) : null);
          }))
        : el("p", { className: "metric-note", textContent: "No tasks match this summary." }));
      results.append(drill);
    }
  }
}

function setStatus(message, error = false) {
  $("status").textContent = message;
  $("status").className = error ? "error" : "";
}

function empty(title, detail) {
  return el(
    "div",
    { className: "empty" },
    el("h3", { textContent: title }),
    el("p", { textContent: detail }),
  );
}

function resetFilters() {
  workRequested = false;
  clearFocusedTask();
  options.workspace = "";
  options.category = "";
  options.query = "";
  $("search").value = "";
}

function clear(message) {
  knowledgeSuggestions.clear(message);
  state.clear();
  lastUpdated = null;
  unavailable = message;
  $("settings-content").replaceChildren();
  if ($("settings-dialog").open) $("settings-dialog").close();
  render();
}

function workspaceButton(label, id, count) {
  const button = el(
    "button",
    {
      type: "button",
      className: `workspace-button${options.workspace === id ? " active" : ""}`,
    },
    el("span", { className: "workspace-dot", ariaHidden: "true" }),
    el("span", { className: "workspace-label", textContent: label }),
    el("span", { className: "workspace-count", textContent: String(count) }),
  );
  button.dataset.workspace = id;
  button.setAttribute("aria-pressed", String(options.workspace === id));
  button.onclick = () => {
    options.workspace = id;
    // Selecting a workspace is a request to see its work, not just a filter.
    options.category = "";
    options.tab = "all";
    workRequested = true;
    clearFocusedTask();
    if (chatAt) chatAt = null;
    render();
    operationsTiles.open("work");
    $("workspace-list").querySelector(`[data-workspace="${CSS.escape(id)}"]`)?.focus();
  };
  return button;
}

function card(row, timeZone, place) {
  const { task, workspace } = row;
  const tone = task.state === "completed" ? "ok" : task.state === "in_progress" ? "info" : "neutral";
  const lifecycle = uiStatus(lifecycleLabel(task.state), tone);
  lifecycle.classList.add("badge");
  if (task.state === "in_progress") lifecycle.classList.add("progress");
  const badges = [lifecycle];
  if (row.timing.overdue) {
    const overdue = uiStatus("Past due", "warn");
    overdue.classList.add("badge", "warning");
    badges.push(overdue);
  }
  const node = el(
    "article",
    { className: "task-card" },
    el(
      "div",
      {},
      el(
        "div",
        { className: "task-meta" },
        el("span", {
          className: "workspace-tag",
          textContent: workspace.label,
        }),
        el("span", { textContent: workspace.category }),
      ),
      el(
        "div",
        { className: "task-title-line" },
        el("h3", { textContent: task.title || row.id }),
        ...badges,
      ),
      el("div", { className: "timing", textContent: timingLabel(row, timeZone) }),
    ),
    el(
      "div",
      { className: "card-actions" },
      el("button", { type: "button", className: "bk-button", textContent: "Inspect task", onclick: () => focusRecord(row.key) }),
      toggleButton(`task:${row.key}`, "Details", "drill-toggle task-details-toggle", "Details"),
      el("a", {
        className: "button bk-button",
        href: projectLink(workspace, { taskId: row.id, provider }),
        textContent: "Open task",
      }),
    ),
    knowledgeSuggestions.disclosure(workspace, { task_id: row.id }),
    expanded.has(`task:${row.key}`) ? detailNode(row, timeZone, { place }) : null,
  );
  adopt(node, "panel");
  node.dataset.taskKey = row.key;
  return node;
}

function workflowCard(row) {
  const key = `workflow:${JSON.stringify([row.workspace.id, row.id])}`;
  const steps = Array.isArray(row.workflow.definitions)
    ? row.workflow.definitions.length
    : 0;
  return el(
    "article",
    { className: "task-card" },
    el(
      "div",
      {},
      el(
        "div",
        { className: "task-meta" },
        el("span", {
          className: "workspace-tag",
          textContent: row.workspace.label,
        }),
        el("span", { textContent: row.workspace.category }),
      ),
      el("h3", { textContent: row.workflow.name || row.id }),
      el("p", {
        className: "task-description",
        textContent: `${steps} steps · ${row.workflow.roadmap_name || "Workflow"}`,
      }),
    ),
    el(
      "div",
      { className: "card-actions" },
      toggleButton(key, "Steps"),
      el("a", {
        className: "button",
        href: projectLink(row.workspace, {
          provider,
          section: "workflow-heading",
        }),
        textContent: "Open workflow",
      }),
    ),
    knowledgeSuggestions.disclosure(row.workspace, { roadmap_key: row.workflow.roadmap_key, workflow_id: row.workflow.workflow_id }),
    expanded.has(key)
      ? el("ol", { className: "drill" }, ...workflowSteps(row.workflow).map((step) => el("li", { textContent: step })))
      : null,
  );
}

function viewNodes(snapshot, tab, rows = taskRows(snapshot), place = `view-${tab}`) {
  let nodes;
  if (tab === "workflows") {
    const query = options.query.trim().toLocaleLowerCase();
    const workflows = workflowRows(
      snapshot,
      options.workspace,
      options.category,
    ).filter(
      (r) =>
        !query ||
        [r.workflow.name, r.workflow.roadmap_name, r.workspace.label].some(
          (v) =>
            String(v ?? "")
              .toLocaleLowerCase()
              .includes(query),
        ),
    );
    nodes = workflows.map(workflowCard);
  } else
    nodes = selectRows(rows, { ...options, tab }).map((row) =>
      card(row, snapshot.time_zone, place),
    );

  return nodes;
}

function renderWorkViews(snapshot) {
  for (const [tab, node] of workViews) {
    const nodes = snapshot ? viewNodes(snapshot, tab) : [];
    node.replaceChildren(...(nodes.length ? nodes : [empty(
      snapshot ? "Nothing in this view" : "Your work will appear here",
      snapshot ? "Choose another workspace or change your search." : unavailable,
    )]));
  }
}

function render() {
  knowledgeSuggestions.beginRender();
  const navigation = new URLSearchParams({ provider });
  for (const [key, value] of [["workspace", options.workspace], ["category", options.category], ["q", options.query], ["tab", workRequested ? options.tab : ""]]) {
    if (value) navigation.set(key, value);
  }
  $("knowledge-link").href = `/operations/knowledge?${new URLSearchParams({ provider, back: navigation.toString() })}`;
  const snapshot = state.value;
  const [title, description, heading] = tabs[options.tab];
  $("view-title").textContent = title;
  $("view-description").textContent = description;
  $("list-title").textContent = heading;
  for (const button of $("view-tabs").querySelectorAll("button")) {
    if (workRequested && button.dataset.tab === options.tab)
      button.setAttribute("aria-current", "page");
    else button.removeAttribute("aria-current");
    button.setAttribute("aria-controls", "task-list");
    button.setAttribute("aria-expanded", String(workRequested && button.dataset.tab === options.tab));
  }
  $("task-list").hidden = !workRequested;
  $("work-list-heading").hidden = !workRequested;
  $("work-overview-hint").hidden = workRequested;
  $("task-list").setAttribute("aria-busy", "false");
  if (!snapshot) {
    share(chatRoot(), [], "");
    renderWorkViews(null);
    clearFocusedTask();
    $("operations-title").textContent = "Operations";
    document.title = "Operations · Biz-kit";
    $("workspace-list").replaceChildren();
    $("workspace-actions").replaceChildren();
    $("category-filter").replaceChildren(
      el("option", { value: "", textContent: "All categories" }),
    );
    $("task-list").replaceChildren(...(workRequested ? [empty("Your work will appear here", unavailable)] : []));
    $("result-count").textContent = "";
    $("date-label").textContent = "";
    $("time-zone").textContent = "";
    for (const id of ["today", "overdue", "review"]) {
      $(`metric-${id}`).textContent = "—";
      const trigger = $(`metric-${id}`).closest("button");
      trigger.disabled = true;
      trigger.setAttribute("aria-expanded", "false");
      trigger.querySelector(".bk-readout-link").textContent = "Tasks unavailable";
      $(`metric-${id}-results`).querySelector(".metric-drill")?.remove();
    }
    knowledgeSuggestions.endRender();
    placeChat();
    return;
  }

  if (!snapshot.workspaces.some((w) => w.id === options.workspace))
    options.workspace = "";
  const categories = [
    ...new Set(snapshot.workspaces.map((w) => w.category)),
  ].sort();
  if (!categories.includes(options.category)) options.category = "";
  $("category-filter").replaceChildren(
    el("option", { value: "", textContent: "All categories" }),
    ...categories.map((category) =>
      el("option", { value: category, textContent: category }),
    ),
  );
  $("category-filter").value = options.category;
  $("operations-title").textContent = snapshot.title;
  document.title = `${snapshot.title} · Biz-kit`;
  $("date-label").textContent = new Intl.DateTimeFormat(undefined, {
    timeZone: snapshot.time_zone,
    weekday: "long",
    month: "long",
    day: "numeric",
  }).format(Date.now());
  $("time-zone").textContent = snapshot.time_zone;
  renderWorkViews(snapshot);
  const rows = taskRows(snapshot);
  $("workspace-list").replaceChildren(
    workspaceButton("All workspaces", "", metrics(rows).active),
    ...snapshot.workspaces.map((w) =>
      workspaceButton(
        w.label,
        w.id,
        metrics(rows.filter((r) => r.workspace.id === w.id)).active,
      ),
    ),
  );

  const scoped = rows.filter(
    (r) =>
      (!options.workspace || r.workspace.id === options.workspace) &&
      (!options.category || r.workspace.category === options.category),
  );
  const counts = metrics(scoped);
  for (const id of ["today", "overdue", "review"])
    $(`metric-${id}`).textContent = String(counts[id]);
  renderMetricDrills(scoped, snapshot.time_zone);
  renderFocusedTask(scoped, snapshot.time_zone);
  const nodes = workRequested ? viewNodes(snapshot, options.tab, rows, "work") : [];

  $("result-count").textContent =
    `${nodes.length} ${options.tab === "workflows" ? "workflows" : "tasks"}`;
  if (!workRequested) {
    $("task-list").replaceChildren();
    $("result-count").textContent = "";
  } else if (!snapshot.workspaces.length) {
    $("task-list").replaceChildren(
      empty(
        "No workspaces available",
        "Your administrator can connect existing projects to this view and grant you the appropriate access.",
      ),
    );
  } else if (!nodes.length) {
    const detail = options.query
      ? "Try a different search or select another workspace."
      : options.tab === "today"
        ? "Nothing is due, scheduled, or in progress today. Open All work to see other active tasks."
        : options.tab === "workflows"
          ? "Workflows appear here after a project adopts a blueprint. Open its project to manage available workflows."
          : "There is no work matching this view. Choose another view or workspace.";
    $("task-list").replaceChildren(empty("Nothing in this view", detail));
  } else $("task-list").replaceChildren(...nodes);

  $("workspace-actions").replaceChildren(
    ...snapshot.workspaces
      .filter(
        (w) =>
          (!options.workspace || w.id === options.workspace) &&
          (!options.category || w.category === options.category),
      )
      .map((w) =>
        el(
          "div",
          { className: "workspace-card" },
          el("h3", { textContent: w.label }),
          el("a", {
            href: projectLink(w, { provider }),
            textContent: "Open workspace →",
          }),
          w.knowledge ? el("p", { className: "workspace-knowledge" },
            el("a", {
              href: projectKnowledgeLink(w, { provider }),
              textContent: `Project knowledge: ${w.knowledge.pending_count} pending approval · ${w.knowledge.approved_count} approved`,
            })) : null,
          w.has_infrastructure_review === true
            ? el(
                "p",
                {},
                el("a", {
                  href: `/operations/workspaces/${encodeURIComponent(w.id)}/infrastructure-review`,
                  textContent: "Review infrastructure evidence",
                }),
              )
            : null,
        ),
      ),
  );
  knowledgeSuggestions.endRender();
  share(chatRoot(), snapshot?.workspaces ?? [], options.workspace);
  placeChat();
  if (refocus) {
    document.querySelector(`[data-toggle="${CSS.escape(refocus)}"]`)?.focus();
    refocus = null;
  }
}

async function refresh() {
  if (document.hidden || signedOut || logoutPending) return;
  request?.abort();
  const controller = new AbortController();
  request = controller;
  const generation = state.begin();
  const timeout = setTimeout(() => controller.abort(), 10_000);
  $("refresh").disabled = true;
  try {
    const response = await fetch("/api/v1/operations", {
      credentials: "same-origin",
      cache: "no-store",
      signal: controller.signal,
      headers: { accept: "application/json" },
    });
    if (!state.current(generation)) return;
    if (response.status === 401) {
      clear("Sign in to see the projects you can access.");
      $("sign-in").hidden = false;
      $("sign-out").hidden = true;
      $("session-label").textContent = "";
      setStatus("Sign in to continue");
      return;
    }
    if (!response.ok)
      throw new Error(
        response.status === 503
          ? "The operations configuration is unavailable. Ask your administrator to check it."
          : "Could not refresh your workspaces. Try Refresh again.",
      );
    const value = await response.json();
    if (!state.accept(generation, value)) return;
    if (previousPrincipal !== null && previousPrincipal !== value.principal) {
      resetFilters(); knowledgeSuggestions.clear();
    }
    previousPrincipal = value.principal;
    lastUpdated = Date.now();
    $("sign-in").hidden = true;
    $("sign-out").hidden = false;
    $("session-label").textContent = "Signed in";
    setStatus(
      `Updated ${new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit", second: "2-digit" }).format(lastUpdated)}`,
    );
    render();
    knowledgeSuggestions.refreshOpen();
    if ($("settings-dialog").open) renderSettings();
  } catch (error) {
    if (!state.current(generation)) return;
    const message =
      error.name === "AbortError"
        ? "The refresh timed out. Your work will reload when the connection returns."
        : error.message;
    clear(message);
    setStatus("Workspaces unavailable · retrying", true);
  } finally {
    clearTimeout(timeout);
    if (request === controller) {
      request = null;
      $("refresh").disabled = logoutPending;
    }
  }
}

function renderSettings() {
  const snapshot = state.value;
  $("settings-content").replaceChildren(
    ...(snapshot
      ? [
          el("p", { textContent: `Display timezone: ${snapshot.time_zone}` }),
          ...snapshot.workspaces.map((w) =>
            el(
              "div",
              { className: "setting-row" },
              el("strong", { textContent: w.label }),
              el("p", { textContent: w.category }),
              el("code", {
                textContent: `${w.chapter_id} / ${w.tenant_id} / ${w.project_id}`,
              }),
            ),
          ),
        ]
      : [
          el("p", {
            textContent:
              "Sign in and refresh to see your available workspace settings.",
          }),
        ]),
  );
}

$("sign-in").href = `/auth/${encodeURIComponent(provider)}/login`;
$("refresh").onclick = () => {
  if (!logoutPending) {
    signedOut = false;
    refresh();
  }
};
$("search").oninput = () => {
  options.query = $("search").value;
  workRequested = true;
  if ($("task-list").closest(".section-tile")?.hidden) {
    operationsTiles.open("work");
    $("search").focus();
  }
  render();
};
$("category-filter").onchange = () => {
  options.category = $("category-filter").value;
  render();
};
$("view-tabs").onclick = (event) => {
  const button = event.target.closest("button[data-tab]");
  if (button && Object.hasOwn(tabs, button.dataset.tab)) {
    options.tab = button.dataset.tab;
    workRequested = true;
    render();
  }
};
$("hide-work").onclick = () => {
  workRequested = false;
  if (chatAt?.place === "work") chatAt = null;
  render();
  $("view-tabs").querySelector(`button[data-tab="${options.tab}"]`)?.focus();
};
$("settings").onclick = () => {
  renderSettings();
  $("settings-dialog").showModal();
};
$("settings-top").onclick = $("settings").onclick;
$("close-settings").onclick = () => $("settings-dialog").close();
$("sign-out").onclick = async () => {
  if (logoutPending) return;
  logoutPending = true;
  $("refresh").disabled = true;
  signedOut = true;
  request?.abort();
  clear("Signed out. Sign in when you are ready to return.");
  resetFilters();
  previousPrincipal = null;
  $("sign-out").hidden = true;
  $("sign-in").hidden = false;
  $("session-label").textContent = "";
  setStatus("Signing out…");
  try {
    const result = await fetch("/auth/logout", {
      method: "POST",
      credentials: "same-origin",
      cache: "no-store",
    });
    if (!result.ok) throw new Error("Logout failed");
    clear("Signed out. Sign in when you are ready to return.");
    setStatus("Signed out");
  } catch {
    setStatus("Could not end your session. Try Sign out again.", true);
    $("sign-out").hidden = false;
  } finally {
    logoutPending = false;
    $("refresh").disabled = false;
  }
};

document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    request?.abort();
    clear("Return to this page to refresh your workspaces.");
  } else refresh();
});
window.addEventListener("pagehide", () => {
  request?.abort();
  clearInterval(poll);
  clear("Refresh to reconnect to your workspaces.");
});
window.addEventListener("pageshow", (event) => {
  if (event.persisted) {
    clearInterval(poll);
    poll = setInterval(refresh, 15_000);
    refresh();
  }
});
// The entire count card is the disclosure. One native target for touch and keyboard.
for (const id of ["today", "overdue", "review"]) {
  const trigger = $(`metric-${id}`).closest("button");
  trigger.addEventListener("click", () => {
    const key = `metric:${id}`;
    flip(key);
    if (expanded.has(key))
      $(`metric-${id}-results`).scrollIntoView({ block: "nearest" });
  });
}
render();
refresh();
poll = setInterval(refresh, 15_000);

// The assistant tile (assistant-host.js): shown, and its 3.6 MB island
// loaded, only when this host has a model configured.
connect({
  root: chatRoot(),
  tiles: operationsTiles,
  focusTask,
  selected: () => effectiveWorkspace(state.value?.workspaces ?? [], options.workspace),
  projectLink: (workspace, taskId) => projectLink(workspace, { taskId, provider }),
});
fetch("/api/v1/assistant", { credentials: "same-origin", cache: "no-store" })
  .then((response) => {
    if (response.status !== 204) return;
    const style = Object.assign(document.createElement("link"), { rel: "stylesheet", href: "/app/assistant.css" });
    document.head.append(style);
    $("assistant-panel").hidden = false;
    return import("/app/assistant.js");
  })
  .catch(() => { /* the page works without the assistant */ });
