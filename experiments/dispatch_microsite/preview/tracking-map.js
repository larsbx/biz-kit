import {mapData} from "./map-data.js";
const $ = id => document.getElementById(id);
const frame = $("map-frame"), state = $("map-state"), fallback = $("map-fallback");
const controls = document.querySelector("#tracking-map .map-actions");
const play = $("map-play"), fit = $("map-fit"), key = $("map-key");
const source = window.maplibregl;
const route = mapData.route, samples = mapData.sampleIndices;
const empty = {type:"FeatureCollection",features:[]};
const line = points => ({type:"Feature",geometry:{type:"LineString",coordinates:points},properties:{}});
const collection = (...features) => ({type:"FeatureCollection",features});
const palettes = {
  light:{land:"#e8eceb",building:"#d1d9d9",park:"#d0e2cf",water:"#b8d9e6",river:"#b4d3df",minor:"#ffffff",major:"#ffffff",edge:"#c3cbd0",path:"#d0d8d8",plan:"#677984",traveled:"#00618b"},
  dark:{land:"#20323a",building:"#2e414a",park:"#294b43",water:"#183e54",river:"#1c4055",minor:"#4d646e",major:"#71838a",edge:"#253840",path:"#38505b",plan:"#a0b5c0",traveled:"#7bd3f7"},
  evangelion:{land:"#20212b",building:"#2c2d3b",park:"#34423b",water:"#253c50",river:"#253c50",minor:"#42434f",major:"#77727a",edge:"#282832",path:"#353643",plan:"#b3a698",traveled:"#ffbd68"}
};
function palette() {
  const root=document.documentElement;
  return palettes[root.dataset.uiTheme==="evangelion"?"evangelion":
    (getComputedStyle(root).colorScheme.includes("dark")?"dark":"light")];
}
const paletteProperties=[
  ["land","background-color","land"],["buildings","fill-color","building"],["parks","fill-color","park"],
  ["water","fill-color","water"],["rivers","line-color","river"],["road-outline","line-color","edge"],
  ["minor-roads","line-color","minor"],["major-roads","line-color","major"],["paths","line-color","path"],["service","line-color","path"],
  ["planned-route","line-color","plan"],["observed-route","line-color","traveled"]
];
const fill = (id,kind,color) => ({id,type:"fill",source:"areas",filter:["==",["get","kind"],kind],paint:{"fill-color":color}});
const roads = (id,tier,color,width) => ({id,type:"line",source:"roads",filter:["==",["get","tier"],tier],layout:{"line-cap":"round","line-join":"round"},paint:{"line-color":color,"line-width":width}});
let map, ready=false, failed=false, current=null, index=2, lastNormal=2, timer=null;
let provider, destination, labels=[], leaf, leafBase=[], leafPlan, leafObserved, leafProvider, leafDestination;
const L=window.L;
const ll=p=>[p[1],p[0]];
const hiddenCases={
 pending:"Location pending · no provider assigned.",
 hold:"Location unavailable · safety hold; no dispatch authorized.",
 escalated:"Location unavailable · no provider assigned.",
 coverage:"Location unavailable · outside coverage.",
 empty:"No request record.",unavailable:"Current tracking unavailable."
};
const routeBounds = [[Math.min(...route.map(p=>p[0])),Math.min(...route.map(p=>p[1]))],
                     [Math.max(...route.map(p=>p[0])),Math.max(...route.map(p=>p[1]))]];
function changePlay(running) {
  play.textContent=running?"Ⅱ":"▶︎";
  const title=running?"Pause fictional observations":"Play fictional observations";
  play.setAttribute("aria-label",title); play.title=title;
}
function stop() {clearInterval(timer);timer=null;changePlay(false);}
function markerElement(kind,text) {
  const el=document.createElement("span");el.className="track-marker "+kind;
  el.title=text;el.setAttribute("aria-label",text);el.setAttribute("role","img");
  const inner=document.createElement("span");inner.textContent=kind==="destination"?"●":"➤";inner.setAttribute("aria-hidden","true");el.append(inner);
  return el;
}
function marker(kind,text) {
  return new source.Marker({element:markerElement(kind,text),anchor:"center",rotationAlignment:"viewport"});
}
function leafIcon(kind,text,angle=0){
  const el=markerElement(kind,text);
  if(kind==="provider")el.firstElementChild.style.transform=`rotate(${angle}deg)`;
  const size=kind==="destination"?21:30;
  return L.divIcon({className:"leaflet-track-icon",html:el,iconSize:[size,size],iconAnchor:[size/2,size/2]});
}
function leafStyle(feature,kind) {
  const p=palette(), props=feature.properties;
  if(kind==="areas")return {stroke:false,fill:true,fillColor:p[props.kind],fillOpacity:1,interactive:false};
  if(kind==="rivers")return {color:p.river,weight:12,opacity:1,interactive:false};
  const tier=props.tier;
  const weight={major:4.5,minor:2.8,service:1.15,path:.7}[tier];
  return {color:p[tier==="major"?"major":tier==="minor"?"minor":"path"],weight,opacity:1,interactive:false};
}
function initLeaflet(){
  if(!L){fail();return;}
  try{
    const el=$("dispatch-map");
    el.replaceChildren();el.className="";
    frame.hidden=false;
    leaf=L.map(el,{zoomControl:true,attributionControl:false,preferCanvas:true,scrollWheelZoom:false,
      minZoom:13,maxZoom:18,zoomSnap:.25,zoomDelta:1,zoomAnimation:false,fadeAnimation:false,
      maxBounds:[ll([-83.025,39.947]),ll([-82.977,39.984])]});
    leaf.setView([39.965,-83.0015],14);
    leafBase=[
      [L.geoJSON(mapData.areas,{style:f=>leafStyle(f,"areas"),interactive:false}).addTo(leaf),"areas"],
      [L.geoJSON(mapData.waterways,{style:f=>leafStyle(f,"rivers"),interactive:false}).addTo(leaf),"rivers"],
      [L.geoJSON(mapData.roads,{filter:f=>f.properties.tier==="path"||f.properties.tier==="service",style:f=>leafStyle(f,"roads"),interactive:false}).addTo(leaf),"roads"],
      [L.geoJSON(mapData.roads,{filter:f=>f.properties.tier==="minor",style:f=>leafStyle(f,"roads"),interactive:false}).addTo(leaf),"roads"],
      [L.geoJSON(mapData.roads,{filter:f=>f.properties.tier==="major",style:f=>leafStyle(f,"roads"),interactive:false}).addTo(leaf),"roads"]
    ];
    leafPlan=L.polyline([],{color:palette().plan,weight:4.5,dashArray:"6 6",lineCap:"round",interactive:false}).addTo(leaf);
    leafObserved=L.polyline([],{color:palette().traveled,weight:5,lineCap:"round",interactive:false}).addTo(leaf);
    leafProvider=L.marker(ll(route[0]),{icon:leafIcon("provider","Fictional provider observation"),keyboard:false,interactive:false,zIndexOffset:1000});
    leafDestination=L.marker(ll(route.at(-1)),{icon:leafIcon("destination","Fictional service destination"),keyboard:false,interactive:false,zIndexOffset:1000});
    for(const location of mapData.labels){
      const el=document.createElement("span");el.className="map-road-label";el.textContent=location.name;
      L.marker(ll(location.position),{icon:L.divIcon({className:"leaflet-road-label",html:el,iconSize:[106,16],iconAnchor:[53,13]}),keyboard:false,interactive:false,zIndexOffset:-1000}).addTo(leaf);
    }
    ready=true;
    $("map-engine").textContent="Leaflet";
    setMapColors();
    renderMap({refit:true});
  }catch(error){console.warn("Leaflet map unavailable:",error.message);fail();}
}
function setMapColors() {
  if(!ready)return;
  const p=palette();
  if(leaf){
    $("dispatch-map").style.background=p.land;
    for(const [layer,kind] of leafBase) layer.setStyle(f=>leafStyle(f,kind));
    leafPlan.setStyle({color:p.plan});leafObserved.setStyle({color:p.traveled});
    return;
  }
  for(const [layer,property,color] of paletteProperties) map.setPaintProperty(layer,property,p[color]);
}
function fitRoute() {
  if(!ready||frame.hidden)return;
  if(leaf){leaf.invalidateSize({pan:false});leaf.fitBounds(routeBounds.map(ll),{padding:[30,28],maxZoom:15.5,animate:false});}
  else map.fitBounds(routeBounds,{padding:{top:30,bottom:26,left:28,right:28},duration:0,maxZoom:15.6});
}
function removeOverlays() {
  if(!ready)return;
  if(leaf){leafPlan.setLatLngs([]);leafObserved.setLatLngs([]);leafProvider.remove();leafDestination.remove();return;}
  map.getSource("plan").setData(empty);map.getSource("observed").setData(empty);
  provider.remove();destination.remove();
}
function renderMap({refit=false}={}) {
  const known=["normal","complete","stale"].includes(current);
  controls.hidden=!known||!ready;
  frame.hidden=!known||(!ready&&failed);
  fallback.hidden=!known||ready||!failed;
  play.hidden=current!=="normal";
  if(!known) {
    state.textContent=hiddenCases[current]||"Tracking unavailable.";
    key.textContent="";
    removeOverlays();
    return;
  }
  let sampleIndex=current==="stale"?lastNormal:index;
  state.textContent=current==="normal"?`Fictional observation ${index+1}/${samples.length} · recorded points only`:
    current==="stale"?`Last known · fictional observation ${sampleIndex+1}/${samples.length} · not current`:
    "Fictional completed request · no current provider location";
  if(!ready){if(!failed)state.textContent+=" · loading map";return;}
  if(leaf){leaf.invalidateSize({pan:false});leafPlan.setLatLngs(route.map(ll));leafDestination.addTo(leaf);}
  else {map.resize();map.getSource("plan").setData(collection(line(route)));destination.setLngLat(route[route.length-1]).addTo(map);}
  if(current==="complete"){
    if(leaf){leafProvider.remove();leafObserved.setLatLngs([]);}else {provider.remove();map.getSource("observed").setData(empty);}
    key.textContent="Illustrative planned route · destination · completed";
  } else {
    const point=route[samples[sampleIndex]];
    const prior=route[Math.max(0,samples[sampleIndex]-1)], next=route[Math.min(route.length-1,samples[sampleIndex]+1)];
    const angle=(Math.atan2((next[0]-prior[0])*Math.cos(point[1]*Math.PI/180),next[1]-prior[1])*180/Math.PI)-90;
    const description=current==="stale"?"Last known fictional provider position":"Fictional provider observation";
    const prefix=current==="stale"||samples[sampleIndex]===0?[]:route.slice(0,samples[sampleIndex]+1);
    if(leaf){
      leafProvider.setIcon(leafIcon("provider",description,angle)).setLatLng(ll(point)).addTo(leaf);
      leafProvider.getElement().querySelector(".track-marker").classList.toggle("stale",current==="stale");
      leafObserved.setLatLngs(prefix.map(ll));
    } else {
      provider.getElement().classList.toggle("stale",current==="stale");
      provider.getElement().setAttribute("aria-label",description);
      provider.getElement().title=description;
      provider.setRotation(angle).setLngLat(point).addTo(map);
      // Example route prefix, not independently observed continuous travel.
      map.getSource("observed").setData(prefix.length>1?collection(line(prefix)):empty);
    }
    key.textContent=current==="stale"?"Gray marker: last known · dashed line: illustrative route":
      "Arrow: fictional provider · dot: destination · solid: example route to sample · dashed: planned route";
  }
  if(refit)fitRoute();
}
function fail() {
  if(failed)return;
  failed=true;ready=false;stop();
  if(map){try{map.remove()}catch{} map=null;}
  if(leaf){try{leaf.remove()}catch{} leaf=null;}
  renderMap();
}
function useLeaflet() {
  if(leaf||failed)return;
  ready=false;
  if(map){try{map.remove()}catch{}map=null;}
  initLeaflet();
}
function initialize() {
  new MutationObserver(setMapColors).observe(document.documentElement,{attributes:true,attributeFilter:["data-ui-theme","data-theme"]});
  matchMedia("(prefers-color-scheme: dark)").addEventListener?.("change",setMapColors);
  if(!source?.Map){useLeaflet();return;}
  try{
    source.setWorkerUrl(new URL("./vendor/maplibre/maplibre-gl-csp-worker.js",location.href).href);
    source.setWorkerCount(1);
    const p=palette();
    const width=["interpolate",["linear"],["zoom"],12,1,15,3,18,10];
    const majorWidth=["interpolate",["linear"],["zoom"],12,1.4,15,5,18,15];
    // No HTTP tiles or location APIs. All features are local decoded GeoJSON.
    frame.hidden=false;
    map=new source.Map({container:"dispatch-map",style:{version:8,sources:{
        areas:{type:"geojson",data:mapData.areas},
        river:{type:"geojson",data:mapData.waterways},
        roads:{type:"geojson",data:mapData.roads},
        plan:{type:"geojson",data:empty},observed:{type:"geojson",data:empty}
      },layers:[
        {id:"land",type:"background",paint:{"background-color":p.land}},
        fill("parks","park",p.park),fill("buildings","building",p.building),
        {id:"rivers",type:"line",source:"river",paint:{"line-color":p.river,"line-width":["interpolate",["linear"],["zoom"],12,5,16,28]}},
        fill("water","water",p.water),
        {id:"road-outline",type:"line",source:"roads",filter:["in",["get","tier"],["literal",["major","minor"]]],layout:{"line-cap":"round","line-join":"round"},paint:{"line-color":p.edge,"line-width":["interpolate",["linear"],["zoom"],12,1.8,15,7,18,17]}},
        roads("paths","path",p.path,["interpolate",["linear"],["zoom"],12,.3,18,2]),
        roads("service","service",p.path,["interpolate",["linear"],["zoom"],12,.5,18,3]),
        roads("minor-roads","minor",p.minor,width),roads("major-roads","major",p.major,majorWidth),
        {id:"planned-route",type:"line",source:"plan",layout:{"line-cap":"round","line-join":"round"},paint:{"line-color":p.plan,"line-width":4.5,"line-dasharray":[1.5,1.4]}},
        {id:"observed-route",type:"line",source:"observed",layout:{"line-cap":"round","line-join":"round"},paint:{"line-color":p.traveled,"line-width":5}}
      ]},center:[-83.0015,39.965],zoom:13.8,minZoom:13,maxZoom:17.5,attributionControl:false,
      maxBounds:[[-83.025,39.947],[-82.977,39.984]],dragRotate:false,pitchWithRotate:false,
      touchPitch:false,cooperativeGestures:true,renderWorldCopies:false});
    map.scrollZoom.disable();map.touchZoomRotate.disableRotation();
    map.addControl(new source.NavigationControl({showCompass:false}),"top-right");
    map.on("error",e=>{if(!ready&&!leaf){console.warn("MapLibre unavailable; using Leaflet.");useLeaflet();}});
    map.once("load",()=>{
      if(failed||leaf||!map)return;
      ready=true;
      $("map-engine").textContent="MapLibre";
      provider=marker("provider","Fictional provider observation");
      destination=marker("destination","Fictional service destination");
      for(const location of mapData.labels) {
        const el=document.createElement("span");el.className="map-road-label";el.textContent=location.name;
        labels.push(new source.Marker({element:el,anchor:"bottom"}).setLngLat(location.position).addTo(map));
      }
      setMapColors();
      renderMap({refit:true});
    });
    $("dispatch-map").addEventListener("webglcontextlost",useLeaflet,true);
  }catch(error){console.warn("MapLibre unavailable; using Leaflet.");useLeaflet();}
}
play.addEventListener("click",()=>{
  if(current!=="normal"||!ready)return;
  if(timer){stop();return;}
  if(index===samples.length-1)index=0;
  lastNormal=index;renderMap();changePlay(true);
  timer=setInterval(()=>{
    if(current!=="normal"){stop();return;}
    index=Math.min(index+1,samples.length-1);lastNormal=index;renderMap();
    if(index===samples.length-1)stop();
  },1500);
});
fit.addEventListener("click",fitRoute);
export function showMapScenario(scenario) {
  stop();
  current=scenario;
  if(scenario==="normal"){index=2;lastNormal=index;}
  if(!map&&!leaf&&!failed&&["normal","complete","stale"].includes(scenario))initialize();
  renderMap({refit:true});
}
