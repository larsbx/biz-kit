import {render, showAvailability} from "./app.js";
import {showMapScenario} from "./tracking-map.js";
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
const selector=document.getElementById("scenario");
const options=[...selector.querySelectorAll('[role="option"]')];
let selected=-1, centered=-1, settleTimer, wheelTimer, gesture=null, wheelActive=false, nativeTouch=null;
let audio, lastTick=-Infinity, feedbackUntil=0, ignoreClickUntil=0;
const DAMPING=.99;
const rowHeight=()=>options[0].offsetHeight;
const bounded=index=>Math.max(0,Math.min(options.length-1,index));
const nearest=()=>bounded(Math.round(selector.scrollTop/rowHeight()));
function armFeedback(event){
  if(!event.isTrusted)return;
  feedbackUntil=performance.now()+1000;
  try{
    const Audio=window.AudioContext||window.webkitAudioContext;
    if(Audio){
      audio ||= new Audio();
      if(audio.state==="suspended") audio.resume().catch(()=>{});
    }
  }catch{/* Unsupported or blocked audio is harmless. */}
}
function tick(){
  const now=performance.now();
  if(now>feedbackUntil||now-lastTick<38)return;
  lastTick=now;
  try{
    if(audio?.state==="running"){
      const t=audio.currentTime, oscillator=audio.createOscillator(), gain=audio.createGain();
      oscillator.type="triangle";
      oscillator.frequency.setValueAtTime(1050,t);
      oscillator.frequency.exponentialRampToValueAtTime(620,t+.013);
      gain.gain.setValueAtTime(.0001,t);
      gain.gain.linearRampToValueAtTime(.028,t+.002);
      gain.gain.exponentialRampToValueAtTime(.0001,t+.022);
      oscillator.connect(gain).connect(audio.destination);
      oscillator.start(t);oscillator.stop(t+.024);
    }
  }catch{/* Audio and haptics never gate selection. */}
  try{if(typeof navigator.vibrate==="function")navigator.vibrate(8);}catch{}
}
function setCenter(index, feedback=false){
  index=bounded(index);
  if(index===centered)return;
  const previous=centered;
  centered=index;
  options.forEach((option,i)=>option.classList.toggle("is-centered",i===index));
  if(feedback&&previous>=0)tick();
}
function choose(index,{align=true,feedback=false}={}) {
  index=bounded(index);
  setCenter(index,feedback);
  if(index!==selected) {
    selected=index;
    options.forEach((option,i)=>option.setAttribute("aria-selected",String(i===index)));
    selector.setAttribute("aria-activedescendant",options[index].id);
    show(options[index].dataset.value);
  }
  if(align) selector.scrollTop=index*rowHeight();
}
function settle(){
  if(gesture?.moved||wheelActive||nativeTouch?.down)return;
  clearTimeout(settleTimer);
  const native=Boolean(nativeTouch?.trusted);
  nativeTouch=null;
  choose(nearest(),{feedback:native});
}
selector.addEventListener("scroll",()=>{
  if(nativeTouch){
    nativeTouch.moved=true;
    if(nativeTouch.trusted) feedbackUntil=performance.now()+1000;
  }
  setCenter(nearest(),Boolean(gesture?.moved||wheelActive||nativeTouch?.trusted));
  if(gesture?.moved||wheelActive||nativeTouch?.down)return;
  clearTimeout(settleTimer);
  // Do not write scrollTop while the browser is performing a native touch fling.
  // scrollend is authoritative; this longer fallback covers older WebViews.
  settleTimer=setTimeout(settle,nativeTouch?260:140);
},{passive:true});
selector.addEventListener("scrollend",settle);
function finishWheel(){
  if(!wheelActive)return;
  clearTimeout(wheelTimer);
  const i=nearest();
  wheelActive=false;
  selector.classList.remove("is-rolling");
  choose(i,{feedback:true});
}
selector.addEventListener("wheel",event=>{
  if(event.ctrlKey||!event.deltaY||gesture?.moved)return; // preserve pinch-to-zoom gestures
  event.preventDefault();
  armFeedback(event);
  clearTimeout(settleTimer);
  if(!wheelActive){wheelActive=true;selector.classList.add("is-rolling");}
  const scale=event.deltaMode===1?16:event.deltaMode===2?selector.clientHeight:1;
  selector.scrollTop+=event.deltaY*scale*DAMPING;
  setCenter(nearest(),event.isTrusted);
  clearTimeout(wheelTimer);
  wheelTimer=setTimeout(finishWheel,145);
},{passive:false});
selector.addEventListener("pointerdown",event=>{
  if(!event.isPrimary||(event.pointerType==="mouse"&&event.button!==0))return;
  finishWheel();
  ignoreClickUntil=0;
  armFeedback(event);
  clearTimeout(settleTimer);
  if(event.pointerType==="touch"){
    // The phone browser owns touch motion, including momentum and deceleration.
    // Never capture or cancel a native vertical pan.
    gesture=null;
    nativeTouch={id:event.pointerId,down:true,moved:false,trusted:event.isTrusted};
    return;
  }
  nativeTouch=null;
  gesture={id:event.pointerId,y:event.clientY,top:selector.scrollTop,moved:false,trusted:event.isTrusted};
});
selector.addEventListener("pointermove",event=>{
  if(!gesture||event.pointerId!==gesture.id)return;
  const delta=event.clientY-gesture.y;
  if(!gesture.moved&&Math.abs(delta)<3)return;
  if(!gesture.moved){
    gesture.moved=true;selector.classList.add("is-rolling");
    try{selector.setPointerCapture(event.pointerId);}catch{}
  }
  if(gesture.trusted)feedbackUntil=performance.now()+1000;
  if(event.cancelable)event.preventDefault();
  selector.scrollTop=gesture.top-delta*DAMPING;
  setCenter(nearest(),gesture.trusted);
});
function endDrag(event){
  if(nativeTouch&&event.pointerId===nativeTouch.id){
    nativeTouch.down=false;
    // pointercancel is normal when the browser takes over a scrolling gesture.
    // The first subsequent scroll or scrollend commits the centered row.
    if(event.type==="pointerup"&&!nativeTouch.moved){nativeTouch=null;return;}
    clearTimeout(settleTimer);
    settleTimer=setTimeout(settle,260);
    return;
  }
  if(!gesture||event.pointerId!==gesture.id)return;
  const moved=gesture.moved,trusted=gesture.trusted,index=nearest();
  gesture=null;
  if(moved){
    ignoreClickUntil=performance.now()+300;
    selector.classList.remove("is-rolling");
    choose(index,{feedback:trusted});
    try{if(selector.hasPointerCapture(event.pointerId))selector.releasePointerCapture(event.pointerId);}catch{}
  }
}
window.addEventListener("pointerup",endDrag);
window.addEventListener("pointercancel",endDrag);
selector.addEventListener("lostpointercapture",endDrag);
selector.addEventListener("click",event=>{
  if(event.detail&&performance.now()<ignoreClickUntil)return;
  const option=event.target.closest('[role="option"]');
  if(!option)return;
  nativeTouch=null;
  clearTimeout(settleTimer);
  armFeedback(event);
  selector.focus({preventScroll:true});
  choose(options.indexOf(option),{feedback:event.isTrusted});
});
selector.addEventListener("keydown",event=>{
  const targets={ArrowUp:selected-1,ArrowDown:selected+1,PageUp:selected-3,PageDown:selected+3,Home:0,End:options.length-1};
  if(Object.hasOwn(targets,event.key)){
    event.preventDefault();
    finishWheel();nativeTouch=null;armFeedback(event);
    clearTimeout(settleTimer);
    choose(targets[event.key],{feedback:event.isTrusted});
  } else if(event.key.length===1&&/^[a-z]$/i.test(event.key)&&!event.ctrlKey&&!event.altKey&&!event.metaKey){
    const needle=event.key.toLowerCase();
    for(let n=1;n<=options.length;n++){
      const next=(selected+n)%options.length;
      if(options[next].textContent.trim().toLowerCase().startsWith(needle)){
        event.preventDefault();armFeedback(event);choose(next,{feedback:event.isTrusted});break;
      }
    }
  }
});
function show(id) {
  if (id==="empty"||id==="unavailable") {showAvailability(id);showMapScenario(id);return;}
  if (id==="stale") {render(fixtures.normal);showAvailability("stale");showMapScenario(id);return;}
  render(fixtures[id]);
  showMapScenario(id);
}
choose(options.findIndex(option=>option.dataset.value==="normal"));
