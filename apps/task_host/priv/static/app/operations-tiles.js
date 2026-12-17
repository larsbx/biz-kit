import { mountTiles, inPlace, tiled } from "./tiles.js";
import { leaf, split } from "./layout.js";

const $ = (selector) => document.querySelector(selector);
const sections = [
  ["workspaces", "Workspaces", $(".sidebar")],
  ["session", "Workspace & session", $(".topbar")],
  // Extract nested sections before mounting their original parents.
  ["status", "Connection status", $(".status-box")],
  ["overview", "View overview", $(".page-heading")],
  ["today", "On your radar today", $("#metric-today").closest(".metric")],
  ["overdue", "Past due", $("#metric-overdue").closest(".metric")],
  ["review", "Awaiting review", $("#metric-review").closest(".metric")],
  ["filters", "Search & category", $(".toolbar")],
  ["work", "Work & workflows", $(".work-panel")],
  ["task-detail", "Task details", $("#focused-task")],
  ["projects", "Open workspaces", $("#workspace-actions")],
  // The assistant's chat (assistant-host.js); hidden until the host answers.
  ["assistant", "Assistant", $("#assistant-panel")],
].map(([id, label, node]) => ({ id, label, node }));

// Work views can also be opened side by side, with the same workspace/search scope.
export const workViews = new Map(!tiled ? [] : [
  ["today", "Today"], ["upcoming", "Upcoming"], ["all", "All work"],
  ["review", "Review"], ["unscheduled", "Unscheduled"],
  ["completed", "Closed"], ["workflows", "Workflows"],
].map(([id, label]) => {
  const node = document.createElement("div");
  node.className = "work-panel";
  node.setAttribute("aria-live", "polite");
  sections.push({ id: "view-" + id, label, node });
  return [id, node];
}));

export const operationsTiles = tiled ? mountTiles({
  host: tiledHost(), sections, key: "biz-kit.operations.tiles.v1",
  defaultLayout: () => {
    const summary = split("h", 1 / 3, leaf("today"), split("h", .5, leaf("overdue"), leaf("review")));
    const tools = split("v", .35, leaf("filters"), split("v", .3, leaf("status"), leaf("projects")));
    const work = split("h", .72, leaf("work"), tools);
    const header = split("h", .5, leaf("overview"), leaf("session"));
    const page = split("h", .2, leaf("workspaces"), split("v", .2, header, split("v", .22, summary, work)));
    // A hidden assistant collapses out of view (tiles.js visibleTree).
    return split("h", .72, page, leaf("assistant"));
  },
}) : inPlace({ sections, toggle: $(".topbar-actions") });

// The desktop shell's page replaces the plain layout with a tiled #main.
function tiledHost() {
  const source = $(".shell");
  const host = document.createElement("div");
  host.id = "main";
  host.tabIndex = -1;
  host.setAttribute("role", "main");
  $("#main").id = "operations-source";
  source.before(host);
  source.hidden = true;
  return host;
}
