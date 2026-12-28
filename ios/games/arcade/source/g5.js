// Privacy Patrol • packets over the night harbor
const sea='#0c2541',mint='#8ef6d0',gold='#ffe490',white='#f4fcff';
const deck=[
 ['My one-time login code',0,'A code can let someone','into your account.'],
 ['A public art show flyer',1,'The gallery made this','flyer for everyone.'],
 ['The library’s posted hours',1,'The library already shares','its hours with visitors.'],
 ['A private team chat',0,'Ask the team before you','share their messages.'],
 ['A public concert poster',1,'The organizers posted it','to invite everyone.'],
 ['My school account password',0,'A password can give someone','access to your account.'],
 ['The town’s parade route',1,'The town published this','route for spectators.'],
 ['My live location',0,'A live map can show strangers','exactly where you are.'],
 ['My friend’s report card',0,'Your friend decides who','sees their grades.'],
 ['Our class meeting passcode',0,'An outsider could use it','to join your class.'],
 ['A museum’s public map',1,'The museum made this map','for all its visitors.'],
 ['A public weather forecast',1,'Everyone can check the','same public forecast.']
];
const round=api.round||0,course=[0,1,2,3].map(i=>deck[round%3*4+(i+Math.floor(round/3))%4]);
const demo=course.map((o,i)=>[2.6+5.2*i,o[1]?315:116,686]);
const buttons=[{x:17,y:643,w:192,h:80,label:'Lock this in the private vault'},{x:223,y:643,w:192,h:80,label:'Post this to the public feed'}];
let t=0,idx=0,score=0,since=0,action=-1,ok=false,stage=0,ended=false;
api.progress(1,4);
function controls(){return action<0&&!ended?buttons:[]}
function tap(x,y){
 if(ended||action>=0)return;
 const i=buttons.findIndex(o=>x>=o.x&&x<=o.x+o.w&&y>=o.y&&y<=o.y+o.h);
 if(i<0)return;
 since=t;action=i;ok=course[idx][1]===i;stage=0;
}
function label(s,x,y,n,col,w=380,f='Inter'){api.mid(s,x,y,n,col,700,w,f)}
const plate=api.canvas(864,1536),q=plate.getContext('2d');
q.scale(2,2);q.lineCap=q.lineJoin='round';
box(q,0,0,432,768,0,lin(q,0,100,0,462,'#0a153c','#15376c','#28649a','#45c3c4','#6ce5c6'));
for(let i=0;i<130;i++){
 const x=(i*12.4+i*i*1.1)%445,y=77+(i*21.2+i*i*1.7)%325;
 el(q,x,y,.5+i%4*.2,.5+i%4*.2,i%2?'#c2ffea82':'#afffedc9')
}
shadow(q,324,267,101,101,.6,'aaffea');
path(q,'M335 229 A 41 41 0 1 0 364 288 A 37 37 0 0 1 335 229Z','#fffddb');
for(let i=0;i<17;i++){
 const x=(i*113)%481-25,y=285+((i*71)%117);
 el(q,x,y,27+i%4*6,3.1,'#81ffeb32');el(q,x+21,y-3,21,3.2,'#81ffeb21')
}
for(let j=0;j<2;j++){
 for(let i=0;i<18;i++){
  let x=-22+29*i+j*4,y=350+37*j-43*abs(sin(i*2.36+j*3))+i%3*13,w=16+i%5*8;
  let col=j?'#1b5e7f':'#3889a3';
  box(q,x,y,w,450-y,2,col);
  if(i%2===0)box(q,x+4,y-11,w-8,20,2,col);
  if(i%5===2){line(q,x+8,y,x+8,y-32,2,col);el(q,x+8,y-33,2,2,'#ffd8a2')}
  for(let row=0;row<7;row++)for(let k=0;k<w/8-1;k++)if((row*11+k*7+i*23)%6<4)
    box(q,x+4+k*8,y+7+row*9,4,3,1,j?'#9df4d499':'#8fffe198')
 }
}
for(let i=0;i<4;i++){
 let x=i*159-60;
 path(q,'M'+x+' 324q80 100 159 0',null,'#104569',3);
 box(q,x-5,310,10,136,2,'#104569');el(q,x,308,3,3,'#ff8667');
 for(let j=1;j<=13;j++){
  let u=j/14;
  line(q,x+159*u,324+200*u*(1-u),x+159*u,398,1.5,'#104569');
 }
}
box(q,0,395,432,9,0,'#104569');box(q,0,394,432,2,0,'#ffe991');
box(q,0,435,432,333,0,lin(q,0,435,0,647,'#237f9a','#14507d','#122e56','#0b1d3c'));
for(let i=0;i<36;i++){
 let x=37*i%432,y=430-(i%4)*4;
 path(q,'M'+(x-13)+' 436l3 -7 9 -10 12 8 9 11Z','#164964')
}
function scene(){
 c.drawImage(plate,0,0,432,768);
 for(let i=0;i<9;i++)star(c,16+((i*47)%406),217+(i*31)%87,2.2+2*sin(t*3+i*2),'#c3fff2',.08);
 const streak=(t*.23+.1)%1;
 wrap(c,pulse(streak,.01,.06,.22,.28),()=>{
  let x=365-streak*1200,y=192+streak*407;
  line(c,x,y,x+90,y-30,1.8,lin(c,x,y,x+90,y-30,'#ddfff7','#affff000'));star(c,x,y,4,'#effff3')
 });
 for(let i=0;i<90;i++){
  let x=(i*73.8+sin(t*1.8+i)*8)%442,y=442+(i*35.7)%166;
  let k=sin(t*3+i*5.4)*.4+.52;
  line(c,x,y,x+5+k*19,y,k*1.9+.4,i%3===1?'#68fbe858':'#75f4ef30')
 }
 for(let i=0;i<16;i++){
  const x=319+sin(t*2+i)*15,y=438+6.8*i,w=9+4.5*sin(t*3+i*4)+i*.62;
  line(c,x-w,y,x+w,y,2.4,'#ffe69270')
 }
}
function pad(x,y,color){
 c.save();c.translate(x,y);
 el(c,0,26,64,9,'#0a254780');
 box(c,-53,6,106,20,8,'#09253f');box(c,-51,13,102,5,2,color);
 box(c,-59,-2,118,14,7,'#306583','#8cc6ce',1.5);box(c,-54,-5,108,8,4,'#799fc0');
 for(let j of [-1,1])box(c,j*44-5,2,10,5,2,'#d3f6f4');
 c.restore()
}
function lock(x,y,k,fg,bg){
 c.save();c.translate(x,y);c.scale(k,k);
 path(c,'M-7 0V-6 A7 7 0 0 1 7 -6V0',null,fg,4);
 box(c,-12,-3,24,17,4,fg);
 el(c,0,3.5,2.6,2.6,bg);box(c,-1.1,3,2.2,6,1,bg);
 c.restore()
}
function aerial(x,y,k,fg){
 c.save();c.translate(x,y);c.scale(k,k);
 el(c,0,-1,3.3,3.3,fg);line(c,0,1,0,13,3,fg);
 for(let j of [-1,1]){
  c.save();c.scale(j,1);
  path(c,'M6 -6Q11 -1 6 4M10 -11Q20 -1 10 9',null,fg,2.6);c.restore()
 }
 c.restore()
}
function vault(d){
 const y=502+2.2*sin(t*2.5),p=action===0&&ok?pulse(d,.3,.64,.97,1.25):0;
 c.save();c.translate(58,y);
 pad(0,0,'#7bead4');
 box(c,-35,-76,70,72,11,'#153c69','#c0f4ff',2.5);
 box(c,-27,-68,54,55,8,'#0d203e','#386e96',2);
 shadow(c,0,-40,41*p,39*p,.85,'75ffef');
 c.save();c.translate(-27,-40);c.scale(1-.85*p,1);
 box(c,0,-27,54,54,9,'#5d8fa8','#7cf4d4',2);
 el(c,27,0,20,20,'#173659');lock(27,-1,1,mint,'#16345d');
 c.restore();
 for(let i=0;i<2;i++)box(c,-33,-56+i*27,7,9,3,'#c7eef5');
 if(ok&&action===0)wrap(c,pulse(d,.88,1.1,1.62,2.03),()=>{shadow(c,0,-40,54,54,.7,'7cffe1');star(c,21,-59,9,'#edfff5')});
 c.restore()
}
function tower(d){
 const y=502+2*cos(t*2.7),active=action===1&&ok?pulse(d,.72,.99,1.6,2.1):0;
 c.save();c.translate(374,y);
 pad(0,0,'#ffe390');
 c.save();c.translate(0,-98);c.rotate(.17*sin(t*1.4));
 path(c,'M0 -6L-255 -53L-255 43L0 6Z',lin(c,0,0,-255,0,'#ffefa390','#fff1ac00'));
 c.restore();
 path(c,'M-29 -5L-16 -81H16L29 -5Z','#ffeece','#fffada',2);
 path(c,'M-19 -69L19 -59L22 -42L-22 -52ZM-25 -32L26 -20L28 -5H20L-27 -14Z','#f26964');
 box(c,-7,-25,14,20,5,'#343457');
 box(c,-23,-113,46,31,5,'#15415c','#9adce1',2);box(c,-16,-109,32,22,3,'#ffe48e');
 box(c,-30,-86,60,7,3,'#aeedf5');line(c,0,-134,0,-116,4,'#16445d');
 path(c,'M-28 -113L0 -131L28 -113Z','#ff735f','#ffae8d',1.5);el(c,0,-134,3,3,'#ffc268');
 shadow(c,0,-98,51,49,.98,'fff191');
 el(c,0,-98,9,9,'#fffae8');
 if(active>0)wrap(c,active,()=>{
  for(let j=0;j<3;j++){
   let u=(d*1.7+j/3)%1;
   wrap(c,1-u,()=>{c.beginPath();c.arc(0,-98,15+u*80,0,tau);c.strokeStyle='#fff1a1';c.lineWidth=3;c.stroke()})
  }
 });c.restore()
}
function envelope(x,y,scale,r){
 c.save();c.translate(x,y);c.rotate(r);c.scale(scale,scale);
 shadow(c,0,0,67,51,.53,'acfff0');
 box(c,-32,-20,64,46,8,'#487bd6');
 box(c,-32,-23,64,45,8,'#b2e1fc','#fff',2);
 path(c,'M-30 19L-6 -4Q0 -8 6 -4L30 19Z','#dcedff');
 path(c,'M-31 -17Q-30 -22 -23 -22H23Q30 -22 31 -17L4 4Q0 8 -4 4Z','#fff','#79a6e4',1.4);
 el(c,0,3,9,9,'#6649d9');star(c,0,3,6,'#f7f7ff');
 c.restore()
}
function courier(d){
 let active=action>=0,a=active?d:-1,s=action===0?-1:1;
 let bob=sin(t*3.5),y=529+bob*4,x=216,go=pulse(a,.15,.99,1.33,2.14);
 x+=s*79*go;y-=48*go;
 let jump=sin(PI*U(a,.05,.83)),act=ok?pulse(a,1,1.19,1.57,1.91):0,fall=ok?0:pulse(a,.85,1.08,1.5,2);
 const pktX=216+5*sin(t*2.2),pktY=290+sin(t*3)*5;
 let px=active?mix(pktX,x+s*60,S(a,.04,.35)):pktX,py=pktY+(active?66*S(a,0,.35):-47*(1-out(U(d,0,.53))));
 const fire=S(a,.34,.95);
 px=mix(px,s<0?58:374,fire);py=mix(py,s<0?465:399,fire)-28*sin(fire*PI);
 if(!ok&&fire>0){px=mix(px,x,.48*fire);py-=53*fire}
 el(c,x,y+27+48*go,56,7,'#0d233e86');
 for(let j=0;j<12;j++){
  let z=(t*1.45+j*.12)%1,w=26+32*z+go*30;
  el(c,x+w*(j%2?1:-1)-go*z*53*s,y+14+z*18+go*z*23,5*(1-z),2.2*(1-z),'#99ffeaac')
 }
 shadow(c,x,y+8,68,27,.69,'71ffe4');
 c.save();c.translate(x,y);c.rotate(-s*go*.1+sin(t*3)*.025);
 path(c,'M-58 -5L58 -5L44 8Q39 14 28 14H-26Q-39 14 -44 8Z','#193860','#92e9e6',2.2);
 box(c,-53,-5,106,6,3,'#dbfcf8');box(c,-31,6,62,4,2,'#7dffdc');c.restore();
 c.save();c.translate(x,y-5-jump*64);
 if(s===-1)c.scale(-1,1);
 poseMerc(c,0,0,136,{t,flying:jump,turn:go*.45,cheer:act,oops:fall,look:-.8+jump*.5,charge:pulse(a,0,.05,.06,.14),land:pulse(a,.76,.85,.9,1.01)});
 c.restore();
 const r=1-S(a,.75,1.04);
 if(r>0)envelope(px,py,r*.93,.06*sin(t*3)+s*.24*fire);
 if(active&&a>.77&&a<1.8){
  let u=U(a,.77,1.8),sx=ok?s<0?58:374:px,sy=ok?s<0?459:400:py;
  for(let i=0;i<14;i++){
   let z=tau*i/14,R=(38+i%3*24)*out(u);
   star(c,sx+R*cos(z),sy+R*sin(z)-u*68,(1-u)*(4+2*(i%3)),ok?[gold,mint,white][i%3]:'#ffa78c',u*4+i)
  }
 }
}
function display(d){
 const item=course[idx],online=action>=0&&d>.83;
 box(c,16,100,400,105,19,'#0a1a39','#81d9db',1.5);
 for(let x of [31,401])for(let y of [115,190])el(c,x,y,2.2,2.2,'#5d90b5');
 label('INCOMING MESSAGE',216,/*WAS 128,12*/126,19/*NOW*/,mint);
 label(item[0],216,164,24,white,355,'Fraunces');
 if(!online){
  wrap(c,action<0?1:1-S(d,.47,.81),()=>{
   label('Safe to post for everyone?',216,602,20,white);
   buttons.forEach((b,j)=>{
    const col=j?gold:mint,down=action===j?4:0;
    c.save();c.translate(b.x,b.y+down);
    box(c,0,5-down,b.w,b.h,18,j?'#ab6c36':'#277f88');box(c,0,0,b.w,b.h,18,col,j?'#fff6c8':'#d0ffee',1.5);
    if(j)aerial(35,39,1.04,sea);else lock(35,39,1.04,sea,col);
    label(j?'Post':'Lock',112,30,22,sea,122);
    label(j?'Public feed':'Private vault',/*WAS 112,55,14*/116,56,19/*NOW*/,sea,135);c.restore()
   })
  })
 }else wrap(c,S(d,.83,1),()=>{
  box(c,17,579,398,151,21,'#0b2140',ok?mint:'#ffaa96',1.5);
  label(ok?(action?'Posted!   +10 XP':'Locked!   +10 XP'):(item[1]?'Safe to post':'Keep this private'),216,613,21,ok?mint:'#ffc39e');
  label(item[2],216,656,20,white,360);label(item[3],216,684,20,white,360)
 })
}
function draw(time,dt){
 t=time;let d=t-since;
 if(action>=0&&!ended){
  if(stage===0&&d>.11){api.sfx('flutter');stage=1}
  if(stage===1&&d>.84){api.sfx(ok?'reward':'tick');if(ok)score+=10;stage=2}
  if(d>=3.12){
   if(idx===3){ended=true;api.end({score,max:40,title:'Patrol complete',detail:(score/10)+' of 4 messages sorted correctly.'});return}
   action=-1;since=t;idx++;d=0;api.progress(idx+1,4)
  }
 }
 c.save();c.lineCap=c.lineJoin='round';scene();tower(d);vault(d);courier(d);display(d);c.restore()
}
function hintText(){const a=course[idx];return a[0]+(stage>=2?' '+a.slice(2).join(' '):'. Safe to post for everyone?')}
return {draw,tap,controls,demo,hintText}
