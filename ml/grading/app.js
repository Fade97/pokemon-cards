"use strict";
const $ = id => document.getElementById(id);
const types = {LINE:"Kratzer", CORNER:"Ecke", EDGE:"Kante", SURFACE:"Oberfläche"};
const levels = {LIGHT:"Leicht", CLEAR:"Deutlich", SEVERE:"Stark"};
const faces = ["front","back"], lights = ["diffuse","left","right"];
const canvas = $("photo"), ctx = canvas.getContext("2d");
const inputs = [...document.querySelectorAll("#edges input")];
let W = 1260, H = 1760, pad = 0;
let rows = [], item, ref, face = 0, light = 0, image, dirty = false, saving = false;
let checked = [], zoom = 1, cx = W/2, cy = H/2, drag, marking = false;
let guides = true, overlay = false, generation = 0, loading = false;
const images = new Map();
const side = () => ref[faces[face]];
const clamp = (n,a,b) => Math.min(b,Math.max(a,n));
const blank = () => ({borders:Array(4).fill(item.tilt?20:50), marks:[], foil:"UNKNOWN"});
const statusText = (message,warn=false) => {
  $("state").textContent=message;
  $("state").classList.toggle("warn",warn);
};
for(const [id,values] of [["type",types],["severity",levels]]) {
  for(const [value,name] of Object.entries(values)) $(id).add(new Option(name,value));
}
function button(text,action) {
  const b=document.createElement("button");
  b.textContent=text; b.onclick=action; return b;
}
async function api(url,options) {
  const response=await fetch(url,options);
  const data=await response.json();
  if(!response.ok) throw Error(data.error||"Anfrage fehlgeschlagen.");
  return data;
}
function list() {
  const count=rows.filter(r=>!r.reviewed).length;
  $("count").textContent=count+" offen · "+(rows.length-count)+" geprüft";
  $("empty").hidden=!!rows.length;
  $("list").replaceChildren();
  const query=$("filter").value.trim().toLowerCase();
  for(const row of rows.filter(r=>[r.sample,r.name].some(v=>v?.toLowerCase().includes(query)))) {
    const b=button(row.tilt?row.name+" · "+row.sample:row.sample,()=>openItem(row.id));
    const info=document.createElement("small");
    info.textContent=(row.reviewed?"Geprüft":"Offen")+(row.tilt?" · Kippserie":"")+" · "+new Date(row.createdAt).toLocaleString("de-DE",{day:"2-digit",month:"2-digit",hour:"2-digit",minute:"2-digit"});
    b.classList.toggle("active",row.id===item?.id);
    b.append(info); $("list").append(b);
  }
  $("demo").setAttribute("aria-pressed",!!item&&!item.id);
  $("next").hidden=!item?.reviewed||!rows.some(r=>!r.reviewed&&r.id!==item.id);
}
async function refresh() {
  try {
    rows=await api("/api"); list();
    if(!item&&!loading) await openItem(rows[0]?.id);
  } catch(e) {statusText(e.message,true)}
}
async function openItem(id) {
  if(saving||loading||(dirty&&!confirm("Ungespeicherte Eingaben verwerfen?"))) return;
  loading=true;
  $("fields").inert=true;
  try {
    item=id?await api("/api/"+id):{sample:"TEST-01",revision:0};
    proposals=null;images.clear();
    [W,H]=item.tilt?[504,704]:[1260,1760];
    pad=item.padding??0;
    dirty=false; checked=Array(item.tilt?1:2).fill(!!item.reviewed);
    ref=item.reference||{sample:item.sample,grade:null,front:blank(),back:item.tilt?null:blank()};
    $("faces").hidden=$("grade").parentElement.hidden=!!item.tilt;
    [...$("lights").children].forEach((b,i)=>b.textContent=item.tilt?"Winkel "+(i+1):["Diffus","Links","Rechts"][i]);
    inputs.forEach(input=>input.max=item.tilt?72:180);
    for(const f of [ref.front,ref.back])if(f)prepare(f,!!item.reference);
    if(item.draft&&!item.reference){
      ref.front.alignment=structuredClone(item.draft);
      ref.front.borders=Guides.widths(item.draft.photos[item.draft.primary]);
    }
    $("grade").value=ref.grade??""; $("sample").value=ref.sample;
    face=0;light=alignment().primary??0;layer="inner";selection=drag=null;overlay=false;guides=true;marking=false;
    image=null;list(); fit(); loadPhoto(); render(); $("fields").scrollTop=0;
    statusText(!id?"Übung · wird nicht gespeichert":item.reviewed?"Referenz gespeichert":
      item.draft?"Ränder vormarkiert · bitte prüfen":item.tilt?"Kippserie · nur Vorderseite":"Offene Aufnahme");
  } catch(e) {statusText(e.message,true)}
  finally {loading=false;$("fields").inert=false;controls();draw()}
}
function changed(recheck=true) {
  if(recheck) checked[face]=false;
  dirty=true; overlay=false;
  statusText(item.id?"Ungespeicherte Änderungen":"Übung · wird nicht gespeichert",true);
  controls();
}
function controls(){
  if(!item) return;
  $("progress").textContent=checked.filter(Boolean).length+" / "+checked.length+" geprüft";
  $("checked").checked=checked[face];
  $("checked").disabled=!image;
  $("detect").disabled=detecting||!image;
  $("draft").disabled=detecting||!image;
  $("detect").textContent=detecting?"Suche Ränder …":"Ränder erkennen";
  $("applyEdges").disabled=!image||!guides;
  $("compare").hidden=!item.automatic||dirty;
  $("overlay").textContent=overlay?"Vorschläge ausblenden":"Vorschläge zeigen";
  $("save").textContent=item.tilt||checked.every(Boolean)?(item.id?"Referenz speichern":"Übung auswerten"):"Andere Seite prüfen";
  $("save").disabled=saving||loading||!image||!checked[face]||(!dirty&&item.reviewed);
  $("next").disabled=saving;
  $("add").textContent=marking?"Ins Foto klicken · Abbrechen":"Stelle markieren";
  $("add").setAttribute("aria-pressed",marking);
  updateCursor();
  $("lines").textContent=guides?"Linien aus":"Linien an";
}
function ratio(a,b){ const v=Math.round(100*a/(a+b)); return v+" / "+(100-v) }
let layer="inner",selection=null;
const alignment=()=>side().alignment;
const photo=()=>alignment().photos[light];
const initial=()=>Guides.straight(blank().borders);
function prepare(f,legacy){
  if(f.alignment)return;
  f.alignment={primary:legacy&&f.borders?0:null,disabled:!!legacy&&!f.borders,
    photos:[f.borders?Guides.straight(f.borders):initial(),initial(),initial()]};
  if(!legacy)f.borders=null;
}
function updateBorders(){
  const {primary,disabled,photos}=alignment();
  side().borders=disabled||primary===null?null:Guides.widths(photos[primary]);
  changed();measure();draw();
}
function measure(){
  const {primary,disabled}=alignment();
  $("assisted").hidden=!photo().assisted;
  $("draft").hidden=!item.draft||(!item.reviewed&&photo().assisted);
  $("alignment").hidden=disabled;
  $("none").checked=disabled;
  if(disabled)return;
  $("outer").setAttribute("aria-pressed",layer==="outer");
  $("inner").setAttribute("aria-pressed",layer==="inner");
  $("edgeHint").textContent=layer==="outer"
    ?"Gelbe Linien an die Außenkanten ziehen. Die Griffe neigen die Linien. Danach den Druckrand prüfen."
    :"Blaue Linien an die Druckkante ziehen. Griffe zum Neigen ziehen. Jedes Foto hat eigene Linien.";
  $("primary").textContent=primary===null?"Startwerte":"Messbild "+(primary+1);
  $("choose").hidden=primary===light;
  $("reset").title="Beide Ränder nur für dieses Bild zurücksetzen";
  const b=Guides.widths(photo());
  inputs.forEach((input,i)=>{if(input!==document.activeElement)input.value=Math.round(b[i]*10)/10});
  document.querySelectorAll("#edges output").forEach((out,i)=>out.textContent=ratio(b[i*2],b[i*2+1]));
}
function applyLine(hit,delta){
  const max=item.tilt?72:180;
  const pair=Guides.move(hit.pair,hit.handle,delta,layer==="inner"?1:-max,max);
  if(pair.every((n,i)=>n===photo()[layer][hit.edge][i]))return;
  photo()[layer][hit.edge]=pair;
  if(layer==="inner"&&alignment().primary===null)alignment().primary=light;
  updateBorders();
}
function screenLine(i,t,plane=layer,model=photo()){
  const {x,y,s}=geometry();
  const [u,v]=Guides.line(model,plane,i,t,W,H,Guides.projection(model.outer,W,H));
  return [x+u*s,y+v*s];
}
function visibleLayers(){
  if(layer==="outer")return ["inner","outer"];
  return photo().outer.every(p=>p.every(n=>n===0))?["inner"]:["outer","inner"];
}
function hitGuide(x,y){
  if(!guides||alignment().disabled||marking)return null;
  let hit=null,best=10;
  for(const plane of visibleLayers()){
    for(let i=0;i<4;i++){
      if(plane===layer)for(const [handle,t] of Guides.handles.entries()){
        const [u,v]=screenLine(i,t);
        if(Math.hypot(u-x,v-y)<11)return {plane,edge:i,handle,t};
      }
      const [a,b]=screenLine(i,0,plane),[c,d]=screenLine(i,1,plane);
      const t=clamp(((x-a)*(c-a)+(y-b)*(d-b))/((c-a)**2+(d-b)**2),0,1);
      const dist=Math.hypot(a+t*(c-a)-x,b+t*(d-b)-y);
      if(dist<=best){best=dist;hit={plane,edge:i,handle:null,t}}
    }
  }
  return hit;
}
function pointerTarget(x,y){
  if(proposals)return {};
  const {s,x:left,y:top}=geometry();
  const mark=side().marks.find(m=>m.light===light&&Math.hypot(x-left-m.x*s,y-top-m.y*s)<12);
  return {mark,guide:mark?null:hitGuide(x,y)};
}
let pointer=null;
function updateCursor(){
  if(!image||loading||saving){canvas.style.cursor="";return}
  if(marking){canvas.style.cursor="crosshair";return}
  const target=drag||(pointer&&pointerTarget(...pointer));
  canvas.style.cursor=target?.guide?(target.guide.edge<2?"ew-resize":"ns-resize"):
    target?.mark?"move":drag?"grabbing":"grab";
}
function paintGuides(){
  if(!guides||alignment().disabled)return;
  const color=plane=>plane==="outer"?"#ffd05e":"#5ce5ee";
  ctx.save();
  for(const plane of visibleLayers()){
    ctx.strokeStyle=color(plane);
    ctx.setLineDash(plane===layer?[]:[5,5]);
    for(let i=0;i<4;i++){
      ctx.lineWidth=plane===layer&&selection?.edge===i?1.8:1;
      ctx.beginPath();ctx.moveTo(...screenLine(i,0,plane));ctx.lineTo(...screenLine(i,1,plane));ctx.stroke();
      if(plane!==layer)continue;
      for(const [handle,t] of Guides.handles.entries()){
        const active=selection?.edge===i&&selection.handle===handle;
        ctx.beginPath();ctx.arc(...screenLine(i,t),active?6:5,0,Math.PI*2);
        ctx.fillStyle=active?color(plane):"#211b23";ctx.fill();ctx.lineWidth=2;ctx.stroke();
      }
    }
  }
  if(drag?.guide){
    const {edge,t,pair}=drag.guide;
    const {x,y,w,h,s}=geometry(),r=Math.min(74,w/5,h/5);
    const [u,v]=screenLine(edge,t),[a,b]=screenLine(edge,0),[c,d]=screenLine(edge,1);
    const mx=u<w/2?w-r-14:r+14,my=clamp(v,r+14,h-r-14);
    const z=Math.max(4,5/s);
    ctx.beginPath();ctx.arc(mx,my,r,0,Math.PI*2);ctx.fillStyle="#19161c";ctx.fill();ctx.stroke();ctx.clip();
    drawPhoto(mx+(x-u)*z,my+(y-v)*z,s*z);
    ctx.beginPath();ctx.moveTo(mx+(a-u)*z,my+(b-v)*z);ctx.lineTo(mx+(c-u)*z,my+(d-v)*z);
    ctx.lineWidth=1;ctx.stroke();
    const [start,end]=photo()[layer][edge];
    const distance=Math.abs((start-pair[0])*(1-t)+(end-pair[1])*t);
    ctx.fillStyle="#19161c";ctx.fillRect(mx-r,my+r-32,2*r,32);
    ctx.textAlign="center";ctx.font="600 13px system-ui";ctx.fillStyle="#fffcf8";
    ctx.fillText(distance.toFixed(1).replace(".",",")+" px",mx,my+r-13);
  }
  ctx.restore();
}
// Proposals are separate from the editable reference until explicitly accepted.
let proposals=null,detecting=false;
function renderProposals(){
  $("detect").hidden=!pad;
  $("fields").hidden=$("reviewActions").hidden=!!proposals;
  $("proposals").hidden=!proposals;
  if(!proposals)return;
  const fit=proposals[light],labels=["Links","Rechts","Oben","Unten"];
  const complete=fit.outer.every(Boolean),printed=fit.inner.every(Boolean);
  $("applyEdges").textContent=printed?"Beide Ränder übernehmen":"Nur Kartenrand übernehmen";
  $("applyEdges").hidden=!complete;
  $("fitStatus").textContent=!complete?"Außenkante unklar. Prüfe ein anderes Foto.":
    !printed?"Der Druckrand ist unvollständig. Stelle ihn von Hand ein.":
    fit.unusual?"Ungewöhnliche Randbreite. Prüfe, ob eine zweite Karte oder ein Schatten sichtbar ist.":
    "Kontrolliere die gelben Außenkanten und die blauen Druckkanten im Zoom.";
  const recovered=labels.filter((_,i)=>fit.inner[i]?.recovered);
  if(recovered.length)$("fitStatus").textContent+=" Mehrere Drucklinien erkannt. Bitte im Zoom prüfen – "+recovered.join(", ")+".";
  $("choices").replaceChildren();
  proposals.forEach((result,i)=>{
    const count=[...result.outer,...result.inner].filter(Boolean).length;
    const b=button($("lights").children[i].textContent,()=>switchView(face,i));
    const total=document.createElement("strong");
    total.textContent=count+" / 8";b.append(total);
    b.setAttribute("aria-pressed",light===i);
    $("choices").append(b);
  });
  const table=$("fitDetails");
  table.replaceChildren();
  for(let i=0;i<4;i++){
    const row=table.insertRow();
    const edge=fit.inner[i];
    const px=edge?((edge.pair[0]+edge.pair[1])/2).toFixed(1).replace(".",",")+" px":"–";
    for(const text of [labels[i],fit.outer[i]?"Erkannt":"Unklar",px])row.insertCell().textContent=text;
  }
}
function paintProposals(){
  if(!guides)return;
  const fit=proposals[light],model=initial();
  ctx.save();
  ctx.setLineDash([6,3]);
  for(const plane of ["outer","inner"]){
    ctx.strokeStyle=plane==="outer"?"#ffd05e":"#5ce5ee";
    fit[plane].forEach((line,i)=>{
      if(!line)return;
      model[plane][i]=line.pair;
      ctx.beginPath();
      ctx.moveTo(...screenLine(i,0,plane,model));ctx.lineTo(...screenLine(i,1,plane,model));ctx.stroke();
    });
  }
  ctx.restore();
}
function showProposals(series){
  proposals=series;
  selection=drag=null;marking=overlay=false;guides=true;
  render();
}
$("draft").onclick=()=>{
  const lines=pairs=>pairs.map(pair=>({pair:[...pair]}));
  showProposals(item.draft.photos.map(p=>({outer:lines(p.outer),inner:lines(p.inner)})));
};
$("detect").onclick=async()=>{
  const current=item,which=face;
  detecting=true;controls();
  try{
    const series=await api("/api/"+item.id+"/edges-"+faces[face]);
    if(item!==current||face!==which||saving||loading||alignment().disabled)return;
    showProposals(series);
  }catch(e){if(item===current)statusText(e.message,true)}
  finally{detecting=false;controls()}
};
$("dismissEdges").onclick=()=>{proposals=null;render()};
$("applyEdges").onclick=()=>{
  const fit=proposals[light];
  if(!image||!guides||!fit.outer.every(Boolean))return;
  const target=photo();
  target.outer=fit.outer.map(edge=>edge.pair);
  target.assisted=true;
  if(fit.inner.every(Boolean)){
    target.inner=fit.inner.map(edge=>edge.pair);
    if(alignment().primary===null)alignment().primary=light;
  }
  proposals=null;layer="inner";guides=true;
  updateBorders();render();
};

function render(){
  const f=side();
  for(const [id,index] of [["faces",face],["lights",light]]) {
    [...$(id).children].forEach((b,i)=>b.setAttribute("aria-pressed",index===i));
  }
  $("side").textContent=face?"Rückseite":"Vorderseite";
  $("checkLabel").textContent=$("side").textContent+" geprüft";

  $("foil").value=f.foil;$("finishRow").hidden=!!face;
  $("marks").replaceChildren();
  f.marks.forEach((m,i)=>{
    const row=document.createElement("div");row.className="row";
    row.append(button((i+1)+" · "+types[m.type]+" · "+levels[m.verdict],()=>{
      cx=m.x;cy=m.y;zoom=5;switchView(face,m.light);
    }),button("Entfernen",()=>{f.marks.splice(i,1);changed();render()}));
    $("marks").append(row);
  });
  if(item.automatic&&!dirty) {
    const a=item.automatic[faces[face]];
    $("overlay").hidden=!(light===0&&a.borders)&&!a.marks?.some(m=>m.light===light);
    const d=item.tilt?["Kippserie · keine automatische Schadensprüfung"]:[a.marks.length+" Vorschläge · "+f.marks.length+" bestätigte Stellen"];
    if(f.borders&&a.borders) {
      d.push("Messbild "+(alignment().primary+1)+" im Vergleich zu Bild 1");
      const percent=(b,i)=>100*b[i]/(b[i]+b[i+1]);
      const delta=i=>Math.abs(percent(a.borders,i)-percent(f.borders,i)).toFixed(1).replace(".",",");
      d.push("Abweichung in Prozentpunkten", "Links/rechts "+delta(0)+" · Oben/unten "+delta(2));
    } else d.push("Zentrierung nicht vergleichbar");
    if(!face) d.push((item.tilt?"Finish im Kippmodell · ":"Finish der App · ")+[...$("foil").options].find(o=>o.value===a.foil).text);
    $("summary").textContent=d.join("\n");
  }
  renderProposals();controls(); measure(); draw();
}

// Synthetic optical target. Practice data never reaches the server.
function target(){
  const c=document.createElement("canvas");c.width=W;c.height=H;
  const g=c.getContext("2d");
  g.fillStyle=face?"#192f52":"#eee1c5";g.beginPath();g.roundRect(0,0,W,H,60);g.fill();
  g.fillStyle=face?"#b5dce1":"#183a40";g.fillRect(60,45,1160,1660);
  const ink=face?"#192f52":"#ffba81";
  g.fillStyle=ink;g.textAlign="center";g.font="bold 42px sans-serif";
  g.fillText("FOILARK    /    MESSKARTE",640,190);
  g.font="32px monospace";g.fillText(face?"RÜCKSEITE":"VORDERSEITE",640,260);
  g.save();g.translate(640,825);
  for(let i=0;i<96;i++){
    g.rotate(Math.PI/48);g.beginPath();g.moveTo(0,0);g.arc(0,0,410,0,Math.PI/96);g.fill();
    g.fillRect(435,-2,i%4?18:38,4);
  }
  g.restore();
  for(let i=0;i<9;i++){g.fillStyle="hsl(190 10% "+(10+i*10)+"%)";g.fillRect(190+i*100,1400,100,100)}
  g.fillStyle=ink;g.fillText("TEST 01   /   1260 × 1760",640,1600);
  if(light) {
    const grad=g.createLinearGradient(0,0,W,0);
    grad.addColorStop(light===1?0:1,"#ffffff55");grad.addColorStop(light===1?1:0,"#00000022");
    g.fillStyle=grad;g.fillRect(60,45,1160,1660);
    g.strokeStyle="#fff";g.lineWidth=3;g.beginPath();g.moveTo(200,460);g.lineTo(310,550);g.stroke();
  }
  return c;
}
function loadPhoto(){
  const n=++generation;image=null;
  if(!item.id){image=target();return}
  // Keep the current card in RAM so cycling between the three lights has no network round trip.
  const photoKey=i=>item.tilt?"angle-"+(i+1):faces[face]+"-"+lights[i];
  const key=photoKey(light);
  for(const angle of [light,0,1,2]) {
    const name=photoKey(angle);
    if(images.has(name))continue;
    const img=new Image();
    images.set(name,img);
    img.src="/api/"+item.id+"/"+(item.tilt&&pad?"context-":"")+name+".jpg";
  }
  const img=images.get(key);
  if(img.complete&&img.naturalWidth){image=img;return}
  img.decode().then(()=>{
    if(n===generation){image=img;controls();draw()}
  }).catch(()=>{
    if(images.get(key)===img)images.delete(key);
    if(n===generation)statusText("Foto fehlt. Aufnahme neu öffnen.",true);
  });
}
function geometry(){
  const w=canvas.clientWidth,h=canvas.clientHeight;
  const s=Math.min((w-32)/(W+2*pad),(h-32)/(H+2*pad))*zoom;
  return {s,x:w/2-cx*s,y:h/2-cy*s,w,h};
}
// All measurements stay relative to the nominal card origin, including in the magnifier.
function drawPhoto(x,y,s){
  ctx.drawImage(image,x-pad*s,y-pad*s,(W+2*pad)*s,(H+2*pad)*s);
}
function draw(){
  if(!item||!ref)return;
  const {s,x,y,w,h}=geometry(),d=devicePixelRatio;
  canvas.width=w*d;canvas.height=h*d;ctx.scale(d,d);
  $("scale").textContent=Math.round(zoom*100)+"%";
  if(loading||!image||s<=0)return;
  drawPhoto(x,y,s);
  function plot(f,auto){
    ctx.strokeStyle=auto?"#ff8b67":"#5ce5ee";
    ctx.setLineDash(auto?[6,4]:[]);
    if(auto&&light===0&&guides&&f.borders) {
      const [l,r,t,b]=f.borders;
      ctx.beginPath();
      for(const u of [l,W-r]){ctx.moveTo(x+u*s,y-9);ctx.lineTo(x+u*s,y+H*s+9)}
      for(const v of [t,H-b]){ctx.moveTo(x-9,y+v*s);ctx.lineTo(x+W*s+9,y+v*s)}
      ctx.stroke();
    }
    ctx.lineWidth=2;
    (f.marks??[]).forEach((m,i)=>{
      if(m.light!==light)return;
      const u=x+m.x*s,v=y+m.y*s;
      ctx.beginPath();ctx.arc(u,v,auto?15:11,0,2*Math.PI);ctx.stroke();
      if(!auto){ctx.font="bold 13px system-ui";ctx.fillStyle="white";ctx.fillText(i+1,u+13,v-9)}
    });
  }
  ctx.shadowColor="#151119";ctx.shadowBlur=3;
  if(!drag)updateCursor();
  if(proposals){paintProposals();return}
  paintGuides();
  plot(side(),false);if(overlay&&!dirty)plot(item.automatic[faces[face]],true);
}
function fit(){zoom=1;cx=W/2;cy=H/2;draw()}
function zoomAt(mult,u=canvas.clientWidth/2,v=canvas.clientHeight/2){
  const {s,w,h}=geometry(),z=clamp(zoom*mult,1,18);
  if(z===1)return fit();
  cx=clamp(cx+(u-w/2)*(1-zoom/z)/s,-pad,W+pad);cy=clamp(cy+(v-h/2)*(1-zoom/z)/s,-pad,H+pad);
  zoom=z;draw();
}
canvas.onwheel=e=>{e.preventDefault();if(!drag)zoomAt(Math.exp(-e.deltaY*.002),e.offsetX,e.offsetY)};
canvas.onpointerdown=e=>{
  if(!image||saving||loading||drag||e.button!==0)return;
  const {s,x,y}=geometry(),u=(e.offsetX-x)/s,v=(e.offsetY-y)/s;
  const f=side();
  if(marking){
    if(u< -pad||u>=W+pad||v< -pad||v>=H+pad||f.marks.length>=128)return;
    f.marks.push({type:$("type").value,verdict:$("severity").value,x:Math.floor(u),y:Math.floor(v),light});
    marking=false;changed();render();return;
  }
  const {mark,guide}=pointerTarget(e.offsetX,e.offsetY);
  selection=guide;
  if(selection){
    layer=guide.plane;
    selection.pair=photo()[layer][selection.edge].slice();
    measure();
  }
  drag={mark,guide:selection,x:e.offsetX,y:e.offsetY,cx,cy};
  canvas.setPointerCapture(e.pointerId);
  updateCursor();draw();
};
canvas.onpointerleave=()=>{pointer=null;updateCursor()};
canvas.onpointerenter=e=>{pointer=[e.offsetX,e.offsetY];updateCursor()};
canvas.onpointermove=e=>{
  pointer=[e.offsetX,e.offsetY];
  if(!image||saving||loading)return;
  if(!drag){updateCursor();return}
  const {s,x,y}=geometry();
  if(drag.mark){
    drag.mark.x=clamp(Math.round((e.offsetX-x)/s),-pad,W+pad-1);
    drag.mark.y=clamp(Math.round((e.offsetY-y)/s),-pad,H+pad-1);
    changed();
  } else if(!drag.guide){cx=clamp(drag.cx-(e.offsetX-drag.x)/s,-pad,W+pad);cy=clamp(drag.cy-(e.offsetY-drag.y)/s,-pad,H+pad)}
  else {
    applyLine(drag.guide,Guides.dragDelta(drag.guide.edge,e.offsetX-drag.x,e.offsetY-drag.y));
    return;
  }
  draw();
};
canvas.onlostpointercapture=()=>{drag=null;updateCursor();draw()};
canvas.onkeydown=e=>{
  if(!image||!selection||drag||saving||loading||!guides||alignment().disabled||marking)return;
  const {edge}=selection;
  const keys=edge<2?["ArrowLeft","ArrowRight"]:["ArrowUp","ArrowDown"];
  if(!keys.includes(e.key))return;
  e.preventDefault();
  const delta=(keys.indexOf(e.key)===edge%2? -1:1)*(e.shiftKey ? 0.1 : 0.5);
  applyLine({...selection,pair:photo()[layer][edge]},delta);
};
new ResizeObserver(draw).observe(canvas);
function switchView(next,angle) {
  if(!item||saving||loading||(item.tilt&&next!==0))return;
  selection=drag=null;marking=false;overlay=false;
  if(face!==next){proposals=null;face=next;angle=alignment().primary??0;fit()}
  light=angle;loadPhoto();render();
}
[...$("faces").children].forEach((b,i)=>b.onclick=()=>switchView(i,light));
[...$("lights").children].forEach((b,i)=>b.onclick=()=>switchView(face,i));
$("lines").onclick=()=>{guides=!guides;controls();draw()};
$("plus").onclick=()=>zoomAt(1.5);
$("minus").onclick=()=>zoomAt(1/1.5);
$("fit").onclick=fit;
$("filter").oninput=list;
$("refresh").onclick=refresh;
$("demo").onclick=()=>openItem();
$("overlay").onclick=()=>{overlay=!overlay;controls();draw()};
$("add").onclick=()=>{marking=!marking;controls()};
for(const mode of ["inner","outer"])$(mode).onclick=()=>{
  layer=mode;selection=drag=null;guides=true;marking=false;render();
};
$("choose").onclick=()=>{alignment().primary=light;updateBorders()};
$("reset").onclick=()=>{
  selection=drag=null;
  alignment().photos[light]=initial();
  if(alignment().primary===light)alignment().primary=null;
  updateBorders();
};
$("none").onchange=()=>{
  selection=drag=null;
  alignment().disabled=$("none").checked;
  updateBorders();
};
$("checked").onchange=()=>{checked[face]=$("checked").checked;changed(false)};
$("foil").onchange=()=>{side().foil=$("foil").value;changed();draw()};
$("sample").oninput=()=>{ref.sample=$("sample").value;changed(false)};
$("grade").oninput=()=>{ref.grade=$("grade").value===""?null:$("grade").valueAsNumber;changed(false)};
inputs.forEach((input,i)=>{
  input.oninput=()=>{
    if(!input.value||!input.validity.valid)return;
    const pair=photo().inner[i];
    layer="inner";guides=true;selection=drag=null;
    applyLine({edge:i,handle:null,pair},input.valueAsNumber-Guides.widths(photo())[i]);
  };
  input.onblur=()=>{input.value=Math.round(Guides.widths(photo())[i]*10)/10};
});
$("next").onclick=()=>openItem(rows.find(r=>!r.reviewed&&r.id!==item.id)?.id);
$("save").onclick=async()=>{
  if(!checked.every(Boolean))return switchView(1-face,0);
  if(!$("sample").reportValidity()||!$("grade").reportValidity())return;
  saving=true;$("fields").inert=true;controls();
  try{
    if(item.id){
      item=await api("/api/"+item.id,{method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({reference:ref,revision:item.revision})});
      statusText("Referenz gespeichert · Version "+item.revision);
      await refresh();
    }else{
      const answer={...blank(),borders:[60,40,45,55],marks:[{x:255,y:505,type:"LINE",light:1,verdict:"CHECK"}]};
      item.automatic={front:answer,back:answer};
      item.reviewed=true;statusText("Übung abgeschlossen · keine Daten gespeichert");
    }
    dirty=false;render();$("compare").scrollIntoView({block:"nearest"});
  }catch(e){statusText(e.message,true)}
  finally{saving=false;$("fields").inert=false;controls()}
};
window.onkeydown=e=>{
  if(!item||$("results").open||e.target.matches("input,select")||e.ctrlKey||e.altKey||e.metaKey)return;
  if(["1","2","3"].includes(e.key))switchView(face,Number(e.key)-1);
  if(e.key==="Escape"){marking=false;proposals=null;render()}
};
window.onbeforeunload=e=>{if(dirty&&item.id){e.preventDefault();e.returnValue=""}};
$("fields").inert=true;
refresh();
setInterval(refresh,60000);
function showReports(area,reports,line,format,calibration){
  if(reports===null)return line("TAG-Vergleich konnte nicht geladen werden. Bitte die lokale Datei prüfen.");
  if(!reports?.length)return;
  line("TAG-Vergleich · "+reports.length+" Karten","h3");
  if(calibration){
    const {before,after,summary,corners}=calibration;
    line("Zentrierung auf "+after+" von "+reports.length*2+" Seiten messbar. Ohne zweite Prüfung der Drucklinien waren es "+before+".");
    const scores=document.createElement("table");
    scores.id="scanScores";
    const head=scores.createTHead().insertRow();
    for(const text of ["Scan","Rohfehler","Testfehler","Korrektur"]){
      const th=document.createElement("th");th.textContent=text;head.append(th);
    }
    const rows=scores.createTBody();
    for(const [label,s] of [["Vorne",summary.front],["Hinten",summary.back]]){
      const tr=rows.insertRow();
      for(const value of [label,format(s.raw),format(s.heldOut),s.scale===1?"Aus":"Aktiv"]){
        tr.insertCell().textContent=value;
      }
    }
    area.append(scores);
    line("Mittlerer absoluter Fehler in Prozentpunkten. Für den Test bleibt die jeweilige Karte beim Berechnen der Korrektur außen vor. Das Profil gilt nur für Scans.");
    line("Weiße Stellen an den hinteren Ecken stimmen mit "+corners.matched+" von "+corners.reported+" TAG-Markierungen überein. "+corners.extra+" weitere Ecken fallen auf. Keine automatische Schadenskorrektur.");
    line("Notensimulation","h3");
  }
  const below=reports.filter(r=>r.high<r.grade).length;
  line("Bei "+below+" von "+reports.length+" Karten liegt die TAG-Note über unserer Spanne, wenn jede gemeldete Schadstelle als leicht zählt.");
  line("Die Simulation nutzt die Zentrierung beider Seiten. Die Schwere der Schäden ist eine Annahme. Der Vergleich hat keinen Einfluss auf deine Kalibrierung.");
  const table=document.createElement("table"),detail=document.createElement("section");
  table.id="reports";
  detail.id="reportDetail";
  detail.setAttribute("aria-live","polite");
  const head=table.createTHead().insertRow();
  for(const name of ["Karte","Stellen","TAG","Simulation"]){
    const th=document.createElement("th");th.textContent=name;head.append(th);
  }
  const body=table.createTBody(),detailRow=document.createElement("tr");
  const detailCell=detailRow.insertCell();
  detailCell.colSpan=head.cells.length;
  detailCell.append(detail);
  function show(r,selected){
    for(const b of table.querySelectorAll("button"))b.setAttribute("aria-pressed",b===selected);
    selected.closest("tr").after(detailRow);
    detail.replaceChildren();
    const link=document.createElement("a");
    link.href="https://my.taggrading.com/card/"+encodeURIComponent(r.cert);
    link.target="_blank";link.rel="noopener noreferrer";
    link.textContent=r.name+" · TAG-Bericht öffnen ↗";
    detail.append(link);
    if(r.scans?.length){
      const scans=document.createElement("div");
      scans.className="reportScans";
      for(const side of r.scans){
        const file=encodeURIComponent(r.cert)+"-"+side+".jpg";
        const a=document.createElement("a"),img=document.createElement("img");
        a.href="/tag/"+file;a.target="_blank";a.rel="noopener noreferrer";
        img.alt="";img.src="/tag/preview/"+file;
        a.append(img,side==="front"?"Vorderseite ↗":"Rückseite ↗");
        scans.append(a);
      }
      detail.append(scans);
    }
    const note=(text,title=false)=>{const p=document.createElement("p");p.textContent=text;p.classList.toggle("faceTitle",title);detail.append(p)};
    note(format(r.widthIn*25.4)+" × "+format(r.heightIn*25.4)+" mm · Höchstnote allein nach Zentrierung "+r.ceiling);
    const pair=n=>format(n)+" / "+format(100-n);
    for(const [label,side,marks] of [["Vorne","front",r.marksFront],["Hinten","back",r.marksBack]]){
      const [x,y]=r[side];
      note(label+" · TAG · Links/rechts "+pair(x)+" · Oben/unten "+pair(y),true);
      const scan=calibration?.records[r.cert]?.[side];
      if(scan){
        const values=calibration.summary[side].scale!==1?scan.heldOut:scan.raw;
        if(values&&!values.includes(null)){
          note("Scan · Links/rechts "+pair(values[0])+" · Oben/unten "+pair(values[1]));
        }else note("Druckrand nicht vollständig messbar.");
      }
      note(marks.join(" · ")||"Keine bewertungsrelevante Schadstelle gemeldet.");
    }
  }
  for(const r of reports){
    const row=body.insertRow(),b=button(r.name,()=>show(r,b));
    b.setAttribute("aria-controls",detail.id);
    row.insertCell().append(b);
    for(const v of [r.marksFront.length+r.marksBack.length,format(r.grade),r.low+"–"+r.high]){
      row.insertCell().textContent=v;
    }
  }
  area.append(table);
  show(reports[0],table.querySelector("button"));
}
$("stats").onclick=async()=>{
  const area=$("metrics");
  area.textContent="Laden …";
  $("results").showModal();
  function line(text,tag="p"){
    const node=document.createElement(tag);node.textContent=text;area.append(node);
  }
  const format=n=>n===null?"–":n.toLocaleString("de-DE",{maximumFractionDigits:2});
  try {
    const m=await api("/metrics");
    area.replaceChildren();
    if(m.tilts.records||rows.some(r=>r.tilt)){
      line("Kippserien · "+m.tilts.records+" geprüfte Vorderseiten","h3");
      if(m.tilts.classified)line("Finish im Kippmodell · "+m.tilts.correct+" von "+m.tilts.classified+" stimmen mit deiner Bewertung überein.");
      line("Diese Archivbilder zählen separat. Für feine Kratzer und exakte Außenkanten reicht die Auflösung nur bedingt.");
    }
    line("Sechs-Foto-Modus · "+m.cards+" Karten · "+m.records+" geprüfte Aufnahmen","h3");
    if(!m.records){
      line("Noch keine vollständige Aufnahme mit Vorder- und Rückseite geprüft.");
      return showReports(area,m.tag,line,format,m.scanCalibration);
    }
    line("Finish · "+m.correct+" von "+m.classified+" Entscheidungen richtig, "+m.unsure+" unklar.");
    line("Schäden · "+m.matched+" von "+m.expected+" bestätigten Stellen erkannt. "+
      (m.proposed-m.matched)+" zusätzliche Vorschläge. Gleiche Art und höchstens 40 Pixel Abstand zählen als Treffer.");
    if(m.assisted)line(m.assisted+" Seiten mit übernommenen Randvorschlägen sind vom Zentrierungsfehler ausgenommen.");
    for(const [device,axes] of Object.entries(m.devices)){
      line("Zentrierung · "+device,"h3");
      const table=document.createElement("table");
      function row(values,tag="td"){
        const tr=table.insertRow();
        for(const v of values){const td=document.createElement(tag);td.textContent=v;tr.append(td)}
      }
      row(["Anteil","Karten","Fehler","Korrektur","Testfehler"],"th");
      for(const [key,name] of Object.entries({frontX:"Vorne links",frontY:"Vorne oben",backX:"Hinten links",backY:"Hinten oben"})){
        const a=axes[key];row([name,a.cards,format(a.mae),format(a.correction),format(a.heldOut)]);
      }
      area.append(table);
    }
    line("Ab fünf verschiedenen Kartencodes pro Gerät und Messrichtung wird eine Korrektur in Prozentpunkten geschätzt. Wiederholungen derselben Karte zählen gemeinsam.");
    line("Der Testfehler gibt die mittlere absolute Abweichung an, wenn die jeweils getestete Karte beim Schätzen ausgelassen wird. Die App übernimmt diese Werte nicht automatisch.");
    showReports(area,m.tag,line,format,m.scanCalibration);
  }catch(e){area.textContent=e.message}
};
