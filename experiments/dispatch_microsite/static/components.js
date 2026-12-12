// Biz-kit UI — original, dependency-free, native DOM component primitives.
// The caller owns data, permissions, submission, validation and persistence.
// No HTML interpolation, fetching, IPC, storage, hidden side effects or UI remounts.
const tones = new Set(["neutral", "info", "ok", "warn", "bad"]);
const variants = new Set(["default", "primary", "quiet", "compact"]);
export const toneOf = (value) => tones.has(value) ? value : "neutral";
export const variantOf = (value) => variants.has(value) ? value : "default";
const parts = new Set(["button", "panel", "panel-head", "panel-body", "readout", "label", "value", "caption", "status", "field", "control", "choice", "table", "alert", "progress", "timeline", "checklist", "toolbar", "meter", "series", "dialog"]);
const text = (value) => String(value ?? "");
let elementSequence = 0;
function uniqueId() {
  let id;
  do { id = "bk-component-" + ++elementSequence; } while (document.getElementById(id));
  return id;
}
function node(tag, className, content) {
  const el = document.createElement(tag);
  if (className) el.className = className;
  if (content !== undefined) el.textContent = text(content);
  return el;
}
function append(el, children) {
  for (const child of children.flat()) {
    if (child == null) continue;
    el.append(child instanceof Node ? child : document.createTextNode(text(child)));
  }
  return el;
}
/** Adopt an existing element without changing identity, children or listeners. */
export function adopt(el, part, {tone, variant} = {}) {
  if (!parts.has(part)) throw new TypeError("Unknown Biz-kit component");
  el.classList.add("bk-" + part);
  if (tone !== undefined) el.dataset.bkTone = toneOf(tone);
  if (variant !== undefined) el.dataset.bkVariant = variantOf(variant);
  return el;
}
export function button(label, {name, onClick, variant = "default", disabled = false} = {}) {
  const el = adopt(node("button", "", label), "button", {variant});
  el.type = "button"; // signing/forms require explicit host-owned submission.
  el.disabled = Boolean(disabled);
  if (name) el.setAttribute("aria-label", name);
  if (onClick) el.addEventListener("click", onClick);
  return el;
}
/** The one persisted appearance control; presentation.js owns its state. */
export function themeToggle() {
  const el = node("button");
  el.type = "button";
  el.setAttribute("data-biz-theme-toggle", "");
  el.setAttribute("aria-pressed", String(document.documentElement.dataset.uiTheme === "evangelion"));
  el.setAttribute("aria-label", "Visual theme (pressed for Evangelion-inspired)");
  el.append(node("span", "", "OpenBridge-inspired"), node("span", "", "Evangelion-inspired"));
  return el;
}
export function panel(title, content = [], {actions = [], level = 2} = {}) {
  if (![2, 3, 4, 5, 6].includes(level)) throw new RangeError("Invalid heading level");
  const box = adopt(node("section"), "panel");
  const head = adopt(node("header"), "panel-head");
  const heading = node("h" + level, "", title);
  heading.id = uniqueId();
  box.setAttribute("aria-labelledby", heading.id);
  head.append(heading);
  append(head, actions);
  const body = append(adopt(node("div"), "panel-body"), content);
  box.append(head, body);
  return box;
}
/** Readouts with a destination are native buttons; passive measurements remain text. */
export function readout(label, value, {unit = "", caption = "", tone = "neutral", onActivate, actionLabel = "View details", disabled = false} = {}) {
  const actionable = typeof onActivate === "function";
  const box = adopt(node(actionable ? "button" : "div"), "readout", {tone});
  if (actionable) {
    box.type = "button";
    box.classList.add("bk-readout-action");
    box.disabled = Boolean(disabled);
    box.addEventListener("click", onActivate);
  }
  const labelNode = adopt(node("span", "", label), "label");
  const data = adopt(node("strong", "", value == null ? "—" : value), "value");
  data.dataset.bkValue = "";
  const line = node("span", "bk-value-line");
  line.append(data, node("span", "bk-unit", unit));
  box.append(labelNode, line, adopt(node("span", "", caption), "caption"));
  if (actionable) box.append(node("span", "bk-readout-link", actionLabel));
  return box;
}
export function setReadout(box, value, tone) {
  box.querySelector("[data-bk-value]").textContent = value == null ? "—" : text(value);
  if (tone !== undefined) box.dataset.bkTone = toneOf(tone);
}
export function status(label, tone = "neutral", {live = false} = {}) {
  const el = adopt(node("span", "", label), "status", {tone});
  // Static labels never claim to be live alerts.
  if (live) el.setAttribute("role", "status");
  return el;
}
export function validateProgress(value, max = 100) {
  if (!Number.isFinite(max) || max <= 0 || (value !== null && (!Number.isFinite(value) || value < 0 || value > max))) {
    throw new RangeError("Progress must be between zero and a positive maximum");
  }
}
export function progress(label, value, {max = 100, tone = "info"} = {}) {
  validateProgress(value, max);
  const box = adopt(node("div"), "progress", {tone});
  const header = node("div", "bk-progress-head");
  const valueText = node("span", "bk-progress-value");
  header.append(adopt(node("span", "", label), "label"), valueText);
  const meter = node("progress");
  meter.setAttribute("aria-label", text(label));
  box.append(header, meter);
  setProgress(box, value, max, tone);
  return box;
}
export function setProgress(box, value, max = 100, tone) {
  validateProgress(value, max);
  const meter = box.querySelector("progress");
  meter.max = max;
  if (value === null) meter.removeAttribute("value");
  else meter.value = value;
  const label = value === null ? "Unknown" : max === 100 ? text(value) + "%" : text(value) + " / " + text(max);
  box.querySelector(".bk-progress-value").textContent = label;
  if (tone !== undefined) box.dataset.bkTone = toneOf(tone);
}
/** Native buttons, not a faux tab widget. The caller decides whether to select. */
export function choices(label, items, {selected, onSelect} = {}) {
  const group = adopt(node("div"), "choice");
  group.setAttribute("role", "group");
  group.setAttribute("aria-label", text(label));
  const ids = new Set();
  for (const item of items) {
    if (typeof item.id !== "string" || ids.has(item.id)) throw new TypeError("Choice IDs must be unique strings");
    ids.add(item.id);
    const b = button(item.label, {variant: "quiet", disabled: item.disabled, onClick: () => onSelect?.(item.id)});
    b.dataset.bkChoice = item.id;
    group.append(b);
  }
  setChoice(group, selected);
  return group;
}
export function setChoice(group, selected) {
  for (const b of group.querySelectorAll("[data-bk-choice]")) b.setAttribute("aria-pressed", String(b.dataset.bkChoice === selected));
}
export function field(label, {type = "text", value = "", placeholder = "", help = "", onInput, disabled = false} = {}) {
  if (!["text", "search", "email", "number", "date", "password"].includes(type)) throw new TypeError("Unsupported input type");
  const box = adopt(node("div"), "field");
  const input = adopt(node("input"), "control");
  input.type = type;
  input.value = text(value); input.placeholder = text(placeholder); input.disabled = Boolean(disabled);
  input.id = uniqueId();
  const caption = adopt(node("label", "", label), "label");
  caption.htmlFor = input.id;
  box.append(caption, input);
  if (help) {
    const hint = adopt(node("span", "", help), "caption");
    hint.id = uniqueId();
    input.setAttribute("aria-describedby", hint.id); box.append(hint);
  }
  if (onInput) input.addEventListener("input", () => onInput(input.value));
  return box;
}
export function table(caption, columns, rows) {
  if (rows.some(row => row.length !== columns.length)) throw new RangeError("Table row does not match columns");
  const frame = node("div", "bk-table-frame");
  const grid = adopt(node("table"), "table");
  grid.append(node("caption", "", caption));
  const h = node("tr");
  for (const column of columns) { const th = node("th", "", column); th.scope = "col"; h.append(th); }
  const head = node("thead"); head.append(h);
  const body = node("tbody");
  for (const row of rows) {
    const tr = node("tr");
    for (const cell of row) {
      const td = node("td");
      append(td, [cell]); tr.append(td);
    }
    body.append(tr);
  }
  grid.append(head, body); frame.append(grid); return frame;
}
export function alert(title, body, {tone = "neutral", live = false} = {}) {
  const el = adopt(node("div"), "alert", {tone});
  if (live) el.setAttribute("role", "status");
  el.append(node("strong", "", title), node("p", "", body));
  return el;
}
export function timeline(events) {
  const el = adopt(node("ol"), "timeline");
  for (const event of events) {
    const item = node("li");
    item.append(node("span", "bk-timeline-time", event.time), node("strong", "", event.title),
      status(event.state, event.tone), node("p", "", event.detail));
    el.append(item);
  }
  return el;
}
export function checklist(items, {onChange} = {}) {
  const el = adopt(node("div"), "checklist");
  const ids = new Set();
  for (const item of items) {
    if (typeof item.id !== "string" || ids.has(item.id)) throw new TypeError("Checklist IDs must be unique strings");
    ids.add(item.id);
    const label = node("label");
    const input = node("input"); input.type = "checkbox"; input.checked = Boolean(item.checked); input.disabled = Boolean(item.disabled);
    input.addEventListener("change", () => onChange?.(item.id, input.checked));
    label.append(input, node("span", "", item.label)); el.append(label);
  }
  return el;
}


/** A bounded measurement, distinct from completion. Tone is caller-supplied. */
export function meter(label, value, {min = 0, max = 100, unit = "", tone = "info"} = {}) {
  if (![min, max, value].every(Number.isFinite) || min >= max || value < min || value > max)
    throw new RangeError("Measurement falls outside its declared range");
  const box = adopt(node("div"), "meter", {tone});
  const reading = node("div", "bk-progress-head");
  reading.append(adopt(node("span", "", label), "label"), node("strong", "bk-meter-value", text(value) + (unit ? " " + unit : "")));
  const instrument = node("meter");
  instrument.min = min; instrument.max = max; instrument.value = value;
  instrument.setAttribute("aria-label", text(label));
  box.append(reading, instrument, node("span", "bk-caption", text(min) + " – " + text(max) + (unit ? " " + unit : "")));
  return box;
}
/** All bars use the same explicit zero-based scale and retain exact labels. */
export function barSeries(label, entries, {max} = {}) {
  if (!Number.isFinite(max) || max <= 0 || entries.some(e => !Number.isFinite(e.value) || e.value < 0 || e.value > max))
    throw new RangeError("Series values must fit the declared positive scale");
  const box = adopt(node("figure"), "series");
  box.append(node("figcaption", "bk-label", label));
  for (const e of entries) box.append(meter(e.label, e.value, {max, tone: e.tone ?? "info"}));
  return box;
}
/** A native dialog shell; the caller retains all decisions and submit logic. */
export function dialog(title, content = []) {
  const el = adopt(node("dialog"), "dialog");
  const header = adopt(node("header"), "panel-head");
  const heading = node("h2", "", title); heading.id = uniqueId();
  el.setAttribute("aria-labelledby", heading.id);
  header.append(heading, button("Close", {variant: "quiet", onClick: () => el.close()}));
  el.append(header, append(adopt(node("div"), "panel-body"), content));
  return el;
}
