// Bias Buster • the red rock express
const cream='#fff7df',ink='#442440',ochre='#9c502a',mint='#8af6cd';
const deck=[
 ['Quiet kids make','poor leaders.',0,'Being quiet says little','about leadership.'],
 ['Sam earned the role','by leading two projects.',1,'The choice is based on','Sam’s experience.'],
 ['A good coder must','be good at chess.',0,'Chess skill is a poor','test of coding ability.'],
 ['Rae fixed the most bugs','in this coding round.',1,'The claim is about one','measured result.'],
 ['Players with the best','times made the relay.',1,'Race times are relevant','to a relay team.'],
 ['Short players always','slow the team down.',0,'Height alone can’t tell us','how fast someone runs.'],
 ['Older people struggle','with every new app.',0,'Age doesn’t decide','someone’s tech skills.'],
 ['Lee had trouble with','the new photo app.',1,'This describes one person’s','experience with one app.'],
 ['Jules got full marks','on the writing test.',1,'A test result tells us','what Jules did.'],
 ['Students with accents','are weak writers.',0,'An accent tells us little','about writing skill.'],
 ['An artist can’t be','a great scientist.',0,'People can excel at','more than one thing.'],
 ['Alex chose a painting','for the science fair.',1,'This describes a choice','without making assumptions.']
];
const runNo=api.round||0;
const course=[0,1,2,3].map(i=>deck[(runNo%3)*4+((i+[0,0,2,1,3,0,2][runNo%7])%4)]);
const btns=[{x:17,y:639,w:193,h:89,label:'Dodge a biased claim'},{x:222,y:639,w:193,h:89,label:'Catch a fair claim'}];
const demo=course.map((v,i)=>[2.75+i*5.25,v[2]?320:109,680]);
let t=0,at=0,idx=0,score=0,move=-1,ok=null,ended=false,sounded=0,travel=0,phase=0;
api.progress(1,course.length);
function controls(){return move<0&&!ended?btns:[]}
function tap(x,y){
 if(ended||move>=0)return;
 const i=btns.findIndex(b=>x>=b.x&&x<=b.x+b.w&&y>=b.y&&y<=b.y+b.h);
 if(i<0)return;
 move=i;ok=i===course[idx][2];at=t;sounded=0;
}
function ridge(q,x,y,s,a,b){
 q.save();q.translate(x,y);q.scale(s,s);
 path(q,'M-120 0L-95 -24L-64 -49L-55 -68L-53 -123L-49 -125L-46 -145L-10 -148L-7 -152L19 -151L23 -145L37 -145L39 -103L53 -99L56 -82L65 -79L78 -42L120 0Z',a);
 path(q,'M-120 0L-95 -24L-64 -49L-55 -68L-53 -123L-49 -125L-46 -145L-10 -148L-7 -152L-3 -152L-5 -115L-20 -88L-20 -65L-41 -51L-61 -25L-78 -20Z',b);
 path(q,'M14 -131L20 -143L22 -97L16 -87ZM36 -70L56 -80L52 -68L68 -39L40 -50Z',b+'70');
 q.restore()
}
function cactus(q,x,y,s,clr,hi){
 q.save();q.translate(x,y);q.scale(s,s);q.lineCap='round';q.lineJoin='round';
 path(q,'M0 2L0 -82M-2 -33Q-23 -33 -23 -44L-23 -58M0 -53Q19 -53 19 -62L19 -71',null,clr,13);
 path(q,'M-4 -6L-4 -81M-10 -30Q-28 -33 -28 -44L-28 -58M9 -50Q15 -51 18 -54',null,hi,2.25);
 for(let j=-1;j<=1;j++)el(q,j*4,-91+abs(j)*1.5,2.5,5,'#ff9066',j*41);
 q.restore();
}
const sky=api.canvas(864,1536),sk=sky.getContext('2d');
sk.scale(2,2);
box(sk,0,0,432,768,0,lin(sk,0,0,0,461,'#452957','#b85473','#fb8058','#ffbe67','#ffdd86'));
shadow(sk,90,319,189,189,.88,'ffda77');el(sk,90,319,53,53,'#ffefa7');
for(let i=0;i<58;i++){let y=(i*41)%292,x=(i*17.7)%432;el(sk,x,y,(i%3)*.3+.6,1,'#ffffb577')}
for(let i=0;i<14;i++)ridge(sk,72*i-160,440,(.38+.36*abs(cos(i*29))),'#de6b5d','#fb9661');
const sheets=[];
for(let j=0;j<3;j++){
 const ca=api.canvas(1600,600),q=ca.getContext('2d');q.scale(2,2);sheets.push(ca);
 for(let k=-1;k<=1;k++){
  q.save();q.translate(k*800,0);
  if(j<2){
   const a=j?'#873c59':'#b34c5b',b=j?'#cd5852':'#ee7954';
   box(q,0,239,802,65,0,a);
   for(let i=0;i<9;i++)ridge(q,i*94,254,.28+.24*abs(sin(i*.85))+((i===0||i===5)&&!j?.54:0)+(i===4&&j?.6:0),a,b);
   for(let i=0;i<14;i++)cactus(q,28+i*53,248,.2+.16*abs(cos(i*4)),a,b);
  }else{
   box(q,0,260,802,40,0,'#592b4a');
   for(let i=0;i<14;i++){
    const x=i*58;
    el(q,x,267,55,16+i%4*3,'#592b4a');
    if(i%4===0||i===6)cactus(q,x+4,254,.38+.57*abs(cos(i*57)),'#4a2c4b','#bf5154');
    for(let a=-3;a<4;a++)el(q,x+31+a*3,246,2,5+abs(cos(a)*11),'#592b4a',a*18)
   }
  }
  q.restore();
 }
}
function landscape(){
 c.drawImage(sky,0,0,432,768);
 for(let i=0;i<9;i++){
  let x=560-((travel*.032+i*137)%690),y=221+i*17;
  box(c,x-32,y,47+i*4,1+i%3,2,'#fff3aa6c');box(c,x-41,y+5,18+i*2,1.7,2,'#fff3aa75')
 }
 for(let i=0;i<3;i++){
  let x=-(travel*[.055,.17,.46][i])%800,y=[198,221,245][i];
  c.drawImage(sheets[i],x,y,800,300);if(x<-366)c.drawImage(sheets[i],x+800,y,800,300)
 }
 for(let i=0;i<13;i++){
  let x=495-(i*81+travel*(1+i%4*.09))%563,y=342+(i*53)%145+sin(t*2+i)*12;
  line(c,x,y,x+4+i%4*2,y-1,1.7,'#ffdc76a0')
 }
 box(c,0,504,432,265,0,lin(c,0,504,0,658,'#ffa24c','#f47044','#b34042','#4b2344','#2c1c3d'));
 box(c,0,504,432,5,0,'#ffcf74');
 for(let i=0;i<15;i++){
  const x=493-((travel+i*41)%593);
  path(c,'M'+x+' 511l18 0 -15 6 -18 0Z','#e3614279');
  box(c,x+11,538-i%4*4,17+i%3*8,2,1,i%2?'#ffc85b':'#d65237')
 }
 for(let i=0;i<6;i++){
  let x=525-((travel+i*115)%690);
  box(c,x-110,544,114,55,6,'#ce5248');
  path(c,'M'+(x-110)+' 551h114l-8 6 -66 1 -11 7 -17 -1Z','#e57244');
  box(c,x-110,545,113,6,3,'#ffac4e');
  box(c,x-110,545,111,2,1,'#ffdc86')
 }
 box(c,0,558,432,210,0,lin(c,0,558,0,725,'#30193400','#301934','#291a39'))
}
function token(x,y,s,angle){
 c.save();c.translate(x,y);c.rotate(angle);c.scale(s,s);
 shadow(c,0,4,77,72,.44,'ffd779');
 for(let j of [-1,1]){
  c.save();c.scale(j,1);c.translate(28,-2);c.rotate(sin(t*13)*.36);
  path(c,'M0 -1Q19 0 33 -18 Q35 -4 23 3Q25 10 15 12Q16 17 6 18L-3 15Z','#fff3c7','#ad5135',2.4);
  path(c,'M23 3L11 6M15 12L8 13',null,'#df9851',2);c.restore()
 }
 box(c,-34,-28,68,59,15,'#a03f3a');
 box(c,-34,-32,68,58,15,lin(c,0,-38,0,31,'#fff29a','#ffb533','#dc6c22'),'#fff5bf',2.5);
 box(c,-25,-22,50,39,9,'#452340');
 for(let j of [-1,1])el(c,j*9,-5,3.2,6.3,'#ffea7f');
 path(c,'M-5 6Q0 10 6 6',null,'#ffea7f',2);
 star(c,-23,-25,7,'#fff');c.restore();
}
function label(v,x,y,n,col,w=385,f='Inter'){api.mid(v,x,y,n,col,700,w,f)}
function sign(d){
 const card=course[idx],pop=S(d,0,.29);
 c.save();c.translate(0,-6*(1-pop));
 box(c,19,106,394,129,18,'#54213e8a');
 box(c,19,100,394,129,18,'#fff0cb','#fff9e7',2);
 box(c,26,107,380,115,13,null,'#deb37d',1.5);
 for(let x of [37,395])for(let y of [118,211]){
  el(c,x,y,3,3,'#c98c56');el(c,x-.4,y-.8,2,1.8,'#edbe78')
 }
 box(c,158,87,116,32,14,'#532444','#ffc468',2);
 label('AI CLAIM',216,103,/*WAS 13*/19/*NOW*/,'#ffdd90');
 label(card[0],216,153,26,ink,345,'Fraunces');
 label(card[1],216,185,26,ink,347,'Fraunces');
 c.restore();
}
function choices(d){
 const result=move>=0&&d>.74;
 if(result){
  let x=move===0?'Dodged!':'Caught!',msg=ok?x+'   +10 XP':course[idx][2]?'Fair claim':'Biased claim';
  wrap(c,S(d,.74,.92),()=>{
   box(c,21,588,390,144,20,'#402446',ok?'#84ebbd':'#ffc789',2);
   label(msg,216,621,21,ok?mint:'#ffd39c');
   label(course[idx][3],216,663,20,cream,355);
   label(course[idx][4],216,690,20,cream,355);
  });return
 }
 wrap(c,move<0?1:1-S(d,.24,.69),()=>{
  label('Dodge bias. Catch fair claims.',216,607,/*WAS 17*/19/*NOW*/,cream);
  for(let i=0;i<2;i++){
   let {x,y,w,h}=btns[i],dy=move===i?5:0;
   c.save();c.translate(x,y+dy);
   box(c,0,5-dy,w,h,18,i?'#2b8f7c':'#bb533a');
   box(c,0,0,w,h,18,i?mint:'#ffbe62',i?'#bcffe9':'#ffe296',1.7);
   c.save();c.translate(34,43);
   if(i===0){
     path(c,'M-14 10Q0 -28 14 0M3 -2L14 0L15 -11',null,ink,3.2);
     el(c,2,11,4,4,ink)
   }else{
     path(c,'M-13 2Q0 10 13 2L9 13H-9Z',ink);
     star(c,0,-6,9,ink)
   }
   c.restore();
   label(i?'Catch':'Dodge',111,33,23,ink,110);
   label(i?'Fair claim':'Biased claim',/*WAS 111,59,14*/115,59,19/*NOW*/,ink,132);
   c.restore()
  }
 })
}
function draw(time,dt){
 t=time;
 let d=t-at;
 if(move>=0&&!ended){
  if(sounded===0&&d>.12){api.sfx(move?'flutter':'jump');sounded=1}
  if(sounded===1&&d>.73){api.sfx(ok?'reward':'tick');if(ok)score+=10;sounded=2}
  if(sounded===2&&d>1.17){api.sfx('land');sounded=3}
  if(d>=3.07){
   if(idx===course.length-1){
    ended=true;api.end({score,max:40,title:'Canyon run complete',detail:(score/10)+' of 4 claims judged correctly.'});return
   }
   idx++;api.progress(idx+1,course.length);at=t;move=-1;d=0;ok=null
  }
 }
 const active=move>=0,a=active?d:-1,grab=move===1;
 let u=U(a,.16,1.19),jump=4*u*(1-u),lunge=pulse(a,.1,.68,1.17,1.94),
     x=103+(grab?87:28)*lunge,y=530-jump*(grab?21:112),
     land=pulse(a,1.13,1.2,1.23,1.43),win=ok?pulse(a,1.22,1.44,1.68,1.93):0;
 travel+=dt*(180+130*lunge-96*win);phase+=dt*15.3;
 c.save();c.lineJoin=c.lineCap='round';landscape();sign(d);
 const inU=out(U(d,0,.63));
 let cx=(active?318:mix(427,318,inU))+6*sin(t*3),cy=485+7*cos(t*4);
 if(active){
  if(grab){cx=mix(cx,209,S(a,.08,.77));cy=mix(cy,448,S(a,.12,.75))}
  else cx-=412*U(a,.13,1.45)
 }
 el(c,x,531,42-13*jump,6,'#641c3d60');
 if(!grab||a<.9){
  wrap(c,grab?1-S(a,.63,.85):1,()=>{
   el(c,cx,531,24,4,'#661d3d43');
   token(cx,cy,grab?1-.85*S(a,.58,.86):1,.1*sin(t*4.7)+S(a,.49,.9)*(grab?-.65:-.4));
  })
 }
 wrap(c,(1-jump)*.68,()=>{
  for(let i=0;i<8;i++){
   let r=(i*.127+t*2.3)%1;el(c,x-12-70*r,530-14*sin(r*PI)*(i%3+1)*.55,6*(1-r),3*(1-r),'#ffdea9')
  }
 });
 poseMerc(c,x,y-9*win,132,{t,phase,run:(1-win)*(1-land),charge:pulse(a,0,.11,.12,.25),flying:pulse(a,.15,.34,.98,1.16),land,cheer:win,oops:ok===false?pulse(a,.81,1.1,1.52,1.89):0,look:jump*.85});
 if(active&&a>=.7&&a<1.65){
  let p=U(a,.7,1.65);
  for(let i=0;i<19;i++){
   let z=i*2.4,r=(19+i%4*8)+(48+4*(i%6))*out(p);
   star(c,grab?198+r*cos(z):128+r*cos(z),(grab?438:342)+r*sin(z)+137*p*p,(1-p)*(4+i%4),ok?['#fffad7','#91ffdf','#ffd443'][i%3]:'#ffcdc3',z+2*p);
  }
 }
 choices(d);c.restore()
}
function hintText(){const a=course[idx];return a.slice(0,2).join(' ')+(sounded>=2?' '+a.slice(3).join(' '):' Dodge biased claims. Catch fair ones.')}
return {draw,tap,controls,demo,hintText}
