"use strict";
// Lines store their inward offsets at the two ends of the crop (or rectified card).
// Offsets on the right and bottom therefore increase towards the left and top.
const Guides = (() => {
  const handles = [.15,.85];
  const mean = pair => (pair[0]+pair[1])/2;
  const straight = widths => ({outer:widths.map(()=>[0,0]),inner:widths.map(n=>[n,n])});
  const widths = photo => photo.inner.map(mean);

  function projection(outer,w,h) {
    // Intersect physical edges, extrapolating past the rounded corners.
    function corner(i,j) {
      const [x0,x1]=outer[i].map(x=>i===0?x:w-x);
      const [y0,y1]=outer[j].map(y=>j===2?y:h-y);
      const a=(x1-x0)/h,b=(y1-y0)/w;
      const x=(x0+a*y0)/(1-a*b);
      return [x,y0+b*x];
    }
    const [x0,y0]=corner(0,2),[x1,y1]=corner(1,2),[x2,y2]=corner(1,3),[x3,y3]=corner(0,3);
    // Homography from the unit square to the four measured card corners.
    const dx=x0-x1+x2-x3,dy=y0-y1+y2-y3;
    const det=(x1-x2)*(y3-y2)-(x3-x2)*(y1-y2);
    const g=(dx*(y3-y2)-dy*(x3-x2))/det,k=(dy*(x1-x2)-dx*(y1-y2))/det;
    const a=x1*(1+g)-x0,b=x3*(1+k)-x0,c=y1*(1+g)-y0,d=y3*(1+k)-y0;
    return {
      project(x,y) {
        const u=x/w,v=y/h,z=1+g*u+k*v;
        return [(x0+a*u+b*v)/z,(y0+c*u+d*v)/z];
      },
      inverse(x,y) {
        const A=a-g*x,B=b-k*x,C=c-g*y,D=d-k*y,z=A*D-B*C;
        return [w*((x-x0)*D-(y-y0)*B)/z,h*((y-y0)*A-(x-x0)*C)/z];
      }
    };
  }

  function line(photo,layer,i,t,w,h,transform) {
    const [a,b]=photo[layer][i],n=a+(b-a)*t;
    const p=i<2?[i===0?n:w-n,t*h]:[t*w,i===2?n:h-n];
    return layer==="outer"?p:transform.project(...p);
  }

  // Measure from pointer-down, independent of fit, zoom, perspective and event frequency.
  function dragDelta(edge,dx,dy) {
    const distance=edge<2?dx:dy;
    return (edge%2?-1:1)*Math.sign(distance)*Math.round(Math.abs(distance))/2;
  }

  function move(pair,handle,delta,low,high) {
    // A grip pivots the line around the opposite grip. A body drag translates it.
    const [near,far]=handles,span=far-near;
    const weights=handle===0?[far/span,-near/span]:handle===1?[-near/span,far/span]:[1,1];
    for(let i=0;i<2;i++){
      const l=(low-pair[i])/weights[i],r=(high-pair[i])/weights[i];
      delta=Math.max(Math.min(l,r),Math.min(Math.max(l,r),delta));
    }
    // Rounding the extrapolated endpoints would accumulate drift on repeated grip moves.
    return pair.map((n,i)=>Math.max(low,Math.min(high,n+delta*weights[i])));
  }
  return {straight,widths,projection,line,move,handles,dragDelta};
})();
