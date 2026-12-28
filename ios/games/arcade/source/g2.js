// The Prompt Press
const {mid,text}=api, teal='#103D48', ink='#132D3D', gold='#FFCE6B', paper='#FFF9E7', sea='#84F1BE';
const round=api.round||0;
const jobs=[
 ['ionic bonds','chemistry','What moves between atoms','when an ionic bond forms?','Electrons','Protons','Electrons move from one atom to another.'],
 ['gravity','physics','What pulls a dropped ball','toward Earth?','Gravity','Friction','Earth’s gravity pulls the ball down.'],
 ['supply','economics','If the price rises, how does','quantity supplied usually change?','It rises','It falls','With other factors fixed, it rises.'],
 ['fractions','math','Which fraction has the same','value as one half?','2/4','1/4','Two quarters equal one half.'],
 ['photosynthesis','biology','What gas do plants take in','for photosynthesis?','Carbon dioxide','Oxygen','Plants use carbon dioxide to make sugars.'],
 ['Roman history','history','Which city was the original','capital of the Roman Empire?','Rome','Athens','Rome was the original imperial capital.']
];
/*HOST+*/
{const deck=sectionDeck('prompt-builder',round);if(deck){const {row:[a,b,right,wrong,,,,why],about}=deck[0];jobs.splice(0,jobs.length,[about,'AI',a,b+' …',right,wrong,why])}}
/*+HOST*/
const job=jobs[round%jobs.length], cards=[
  ['Quiz me','Summarize','Pick a task','Which one makes you recall an answer?'],
  ['on '+job[0]+'.','on '+job[1]+'.','Name the topic','Narrow it to '+job[0]+'.'],
  ['Let me try first.','Show answers.','Set a rule','Keep the answer hidden until you try.'],
  [job[4],job[5],'Try your quiz','Give the other answer a try.']
];
const right=[1,0,1,0].map((n,i)=>(n+(round>>i%3)+(round%3===2?i:0))%2);
let t=0,phase='choose',step=0,chosen=-1,at=0,entry=-4,err=false,score=0,travel=0,done=false,landed=false,sent=false;
const cx=[115,317],stamp=[[37,192,117],[161,192,231],[37,237,247]],names=['Task','Topic','Rule'];
const demo=[[3.5,317,513],[7.65,115,514],[11.65,316,515],[17.4,109,513]];
const label=(s,x,y,a='left',col=teal)=>text(s,x,y,/*WAS 10.8*/19/*NOW*/,col,700,a,325,'Inter',1.25);
const current=()=>cards[step];
const value=i=>current()[+(i!==right[step])];
api.progress(1,4);
function cog(x,y,r,angle,color,shade){
 c.save();c.translate(x,y);c.rotate(angle);
 for(let i=0;i<12;i++){box(c,-r*.118,-r*1.075,r*.236,r*.32,r*.04,shade);c.rotate(PI/6)}
 el(c,0,0,r*.91,r*.91,color);el(c,0,0,r*.69,r*.69,shade);
 for(let i=0;i<6;i++){line(c,0,r*.1,0,r*.68,r*.16,color);c.rotate(PI/3)}
 el(c,0,0,r*.29,r*.29,color);el(c,0,0,r*.136,r*.136,shade);c.restore()
}
function scenery(){
 box(c,0,0,432,768,0,lin(c,0,0,0,454,'#164757','#40868D','#91D5C0','#FFE9AC'));
 // Factory windows
 for(let i=0;i<9;i++){
  let x=i*74-92-(travel*.12)%74,y=327+17*sin(i*2);
  box(c,x,317,20,123,4,'#58A8A2');box(c,x-4,315,28,7,2,'#72B7AD');
  for(let j=0;j<4;j++){let u=(t*.32+i*.43+j/4)%1;el(c,x+11+u*28,315-u*64,5+12*u,5+10*u,'#FFF5D81E')}
  path(c,'M'+(x-16)+' '+(y+39)+' l75 -31 v110 h-75Z','#75B8A5');
  path(c,'M'+(x-16)+' '+(y+39)+' l75 -31',null,'#CDE3B8',4)
 }
 for(let i=0;i<9;i++){
  let x=i*88-108-(travel*.2)%88;
  let y=403+sin(i*1.8)*14;
  box(c,x,y,87,95,2,'#418D8B');path(c,'M'+x+' '+y+'l44 -18 43 18Z','#367C7E');
  for(let j=0;j<4;j++)box(c,x+12+18*j,y+9,9,20,4,'#9DD1A9')
 }
 for(let i=-1;i<4;i++){
  const x=i*204-47-(travel*.55)%204;
  box(c,x,236,15,266,0,'#285C64');box(c,x+3,236,3,266,0,'#47868A');
  path(c,'M'+(x+10)+' 360 Q'+(x+52)+' 283 '+(x+105)+' 283 Q'+(x+151)+' 283 '+(x+207)+' 360',null,'#285C64',10)
 }
 box(c,0,452,432,57,0,'#21595E');box(c,0,447,432,8,0,'#DA965A');
 for(let j=-1;j<14;j++){let x=j*39-travel%39;box(c,x,464,24,20,4,'#193F4C')}
 cog(-5,425,67,t*.23+travel*.003,'#387078','#23565D');cog(408,393,55,-t*.33-travel*.003,'#3F8783','#285B61');
 cog(344,453,37,t*.48+travel*.004,'#3B7570','#21595C');
 // Framing brass and cast iron
 for(let i=0;i<2;i++){
  c.save();if(i){c.translate(432,0);c.scale(-1,1)}
  box(c,-6,62,23,403,5,'#153F4C');box(c,4,126,7,323,1,'#478382');box(c,14,65,5,398,0,'#B97440');
  for(let j=0;j<3;j++)box(c,-6,253+j*94,31,11,3,'#E4A45B');
  c.restore()
 }
 box(c,0,548,432,220,0,lin(c,0,550,0,768,'#194457','#0B2434'));
 box(c,0,548,432,53,0,'#0C2935');box(c,0,547,432,7,2,'#F6AC53');box(c,0,595,432,4,0,'#C88543');
 for(let j=0;j<11;j++){
  let x=48*j-(travel%48),a=(travel*.06);
  el(c,x,574,17,17,'#45717C');el(c,x,574,13,13,'#234856');
  line(c,x-9*cos(a),574-9*sin(a),x+9*cos(a),574+9*sin(a),3,'#508B90');
  el(c,x,574,4,4,'#C7985F');
 }
}
function piece(x,y,w,h,s,active,filled,op=1){
 wrap(c,op,()=>{
  c.save();if(!filled)c.setLineDash([4,3]);
  box(c,x,y,w,h,9,filled?'#C7ECDC':active?'#FFEEB0':'#EFE6CC',filled?'#7FC6B4':active?'#C88238':'#C9B995',1.3);
  c.restore();
  mid(s,x+w*.5,y+h*.5,filled?/*WAS 16.5:14.8*/19:19/*NOW*/,filled?teal:active?'#7B4D0E':'#796B51',700,w-12);
 })
}
function page(d,valid){
 box(c,20,93,392,197,16,'#935E3D');
 box(c,20,87,392,197,16,paper,'#F4CE89',2);
 for(let x of [50,382]){
  box(c,x-5,79,10,24,4,'#B8753E');box(c,x-3,79,6,20,3,'#F7BA64')
 }
 if(step<3){
  label('YOUR GOAL',216,/*WAS 111*/106/*NOW*/,'center','#936025');
  mid('Quiz me on '+job[0]+'.',216,/*WAS 135*/131/*NOW*/,20.2,ink,700,350,'Fraunces',-.5);
  mid('Keep the answers hidden.',216,/*WAS 158,16*/156,19/*NOW*/,ink,400);
  line(c,37,179,394,179,1.2,'#D6C7A6');
  for(let i=0;i<3;i++){
   const [x,y,w]=stamp[i],got=i<step||valid&&i===step&&d>=1.19;
   piece(x,y,w,35,got?cards[i][0]:names[i],i===step,got)
  }
  if(step===2&&valid&&d>=1.19){
   el(c,365,254,12,12,'#178770');path(c,'M359 254l5 5 8 -10',null,paper,2.5)
  }
 }else{
  label('YOUR PROMPT',216,/*WAS 111*/106/*NOW*/,'center','#936025');
  /*WAS mid('Quiz me on '+job[0]+'. Let me try first.',216,137,16,teal,700,354);*/mid('Quiz me on '+job[0]+'.',216,130,19,teal,700,354);mid('Let me try first.',216,152,19,teal,700,354);/*NOW*/
  line(c,37,/*WAS 163,394,163*/172,394,172/*NOW*/,1.2,'#D6C7A6');
  label('MERC’S QUESTION',216,/*WAS 184*/192/*NOW*/,'center','#936025');
  mid(job[2],216,/*WAS 217*/220/*NOW*/,19.6,ink,700,355,'Fraunces',-.4);mid(job[3],216,/*WAS 245*/247/*NOW*/,19.6,ink,700,357,'Fraunces',-.4)
 }
}
function crate(i,x,y,selected,good){
 const fill=selected?(good?'#C0F7DF':'#FFD5C4'):paper;
 c.save();c.translate(x,y);
 box(c,-92,0,184,73,8,'#784437');
 box(c,-91,0,182,68,7,'#CB7A3A','#684037',1.4);
 box(c,-93,-2,186,8,3,'#FFCD78');
 box(c,-85,9,170,51,6,fill,selected?(good?'#0F9F77':'#BC583F'):'#9C6038',2);
 for(let a of [-1,1])for(let h of [4,66])el(c,81*a,h,2.25,2.25,'#824735');
 /*WAS mid(value(i),0,34,17,ink,700,157);*/api.lines(value(i),0,34,19,ink,700,157,'center',21);/*NOW*/
 c.restore()
}
function controls(){
 if(phase!=='choose'||t-entry<.36)return [];
 return cx.map((x,i)=>({x:x-95,y:460,w:190,h:98,label:value(i)}))
}
function tap(x,y){
 const i=controls().findIndex(a=>x>=a.x&&x<a.x+a.w&&y>=a.y&&y<a.y+a.h);
 if(i===-1)return;chosen=i;phase='move';at=t;landed=sent=false;api.sfx('jump')
}
function draw(now,dt){
 t=now;
 let d=t-at,ok=phase==='move'&&chosen===right[step],move=phase==='move';
 if(move&&!landed&&d>=.6){api.sfx('land');landed=true}
 if(move&&!sent&&d>=.84){sent=true;if(ok){score+=err?5:10;api.sfx('reward')}else{api.sfx('flutter');err=true}}
 if(move&&d>=(ok?(step===3?2.88:1.74):1.46)){
  if(ok&&step===3){
   if(!done){done=true;api.end({score,max:40,title:'Prompt complete!',detail:'You built a prompt and tried the quiz.'})}
   return
  }
  if(ok){step++;entry=t;err=false;api.progress(step+1,4)}
  at=t;d=0;phase='choose';chosen=-1;ok=move=false
 }
 let launch=move?U(d,.08,.61):0,back=move&&!ok?U(d,.83,1.46):0,
  roll=move&&ok&&step<3?S(d,1.25,1.74):0,spawn=1-S(t-entry,0,.36);
 let shift=spawn*444-roll*444;
 let x=216,y=473,run=.65,air=0,cheer=0,land=0,oops=0;
 if(move){
  x=mix(216,cx[chosen],S(launch,0,1));x=mix(x,216,max(roll,back));
  air=sin(PI*launch)+sin(PI*back)+sin(PI*roll);
  y-=air*43;
  run=0;cheer=ok?pulse(d,.65,.88,step===3?2.55:1.16,step===3?2.82:1.35):0;
  land=pulse(d,.6,.72,.73,.86);oops=ok?0:pulse(d,.53,.7,1,1.34)
 }
 travel=t*25+step*888+444*(roll-spawn);
 scenery();
 
 box(c,0,472,432,76,0,lin(c,0,472,0,548,'#405960','#263946'));
 for(let j=0;j<10;j++)line(c,j*62-travel%62,479,j*62-travel%62-28,541,6,'#344F59');
 for(let i=0;i<2;i++)crate(i,cx[i]+shift,475,i===chosen&&d>.55,ok);
 el(c,x,473,43-air*18,5,'#422D3966');
 poseMerc(c,x,y,146,{t,run,phase:t*10,flying:air,land,cheer,oops,look:move?-.18:.45,turn:move?(chosen?1:-1)*air:sin(t*2)*.65});
 if(move&&d>.6&&d<1.23){
  let u=U(d,.6,1.23);
  for(let j=0;j<17;j++){let a=j*6.27/17;wrap(c,1-u,()=>el(c,x+sin(a)*(35+68*u),464-u*130*abs(cos(j*41))+95*u*u,3.5,2.5,ok?gold:'#FFA388',j*53+t*180))}
 }
 page(d,ok);
 if(ok&&step<3&&d>.67&&d<1.19){
  const [tx,ty,w]=stamp[step],u=S(d,.67,1.19),xx=mix(cx[chosen],tx+w/2,u)+(chosen===0?-35:35)*sin(u*PI),yy=mix(508,ty+17,u);
  c.save();c.translate(xx,yy);c.rotate((chosen===0?-.1:.1)*sin(u*PI));
  const ww=mix(166,w,u);piece(-ww/2,-17,ww,35,value(chosen),false,true);c.restore()
 }
 if(move&&d>.6&&ok){
  mid(step===3?'You got it!':step===2?'Your quiz is ready.':'Added!',216,647,24,sea,700,386,'Fraunces',-.5);
  /*WAS mid*/api.lines/*NOW*/(step===3?job[6]:'+'+(err?5:10)+' XP',216,/*WAS 686,16.3*/690,19/*NOW*/,paper,700,380);
 }else{
  mid(err?'Try again':current()[2],216,647,24,err?gold:paper,700,380,'Fraunces',-.6);
  /*WAS mid*/api.lines/*NOW*/(err?current()[3]:step===3?'Tap the answer crate.':'Tap a crate to collect its words.',216,/*WAS 685,16*/690,19/*NOW*/,err?paper:'#C6E9DF',400,388);
 }
}
function hintText(){return (step===3?job[2]+' '+job[3]:'Quiz me on '+job[0]+'. Hide the answers. '+current()[2])+ (err?' '+current()[3]:'')}
return {draw,tap,controls,demo,hintText}
