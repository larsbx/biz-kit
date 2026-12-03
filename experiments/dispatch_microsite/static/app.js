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
  .then(async r => ({ok:r.ok, data:await r.json()}));

function describe(t){
  const d = t.data;
  switch(t.type){
    case "received": return `request in from ${esc(d.zip)}${d.site ? ` via <b>${esc(d.site)}</b>` : ""}: “${esc(d.text.slice(0,90))}”`;
    case "triaged": return `→ <b>${esc(d.service)}</b> (${esc(d.trade)}), ${esc(d.urgency)}, hazard ${esc(d.hazard)}, confidence ${esc(d.confidence)} <span class="muted">(${esc(d.source)})</span>`
                    + (d.suggested ? ` <span class="muted">· text reads more like ${esc(d.suggested)}</span>` : "");
    case "safety_hold": case "safety_advice": return d.notes.map(esc).join(" ");
    case "located": return `${esc(d.metro)}, ${esc(d.state)}`;
    case "quoted": return `${money(d)} · <span class="muted">${esc(d.basis)}</span>`;
    case "matched": return `${d.candidates.length} eligible: ` + d.candidates.slice(0,3).map(c => `${esc(c.name)} (${c.km} km, ★${c.rating}, score ${c.score})`).join("; ")
                    + (d.excluded.length ? ` <span class="muted">· excluded ${d.excluded.map(x => esc(x.name)+" — "+esc(x.reason)).join("; ")}</span>` : "");
    case "offered": return `offer → ${esc(d.name)}`;
    case "declined": return `${esc(d.name)} declined; next on the list`;
    case "assigned": return `${esc(d.name)} accepted · ETA ${d.eta_min} min`;
    case "escalated": return `handed to a human dispatcher: ${esc(d.reason)}`;
    case "out_of_coverage": return `ZIP ${esc(d.zip)} outside current metros — waitlisted`;
    default: return t.type.replace("_"," ");
  }
}

let timer;
function render(j){
  $("track").style.display = "block";
  $("t-id").textContent = "#" + j.id;
  $("t-status").textContent = LABEL[j.status] || j.status;
  $("t-next").textContent = j.next ? `next: ${j.next.type.replace("_"," ")} in ${Math.ceil(j.next.in_s)}s` : "";
  const reached = FLOW.indexOf({matching:"quoted", escalated:"quoted"}[j.status] || j.status);
  $("t-steps").innerHTML = FLOW.map((_, i) => `<i class="${i <= reached ? "on" : ""}"></i>`).join("");
  $("t-trade").textContent = j.service ? `${j.service_name} · ${j.urgency}` : "–";
  $("t-quote").textContent = money(j.quote);
  $("t-pro").textContent = j.provider ? `${j.provider.name} ★${j.provider.rating}` : "–";
  $("t-eta").textContent = j.arrived_at ? "arrived" : j.eta_min ? `${j.eta_min} min` : "–";
  const notes = j.trace.filter(t => t.type === "safety_hold" || t.type === "safety_advice");
  $("t-banners").innerHTML = notes.map(t => `<div class="banner ${t.type === "safety_hold" ? "halt" : "advise"}">${t.data.notes.map(esc).join("<br>")}</div>`).join("");
  $("t-trace").innerHTML = j.trace.map(t => `<div><span class="ag">${t.agent}</span>${describe(t)}</div>`).join("");
  clearTimeout(timer);
  if (j.next) timer = setTimeout(() => api(`/api/jobs/${j.id}`).then(r => r.ok && render(r.data)), 1000);
}

function intake(){
  document.querySelectorAll("[data-example]").forEach(b => b.onclick = () => { $("text").value = b.dataset.example; $("text").focus(); });
  $("form").onsubmit = async e => {
    e.preventDefault(); $("err").textContent = ""; $("go").disabled = true;
    const body = {text:$("text").value, zip:$("zip").value, ...(cfg.service ? {service:cfg.service} : {})};
    const r = await api("/api/requests", body)
      .catch(() => ({ok:false, data:{error:"Can't reach dispatch right now. Please try again in a minute."}}))
      .finally(() => $("go").disabled = false);
    if (!r.ok) return $("err").textContent = r.data.error;
    render(r.data); $("track").scrollIntoView({behavior:"smooth"});
  };
}

async function ops(){
  const {data} = await api("/api/ops");
  $("ops-sum").textContent = Object.entries(data.by_status).map(([k,v]) => `${v} ${k.replace(/_/g," ")}`).join(" · ") || "no jobs yet";
  $("ops-rows").innerHTML = data.jobs.map(j => `<tr><td>#${j.id}</td><td><span class="tag ${j.status}">${LABEL[j.status]||j.status}</span></td><td>${esc(j.service_name)||"–"}</td><td>${esc(j.site)||"hub"}</td><td>${j.urgency||"–"}</td><td>${esc(j.metro||j.zip)}</td><td>${j.provider?esc(j.provider.name):"–"}</td><td>${money(j.quote)}</td><td>${j.next?`${j.next.type.replace("_"," ")} · ${Math.ceil(j.next.in_s)}s`:""}</td></tr>`).join("");
  setTimeout(ops, 2000);
}

cfg.page === "ops" ? ops() : intake();
