const gap=650,launchY=567,lift=.22,down=.92,jumpTime=.70;
let t=0, st='menu', epoch=0,course=0,order=all.slice(0,3),n=0,score=0,catches=0,mode='sprint',mistake=false,hint='',grace=false,active=0,route=-1,quiet=false,paused=false,lastTick=0,flyAt=0,perfect=0;
let touch=null,events=[],focusChoice=-1;
const sounds=(name)=>{if(!quiet){events.push([name,t]);if(typeof doSound=='function')doSound(name)}};
const state=z=>{st=z;epoch=t;focusChoice=-1};
function race(sprint){
 order=all.slice(course%3*3,course%3*3+3);course++;
 if(course>1){order=order.map((r,i)=>((course+i)%2)?{...r,k:1-r.k,opt:[...r.opt].reverse()}:r)}
/*HOST+*/
 {const deck=sectionDeck('catch-merc',api.round+course-1),cap=s=>s[0].toUpperCase()+s.slice(1),single=s=>s.replace(/“/g,'‘').replace(/”/g,'’');
 if(deck)order=deck.map(({row:[a,b,right,wrong,,keep,,why],side},i)=>({src:a+' '+b+' '+right+'.',says:'“'+single(a+' '+b+' '+wrong)+'.”',
  opt:side?[cap(keep),cap(wrong)]:[cap(wrong),cap(keep)],k:side,hint:['Check how the source line ends.','Does the source line end that way?','Compare the last words of each line.'][i],why}))}
/*+HOST*/
 mode=sprint?'sprint':'practice';n=catches=score=perfect=0;mistake=false;grace=false;hint='';route=-1;state('start');sounds('tap');
}
function question(){
 state('pick');hint='';mistake=grace=false;active=t;lastTick=0;route=-1
}
function answer(k){
 if(st!=='pick'||paused)return;route=k;state('leap');sounds('tap');flyAt=t;
}
function input(x,y){
 if(st==='menu'){if(y>=574&&y<658)race(true);else if(y>=665&&y<746)race(false);else if(x>354&&y<78)quiet=!quiet;return}
 if(st==='finish'){if(y>570&&y<660)race(mode==='sprint');else if(y>=663&&y<748){state('menu');sounds('tap')}return}
 if(paused){
  if(y>=361&&y<445){paused=false;sounds('tap')}
  else if(y>=449&&y<528){paused=false;state('menu');sounds('tap')}
  return
 }
 if(x<78&&y<77){paused=true;return}
 if(st==='pick'&&x>189&&y>=330&&y<685)answer(y<502?0:1)
}
function update(time){
 if(paused)return;
 t=time;let d=t-epoch;
 if(st==='start'&&d>=1.32)question();
 else if(st==='leap'&&d>=down){
   if(route==order[n].k){
    state('win');catches++;if(!mistake&&!grace)perfect++;score+=10+(mode==='sprint'&&!grace&&!mistake?5:0);
    sounds('land')
   }else{state('miss');mistake=true;hint=order[n].hint;sounds('land')}
 }else if(st==='miss'&&d>=1.36){state('pick');route=-1}
 else if(st==='win'&&d>=2.13){state('dash');sounds('flutter')}
 else if(st==='dash'&&d>=1.62){
   if(n<2){n++;question()}
   else{state('finish');sounds('reward')}
 }
 if(st==='pick'&&mode==='sprint'&&!grace&&!mistake){
  let left=Math.ceil(10-(t-active)-.000001);
  if(left<=0){grace=true;hint=order[n].hint;sounds('tap')}
  else if(left<=3&&lastTick!==left){sounds('tick');lastTick=left}
 }
 if(st==='leap'&&t-epoch>=lift&&t-flyAt>=lift){flyAt=Infinity;sounds('jump')}
 if(st==='win'&&t-epoch>.18&&flyAt===Infinity){flyAt=-1;sounds('reward')}
 if(st==='miss'&&t-epoch>.48&&flyAt===Infinity){flyAt=-1;sounds('flutter')}
}
function textPanel(x,y,w,h,fill,edge){
 box(c,x,y+4,w,h,20,'#18214245');box(c,x,y,w,h,20,fill,edge,1.1)
}
function cloudButton(x,y,w,h,text,primary=true){
 box(c,x,y+5,w,h,17,primary?'#B5672E':'#111437');box(c,x,y,w,h,17,primary?'#FFD068':'#323D77',primary?'#FFE397':'#53639A',1.6);
 center(text,x+w*.5,y+h*.5,/*WAS 18*/19/*NOW*/,primary?'#362449':cream,700,w-35)
}
function title(y,sz){
 big('Catch Merc',y+4,sz,'#263379');big('Catch Merc',y,sz,'#fff8e5')
}
function hills(travel){
 drawSky(c,travel,t);
 box(c,0,0,432,256,0,lin(c,0,0,0,254,'#141A4AC0','#25366A75','#333e5800'));
}
function trail(x,y,p,dx=1){
 for(let j=0;j<8;j++){
  let k=(p+j/8)%1;
  wrap(c,(1-k)*.62,()=>el(c,x-dx*(18+54*k),y-4-18*k*abs(sin(j*43)) ,4+5*k,3+4*k,'#FFF3CF'))
 }
}
function flutterLeaves(x,y,s=1){
 for(let i=0;i<16;i++){
  let u=(t*.16+.152*i)%1,bx=510-u*620,by=(174*i+t*16)%662;
  if(by>180&&by<640){c.save();trans(bx,by,1,t*2+i);el(c,0,0,3,1.4,i%3?'#F7E8ADBB':'#FFE47A');c.restore()}
 }
}
function dust(x,y,a){
 wrap(c,1-S(a,.05,.50),()=>{for(let j=0;j<11;j++){
  let x1=x+(j%2?1:-1)*(9+((j*11)%19+48)*a*1.7);
  el(c,x1,y-5-abs(sin(j*4.4))*52*a+21*a*a,4.3+a*6,3+a*4,'#FFF2D9D0')
 }})
}
function bannerPole(x,y,t,color='#CA4157'){
 c.save();c.translate(x,y);box(c,-3,-133,7,137,3,'#995350');box(c,-2,-129,2,130,1,'#FFDD8D');el(c,.5,-137,6,6,'#FFD15E');
 c.translate(3,-127);let z=3*sin(t*5);
 path(c,'M0 0Q20 '+(z+5)+' 49 '+(z-3)+'L37 '+(z+13)+'L49 '+(30+z)+'Q23 39 0 31Z',color);
 path(c,'M14 7L26 15L14 24L17 16Z','#FFE3A1');
 c.restore()
}
function soundIcon(){
 box(c,365,31,43,43,18,'#182153B0');
 path(c,'M377 50H381L387 45V60L381 55H377Z','#FFF6DC');
 path(c,quiet?'M392 49L398 55M398 49L392 55':'M391 49Q395 52 391 56M395 46Q402 52 395 59',null,cream,2.1)
}
function menu(){
 const a=t-epoch;
 hills(0);flutterLeaves();box(c,0,0,432,248,0,lin(c,0,0,0,245,'#12204610','#182B5F74','#11142C00'));
 small('MERCURIUS',216,54,'#FFF1BD','center',/*WAS 12*/19/*NOW*/);title(114,53);
 center('Spot the detail Merc made up.',216,164,/*WAS 18*/19/*NOW*/,cream,700,390);
 center('Jump to its platform.',216,189,/*WAS 18*/19/*NOW*/,cream,700,390);
 soundIcon();
 field(-95,500,620);plant(8,498,1.9,t);plant(406,497,1.35,t+4);plant(374,499,.9,t+2);
 bannerPole(52,496,t);
 let wave=pulse((a+.03)%4,.08,.43,1.53,1.88),bounce=pulseAt((a+1.81)%4-3.48,.45);
 el(c,216,500,70-bounce*15,9,'#492A5A50');
 poseMerc(c,216,501-27*bounce,221,{t,wave,intro:1,phase:0});
 box(c,0,510,432,258,0,lin(c,0,518,0,570,'#0D1D4200','#141939'));
 small('3 CROSSINGS',216,562,'#E7E7FC','center',/*WAS 11*/19/*NOW*/);
 cloudButton(25,587,382,60,'10-second sprint');
 cloudButton(25,670,382,57,'Untimed practice',false)
}
function uiTop(){
 const i=order[n],s=t-epoch;
 let timed=mode==='sprint'&&!grace&&!mistake,remain=max(0,10-((st==='pick'?t:epoch)-active));
 if(st==='start')remain=10;
 if(st==='win'||st==='dash'||st==='miss')remain=10;
 box(c,0,0,432,241,0,lin(c,0,0,0,242,'#101737F7','#111C42B4','#2439766B','#24397600'));
 box(c,21,20,41,41,16,'#0F174598');box(c,35,33,4.5,15,2,cream);box(c,43,33,4.5,15,2,cream);
 center('Catch Merc',139,40,22,cream,700,135,'Fraunces',-.5);
 for(let j=0;j<3;j++){let x=232+34*j;
  el(c,x,40,13.3,13.3,j<catches?sea:'#10173D80');
  if(j<catches)checkmark(x,40,'#124A57',.78);else{if(j===n)ring(x,40,12.7,gold,1.7);center(String(j+1),x,40,/*WAS 12.5*/19/*NOW*/,cream)}
 }
 if(st==='win'||st==='dash'){
  animScroll(353,39,.78);word('+'+(mode==='sprint'&&!grace&&!mistake?15:10),370,39,/*WAS 15*/19/*NOW*/,cream)
 }else if(timed){
  let col=remain<=3?'#FFA38B':gold;
  el(c,383,41,24,24,'#171D47');ring(383,41,21.5,'#6A6282',3.5);ring(383,41,21.5,col,3.6,max(.001,remain/10));
  center(String(Math.ceil(remain-.00001)),383,41,/*WAS 17*/19/*NOW*/,col)
 }else center('∞',383,40,29,cream)
 let a=st==='dash'?1-S(s,.12,.5):st==='start'?S(s,.59,1):1;
 wrap(c,a,()=>{
  textPanel(/*WAS 20,79,392,139*/20,72,392,160/*NOW*/,'#FFF9E8','#FFFDF4');
  small('SOURCE',38,/*WAS 100,'#455DB0'*/90,'#455DB0','left',19/*NOW*/);
  /*WAS word(i.src,38,125,17.1,ink,'left',700,355);*/api.lines(i.src,38,123,19,ink,700,355,'left',21);/*NOW*/
  line(c,/*WAS 39,147,391,147*/39,152,391,152/*NOW*/,1,'#D6CFC2');
  small('MERC’S RECAP',38,/*WAS 167,'#7536A7'*/168,'#7536A7','left',19/*NOW*/);
  /*WAS word(i.says,38,191,17,ink,'left',700,355)*/api.lines(i.says,38,201,19,ink,700,355,'left',21)/*NOW*/
 })
}
function hudBottom(){
 let success=st==='win'||st==='dash',close=st==='miss'||(mistake&&st==='pick'),help=close||grace;
 let sent=success?order[n].why:help?hint:'Tap a platform or use ↑ and ↓';
 let sub=success?'Caught it!':close?'Try the other path':grace?'Time’s up. Keep going!':'Which detail did Merc invent?';
 const al=st==='dash'?1-S(t-epoch,.11,.48):st==='start'?S(t-epoch,.52,1.06):1;
 wrap(c,al,()=>{
  box(c,0,629,432,139,0,lin(c,0,629,0,696,'#10173800','#111637EE'));
  center(sub,216,691,20.2,success?sea:help?gold:cream,700,389);
  /*WAS center(sent,216,724,15.4,'#E2E8FF',400,395)*/api.lines(sent,216,729,19,'#E2E8FF',400,395)/*NOW*/
 })
}
function jumpY(j){return j===0?423:585}
function courseView(){
 const d=t-epoch,m=order[n],landed=st==='win'||st==='dash',wrong=st==='miss',picked=landed||wrong||st==='leap',isDash=st==='dash',start=st==='start',last=n===2;
 const dashP=isDash?S(d,.05,1.62):0,sp=start?1-(1-U(d,0,1.32))**2:1;
 const sc=isDash?gap*dashP:start?-330*(1-sp):0,offY=isDash?(launchY-jumpY(route))*S(d,.04,1.48):0;
 const travel=330+n*gap+sc;
 hills(travel);flutterLeaves();
 let x=97,y=launchY,h=156,pose={t,look:sin(t*1.9)*.64,wait:mode==='sprint'&&t-active>7&&!grace?1:0},ph=0;
 const jump=st==='leap'?U(d,lift,down):picked?1:0;
 let returning=wrong?U(d,.46,1.12):0;
 let fade=picked?1-S(jump,.01,.37)+S(returning,.60,1):1;
 if(start){
  x=216-119*sp;y=500+67*sp;h=221-65*sp;ph=sp*27.3;
  pose={t,run:pulse(d,0,.21,.90,1.32),phase:ph}
 }
 if(st==='leap'){
   x=97+38*U(d,0,lift)+178*jump;
   y=mix(launchY,jumpY(route),jump)-4*jump*(1-jump)*(route===0?82:98);
   pose={t,run:pulse(d,0,.05,.19,.29),phase:d*23,charge:pulseAt(d,.22),flying:pulse(jump,0,.23,.84,1),look:-.7+jump*1.35}
 }
 if(landed||wrong){
  x=313;y=jumpY(route);
  pose={t,land:pulseAt(d,.26),cheer:landed?pulse(d,.17,.40,1.52,1.92):0,oops:wrong?pulse(d,0,.09,.69,1.04):0,look:wrong?.2:0};
  if(wrong){
    x-=216*returning;y=mix(y,launchY,returning)-4*returning*(1-returning)*78;
    pose.flying=pulse(returning,0,.18,.79,1);pose.land+=pulseAt(d-1.12,.22);pose.turn=-pose.flying;pose.look=-.2;
  }
 }
 if(isDash){
   x=mix(313,last?216:97,dashP);
   y=jumpY(route)+offY;
   ph=(sc+(x-313))*.114;
   h=mix(156,last?207:156,dashP);
   pose={t,run:pulse(d,0,.22,1.39,1.62),phase:ph}
 }
 c.save();c.translate(-sc,0);
 if(start||sc<185){
  let floor=start?y:launchY+offY;
  field(-512,floor,680);
  plant(-2,floor-1,1.3,t);plant(24,floor,.7,t);
 }
 if(isDash){
  let end=last?1150:818;
  field(232,jumpY(route)+offY,end-232);plant(491,y,1.05,t);plant(539,y,.62,t);
  if(last)bannerPole(717,y-3,t);
  if(!last)plant(661,y,1.18,t)
 }
 for(let k of [0,1]){
  const isPick=k===route;
  const height=jumpY(k)+offY;
  let visible=isPick?1:fade;
  if(start)visible=sp;
  if(isDash)visible=isPick?1-S(d,.07,.38):0;
  wrap(c,visible,()=>{
   let offset=(!isPick?1-visible:0)*(k===0?-45:60);
   platform(313,height+offset,m.opt[k],(wrong||landed)&&isPick?wrong?2:1:0,k===0);
   if(st==='pick'&&focusChoice===k)box(c,224,height-7,178,80,12,null,'#FFFCAA',3);
  })
 }
 if(isDash&&!last)for(let k of [0,1])platform(313+gap,jumpY(k),order[n+1].opt[k],0,k===0)
 c.restore();
 if(start||st==='pick'||isDash)el(c,x,y,48,6,'#813C605E');
 if(pose.run)trail(x-6,y-2,(ph/tau)%1);
 if(wrong||st==='win'){dust(313,jumpY(route),d);if(wrong&&d>=1.12)dust(97,launchY,d-1.12)}
 if(st==='leap'||wrong&&returning>0)for(let j=0;j<3;j++){
  let q=st==='leap'?jump:returning;
  wrap(c,sin(q*PI)*.66,()=>line(c,x-(wrong?-1:1)*(60+j*6),y-46-j*19,x-(wrong?-1:1)*(81+j*6),y-45-j*19,3-j*.5,'#FFF6D6'))
 }
 poseMerc(c,x,y,h,pose);
 if(st==='win'){
  let u=U(d,.16,.94);
  wrap(c,1-u,()=>{for(let j=0;j<15;j++){
   let a=PI*2*j/15;el(c,x+cos(a)*(20+95*u),y-103+sin(a)*(20+100*u)+u*u*37,2.6,5.6,[gold,sea,'#FF7E60',cream][j%4],j*53+t*237)
  }})
 }
 uiTop();hudBottom()
}
function finish(){
 const d=t-epoch;hills(330+3*gap);box(c,0,0,432,263,0,lin(c,0,0,0,260,'#12204610','#182B5F98','#11142C00'));field(-191,567,980);plant(27,565,1.68,t);plant(403,565,1.7,t);bannerPole(66,564,t);
 small('COURSE COMPLETE',216,53,'#FFEDA5','center',/*WAS 12*/19/*NOW*/);title(111,46);
 center('3 catches    ·    '+score+' XP',216,164,21,cream);
 center(perfect+' of 3 caught before the clue',216,196,/*WAS 16*/19/*NOW*/,cream,700);
 let joy=pulse((d+.11)%3,.05,.27,1.12,1.4),high=35*pulseAt((d+.12)%3,.66);
 el(c,216,565,64-high*.35,8,'#6B25475D');
 poseMerc(c,216,566-high,207,{t,cheer:joy,wave:pulse(d%3,1.56,1.87,2.53,2.94),intro:1,flying:high/120});
 if(d<2.4)for(let j=0;j<55;j++){
  let u=U(d-j%7*.04,0,2.05);wrap(c,1-S(u,.76,1),()=>el(c,216+sin(j*31)*(75+224*u),416-630*u*(.38+abs(cos(j*118)))+840*u*u,3.3,6,[cream,gold,'#52CF91','#EF6C54','#5372EF'][j%5],j*93+t*300))
 }
 box(c,0,565,432,203,0,lin(c,0,565,0,640,'#11163800',night));
 cloudButton(25,588,382,59,'Play again');cloudButton(25,669,382,55,'Change mode',false)
}
function paint(){
 c.save();c.lineJoin='round';c.lineCap='round';
 if(st==='menu')menu();else if(st==='finish')finish();else courseView();
 if(touch){
  let u=U(t-touch[0],0,.38);
  wrap(c,1-u,()=>{el(c,touch[1],touch[2],18,18,'#FFFFFF6B');ring(touch[1],touch[2],18+23*u,cream,2.5)})
 }
 if(paused){
  box(c,0,0,W,H,0,'#0E1439CE');big('Paused',301,41);
  cloudButton(56,371,320,55,'Resume');cloudButton(56,453,320,55,'End run',false)
 }
 c.restore()
}
