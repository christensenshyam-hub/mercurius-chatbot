// Token Rush • Context is rocket fuel
const {mid,text}=api,round=api.round||0;
const solar='#FFCF68',mist='#D1DFFF',mint='#74F9D3',coral='#FF9675',white='#FCFAFF',navy='#111A42';
const stories=[
 [
  ['From the mound, the','pitcher threw a', ['coin','ball','shoe'],1,'Think about a baseball game.','“Mound” points to baseball.'],
  ['She filled the pitcher','with cold',['water','sand','paint'],0,'Here a pitcher is a drink container.','Now “pitcher” means a container.'],
  ['The bat took off and','flapped its',['ears','hands','wings'],2,'What helps a bat fly?','“Flapped” points to the animal.'],
  ['The player’s bat was','carved from',['cloth','wood','paper'],1,'What makes a sturdy bat?','“Carved” points to a wooden bat.']
 ],
 [
  ['The school of fish','swam in the',['hall','sky','sea'],2,'Picture a group of fish.','Here “school” means a group of fish.'],
  ['At school, the bell','rang for',['rain','class','waves'],1,'What starts with a bell at school?','Here “school” means a place to learn.'],
  ['The mouse clicked','to open a',['file','box','cage'],0,'What does a computer mouse open?','“Clicked” points to a computer mouse.'],
  ['The mouse hid its','food in its',['keyboard','screen','nest'],2,'Think of the animal.','“Food” points to a living mouse.']
 ],
 [
  ['Pine trees grew on','the river',['card','bank','roof'],1,'What do we call the edge of a river?','The river gives “bank” a location.'],
  ['The bank approved','the home',['loan','lawn','tree'],0,'Which one helps pay for a house?','Now “bank” means a lender.'],
  ['A solar panel turns','sunlight into',['sand','water','power'],2,'Why put solar panels on a roof?','“Solar” points to an energy source.'],
  ['The panel listened','to both sides of the',['river','debate','moon'],1,'Here the panel is a group of judges.','“Listened” points to people.']
 ],
 [
  ['He tied a bow with','red',['glass','ribbon','wax'],1,'What can you tie into a bow?','“Tied” suggests a ribbon.'],
  ['She drew her bow','and aimed an',['arrow','oar','elbow'],0,'Think about archery.','“Aimed” points to archery.'],
  ['The dog’s bark was','so loud it woke the',['paint','lawn','baby'],2,'Which one sleeps?','Here “bark” means a sound.'],
  ['Rough bark covered','the tree’s',['nest','trunk','roots'],1,'Think of the central stem.','Now “bark” means a protective layer.']
 ]
];
/*HOST+*/
{const deck=sectionDeck('token-rush',round);if(deck)stories.splice(0,stories.length,deck.map(({row:[a,b,right,x,y,,hint,why]},i)=>{const at=[1,0,2,1][i];return [a,b,at===0?[right,x,y]:at===1?[x,right,y]:[x,y,right],at,hint,why]}))}
/*+HOST*/
const set=stories[round%stories.length].map((row,i)=>{
 const r=round?((round+2*i+Math.floor(round/4))%3):0;
 return {a:row[0],b:row[1],words:row[2].slice(r).concat(row[2].slice(0,r)),correct:(row[3]+3-r)%3,hint:row[4],why:row[5]}
});
const demo=[[3.25,216,614],[8.2,83,612],[13.2,348,614],[18.35,217,614]];
let t=0,r=0,entry=0,hit=-1,at=0,expired=false,penalty=false,score=0,done=false,lastTick=0,triggered=false,dist=0;
api.progress(1,4);
const q=()=>set[r],cx=[83,216,349],remain=()=>max(0,7-(t-entry)),limit=()=>expired||penalty;
function controls(){
 if(hit!==-1||done)return [];
 return cx.map((x,i)=>({x:x-61,y:557,w:122,h:96,label:q().words[i]}))
}
function tap(x,y){
 const i=controls().findIndex(b=>x>=b.x&&x<=b.x+b.w&&y>=b.y&&y<=b.y+b.h);
 if(i<0)return;
 hit=i;at=t;triggered=false;
 if(i===q().correct){score+=limit()?5:10;api.sfx('flutter')}
 else{penalty=true;api.sfx('land')}
}
function arc(x,y,rad,col,w,a=1){
 c.beginPath();c.arc(x,y,rad,-PI/2,2*PI*a-PI/2);c.lineWidth=w;c.strokeStyle=col;c.stroke()
}
function planet(x,y,rad,style,angle){
 c.save();c.translate(x,y);c.rotate(angle);
 const palette=style?['#FFE8AD','#FF9D84','#C85485','#692D84']:['#BAE3FF','#78A3EF','#5264BB','#32288C'];
 const ring=style?'#FFDAC4B8':'#AFC9FFAD';
 if(style){el(c,0,0,rad*1.65,rad*.27,ring);el(c,0,0,rad*1.48,rad*.18,'#532762')}
 el(c,0,0,rad,rad,rg(c,-rad*.37,-rad*.64,rad*1.62,...palette));
 c.save();c.clip();
 for(let i=0;i<6;i++){
  const y=(-.85+i*.32)*rad;
  c.beginPath();c.moveTo(-rad,y);c.quadraticCurveTo(0,y+rad*.16,rad,y-rad*.09);c.lineWidth=[.04,.09,.12,.08,.17,.038][i]*rad;
  c.strokeStyle=i%2?'#F9B9EE4A':'#4B25752B';c.stroke()
 }
 c.restore();
 if(style){c.beginPath();c.ellipse(0,0,rad*1.6,rad*.235,0,0,PI);c.strokeStyle=ring;c.lineWidth=rad*.105;c.stroke()}
 c.restore()
}
function sky(boost){
 box(c,0,0,432,768,0,lin(c,0,0,0,745,'#0A0F35','#191650','#4D3188','#302463','#111637'));
 el(c,327,401,300,280,rg(c,327,401,273,'#B16ADC9C','#4733AD40','#513BDC00'));
 for(let i=0;i<90;i++){
  const k=(i%6+2)*.28,xx=470-((i*117.93+dist*.23*k)%524),yy=98+(i*71.71)%416;
  wrap(c,.54+.24*sin(t*2.45+i),()=>{
   if(i%11===2&&!boost)star(c,xx,yy,2.1+k,white,.28*sin(i+t));
   else line(c,xx,yy,xx+max(1,boost*17)*k,yy-boost*2*k,1.2+.6*sin(i),mist);
  })
 }
 const left=396-(dist*.115)%694;
 planet(left,335,49,1,-.31);
 if(left<10)planet(left+524,402,33,1,-.28);
 planet(69-(dist*.082)%570,301,24,0,.25);
 // Three layers of a lunar horizon
 for(let i=0;i<3;i++){
  const off=dist*[.16,.29,.47][i],step=65-i*8;
  for(let j=-1;j<13;j++){
   let k=Math.floor(off/step)+j,x=j*step-off%step,y=478+24*i;
   let h=18+(.5+.5*sin(k*182.73))*(54-14*i);
   path(c,'M'+x+' '+(y+18)+' l'+(step*.70)+' '+(-h)+' l'+(step*.99)+' '+h+' v75h-'+(step*1.69)+'z',['#A575C9','#674592','#352C6B'][i]);
   path(c,'M'+(x+step*.70)+' '+(y+18-h)+' l'+(step*.99)+' '+h+'h-'+(step*.5)+'z',['#8152B8','#513575','#292459'][i])
  }
 }
 box(c,0,532,432,236,0,lin(c,0,522,0,768,'#211F4E','#101536','#0D1233'));
}
function machine(x,y,k,boost,shock){
 c.save();c.translate(x,y);c.rotate(-.05-boost*.095+.04*shock);c.scale(k,k);
 for(let j=0;j<5;j++){
  const u=(t*(1.1+boost)+j*.2)%1;
  wrap(c,1-u,()=>el(c,-82-(47+61*boost)*u,10+8*sin(j*9+u*4),3+2*sin(j*23),1.75,solar))
 }
 const reach=23+7*sin(t*35)+47*boost;
 path(c,'M-68 -1Q-91 3 '+(-82-reach)+' 10Q-96 19 -67 22Z','#FA693D');
 path(c,'M-73 3Q-96 7 '+(-74-reach*.77)+' 10Q-89 15 -73 17Z','#FFF28A');
 path(c,'M-10 10L-70 39Q-79 42 -76 33L-64 11Z','#EF503F');
 box(c,-80,-3,25,26,5,'#313974');box(c,-77,-1,9,22,3,'#A4ACDB');
 path(c,'M-62 -6H58Q91 -6 109 7Q84 24 40 24H-61Q-70 10 -62 -6Z',lin(c,0,-6,0,24,'#FFF7D9','#F2E1DF','#AAA3CC'));
 path(c,'M62 -6Q92 -6 109 7Q95 16 62 22Q70 9 62 -6Z','#FF6046');
 box(c,-65,-6,15,30,4,'#F46A46');box(c,-49,-9,103,8,4,'#3A3179');
 for(let j=0;j<4;j++)el(c,-24+j*19,10,5.4,5.4,j<=r?'#F6903A':'#837CBA');
 c.restore()
}
function panel(ok,bad,d){
 const left=(hit<0?remain():max(0,7-(at-entry))),clock=!limit(),color=left<=3?coral:solar;
 box(c,20,97,392,150,21,'#080C2F77');
 box(c,20,92,392,150,21,'#151D4D','#585B9A',1.4);
 text('PREDICT THE NEXT WORD',39,/*WAS 119,11.3*/118,19/*NOW*/,mist,700,'left',/*WAS 256*/294/*NOW*/,'Inter',/*WAS 1.15*/.5/*NOW*/);
 el(c,370,131,27,27,'#090F37');
 arc(370,131,23.7,'#343967',4);
 if(clock)arc(370,131,23.7,color,4,max(.001,left/7));
 mid(clock?''+Math.ceil(left):'∞',370,131,clock?20:25,clock?color:mist);
 text(q().a,40,161,22.4,white,700,'left',275,'Fraunces',-.45);
 const size=22.4;
 text(q().b,40,200,size,white,700,'left',210,'Fraunces',-.45);
 c.save();c.font='700 '+size+'px Fraunces';c.letterSpacing='-0.45px';
 const blank=min(261,47+c.measureText(q().b).width);c.restore();
 const w=min(113,378-blank),word=ok&&d>.49;
 box(c,blank,181,w,40,10,word?'#183F4E':'#2E345C',word?mint:'#8C94D2',1.3);
 if(word)mid(q().words[hit],blank+w/2,201,19.2,mint,700,w-11);
 else for(let j=0;j<3;j++)el(c,blank+w/2-10+j*10,201,2.3,2.3,mist);
 mid('.',blank+w+7,201,22,white);
 return [blank+w/2,201]
}
function button(i,ok,bad,d){
 const x=cx[i]+(hit===i&&bad?sin(29*d)*5*(1-clamp(d/.61)):0),y=563+(hit===i?7*sin(PI*U(d,0,.22)):0);
 const selected=i===hit;
 const bg=selected?(ok?mint:coral):white;
 box(c,x-60,y+7,120,79,17,selected?(ok?'#20796F':'#A94C55'):'#7778A6');
 box(c,x-60,y,120,79,17,bg);
 mid(q().words[i],x,y+31,/*WAS 17.6,navy,700,108*/19,navy,700,110/*NOW*/);
 box(c,/*WAS x-15,y+49,30,19*/x-16,y+48,32,24/*NOW*/,7,selected?'#FFFFFF99':'#E6E6F8');
 mid(String(i+1),x,/*WAS y+58,11.8*/y+60,19/*NOW*/,'#35386B')
}
function draw(now,dt){
 t=now;
 let d=t-at,ok=hit===q().correct,bad=hit>=0&&!ok;
 if(hit<0&&!limit()){
  const secs=Math.ceil(remain());
  if(secs<=0){expired=true;api.sfx('tick')}
  else if(secs<=3&&lastTick!==secs){lastTick=secs;api.sfx('tick')}
 }
 if(ok&&!triggered&&d>.48){triggered=true;api.sfx('reward')}
 if(ok&&d>=(r===3?2.8:1.75)){
  if(r===3){
   if(!done){done=true;api.end({score,max:40,title:'Mission complete!',detail:'Context changes which words are likely.'})}
   return
  }
  r++;api.progress(r+1,4);entry=t;expired=penalty=false;lastTick=0;hit=-1;ok=false;d=0
 }
 if(bad&&d>.8){hit=-1;bad=false}
 const boost=ok?pulse(d,.25,.56,1.17,1.65):0,shock=bad?pulse(d,0,.15,.4,.74):0;
 dist+=(48+boost*926)*dt;
 sky(boost);
 const x=164+11*sin(t*1.8)+98*boost+9*shock*sin(d*29);
 const y=453+6*sin(t*3.21)-28*boost+16*shock;
 machine(x,y,1.19,boost,shock);
  c.save();c.translate(x,y);c.rotate(-.05-boost*.095+.04*shock);poseMerc(c,0,-9.7,156,{t,charge:boost*.7,turn:.3,look:-.4,cheer:ok?pulse(d,.42,.62,1.1,1.42):0,oops:shock,wait:!limit()&&remain()<2.5&&!ok?1:0});c.restore();
 const dest=panel(ok,bad,d);
 for(let i=0;i<3;i++)button(i,ok,bad,d);
 if(ok&&d<.5){
  let u=S(d,0,.5),x=mix(cx[hit],dest[0],u)+22*sin(u*PI),y=mix(590,dest[1],u);
  box(c,x-54,y-20,108,40,11,mint);mid(q().words[hit],x,y,18,navy)
 }
 let a='Which word fits best?',b='Pick a likely ending before time runs out.';
 if(limit()){a=penalty?'Try another word.':'No rush. Try this clue.';b=q().hint}
 if(ok){a=r===3?'Likely doesn’t mean certain.':'Boost!   +'+(limit()?5:10)+' XP';b=q().why}
 mid(a,216,689,21.5,ok?mint:limit()?solar:white,700,395,'Fraunces',-.35);
 /*WAS mid(b,216,723,15.3,mist,400,394)*/api.lines(b,216,729,19,mist,400,394)/*NOW*/
}
function hintText(){const a=q();return a.a+' '+a.b+/*HOST+*/' …'+/*+HOST*/'. Pick the likely next word.'+(limit()?' '+a.hint:'')}
return {draw,tap,controls,demo,hintText}
