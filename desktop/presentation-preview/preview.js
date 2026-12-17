import { button, themeToggle, panel, readout, status, progress, field, choices, setChoice, table, alert, timeline, checklist, setProgress, setReadout, meter, barSeries, dialog } from './lib/components.js';
const $ = (id) => document.getElementById(id);
const elem = (tag, text = '', cls = '') => {const e=document.createElement(tag); e.textContent=text; if(cls)e.className=cls; return e;};
const rows=[
 {id:'O-042', title:'Prepare supplier order', group:'Procurement', state:'In progress', due:'Today, 16:00', progress:68, detail:'Reconcile requested quantities with the supplier quote. A purchase requires separate authorized approval.'},
 {id:'O-041', title:'Verify dispatch handoff', group:'Dispatch', state:'Awaiting review', due:'Today, 14:30', progress:100, detail:'Review the shipment evidence and signed handoff receipt. This preview cannot approve it.'},
 {id:'O-037', title:'Reconcile stock count', group:'Inventory', state:'Past due', due:'Yesterday', progress:44, detail:'Compare physical stock with the recorded inventory. Resolve discrepancies before requesting a new stock event.'},
 {id:'O-038', title:'Review shift checklist', group:'Operations', state:'In progress', due:'Today, 18:00', progress:75, detail:'Confirm assigned checks are evidenced before submitting the checklist for review.'},
 {id:'O-035', title:'Publish training procedure', group:'Knowledge', state:'Completed', due:'Closed', progress:100, detail:'Read a published reference snapshot. Reading does not confer workflow authority.'},
 {id:'O-039', title:'Review member benefits', group:'Storefront', state:'Upcoming', due:'Tomorrow', progress:12, detail:'Review eligibility rules before the next catalogue update. No checkout or payment is connected.'},
];
const tone=(s)=>({Completed:'ok','In progress':'info','Past due':'warn','Awaiting review':'neutral',Upcoming:'neutral'}[s]||'neutral');
const state={view:'Overview',workspace:'All workspaces',selected:null,query:'',screen:'operations'};
const items=(names)=>names.map(id=>({id,label:id}));
function showScreen(id){
 state.screen=id; const catalogue=id==='catalogue';
 $('operations').hidden=catalogue; $('catalogue').hidden=!catalogue;
 for(const el of $('sidebar').querySelectorAll('.side-section:not(#catalogue-nav)'))el.hidden=catalogue;
 $('catalogue-nav').hidden=!catalogue;
 $('aside-head').querySelector('h2').textContent=catalogue?'Design system':'Cooperative operations';
 setChoice(top,id);
}
const top=choices('Preview views',[{id:'operations',label:'Operations'},{id:'catalogue',label:'Components'}],{selected:state.screen,onSelect:showScreen});$('topnav').append(top);
const lighting=button('OpenBridge-inspired: night',{variant:'quiet',onClick:()=>{const next=document.documentElement.dataset.theme==='dark'?'light':'dark';document.documentElement.dataset.theme=next;lighting.textContent=next==='dark'?'OpenBridge-inspired: day':'OpenBridge-inspired: night';}});
$('presentation').append(themeToggle(),lighting);
const lightingState=()=>{lighting.disabled=document.documentElement.dataset.uiTheme==='evangelion';lighting.title=lighting.disabled?'Evangelion-inspired uses fixed dark lighting':'Change OpenBridge-inspired lighting'};
lightingState();new MutationObserver(lightingState).observe(document.documentElement,{attributes:true,attributeFilter:['data-ui-theme']});
$('sidebar-note').append(alert('Isolated preview','Fictional records. No network services, signing or live approvals.',{tone:'info'}));
$('preview-status').append(status('Preview / read only','info'));$('catalogue-status').append(status('Component examples','neutral'));
const views=choices('Work views',items(['Overview','All work','Today','Awaiting review','Past due','Completed']),{selected:state.view,onSelect:v=>openView(v)});$('views').append(views);
const workspaces=choices('Workspaces',items(['All workspaces',...new Set(rows.map(r=>r.group))]),{selected:state.workspace,onSelect:v=>{state.workspace=v;setChoice(workspaces,v);if(!$('queue').hidden)renderQueue();}});$('workspaces').append(workspaces);
// One membership predicate supplies both the count and its destination.
const metricItems=[
 ['On your radar',r=>r.due.startsWith('Today'),'Due or scheduled','neutral'],
 ['Past due',r=>r.state==='Past due','Unfinished work past its deadline','warn'],
 ['Awaiting review',r=>r.state==='Awaiting review','Evidence ready','info'],
 ['Completed',r=>r.state==='Completed','Completed tasks','ok']
];
function metricReadout([label,predicate,caption,cardTone]){
 const members=rows.filter(predicate);
 const list=elem('div','','summary-records');
 const summary=elem('p',members.length+' '+(members.length===1?'task':'tasks')+' · All workspaces (independent of queue filters)','bk-caption');
 let popup;
 for(const r of members){
   const record=elem('div','','summary-record');
   const name=elem('div');name.append(elem('strong',r.title),elem('span',r.id+' / '+r.group,'task-id'),status(r.state,tone(r.state)));
   record.append(name,button('Inspect',{name:'Inspect '+r.title,onClick:()=>{
     popup.close();showScreen('operations');select(r.id,()=>popup.showModal());
   }}));list.append(record);
 }
 if(!members.length)list.append(alert('No matching tasks','No records are included in this summary.'));
 popup=dialog(label,[summary,list]);document.body.append(popup);
 const card=readout(label,members.length,{caption,tone:cardTone,actionLabel:'View tasks',onActivate:()=>{
   if(state.screen==='operations')openView('Overview');
   popup.showModal();
 }});
 card.setAttribute('aria-haspopup','dialog');
 return card;
}
$('metrics').append(...metricItems.map(metricReadout));
const filter=field('Search tasks',{type:'search',placeholder:'Search title, ID or workspace',onInput:v=>{state.query=v;renderQueue();}});
const count=elem('span','','bk-caption');const filterRow=elem('div','','queue-filter');filterRow.append(filter,count);const taskTable=elem('div');taskTable.id='task-table';
const queue=panel('Work queue',[filterRow,taskTable],{actions:[button('Close list',{variant:'quiet',onClick:()=>openView('Overview',{focus:true})})]});$('queue').append(queue);
const back=button('Back to results',{variant:'quiet',onClick:()=>{const restore=returnTo;hideDetail();restore?.();}});
const closeTask=button('Close task',{variant:'quiet',onClick:()=>openView('Overview',{focus:true})});
const detail=panel('Task details',[],{actions:[back,closeTask]});$('detail').append(detail);
let returnTo=null;
function hideDetail(){
 state.selected=null;returnTo=null;$('detail').hidden=true;detail.querySelector('.bk-panel-body').replaceChildren();
}
function hideQueue(){
 $('queue').hidden=true;taskTable.replaceChildren();
}
function openView(view,{focus=false}={}){
 hideDetail();state.view=view;setChoice(views,view);setChoice(top,'operations');
 if(view==='Overview'){hideQueue();if(focus)views.querySelector('[data-bk-choice="Overview"]').focus();return;}
 $('queue').hidden=false;renderQueue();
 if(focus){queue.querySelector('h2').tabIndex=-1;queue.querySelector('h2').focus();}
}
function select(id,restore){
 const r=rows.find(x=>x.id===id);if(!r)return;
 hideQueue();hideDetail();state.selected=id;returnTo=restore;
 $('detail').hidden=false;back.hidden=typeof restore!=='function';renderDetail(r);
 const heading=detail.querySelector('.detail-info h2');heading.tabIndex=-1;heading.focus({preventScroll:true});
 detail.scrollIntoView({block:'nearest'});
}
function renderQueue(){
 if($('queue').hidden)return;
 const needle=state.query.trim().toLowerCase();
 const visible=rows.filter(r=>(state.workspace==='All workspaces'||r.group===state.workspace)&&(state.view==='All work'||(state.view==='Today'?r.due.startsWith('Today'):r.state===state.view))&&[r.title,r.group,r.id,r.state].join(' ').toLowerCase().includes(needle));
 count.textContent=visible.length+' '+(visible.length===1?'record':'records');
 const contents=visible.map(r=>{const name=elem('div');name.append(elem('span',r.title,'task-link'),elem('span',r.id+' / '+r.group,'task-id'));
  const action=button('Inspect',{name:'Inspect '+r.title,onClick:()=>{const view=state.view;select(r.id,()=>{openView(view);taskTable.querySelector('[data-task-id="'+r.id+'"]')?.focus();});}});action.dataset.taskId=r.id;
  return [name,status(r.state,tone(r.state)),r.due,action];});
 taskTable.replaceChildren(visible.length?table('Authorized-work fixture',['Task','State','Due','Action'],contents):alert('No matching work','Change the search or workspace filter.',{tone:'neutral'}));
}
function renderDetail(r){
 const body=elem('div','','detail-info');const meta=elem('span',r.id+' / '+r.group,'micro');const facts=elem('dl');
 for(const [k,v]of [['Due',r.due],['Authority','Preview only'],['Evidence','Illustrative fixture']])facts.append(elem('dt',k),elem('dd',v));
 body.append(meta,elem('h2',r.title),status(r.state,tone(r.state)),elem('p',r.detail),progress('Checklist progress',r.progress,{tone:tone(r.state)==='neutral'?'info':tone(r.state)}),facts);
 detail.querySelector('.bk-panel-body').replaceChildren(body);
}

// The catalogue renders the same constructors, not screenshots or CSS lookalikes.
const catalogue=$('catalogue-grid');
function demo(title,body,wide=false){
 const p=panel(title,body);if(wide)p.classList.add('wide');p.id='demo-'+title.toLowerCase().replace(/[^a-z]+/g,'-');
 const link=elem('a',title);link.href='#'+p.id;$('catalogue-links').append(link);catalogue.append(p);return p;
}
const demoCount=readout('Processed',24,{unit:'items',caption:'Display-only measurement',tone:'info'});
const demoReadouts=elem('div','','demo-readouts');demoReadouts.append(demoCount,metricReadout(metricItems[2]));
let v=24;
demo('Readouts',[demoReadouts,button('Increment locally',{variant:'primary',onClick:()=>setReadout(demoCount,++v)})]);
const statuses=elem('div','','bk-toolbar');for(const [a,b]of [['Ready','neutral'],['In progress','info'],['Verified','ok'],['Needs attention','warn'],['Blocked','bad']])statuses.append(status(a,b));
demo('Status labels',[statuses,alert('Review required','Status is a display of existing evidence, never a permission grant.',{tone:'warn'})]);
const btns=elem('div','','bk-toolbar');const message=elem('p','No action triggered.','bk-caption');btns.append(button('Primary',{variant:'primary',onClick:()=>message.textContent='Primary demo action selected.'}),button('Secondary',{onClick:()=>message.textContent='Secondary demo action selected.'}),button('Quiet',{variant:'quiet',onClick:()=>message.textContent='Quiet demo action selected.'}),button('Disabled',{disabled:true}));demo('Buttons',[btns,message]);
const previewProgress=progress('Checks completed',4,{max:8,tone:'ok'});let n=4;demo('Progress',[previewProgress,progress('Waiting for measurement',null),button('Advance one check',{onClick:()=>{n=(n+1)%9;setProgress(previewProgress,n,8,'ok')}})]);
const echo=elem('p','Type a value.','bk-caption');demo('Fields and groups',[field('Search example',{type:'search',help:'The label and hint are native accessible associations.',placeholder:'Type here',onInput:s=>echo.textContent='Entered: '+s}),echo]);
const group=choices('Example selection',items(['Today','Upcoming','Closed']),{selected:'Today',onSelect:s=>setChoice(group,s)});demo('Selection group',[group,alert('Explicit selection','Keyboard-accessible buttons; the caller controls the selected value.')]);
demo('Data table',[table('Three fictional entries',['ID','Record','State'],[['A1','Inventory',status('Ready','ok')],['A2','Evidence',status('Review','info')],['A3','Procurement',status('Blocked','bad')]])],true);
demo('Timeline',[timeline([{time:'08:30',title:'Task created',state:'Recorded',tone:'neutral',detail:'Evidence remains distinct from approval.'},{time:'10:15',title:'Evidence submitted',state:'Review',tone:'info',detail:'Human adjudication is separate.'}])]);
demo('Checklist',[checklist([{id:'a',label:'Read information',checked:true},{id:'b',label:'Inspect evidence'},{id:'c',label:'Restricted item',disabled:true}])]);

demo('Bounded measurements',[meter('Capacity used',38,{max:50,unit:'units',tone:'info'}),meter('Stock on hand',17,{max:20,unit:'items',tone:'ok'})]);
demo('Comparison bars',[barSeries('Open work by workspace',[{label:'Procurement',value:3},{label:'Dispatch',value:2},{label:'Inventory',value:5,tone:'warn'}],{max:6})]);
const modal=dialog('Inspect evidence',[alert('Illustrative record','This native dialog is read only; it cannot approve or sign.',{tone:'info'})]);
document.body.append(modal);demo('Dialog',[button('Open dialog',{variant:'primary',onClick:()=>modal.showModal()}),elem('p','Native modal focus and Escape behavior.','bk-caption')]);
