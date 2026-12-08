// The project page's side of an assistant prefill (see assistant-host.js):
// taken once on load, only for this project and only while fresh. It fills
// the text of the person's own prompt for that task and action; the command
// is still decoded, checked and signed when the person chooses it.
import { PREFILL_KEY, PREFILL_TTL_MS, PREFILL_ACTIONS } from "./assistant-host.js";

export function takePrefill(storage, scope, now) {
  let record = null;
  try {
    record = JSON.parse(storage.getItem(PREFILL_KEY) ?? "null");
  } catch {
    record = null;
  }
  storage.removeItem(PREFILL_KEY);
  const fresh = record && typeof record.at === "number" && now - record.at >= 0 && now - record.at <= PREFILL_TTL_MS;
  const here = record && record.chapter === scope.chapter && record.tenant === scope.tenant && record.project === scope.project;
  const shaped = record && PREFILL_ACTIONS.has(record.action) && typeof record.task_id === "string" && typeof record.text === "string";
  return fresh && here && shaped ? { task_id: record.task_id, action: record.action, text: record.text } : null;
}

/** The suggested text for this task and action, used at most once. */
export function prefilled(holder, taskId, action) {
  const p = holder.current;
  if (!p || p.task_id !== taskId || p.action !== action) return "";
  holder.current = null;
  return p.text;
}
