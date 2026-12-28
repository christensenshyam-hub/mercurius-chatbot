// Battle Merc. Five bells at most. First to three wins.
const {mid,text}=api, milk='#FFF6DF', pale='#D6DCFF', gold='#FFCE6B', aqua='#72F3D3', pink='#FF9C97', dark='#141538';
const bank=[
 ['AI quotes a book. What would you check?',['How confident it sounds','The original passage'],1,'Compare the quote with the book.'],
 ['Which prompt keeps you thinking?',['“Give one hint, then wait.”','“Write my whole solution.”'],0,'A hint leaves you the next step.'],
 ['A bot needs a math problem. What can you remove?',['Your student ID','The numbers in the equation'],0,'A student ID adds nothing to the math.'],
 ['A model predicts the next word. Is it guaranteed to be true?',['Yes, if it sounds certain','No, predictions can be wrong'],1,'A likely word can still be false.'],
 ['A survey only asked seniors. Whose answers does it describe?',['The seniors who replied','Everyone in the school'],0,'The survey missed the other grades.'],
 ['Which summary should you trust?',['One checked against the text','The longest one'],0,'Length gives no proof of accuracy.'],
 ['Someone wants to clone your friend’s voice. What comes first?',['Upload a recording','Ask your friend for permission'],1,'Get permission before sharing a voice.'],
 ['A chatbot lists a source you can’t find. How do you label its claim?',['Unverified','Definitely false'],0,'A missing source leaves the claim open.'],
 ['An AI score favors one school. What should you investigate?',['The app’s color scheme','Which schools its data covers'],1,'Who is represented can affect results.'],
 ['Two chatbots agree. What adds stronger evidence?',['An independent primary source','The same answer in bold'],0,'Two bots can repeat the same error.'],
 ['A graph shows a rise from 10 to 12. AI says it doubled. Your call?',['Check the numbers','Publish the AI summary'],0,'Doubling 10 would give 20.'],
 ['Which request gives a clearer audience?',['“Explain this better.”','“Explain it to a fifth grader.”'],1,'An audience helps set the difficulty.']
];
/*HOST+*/
// The round's five, in order: idx() starts at round*5, which is always row 0.
{const deck=sectionDeck('battle-merc',api.round);if(deck){bank.splice(0,bank.length,...deck.map(({q,row,side})=>{
 const [ask,right,wrong,why]=q||['Fill the gap: '+row[0]+' '+row[1]+' …',row[2],row[3],row[7]];
 return [ask,side?[wrong,right]:[right,wrong],side,why]}))}}
/*+HOST*/
let t=0,step=0,player=0,rival=0,chosen=null,since=0,began=0,bell=-1,done=false;
const idx=()=> (step+api.round*5)%bank.length;
const rows=()=>bank[idx()];
const duration=8, wait=.93;
const controls=()=>chosen===null&&t-began>=wait?[0,1].map(k=>({x:23,y:538+78*k,w:386,h:64,label:rows()[1][k]})):[];
const demo=[[3.7,292,647],[9.44,257,644],[15.28,275,563],[21.69,256,647]];
function settle(k){
 if(chosen!==null||done)return;
 chosen=k;since=t;
 if(k===rows()[2]){player++;api.sfx('reward')}else{rival++;api.sfx('land')}
}
function tap(x,y){const i=controls().findIndex(b=>x>=b.x&&x<=b.x+b.w&&y>=b.y&&y<=b.y+b.h);if(i>=0)settle(i)}
function arena(){
 box(c,0,0,432,768,0,lin(c,0,76,0,752,'#20265D','#9D578F','#49245A','#16173B'));
 el(c,220,227,231,221,rg(c,220,227,231,'#FBB6898A','#E67FC661','#7735BB00'));
 for(let s of [-1,1]){
  c.save();c.translate(216,0);c.scale(s,1);
  path(c,'M0 255Q155 249 226 140V409H0Z','#312957');
  for(let j=0;j<3;j++){
   const base=257+29*j;
   for(let i=0;i<18;i++){
    const X=9+i*12.3,Y=base-X*X*.0018;
    box(c,X-5,Y-14+sin(t*3+i*2)*1.25,10,15,5,['#8563A4','#594B92','#AA6285','#494182'][(i+j*2)%4])
   }
   path(c,'M0 '+base+' Q110 '+base+' 218 '+(base-84),null,'#463367',9);
   path(c,'M0 '+base+' Q110 '+base+' 218 '+(base-84),null,'#DB98A098',2);
  }
  for(let i=0;i<3;i++){
   let X=170+22*i,Y=172-i*14;
   line(c,X,Y,X,Y+57,2.5,'#F4AF71');
   path(c,'M'+X+' '+Y+'l-19 4l19 9Z',s<0?aqua:gold)
  }
  c.save();c.translate(214,135);c.rotate(.13*sin(t*1.14+s*.67));
  path(c,'M-12 4L-275 269L-93 283L0 2Z',lin(c,0,0,0,282,'#FFE9A54F','#FFDF6900'));c.restore();
  c.restore()
 }
 for(let i=0;i<39;i++){let u=((t*.095+i*.091)%1);el(c,(i*67)%437,329-u*191,1.15,1.15,'#FFE3A9A6')}
 el(c,216,398,373,86,'#ED9967');el(c,216,408,373,87,'#B95650');el(c,216,413,353,87,'#E7976E');
 for(let i=-4;i<=4;i++)line(c,216+30*i,315,216+112*i,428,1.7,'#C86E5966')
 box(c,0,390,432,378,0,lin(c,0,390,0,705,'#242759','#151734','#101330'))
}
function owl(x,y,winner,loss){
 c.save();c.translate(x,y);c.rotate(loss?.115:sin(t*3)*.035);
 const blink=pow(max(0,cos(t*2.6+1.8)),132);
 for(const s of [-1,1]){
  box(c,s*14-10,-9,21,11,6,'#FFAE49');
  c.save();c.translate(s*20,-50);c.rotate(s*(winner?2.34+.32*sin(t*17):.5+.17*sin(5*t)));
  el(c,0,13,11,28,'#107198');c.restore()
 }
 el(c,0,-39,33,34,'#128DA3');el(c,0,-32,21,24,'#8BECCA');
 for(let j=0;j<2;j++)for(let s of [-1,1])path(c,'M'+(s*7-4)+' '+(-38+j*8)+'q4 7 8 0',null,'#24B9AB',2.8);
 path(c,'M-39 -68Q-47 -91 -46 -116L-25 -106Q0 -116 25 -106L46 -116Q48 -86 39 -68Q31 -48 0 -48Q-33 -48 -39 -68Z',lin(c,0,-116,0,-45,'#58E5C3','#0FA1AE','#087C9B'));
 for(let j of [-1,1]){
  let x1=18*j;
  el(c,x1,-81,20,21,'#F7F5CB');
  if(winner)path(c,'M'+(x1-7)+' -79q7 -10 14 0',null,'#13214F',4);
  else{el(c,x1+2,-81,8,11*(1-blink)+.7,'#14204B');if(blink<.35)el(c,x1+4,-85,2.8,2.8,'white')}
 }
 path(c,'M-7 -73Q0 -78 7 -73L0 -64Z','#F09728');c.restore()
}
function counter(x,name,score,color){
 box(c,x-67,97,134,80,20,'#100F36A6','#FFFFFF30',1);
 mid(name,x,118,/*WAS 15.7*/19/*NOW*/,color,700);
 for(let j=0;j<3;j++){let a=x-33+33*j;el(c,a,149,11,11,'#121436');if(j<score){el(c,a,149,9,9,color);star(c,a,149,6,'#FFFDE6',0)}else{el(c,a,149,6.7,6.7,'#3C3766')}}
}
function draw(now,dt){
 t=now;let d=t-since;
 if(done)return;
 if(chosen!==null&&d>2.34){
  if(player>=3||rival>=3){
   done=true;api.end({score:player*10,max:30,title:player===3?'You beat Merc!':'Merc wins this time',detail:'You '+player+'   •   Merc '+rival+'     /     First to three'});return
  }
  step++;chosen=null;began=t;bell=-1;
 }
 const remaining=max(0,duration-max(0,(chosen===null?t:since)-began-wait));
 if(chosen===null&&remaining===0)settle(-1);
 if(chosen===null&&remaining<=3&&Math.ceil(remaining)!==bell){bell=Math.ceil(remaining);api.sfx('tick')}
 api.progress(step+1,5);
 const [s,opts,k,why]=rows(),show=chosen!==null,win=show&&k===chosen,lose=show&&!win;
 d=t-since;
 let up=show?sin(PI*clamp(d/.56)):0;
 arena();
 counter(92,'You',player,aqua);counter(340,'Merc',rival,gold);
 el(c,216,133,34,34,'#18173A');
 c.beginPath();c.arc(216,133,29,-PI/2,-PI/2+tau*remaining/duration);c.lineWidth=4;c.strokeStyle=remaining<3?pink:gold;c.stroke();
 mid(Math.ceil(remaining)+'s',216,132,19,creamColor(),700);
 function creamColor(){return milk}
 for(let j of [-1,1]){
  let x=216+124*j;el(c,x,357,69,18,'#794353');el(c,x,351,69,18,j>0?'#FFE49C':'#ABF4D8');el(c,x,349,64,15,j>0?'#FFB358':'#34B7B1');
  el(c,x,348,42,8,'#49174649');
 }
 owl(92,347-31*up*win,win,lose);
 poseMerc(c,340,348-28*up*lose,142,{t,turn:-.85,cheer:lose?1:0,wait:remaining<=3&&!show?.82:0,oops:win?1:0,look:-.23,land:lose?.42*sin(PI*clamp((d-.49)/.24)):0});
 mid('VS',216,292,28,milk,700,66,'Fraunces');
 if(show)for(let i=0;i<18;i++){
  let k=clamp((d-.12*i%0.2)/1.3);wrap(c,sin(PI*k),()=>el(c,(win?92:340)+sin(i*29)*100*k,323-300*k+320*k*k-70*k*cos(i*3),2.6,4.2,i%2?gold:aqua,i*50+t*123))
 }
 const banner=show?(win?'Your point!':chosen<0?'Time’s up. Merc scores!':'Merc scores!'):'First to three  ·  Beat the buzzer';
 mid(banner,216,418,/*WAS 16.3*/19/*NOW*/,show?(win?aqua:gold):gold,700,390);
 const q=s.split(' ');let best=1;
 for(let i=1;i<q.length;i++){if(Math.abs(q.slice(0,i).join(' ').length-s.length/2)<Math.abs(q.slice(0,best).join(' ').length-s.length/2))best=i}
 const l=s.length<35?[s]:[q.slice(0,best).join(' '),q.slice(best).join(' ')];
 l.forEach((v,i)=>mid(v,216,477+(i-(l.length-1)*.5)*28,21.2,milk,700,389));
 opts.forEach((v,i)=>{
  const y=538+78*i,correct=show&&i===k,miss=show&&chosen===i&&!correct;
  box(c,23,y+4,386,63,17,'#080F2D');box(c,23,y,386,63,17,correct?'#125448':miss?'#713653':'#252D58',correct?aqua:miss?pink:'#5365A8',1.6);
  el(c,53,y+31.5,15,15,correct?aqua:miss?pink:'#414F8C');
  mid(correct?'✓':miss?'×':i===0?'A':'B',53,y+31.4,/*WAS 16*/19/*NOW*/,correct||miss?dark:milk);
  /*WAS text(v,82,y+31,17.2,milk,700,'left',310)*/api.lines(v,82,y+31,19,milk,700,310,'left')/*NOW*/
 });
 /*WAS mid*/api.lines/*NOW*/(show?why:'Answer before time runs out or Merc scores.',216,/*WAS 717,15*/723,19/*NOW*/,show?milk:pale,show?700:400,387)
}
function hintText(){return rows()[0]+(chosen===null?' First to three. Answer in eight seconds.':' '+rows()[3])}
return {draw,tap,controls,demo,hintText};
