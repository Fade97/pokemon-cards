// SPDX-License-Identifier: GPL-3.0-or-later
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const Guides = vm.runInNewContext(fs.readFileSync(require.resolve("../grading/guides.js"),"utf8")+"\nGuides");
const close = (a,b) => assert.ok(Math.abs(a-b)<1e-6, a+" != "+b);

test("grip pivots around the other grip, line body preserves tilt",()=>{
  const [a,b]=Guides.move([20,20],0,7,1,72);
  close(a*.85+b*.15,27);
  close(a*.15+b*.85,20);
  const [c,d]=Guides.move([a,b],null,-100,1,72);
  close(d,1);
  close(c-d,a-b);
});

test("perspective guides measure the original print in card coordinates",()=>{
  for(const [w,h] of [[504,704],[1260,1760]]){
    const photo=Guides.straight([22,18,23,17]);
    // A trapezoid, with the top edge inset and the bottom edge spanning the crop.
    photo.outer=[[30,0],[30,0],[0,0],[0,0]];
    const plane=Guides.projection(photo.outer,w,h);
    close(plane.project(0,0)[0],30);
    close(plane.project(w,0)[0],w-30);
    close(plane.project(w,h)[0],w);
    close(plane.project(w/2,h/2)[1],h*(w-60)/(2*w-60));
    for(const t of [0,.15,.5,.85,1]){
      const [x,y]=plane.inverse(...Guides.line(photo,"inner",0,t,w,h,plane));
      close(x,22);close(y,h*t);
    }
    const p=Guides.projection([[5,-3],[9,17],[-12,8],[21,-4]],w,h);
    for(const [x,y] of [[0,0],[0,h],[w,0],[w,h],[100,130]]){
      const [u,v]=p.inverse(...p.project(x,y));
      close(u,x);close(v,y);
    }
    close(Guides.widths(photo)[0],22);
  }
});

test("two mouse pixels move each guide one image pixel along its own axis",()=>{
  for(const edge of [0,1,2,3]){
    for(const distance of [-11,-2,-1,0,1,2,11]){
      const [x,y]=edge<2?[distance,31]:[31,distance];
      const delta=Guides.dragDelta(edge,x,y);
      close(delta,(edge%2?-1:1)*distance/2);
      const pair=Guides.move([20.1,22.1],null,delta,1,72);
      close(pair[0],20.1+delta);
      close(pair[1],22.1+delta);
    }
  }
  close(Guides.dragDelta(0,-1.5,0),-1);
  close(Guides.dragDelta(0,1.5,0),1);
});

test("repeated half-pixel grip adjustments keep the opposite grip fixed",()=>{
  for(const handle of [0,1]){
    let pair=[20,20];
    for(let i=0;i<20;i++)pair=Guides.move(pair,handle,Guides.dragDelta(2,0,1),1,72);
    const at=t=>pair[0]+(pair[1]-pair[0])*t;
    close(at(Guides.handles[handle]),30);
    close(at(Guides.handles[1-handle]),20);
  }
});
