import {adopt, themeToggle, setReadout, timeline, alert as notice} from "./components.js";
// Shared client for the hub, every service microsite and the ops board.
// Config comes from <body data-page data-api data-service>.
const cfg = document.body.dataset;
const API = cfg.api || "";
const $ = id => document.getElementById(id);
const FLOW = ["received","triaged","quoted","offering","assigned","en_route","on_site","completed"];
const LABEL = {received:"Received",triaged:"Triaged",quoted:"Quoted",matching:"Finding a pro",offering:"Offering to pros",assigned:"Pro assigned",en_route:"Pro en route",on_site:"Pro on site",completed:"Job complete",escalated:"Escalated to a dispatcher",safety_hold:"Safety first — not dispatched",out_of_coverage:"Outside coverage (waitlisted)"};
const money = q => q ? `$${q.low}–$${q.high}` : "–";
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]));
const api = (p, body) => fetch(API + p, body ? {method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(body)} : {})
  .then(async r => ({ok:r.ok, status:r.status, data:await r.json().catch(() => null)}));

function describe(t){
  const d = t.data;
  switch(t.type){
    case "received": return `request in from ${d.zip}${d.site ? ` via ${d.site}` : ""}: “${d.text.slice(0,90)}”`;
    case "triaged": return `→ ${d.service} (${d.trade}), ${d.urgency}, hazard ${d.hazard}, confidence ${d.confidence} (${d.source})`
                    + (d.suggested ? ` · text reads more like ${d.suggested}` : "");
    case "safety_hold": case "safety_advice": return d.notes.join(" ");
    case "located": return `${d.metro}, ${d.state}`;
    case "quoted": return `${money(d)} · ${d.basis}`;
    case "matched": return `${d.candidates.length} eligible: ` + d.candidates.slice(0,3).map(c => `${c.name} (${c.km} km, ★${c.rating}, score ${c.score})`).join("; ")
                    + (d.excluded.length ? ` · excluded ${d.excluded.map(x => x.name+" — "+x.reason).join("; ")}` : "");
    case "offered": return `offer → ${d.name}`;
    case "declined": return `${d.name} declined; next on the list`;
    case "assigned": return `${d.name} accepted · ETA ${d.eta_min} min`;
    case "escalated": return `handed to a human dispatcher: ${d.reason}`;
    case "out_of_coverage": return `ZIP ${d.zip} outside current metros — waitlisted`;
    default: return t.type.replace("_"," ");
  }
}

const tone = state => ({completed:"ok",assigned:"ok",en_route:"info",on_site:"info",safety_hold:"bad",escalated:"warn",out_of_coverage:"warn"}[state] || "neutral");
if ($("track")) {
  document.querySelector("body > header").append(themeToggle());
  adopt($("track"), "panel");
  adopt($("t-status"), "status");
  for (const id of ["t-trade","t-quote","t-pro","t-eta"]) {
    const value = $(id), box = value.parentElement;
    adopt(box,"readout",{tone:"neutral"});
    adopt(box.firstElementChild,"label");
    adopt(value,"value");
    value.dataset.bkValue = "";
  }
}
// Memoization is presentation-only; the server still owns each projection.
function renderChildrenIfChanged(target, model, makeChildren) {
  const key = JSON.stringify(model);
  if (target._dispatchViewKey === key) return;
  target.replaceChildren(...makeChildren(model));
  target._dispatchViewKey = key;
}
let timer, generation = 0, lastProjection;
const stateDetail = {
  matching: "Waiting for a provider to accept.",
  offering: "Waiting for a provider to accept.",
  escalated: "A dispatcher must review the request. No provider is assigned.",
  out_of_coverage: "No service is available at this location."
};
export function showAvailability(kind){
  const availability = $("availability");
  if (!["empty", "unavailable", "stale"].includes(kind)) throw new Error("Unknown availability state");
  if (kind === "stale" && !lastProjection) kind = "unavailable";
  availability.hidden = false;
  availability.dataset.state = kind;
  if (kind === "stale") {
    const j = lastProjection;
    const times = j.trace.map(t => t.at).filter(Number.isFinite);
    const last = times.length ? new Date(Math.max(...times) * 1000).toISOString() : null;
    availability.textContent = "Last known snapshot" + (last ? " · last recorded event " + last : "") +
      ". Current status and arrival are not verified.";
    $("t-status").textContent = "Last known: " + (LABEL[j.status] || j.status);
    adopt($("t-status"), "status", {tone:"warn"});
    const eta = j.arrived_at != null ? "Arrived" : j.eta_min != null ? j.eta_min + " min" : "Not available";
    setReadout($("t-eta").parentElement, "Last known: " + eta);
    $("t-next").textContent = "";
    $("state-detail").textContent = "";
  } else {
    clearTimeout(timer);
    generation++;
    lastProjection = undefined;
    $("track").hidden = true;
    availability.textContent = kind === "empty" ? "No request record is available." : "Tracking data is unavailable.";
    if (cfg.page === "preview") availability.textContent += " Choose another test outcome.";
  }
}
function schedulePoll(j, token){
  timer = setTimeout(async () => {
    try {
      const r = await api(`/api/jobs/${j.id}`);
      if (token !== generation) return;
      // An explicit refusal or missing record is not a transient outage.
      // Stop reads and hide the old projection rather than treating revoked
      // access as merely stale data.
      if (r.status === 401 || r.status === 403) {showAvailability("unavailable");return;}
      if (r.status === 404) {showAvailability("empty");return;}
      if (!r.ok || r.data?.id !== j.id || !Array.isArray(r.data.trace)) throw new Error("Tracking unavailable");
      render(r.data);
    } catch {
      if (token !== generation) return;
      showAvailability("stale");
      // Retry only the existing read-only projection, never the intake.
      schedulePoll(j, token);
    }
  }, 1000);
}
export function render(j){
  clearTimeout(timer);
  const token = ++generation;
  if (j.status === "unknown" && !j.trace.length) {
    showAvailability("empty");
    return;
  }
  lastProjection = j;
  $("availability").hidden = true;
  $("availability").textContent = "";
  $("track").hidden = false;
  $("track").style.display = "block";
  $("t-id").textContent = "Request #" + j.id;
  $("t-status").textContent = LABEL[j.status] || j.status;
  adopt($("t-status"),"status",{tone:tone(j.status)});
  $("t-next").textContent = j.next ? `next: ${j.next.type.replace("_"," ")} in ${Math.ceil(j.next.in_s)}s` : "";
  const reached = FLOW.indexOf({matching:"quoted", escalated:"quoted"}[j.status] || j.status);
  renderChildrenIfChanged($("t-steps"), reached, n => FLOW.map((_, i) => {
    const step = document.createElement("i");
    step.classList.toggle("on", i <= n);
    return step;
  }));
  setReadout($("t-trade").parentElement, j.service ? `${j.service_name} · ${j.urgency}` : "Not identified");
  setReadout($("t-quote").parentElement, j.quote ? money(j.quote) : "Not quoted");
  setReadout($("t-pro").parentElement, j.provider ? `${j.provider.name} ★${j.provider.rating}` : j.status === "safety_hold" ? "Not dispatched" : "Not assigned");
  setReadout($("t-eta").parentElement, j.arrived_at != null ? "Arrived" : j.eta_min != null ? `${j.eta_min} min` : ["safety_hold","out_of_coverage"].includes(j.status) ? "Not applicable" : "Not available");
  $("state-detail").textContent = stateDetail[j.status] || "";
  const notes = j.trace.filter(t => t.type === "safety_hold" || t.type === "safety_advice");
  renderChildrenIfChanged($("t-banners"), notes, items => items.map(t => {
    const el = notice(t.type === "safety_hold" ? "Safety first — not dispatched" : "Safety advice",
      t.data.notes.join("\n"), {tone:t.type === "safety_hold" ? "bad" : "warn"});
    if (t.type === "safety_hold") el.classList.add("tracking-hold-note");
    return el;
  }));
  renderChildrenIfChanged($("t-trace"), j.trace, items => [timeline(items.map(t => ({
    time: Number.isFinite(t.at) ? new Date(t.at * 1000).toISOString() : "",
    title: t.agent, state: LABEL[t.type] || t.type.replaceAll("_"," "),
    tone: tone(t.type), detail: describe(t)
  })))]);
  if (j.next && cfg.page !== "preview") schedulePoll(j, token);
}

function intake(){
  document.querySelectorAll("[data-example]").forEach(b => b.onclick = () => { $("text").value = b.dataset.example; $("text").focus(); });
  $("form").onsubmit = async e => {
    e.preventDefault(); $("err").textContent = ""; $("go").disabled = true;
    const body = {text:$("text").value, zip:$("zip").value, ...(cfg.service ? {service:cfg.service} : {})};
    const r = await api("/api/requests", body)
      .catch(() => ({ok:false, data:{error:"Can't reach dispatch right now. Please try again in a minute."}}))
      .finally(() => $("go").disabled = false);
    if (!r.ok || !r.data) return $("err").textContent = r.data?.error || "Tracking data is unavailable.";
    render(r.data); $("track").scrollIntoView({behavior:"smooth"});
  };
}

async function ops(){
  const {data} = await api("/api/ops");
  $("ops-sum").textContent = Object.entries(data.by_status).map(([k,v]) => `${v} ${k.replace(/_/g," ")}`).join(" · ") || "no jobs yet";
  $("ops-rows").innerHTML = data.jobs.map(j => `<tr><td>#${j.id}</td><td><span class="tag ${j.status}">${LABEL[j.status]||j.status}</span></td><td>${esc(j.service_name)||"–"}</td><td>${esc(j.site)||"hub"}</td><td>${j.urgency||"–"}</td><td>${esc(j.metro||j.zip)}</td><td>${j.provider?esc(j.provider.name):"–"}</td><td>${money(j.quote)}</td><td>${j.next?`${j.next.type.replace("_"," ")} · ${Math.ceil(j.next.in_s)}s`:""}</td></tr>`).join("");
  setTimeout(ops, 2000);
}

if (cfg.page === "ops") ops(); else if (cfg.page !== "preview") intake();
