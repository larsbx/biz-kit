import {render, showAvailability} from "./app.js";
const event=(type,agent,data={},i=0)=>({type,agent,data,at:1797000000+i*60});
const received=event("received","Intake",{zip:"00000",text:"Fictional burst pipe <test>",site:"pipe-repair"});
const triaged=event("triaged","Triage",{service:"Pipe repair",trade:"Plumbing",urgency:"urgent",hazard:"none",confidence:"high",source:"fixture"},1);
const quoted=event("quoted","Quote",{low:140,high:220,basis:"fictional rate card"},2);
const assigned=event("assigned","Dispatch",{name:"Demo Plumbing",eta_min:18},3);
const common={id:"DEMO-018",service:"pipe-repair",service_name:"Pipe repair",urgency:"urgent",next:null};
const fixtures={
 pending:{...common,status:"matching",quote:quoted.data,trace:[received,triaged,quoted]},
 normal:{...common,status:"en_route",quote:quoted.data,provider:{name:"Demo Plumbing",rating:4.8},eta_min:18,trace:[received,triaged,quoted,assigned,event("en_route","Field",{},4)]},
 complete:{...common,status:"completed",quote:quoted.data,provider:{name:"Demo Plumbing",rating:4.8},arrived_at:1797000300,trace:[received,triaged,quoted,assigned,event("on_site","Field",{},5),event("completed","Field",{},6)]},
 hold:{...common,status:"safety_hold",trace:[received,triaged,event("safety_hold","Safety",{notes:["Fictional safety hold; no dispatch authorized."]},2)]},
 escalated:{...common,status:"escalated",quote:quoted.data,trace:[received,triaged,quoted,event("escalated","Dispatch",{reason:"No fictional partner accepted"},3)]},
 coverage:{...common,status:"out_of_coverage",trace:[received,triaged,event("out_of_coverage","Coverage",{zip:"00000"},2)]}
};
const ids=[...Object.keys(fixtures),"empty","unavailable","stale"];
const $=id=>document.getElementById(id);
function show(id) {
  for (const key of ids) $(key).setAttribute("aria-pressed",String(key===id));
  if (id==="empty"||id==="unavailable") {showAvailability(id); return;}
  if (id==="stale") {render(fixtures.normal);showAvailability("stale");return;}
  render(fixtures[id]);
}
for(const id of ids) $(id).addEventListener("click",()=>show(id));
show("normal");
