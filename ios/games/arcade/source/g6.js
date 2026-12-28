// The Lamp Room
const files=[
 {claim:['“The city pool will be free','every day this summer.”'],clues:[
  ['Group chat','“I heard we can swim','for free all summer!”','The chat repeats a rumor.'],
  ['City rates','Summer entry is free on Sundays.','Monday through Saturday costs $4.','The city sets admission prices.'],
  ['Old flyer','Last summer, the pool offered','free entry all week.','This flyer expired last year.']
 ],key:1,verdict:2,reason:['The city charges $4 on six days','of the week. Only Sundays are free.']},
 {claim:['“The robotics team won','first place in the state final.”'],clues:[
  ['Results','State final, official results','1st place — Eastside Robotics','The organizer posted the final ranking.'],
  ['Practice log','Eastside Robotics finished','all three training tasks.','Practice is a different event.'],
  ['Fan post','“Eastside is my favorite team','in the whole state!”','A favorite is a personal pick.']
 ],key:0,verdict:0,reason:['The organizer lists Eastside','in first place at the state final.']},
 {claim:['“The school will open a new','music room in September.”'],clues:[
  ['AI recap','“The room opens in September.”','No source is listed.','A repeated claim still needs a source.'],
  ['Old plans','Last year’s building plan shows','a new gym beside the cafeteria.','The old plan is about the gym.'],
  ['Board notes','A music room was approved.','An opening date is still pending.','The board approved the project.']
 ],key:2,verdict:1,reason:['The project is real. September','might be right, but no date is set.']},
 {claim:['“This week’s drama show','has sold out.”'],clues:[
  ['Box office','Today’s ticket count for the show','18 seats left out of 200.','The box office tracks unsold seats.'],
  ['School poll','Nearly everyone in a class','said they wanted to go.','Plans to attend aren’t ticket sales.'],
  ['Cast photo','The theater was packed','on opening night last fall.','The photograph is from last fall.']
 ],key:0,verdict:2,reason:['The box office has 18 seats left.','A full theater last fall proves little.']}
];
files[1].claim[0]='“Eastside Robotics won';
const demo=[[1.9,74,264],[4.85,359,264],[7.6,216,264],[11,213,706],[13.55,216,269],[16.9,352,707]];
const textC=(s,x,y,size,color='#fff7e6',weight=700,width=390,serif=false)=>{
 c.save();c.textAlign='center';c.fillStyle=color;c.textBaseline='alphabetic';
 const font=z=>weight+' '+z+'px '+(serif?'Fraunces, Georgia, serif':'Inter, sans-serif');c.font=font(size);
 let z=size*Math.min(1,width/Math.max(c.measureText(s).width,1));c.font=font(z);c.fillText(s,x,y+.346*z);c.restore();
};
const plum='#392342',dark='#211d3c',cream='#fff2cc',yellow='#ffd479',mint='#82f0d1';
const spots=[73,216,359],answers=['Supported','Unverified','Contradicted'];
let n=api.round%files.length,mode=0,seen=0,sel=-1,t=0,last=-2,x0=216,x1=216,shake=-2,warn='',endTime=1e7,ended=false,wrong=0,locked=-1;
const item=()=>files[n];
api.progress(1,3);function xNow(){return mix(x0,x1,S(t,last,last+.54))}
function walk(dest){x0=xNow();x1=dest;last=t;locked=t+.48}
function action(x,y,w,h,label,id){return {x,y,w,h,label,id}}
function controls(){
 if(mode===3||t<locked)return [];
 let a=[];
 if(mode===0&&seen===0){
  a.push(action(19,101,47,72,'Previous case',-2),action(366,101,47,72,'Next case',-1));
 }
 if(mode<=1)spots.forEach((x,i)=>a.push(action(x-59,212,118,108,item().clues[i][0],i)));
 if(mode===0&&seen===7)a.push(action(36,677,360,54,'Weigh the evidence',3));
 if(mode===1)a.push(action(36,680,360,51,'Review clues',4));
 if(mode===2)spots.forEach((x,i)=>a.push(action(x-65,674,130,58,answers[i],i+5)));
 return a
}
function tap(x,y){
 const a=controls().find(p=>x>=p.x&&y>=p.y&&x<=p.x+p.w&&y<=p.y+p.h);if(!a)return false;
 const id=a.id,casefile=item();warn='';
 if(id<0){n=(n+(id===-2?-1:1)+files.length)%files.length;locked=t+.12}
 else if(id===3){api.progress(2,3);mode=1;walk(216)}
 else if(id===4){api.progress(1,3);mode=0;locked=t+.18}
 else if(mode===0){sel=id;api.sfx('flutter');seen|=1<<id;walk(spots[id])}
 else if(mode===1){sel=id;walk(spots[id]);if(id===casefile.key){mode=2;api.sfx('reward');api.progress(3,3)}else{warn=casefile.clues[id][3];shake=t;wrong++}}
 else if(mode===2){
  if(id-5===casefile.verdict){api.sfx('reward');mode=3;endTime=t;walk(216)}
  else{warn=['Does it prove the entire claim?','Does it settle the question?','Does it prove the claim false?'][id-5];shake=t;wrong++;locked=t+.28}
 }
 return true
}
function shelves(x){
 c.save();c.translate(x,0);
 box(c,-65,78,130,371,2,'#261d3d','#9c5155',6);
 for(let row=0;row<7;row++){
   const y=145+row*49;
   for(let j=0;j<14;j++){
    let z=18+20*(.5+.5*sin(row*32+j*3.63)),xx=-58+j*8.3;
    c.save();c.translate(xx,y);c.rotate(j%7===3?-.11:0);
    box(c,-2.9,-z,6.7,z,1.2,['#653955','#2f5971','#754365','#985255','#404675','#27716f'][(row*3+j*5)%6]);
    line(c,-2,-z+4,3,-z+4,1.25,'#ffb46b77');line(c,-2,-5,3,-5,1,'#e9ad7699');c.restore()
   }
   box(c,-63,y,126,7,1,'#5a3045');box(c,-63,y,126,2,1,'#ce8259');
 }
 c.restore()
}
function stillArchive(){
 box(c,0,0,432,768,0,lin(c,0,0,0,512,'#1a183e','#40224c','#251535'));
 shelves(56);shelves(376);
 // Moonlit arched window.
 const pane='M126 441V251A90 90 0 0 1 306 251V441Z';
 path(c,pane,lin(c,0,179,0,445,'#17265b','#3f5498','#bb87b6','#f5a583'),'#ad6350',10);
 c.save();c.clip(new Path2D(pane));
 for(let i=0;i<47;i++)el(c,134+(i*71)%166,193+(i*23.42)%174,.85,.85,'#f5dfba');
 el(c,249,246,30,30,'#fff2c2');el(c,260,235,29,29,'#354783');
 for(let i=0;i<13;i++){let xx=124+i*15,h=379+21*cos(i*3.5);box(c,xx,h,17,72,1,'#423768');path(c,'M'+xx+' '+h+'l8 -14l9 14Z','#37315b');for(let j=0;j<3;j++)box(c,xx+6,h+6+j*9,4,5,1,'#f6ca8d')}
 for(let i of [163,216,269])line(c,i,160,i,440,5,'#33244e');
 for(let i of [259,313,368])line(c,119,i,310,i,5,'#33244e');
 c.restore();
 for(let x of [120,312]){
  box(c,x-11,83,22,366,3,lin(c,x-10,0,x+11,0,'#40203b','#a6524d','#452035'));
  for(let y of [195,210,414,432])box(c,x-15,y,30,7,2,lin(c,x-15,0,x+13,0,'#713949','#f4af65','#995040'))
 }
 box(c,0,439,432,80,0,lin(c,0,441,0,516,'#69334d','#b36758','#6a334c'));
 for(let i=-3;i<=3;i++)line(c,216+i*51,439,216+i*78,519,1.7,'#4d284d77');
 line(c,0,467,432,467,2,'#47234688');line(c,0,498,432,498,2,'#47234688');
 for(let x of [28,403]){line(c,x,60,x,173,2,'#624147');el(c,x,175,58,58,rg(c,x,175,58,'#ffc36384','#e7712600'));box(c,x-7,162,14,22,3,'#ffc761');box(c,x-5,165,10,16,3,'#fff4ac');box(c,x-9,160,18,4,2,'#936342');box(c,x-9,182,18,5,2,'#533343')}
}
let room;function archive(){if(!room){room=api.canvas(1080,1280);const base=c;c=room.getContext("2d");c.scale(2.5,2.5);stillArchive();c=base}c.drawImage(room,0,0,432,512);
 for(let i=0;i<18;i++)el(c,(i*41.7+t*4)%439,200+(i*35-t*5+100000)%260,1.3,1.3,'#ffd2786a')
}
function token(x,i){
 const isOn=sel===i,has=seen&(1<<i),picked=mode>=2&&item().key===i;
 c.save();c.translate(x,263+(isOn?0:3.4*sin(t*2.4+i)));
 let edge=picked?mint:isOn?yellow:has?'#87cece':'#eaaa68';
 box(c,-54,-45,108,99,14,'#22172e');
 box(c,-54,-48,108,98,14,lin(c,0,-47,0,50,picked?'#1b7067':isOn?'#814457':'#724459','#352440'),edge,isOn?3:1.6);
 // Hand-drawn source icons.
 c.save();c.translate(0,-13);c.rotate(sin(t*2+i)*.055);
 if(i===0){
  box(c,-16,-16,38,30,5,'#dc8661');box(c,-23,-18,43,32,5,'#ffda8b');box(c,-17,-23,34,30,3,'#fff0cc');
  for(let j=0;j<3;j++)line(c,-12,-17+j*6,10-j*3,-17+j*6,2,'#be7d5d');
  path(c,'M-22 -6H18L23 -11L19 18H-23Z','#f8ad5f');box(c,-8,0,16,8,2,'#fff0ba')
 }else if(i===1){
  c.save();c.rotate(-.12);box(c,-18,-21,36,43,3,'#fff4d3');box(c,-13,-15,26,6,1,'#c56653');
  for(let j=0;j<4;j++)line(c,-12,-3+j*5,9-j,-3+j*5,1.9,'#bb865a');
  el(c,14,13,9,9,'#bd544d');path(c,'M10 13l3 3l5 -6',null,cream,2);c.restore()
 }else{
  box(c,-20,-17,39,38,3,'#fff3d2');box(c,-15,-13,29,23,1,'#83bfe6');
  el(c,6,-7,4,4,'#fff7c7');path(c,'M-15 10L-6 -6L2 4L9 -1L14 10Z','#47868d');line(c,-13,15,7,15,2,'#b58164')
 }
 c.restore();textC(item().clues[i][0],0,28,/*WAS 13.5*/16.5/*NOW*/,cream,700,99);
 if(has){el(c,42,-37,10,10,mint);path(c,'M37 -37l4 4l6 -8',null,'#143d41',2.3)}
 c.restore()
}
function btn(x,y,w,h,s,color=yellow){
 box(c,x,y+4,w,h,14,'#623b47');box(c,x,y,w,h,14,color);textC(s,x+w/2,y+h/2,/*WAS 16*/w<200?18:19/*NOW*/,plum,700,w-12)
}
function draw(now,dt){
 t=now;c.save();c.lineJoin='round';c.lineCap='round';archive();
 const f=item(),arr=f.clues,move=U(t,last,last+.54),travel=Math.sin(Math.PI*move),xx=xNow(),dir=x1<x0?-1:1,win=t-endTime;
 box(c,38,90,356,101,16,'#703c42');box(c,38,86,356,101,16,lin(c,20,86,26,187,'#ffefd0','#ffdeb1'),'#ffc979',2);
 textC('AI CLAIM   /   CASE 0'+(n+1),216,/*WAS 106,11*/105,19/*NOW*/,'#914748',700,270);
 f.claim.forEach((s,i)=>textC(s,216,134+i*25,20.4,plum,700,302,true));
 if(seen===0){path(c,'M55 122l-9 9l9 9 M377 122l9 9l-9 9',null,'#91534b',3)}
 spots.forEach((x,i)=>token(x,i));
 shadow(c,xx,489,67,12,.8,'221533');
 c.save();c.translate(xx,488);
 let hop=win>0?26*Math.sin(Math.PI*U(win,.53,.99)):0;
 if(dir<0&&move<.95)c.scale(-1,1);
 poseMerc(c,0,-hop-3*travel,151,{t,run:travel,phase:move*12,look:-.53,turn:sel<0?sin(t)*.7:0,cheer:win>.49?1:0,wait:t-shake<1?1:0,land:.4*Math.sin(Math.PI*U(t-last,.5,.75))});
 if(mode<3){
  let bob=3*sin(t*4);
  c.save();c.translate(35,bob-58);c.rotate(.18*travel);
  line(c,-8,5,8,-22,7,'#41253b');line(c,-8,5,8,-22,3.5,'#da8859');el(c,11,-26,15,15,'#f5bc63');el(c,11,-26,12,12,'#347096');el(c,11,-26,10,10,'#79cadc');el(c,7,-30,4,3,'#edffff');c.restore()
 }
 c.restore();
 box(c,0,510,432,258,0,lin(c,0,510,0,774,'#2e1c37','#18182f'));box(c,0,508,432,5,2,'#b8755a');
 let count=(seen&1)+((seen>>1)&1)+((seen>>2)&1);
 const cl=arr[sel];
 if(mode===0){
   if(sel<0){
    textC('Search the archive',216,561,28,cream,700,370,true);
    textC('Tap the three files above Merc.',216,608,/*WAS 18*/19/*NOW*/,'#ffda98');
    /*WAS textC('Find the best evidence, then check the claim.',216,640,16,'#e0c9d4',400,366);*/api.lines('Find the best evidence, then check the claim.',216,650,19,'#e0c9d4',400,366);/*NOW*/
    textC('Use the arrows to change cases.',216,707,/*WAS 13*/19/*NOW*/,'#d1b4c4',500)
   }else{
    textC(cl[0].toUpperCase()+'    /    '+count+' OF 3 FOUND',216,/*WAS 549,12.5*/547,19/*NOW*/,yellow);
    textC(cl[1],216,591,19.5,cream,700,382);textC(cl[2],216,620,19.5,cream,700,382);
    if(seen===7)btn(36,677,360,54,'Weigh the evidence');
    else textC(count===2?'Find the last file.':'Choose another file.',216,697,/*WAS 16*/19/*NOW*/,mint)
   }
 }else if(mode===1){
   textC('Which source carries the most weight?',216,554,20,cream,700,389,true);
   textC('Tap a file above Merc.',216,589,/*WAS 17*/19/*NOW*/,'#fcd9c1',500);
   if(warn)textC(warn,216,634,/*WAS 16*/19/*NOW*/,'#ffb688',700,380);
   btn(36,680,360,51,'Review clues','#d8c3eb')
 }else if(mode===2){
   textC('BEST SOURCE    /    '+arr[f.key][0].toUpperCase(),216,539,/*WAS 12*/19/*NOW*/,mint);
   textC(arr[f.key][1],216,574,/*WAS 17.5*/19/*NOW*/,cream,700,380);textC(arr[f.key][2],216,599,/*WAS 17.5*/19/*NOW*/,cream,700,380);
   textC(warn||'How does the AI claim hold up?',216,641,/*WAS 16.5*/19/*NOW*/,warn?'#ffb688':yellow);
   answers.forEach((s,i)=>btn(spots[i]-65,674,130,58,s))
 }else{
   textC('Case closed',216,564,30,mint,700,390,true);
   textC('VERDICT    /    '+answers[f.verdict].toUpperCase(),216,611,/*WAS 14*/19/*NOW*/,yellow);
   f.reason.forEach((s,i)=>textC(s,216,665+i*27,19,cream,700,382))
 }
 c.restore();
 if(!ended&&win>2.45){ended=true;api.end({score:Math.max(15,30-wrong*5),max:30,title:'Case closed',detail:answers[f.verdict]+'  ·  '+arr[f.key][0]})}
}
function hintText(){let a=item();return a.claim.join(' ')+' '+(mode===0?(sel>=0?a.clues[sel].slice(1,3).join(' '):'Check all three files.'):mode===1?'Select the strongest source.':mode===2?'Choose a verdict.':a.reason.join(' '))+' '+warn}
return {draw,tap,controls,demo,hintText}
