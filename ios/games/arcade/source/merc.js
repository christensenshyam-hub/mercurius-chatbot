const {sin,cos,PI,abs,max,min,pow,sqrt} = Math, deg=Math.PI/180;
const clamp=(x,a=0,b=1)=>max(a,min(b,x)), mix=(a,b,u)=>a+(b-a)*u;
const U=(t,a,b)=>clamp((t-a)/(b-a)),e=u=>u*u*(3-2*u), S=(t,a,b)=>e(U(t,a,b)), out=u=>1-pow(1-u,3);
const pulse=(t,a,b,c,d)=>S(t,a,b)*(1-S(t,c,d));
function K(t,keys){for(let i=1;i<keys.length;i++)if(t<=keys[i][0])return mix(keys[i-1][1],keys[i][1],S(t,keys[i-1][0],keys[i][0]));return keys.at(-1)[1]}
function stops(g,s){s.forEach((x,i)=>Array.isArray(x)?g.addColorStop(...x):g.addColorStop(i/(s.length-1),x));return g}
const lin=(c,x,y,X,Y,...s)=>stops(c.createLinearGradient(x,y,X,Y),s);
const rg=(c,x,y,r,...s)=>stops(c.createRadialGradient(x,y,0,x,y,r),s);
function box(c,x,y,w,h,r,col,stroke=null,b=1){c.beginPath();c.roundRect(x,y,w,h,r);if(col){c.fillStyle=col;c.fill()}if(stroke){c.strokeStyle=stroke;c.lineWidth=b;c.stroke()}}
function el(c,x,y,rx,ry,col,angle=0){if(rx<=0||ry<=0)return;c.beginPath();c.ellipse(x,y,rx,ry,angle*deg,0,PI*2);c.fillStyle=col;c.fill()}
function path(c,str,col,stroke=null,b=1){const p=new Path2D(str);if(col){c.fillStyle=col;c.fill(p)}if(stroke){c.strokeStyle=stroke;c.lineWidth=b;c.stroke(p)}}
function line(c,x,y,X,Y,w,clr){c.beginPath();c.moveTo(x,y);c.lineTo(X,Y);c.lineWidth=w;c.strokeStyle=clr;c.stroke()}
function txt(c,str,x,y,sz,weight=500,col='#f8f8ff',align='left',spacing=0){
 c.font=weight+' '+sz+'px Inter, -apple-system, BlinkMacSystemFont, Arial, sans-serif'; c.fillStyle=col;c.textAlign=align;c.textBaseline='alphabetic'; c.letterSpacing=spacing+'px';c.fillText(str,x,y);c.letterSpacing='0px';
}
function wrap(c,a,fn){if(a<=0)return;c.save();c.globalAlpha*=clamp(a);fn();c.restore()}
function star(c,x,y,k,clr,ang=0){if(k<.01)return;c.save();c.translate(x,y);c.rotate(ang);c.scale(k,k);path(c,'M 0 -1 C .14 -.23 .20 -.13 .9 0 C .19 .11 .12 .20 0 1 C -.14 .23 -.20 .13 -.9 0 C -.19 -.11 -.12 -.20 0 -1',clr);c.restore()}
function shadow(c,x,y,w,h,alpha=.52,color='7f65ef'){
 c.save();c.translate(x,y);c.scale(1,h/w);c.globalAlpha*=clamp(alpha);
 el(c,0,0,w,w,rg(c,0,0,w,'#'+color+'ec','#'+color+'6a','#'+color+'00'));c.restore()
}
const grape='#261555';
function wing(c,s,ang){
 c.save();c.translate(s*41,65);c.scale(s,1); c.rotate(ang*deg);
 const p='M -4 3 Q -2 -10 3 -18 L 9 -33 C 12 -42 19 -43 24 -37 L 21 -46 C 19 -53 25 -59 32 -54 C 31 -65 41 -68 45 -61 C 48 -54 47 -40 47 -34 Q 47 -29 43 -27 Q 51 -20 45 -11 Q 51 -5 46 3 C 52 13 45 25 35 20 L 2 3 Z';
 // scalloped outer and inner feather contours
 path(c,p,lin(c,22,-62,20,20,'#e2ebff','#9db7ff','#547afa','#2250ef'));
 c.save();c.clip(new Path2D(p));
 for(const [x,y,a,b] of [[32,-53,40,-38],[24,-37,34,-16],[43,-27,37,-32],[45,-11,38,-17],[46,3,36,-5]]){
  path(c,'M '+x+' '+y+' Q '+(x+(a-x)*.45)+' '+(y+(b-y)*.32)+' '+a+' '+b,null,lin(c,x,y,a,b,'#415bde68','#5b7eff00'),2.6);
 }
 c.restore();c.restore()
}
function drawHead(c,p){
 c.save();c.translate(p.turn*4,132+p.headY);c.rotate(p.tilt*deg);c.translate(0,-132);
 for(let s of [-1,1])wing(c,s,s===-1?p.wL:p.wR);
 const g=lin(c,-9,62,20,134,'#6326cd','#8d2fe6','#c134ed');
 path(c,'M -46 61 Q -48 81 -46 94 C -43 116 -24 132 0 132 C 25 132 44 113 46 92 Q 47 81 45 60 Z',g);
 path(c,'M -45 61 Q -49 82 -45 97 Q -24 75 45 85 L 44 55 Z',lin(c,0,66,0,93,'#35008365','#35008300'));
 c.save();c.translate(0,62);c.rotate(-.06);
 path(c,'M -42 0 C -48 -32 -27 -48 -2 -48 C 25 -48 45 -33 42 0 Z',lin(c,-11,-45,12,0,'#5022bf','#7325ca','#8d20ca'));
 box(c,-56,-3,112,16,8,lin(c,-4,-2,0,17,'#fff','#f1efff','#c8c3fa'));
 c.restore();
 // The eyes can look before the head turns.
 c.save();c.translate(p.lookX*5.4+5.4*p.turn,p.lookY*4.9);c.scale(1-abs(p.turn)*.065,1);
 const blink=p.blink,joy=p.joy;
 for(let s of [-1,1]){
  let wink=(s===1?p.wink:0);const x=20.2*s;const y=94+p.lookY*1.95;
  const by=78+p.brow*s-2*joy-3*p.wide+1*wink;
  c.save(); c.translate(x,by);c.rotate(s*(p.concern*.29-.04));path(c,'M -7 0 Q 0 -1.8 7 0',null,'#311567',4.3);c.restore();
  const h=10.4*(1-blink)*(1-joy)*(1-wink)*(1+p.wide*.12);
  if(h>1.7) {
   box(c,x-6.55,y-h,13.1,h*2,min(6.55,h),grape);
   el(c,x+1.65+p.lookX*1.75,y-h*.37,2.22,min(2.32,h*.46),'#ffffff');
  } else if(wink>.69){c.beginPath();c.moveTo(x+6.5,y-4.4);c.quadraticCurveTo(x-1,y-3.9,x-6,y+.4);c.lineTo(x+6.4,y+2.1);c.lineWidth=4.1;c.strokeStyle=grape;c.stroke()} else path(c,'M '+(x-6.2)+' '+(y+1)+' q 6.2 '+(-1-10*joy)+' 12.4 0',null,grape,3.8);
 }
 const sm=p.smile, open=p.open, mx=p.lookX*1.8;
 c.save();c.translate(mx,113+2*(1-open));
 if(open>.08){const w=7+5*sm;
  const pathM='M '+(-w)+' -1 Q 0 '+(4*sm)+' '+w+' -1 C '+(w*.95)+' '+(15*open)+' '+(-w*.95)+' '+(15*open)+' '+(-w)+' -1 Z';
  path(c,pathM,grape,grape,1.6);c.save();c.clip(new Path2D(pathM));el(c,0,13*open,8,5.5*open,'#fc83b5');c.restore()
 } else {c.beginPath();c.moveTo(-5-sm*4,-sm*1.6);c.quadraticCurveTo(.3,sm*9,5+sm*4,-sm*2-2.7*p.wink);c.lineWidth=4.2;c.strokeStyle=grape;c.stroke()}
 c.restore();
 if(sm>.5)for(let s of [-1,1])el(c,26*s,103,5.75,3.1,'rgba(255,140,202,'+((sm-.5)*.5)+')');
 c.restore(); c.restore()
}
function limb(c,s,a){
 // Shoulder, elbow and wrist angles are in local space.
 c.save();c.translate(s*42,159);c.scale(s,1);
 const [ex,ey,hx,hy]=a.length==4?a:arm(...a);
 const col=lin(c,0,0,hx,hy,'#475aef','#5944ed','#8530e2');
 c.beginPath();c.moveTo(0,0);c.lineTo(ex*.75,ey*.75);c.quadraticCurveTo(ex,ey,ex*.75+hx*.25,ey*.75+hy*.25);c.lineTo(hx,hy);c.lineWidth=21.5;c.strokeStyle=col;c.stroke();
 el(c,hx,hy,11.55,11.15,lin(c,hx-4,hy-7,hx+4,hy+11,'#8231e3','#8b33e8'))
 c.restore()
}
function merc(c,x,y,h,q={}){
 const p={turn:0,wink:0,wide:0,smile:0,open:0,tilt:0,lean:0,headY:0,dip:0,wL:0,wR:0,brow:0,blink:0,concern:0,joy:0,
  lookX:0,lookY:0,armL:[6,0],armR:[6,0],fly:0,bank:0,leg:0,...q};
 c.save();c.lineCap='round';c.lineJoin='round';c.translate(x,y);c.scale(h/280,h/280);c.translate(0,-280);
 c.translate(0,148);c.rotate(p.bank*deg);c.translate(0,-148);

 for(const s of [-1,1]){
   let [kx,ky,fx,fy,rot]=s<0?p.far:p.near;
   const deep=s<0?'#4822AA':'#6727CA';
   c.beginPath();c.moveTo(13*s,231+p.dip);c.lineTo(kx,ky);c.lineTo(fx,fy);
   c.lineWidth=18.6;c.strokeStyle=lin(c,0,230,0,273,deep,s<0?'#5A25BD':'#8C36E5');c.stroke();
   c.save();c.translate(fx,fy);c.rotate(rot);
   box(c,-13,-7,33,16,8,s<0?'#4C29B5':lin(c,0,-6,5,9,'#8838E1','#6424C2'));
   c.restore()
 }
 c.translate(0,234+p.dip);c.rotate(p.lean*deg);c.translate(0,-234);
 if(!p.leftFront)limb(c,-1,p.armL);
 if(p.backR)limb(c,1,p.armR);
 path(c,'M -46 181 C -46 152 -40 140 -8 140 Q 46 138 46 178 L 46 209 Q 46 245 13 245 L -13 245 Q -46 245 -46 210 Z',lin(c,-18,144,13,246,'#fdfdff','#f8f8fc','#e5e3f9'));
 path(c,'M -37 160 Q -9 180 45 188 L 45 200 Q -18 189 -37 170 Z','#d6d4ef72');
 path(c,'M -42 161 C -56 145 -44 125 -28 130 C -6 136 23 149 44 155 L 45 195 Q -4 181 -42 161 Z',lin(c,-39,129,33,192,'#fff','#efedfd','#dcdbf3'));
 line(c,-32,177,33,199,3.3,'#d7d6e9');line(c,-28,195,24,212,2.9,'#d7d5e8');
 c.save();c.translate(0,202);c.rotate(-.044);box(c,-46,-3.8,92,7.6,3.7,lin(c,-35,-3,34,4,'#ebc453','#f7db85','#d4a038'));el(c,0,0,8.3,8.3,lin(c,-5,-7,7,6,'#fbe181','#cc8b19'));el(c,-.5,-.5,4.3,4.3,'#f3c75e');c.restore();
 box(c,-11.5,116,23,33,11.5,lin(c,0,125,0,149,'#631bb8','#9729dc'));
 drawHead(c,p);
 if(!p.backR)limb(c,1,p.armR);
 if(p.leftFront)limb(c,-1,p.armL);
 c.restore();
}
function arm(a,b){
 const ex=sin(a*deg)*28,ey=cos(a*deg)*28;
 return [ex,ey,ex+sin(b*deg)*26,ey+cos(b*deg)*26]
}
function blend(a,b,m){return a.map((v,i)=>mix(v,b[i],m))}
const tau=PI*2, A=(a,b,u)=>a.map((v,i)=>mix(v,b[i],u));
function poseMerc(c,x,y,h,{t,run=0,phase=0,flying=0,land=0,charge=0,cheer=0,oops=0,wait=0,intro=0,wave=0,look=0,turn=0}){
 let z=phase,hi=sin(z),lo=cos(z),flap=sin(t*8.4),spring=abs(hi),blink=pow(max(0,cos(t*2.3-.8)),155);
 let speed=run,ready=1-run;
 let p={turn:turn+.55*run+.48*flying,lookX:mix(.55+.14*sin(t*2.6),.15,intro)+.25*run,lookY:look-.18*flying,
    wink:wave*.985,smile:mix(.87,.03,max(oops,wait)),joy:cheer,wide:oops,blink:blink*(1-cheer)*(1-wave),
    concern:wait+.78*oops,brow:1+1.4*look,open:max(.98*oops,.74*cheer,.55*wave,.14*run+.11*max(0,sin(t*5.5))*run),
    lean:6*run+5*charge+3*land+1.4*sin(t*3)+2*flying,headY:-2+2*sin(t*4.31),
    dip:land*21+charge*25-6.3*run*spring+ready*(1.7*sin(t*4)),
    tilt:sin(2.9*t)*2.4-7*wave-8*oops+6*cheer+4*hi*run,
    bank:2*run+3*flying-4*oops,
    wL:4+4*flap+13*flying*sin(t*21)-12*cheer+4*run*lo,
    wR:4+4*flap+13*flying*sin(t*21)-12*cheer-4*run*lo
 };
 for(let s of [-1,1]){
   let q=hi*s,r=lo*s,step=max(0,-r),k=max(0,q),leg=s<0?'far':'near';
   let base=[s*(16+18*charge+14*land),250+p.dip*.6,s*20,271,0];
   let foot=[s*6+19*q+21*step,247-11*step-6*k,s*6+32*q-14*step,271-24*step-5*k,.17-.4*q+.66*step];
   let jump=s==1?[33,229,48,247,-.35]:[-19,248,-43,249,.88];
   p[leg]=A(A(base,foot,run),jump,flying);
 }
 let right=A([12+4*sin(t*3),-3],[38*hi,57*hi+41],run);
 let left=A([18-3*sin(t*3),0],[39*hi,47*hi-25],run);
 right=A(right,[18,-34],charge);left=A(left,[65,48],charge)
 right=A(right,[112,152],flying);left=A(left,[44,74],flying);
 right=A(right,[96,155+25*sin(t*14)],wave);
 right=A(right,[120,157],cheer);left=A(left,[123,157],cheer);
 right=A(right,[65,89],max(land,oops));left=A(left,[65,89],max(land,oops));
 p.armR=right;p.armL=left;p.backR=(hi<0&&run>.3);p.leftFront=hi<0&&run>.3;
 c.save();c.translate(x,y);c.scale(1+land*.045,1-land*.055);merc(c,0,0,h,p);c.restore()
}
