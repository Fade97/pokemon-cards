"use strict";
const $ = id => document.getElementById(id);
const types = {LINE:"Kratzer", CORNER:"Ecke", EDGE:"Kante", SURFACE:"Oberfläche"};
const levels = {LIGHT:"Leicht", CLEAR:"Deutlich", SEVERE:"Stark"};
const faces = ["front","back"], lights = ["diffuse","left","right"];
const canvas = $("photo"), ctx = canvas.getContext("2d");
const inputs = [...document.querySelectorAll("#edges input")];
let W = 1260, H = 1760;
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
    images.clear();
    [W,H]=item.tilt?[504,704]:[1260,1760];
    dirty=false; checked=Array(item.tilt?1:2).fill(!!item.reviewed);
    ref=item.reference||{sample:item.sample,grade:null,front:blank(),back:item.tilt?null:blank()};
    $("faces").hidden=$("grade").parentElement.hidden=!!item.tilt;
    [...$("lights").children].forEach((b,i)=>b.textContent=item.tilt?"Winkel "+(i+1):["Diffus","Links","Rechts"][i]);
    inputs.forEach(input=>input.max=item.tilt?72:180);
    $("edgeHint").textContent=item.tilt
      ?"In Winkel 1 die Linien zur inneren Druckkante ziehen. Start bei 20 px. Bei abgeschnittenen Rändern „Kein Messrand“ wählen."
      :"Linien zur inneren Druckkante ziehen. Die Werte starten bei 50 Pixeln.";
    $("grade").value=ref.grade??""; $("sample").value=ref.sample;
    face=0;light=0;overlay=false;guides=true;marking=false;
    list(); fit(); loadPhoto(); render(); $("fields").scrollTop=0;
    statusText(!id?"Übung · wird nicht gespeichert":item.reviewed?"Referenz gespeichert":item.tilt?"Kippserie · nur Vorderseite":"Offene Aufnahme");
  } catch(e) {statusText(e.message,true)}
  finally {loading=false;$("fields").inert=false;controls()}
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
  $("compare").hidden=!item.automatic||dirty;
  $("overlay").textContent=overlay?"Vorschläge ausblenden":"Vorschläge zeigen";
  $("save").textContent=item.tilt||checked.every(Boolean)?(item.id?"Referenz speichern":"Übung auswerten"):"Andere Seite prüfen";
  $("save").disabled=saving||loading||!image||!checked[face]||(!dirty&&item.reviewed);
  $("next").disabled=saving;
  $("add").textContent=marking?"Ins Foto klicken · Abbrechen":"Stelle markieren";
  $("add").setAttribute("aria-pressed",marking);
  canvas.classList.toggle("mark",marking);
  $("lines").textContent=guides?"Linien aus":"Linien an";
}
function ratio(a,b){ const v=Math.round(100*a/(a+b)); return v+" / "+(100-v) }
function measure(){
  const b=side().borders;
  $("edges").hidden=!b;
  if(!b) return;
  inputs.forEach((input,i)=>{if(input!==document.activeElement)input.value=b[i]});
  document.querySelectorAll("#edges output").forEach((out,i)=>out.textContent=ratio(b[i*2],b[i*2+1]));
}
function render(){
  const f=side();
  for(const [id,index] of [["faces",face],["lights",light]]) {
    [...$(id).children].forEach((b,i)=>b.setAttribute("aria-pressed",index===i));
  }
  $("side").textContent=face?"Rückseite":"Vorderseite";
  $("checkLabel").textContent=$("side").textContent+" geprüft";
  $("none").checked=!f.borders;
  $("foil").value=f.foil;$("finishRow").hidden=!!face;
  $("marks").replaceChildren();
  f.marks.forEach((m,i)=>{
    const row=document.createElement("div");row.className="row";
    row.append(button((i+1)+" · "+types[m.type]+" · "+levels[m.verdict],()=>{
      light=m.light; cx=m.x;cy=m.y;zoom=5;loadPhoto();render();
    }),button("Entfernen",()=>{f.marks.splice(i,1);changed();render()}));
    $("marks").append(row);
  });
  if(item.automatic&&!dirty) {
    const a=item.automatic[faces[face]];
    $("overlay").hidden=!!item.tilt&&!a.borders;
    const d=item.tilt?["Kippserie · keine automatische Schadensprüfung"]:[a.marks.length+" Vorschläge · "+f.marks.length+" bestätigte Stellen"];
    if(f.borders&&a.borders) {
      const percent=(b,i)=>100*b[i]/(b[i]+b[i+1]);
      const delta=i=>Math.abs(percent(a.borders,i)-percent(f.borders,i)).toFixed(1).replace(".",",");
      d.push("Abweichung in Prozentpunkten", "Links/rechts "+delta(0)+" · Oben/unten "+delta(2));
    } else d.push("Zentrierung nicht vergleichbar");
    if(!face) d.push((item.tilt?"Finish im Kippmodell · ":"Finish der App · ")+[...$("foil").options].find(o=>o.value===a.foil).text);
    $("summary").textContent=d.join("\n");
  }
  controls(); measure(); draw();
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
    img.src="/api/"+item.id+"/"+name+".jpg";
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
  const s=Math.min((w-32)/W,(h-32)/H)*zoom;
  return {s,x:w/2-cx*s,y:h/2-cy*s,w,h};
}
function draw(){
  if(!item)return;
  const {s,x,y,w,h}=geometry(),d=devicePixelRatio;
  canvas.width=w*d;canvas.height=h*d;ctx.scale(d,d);
  $("scale").textContent=Math.round(zoom*100)+"%";
  if(!image||s<=0)return;
  ctx.drawImage(image,x,y,W*s,H*s);
  function plot(f,auto){
    ctx.strokeStyle=auto?"#ff8b67":"#5ce5ee";
    ctx.setLineDash(auto?[6,4]:[]);
    if(guides&&f.borders) {
      const [l,r,t,b]=f.borders;
      ctx.beginPath();
      for(const u of [l,W-r]){ctx.moveTo(x+u*s,y-9);ctx.lineTo(x+u*s,y+H*s+9)}
      for(const v of [t,H-b]){ctx.moveTo(x-9,y+v*s);ctx.lineTo(x+W*s+9,y+v*s)}
      ctx.stroke();
    }
    ctx.lineWidth=2;
    (f.marks??[]).forEach((m,i)=>{
      const u=x+m.x*s,v=y+m.y*s;
      ctx.beginPath();ctx.arc(u,v,auto?15:11,0,2*Math.PI);ctx.stroke();
      if(!auto){ctx.font="bold 13px system-ui";ctx.fillStyle="white";ctx.fillText(i+1,u+13,v-9)}
    });
  }
  ctx.shadowColor="#151119";ctx.shadowBlur=3;
  plot(side(),false);if(overlay&&!dirty)plot(item.automatic[faces[face]],true);
}
function fit(){zoom=1;cx=W/2;cy=H/2;draw()}
function zoomAt(mult,u=canvas.clientWidth/2,v=canvas.clientHeight/2){
  const {s,w,h}=geometry(),z=clamp(zoom*mult,1,18);
  if(z===1)return fit();
  cx=clamp(cx+(u-w/2)*(1-zoom/z)/s,0,W);cy=clamp(cy+(v-h/2)*(1-zoom/z)/s,0,H);
  zoom=z;draw();
}
canvas.onwheel=e=>{e.preventDefault();zoomAt(Math.exp(-e.deltaY*.002),e.offsetX,e.offsetY)};
canvas.onpointerdown=e=>{
  if(!image||saving||loading||e.button!==0)return;
  const {s,x,y}=geometry(),u=(e.offsetX-x)/s,v=(e.offsetY-y)/s;
  const f=side();
  if(marking){
    if(u<0||u>=W||v<0||v>=H||f.marks.length>=128)return;
    f.marks.push({type:$("type").value,verdict:$("severity").value,x:Math.floor(u),y:Math.floor(v),light});
    marking=false;changed();render();return;
  }
  const mark=f.marks.find(m=>Math.hypot(u-m.x,v-m.y)*s<12);
  let edge=-1;
  if(guides&&f.borders){
    const dist=f.borders.map((b,i)=>Math.abs(b-[u,W-u,v,H-v][i])*s);
    if(Math.min(...dist)<9)edge=dist.indexOf(Math.min(...dist));
  }
  drag={mark,edge,x:e.offsetX,y:e.offsetY,cx,cy};canvas.setPointerCapture(e.pointerId);
};
canvas.onpointermove=e=>{
  if(!drag)return;
  const {s,x,y}=geometry();
  if(drag.mark){
    drag.mark.x=clamp(Math.round((e.offsetX-x)/s),0,W-1);
    drag.mark.y=clamp(Math.round((e.offsetY-y)/s),0,H-1);
    changed();
  } else if(drag.edge<0){cx=clamp(drag.cx-(e.offsetX-drag.x)/s,0,W);cy=clamp(drag.cy-(e.offsetY-drag.y)/s,0,H)}
  else {
    const u=(e.offsetX-x)/s,v=(e.offsetY-y)/s;
    side().borders[drag.edge]=clamp(Math.round([u,W-u,v,H-v][drag.edge]),1,Number(inputs[drag.edge].max));
    changed();measure();
  }
  draw();
};
canvas.onlostpointercapture=()=>drag=null;
new ResizeObserver(draw).observe(canvas);
function switchView(next,angle) {
  if(!item||saving||loading||(item.tilt&&next!==0))return;
  drag=null;marking=false;overlay=false;
  if(face!==next){face=next;fit()}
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
$("none").onchange=()=>{side().borders=$("none").checked?null:blank().borders;changed();render()};
$("checked").onchange=()=>{checked[face]=$("checked").checked;changed(false)};
$("foil").onchange=()=>{side().foil=$("foil").value;changed();draw()};
$("sample").oninput=()=>{ref.sample=$("sample").value;changed(false)};
$("grade").oninput=()=>{ref.grade=$("grade").value===""?null:$("grade").valueAsNumber;changed(false)};
inputs.forEach((input,i)=>{
  input.oninput=()=>{
    if(!input.value||!input.validity.valid)return;
    side().borders[i]=input.valueAsNumber;changed();measure();draw();
  };
  input.onblur=()=>{if(side().borders)input.value=side().borders[i]};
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
  if(!item||e.target.matches("input,select")||e.ctrlKey||e.altKey||e.metaKey)return;
  if(["1","2","3"].includes(e.key))switchView(face,Number(e.key)-1);
  if(e.key==="Escape"){marking=false;controls()}
};
window.onbeforeunload=e=>{if(dirty&&item.id){e.preventDefault();e.returnValue=""}};
$("fields").inert=true;
refresh();
setInterval(refresh,60000);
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
      return;
    } else {
      line("Finish · "+m.correct+" von "+m.classified+" Entscheidungen richtig, "+m.unsure+" unklar.");
      line("Schäden · "+m.matched+" von "+m.expected+" bestätigten Stellen erkannt. "+
        (m.proposed-m.matched)+" zusätzliche Vorschläge. Gleiche Art und höchstens 40 Pixel Abstand zählen als Treffer.");
    }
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
  }catch(e){area.textContent=e.message}
};
