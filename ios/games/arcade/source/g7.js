// Radio Merc. Three choices per route, with later scenes determined by earlier decisions.
const demo=[[4.85,177,614],[10.45,160,606],[16.15,224,696]];
const yes=api.round%2===0;
const graph={
 start:['Five minutes to air','Your cohost Kai is out. A producer','wants AI to imitate his voice.','Who will open the school show?',
   ['Ask Kai about an AI intro',yes?'ask':'decline',82],['Use my own voice','host',311]],
 ask:['Kai replies','“AI is fine for the live show.','Please keep it off the podcast.”','The recording also goes online.',
   ['Make a separate live intro','live',307],['Wait for Kai to record it','wait',205]],
 decline:['Kai replies','“Please don’t copy my voice.','I can send you a clip soon.”','The producer wants a quick answer.',
   ['Record the intro myself','backup',310],['Hold the show for his clip','wait',204]],
 host:['You take the mic','An AI tool can translate your intro','for Spanish-speaking listeners.','There’s no one here to check it.',
   ['Ask a bilingual editor for help','edit',82],['Post a checked translation later','later',205]],
 live:['Two intros ready','Kai’s AI intro is live only. Your own','recording is set for the podcast.','Will listeners know it’s AI?',
   ['Let it sound like Kai is here','mislead',82],['Say the intro is AI-generated','label',303]],
 wait:['Kai sends a real clip','You’re a minute late. Kai says,','“I might run for council.”','A producer wants to cut “might.”',
   ['Keep his exact wording','honest',311],['Edit it to “I run for council”','spin',82]],
 backup:['Your intro is ready','An AI summary calls Kai “sick.”','He only said he’d be away.','What goes into the show notes?',
   ['Just say that Kai is away','private',80],['Use the AI summary','rumor',206]],
 edit:['An editor calls back','The AI translated “next Friday” as','“today.” The editor flags it.','What do you broadcast?',
   ['Run the draft to save time','date',309],['Have the editor fix it first','fix',209]],
 later:['You go live in English','A listener asks for Spanish now.','The editor will be here at noon.','What do you tell them?',
   ['Promise a checked version at noon','access',83],['Post the AI draft as final','unverified',311]]
};
const endings={
 label:[30,'Clear credits','Kai’s choice is respected.','Listeners know who spoke.','AI intro labeled. Podcast kept separate.'],
 mislead:[15,'Mixed signals','Listeners think Kai was there.','You owe them a correction.','Consent alone did not inform listeners.'],
 honest:[30,'Worth the wait','You started late, but Kai’s words','still mean what he intended.','A late start kept Kai’s message intact.'],
 spin:[10,'Meaning changed','Now it sounds like Kai decided.','He only said he might.','The edit changed what Kai meant.'],
 private:[30,'Kai stays in control','The show goes on. You share only','what Kai actually told you.','You respected the limits Kai set.'],
 rumor:[10,'A rumor spreads','Friends are asking if Kai is ill.','The AI made that detail up.','An unverified detail went public.'],
 date:[10,'Wrong date on air','Listeners showed up a week early.','The draft needed that fix.','A known error went live.'],
 fix:[30,'Two languages live','The editor catches the date.','Both groups hear the right day.','You reached more people accurately.'],
 access:[30,'Clear timing','Listeners wait a bit longer.','The checked version arrives at noon.','You shared the delay and kept your word.'],
 unverified:[10,'A confusing update','A listener spots a wrong date.','The draft went out unchecked.','The translation needed a review.']
};
let node='start',step=1,clock=0,moved=-5,from=202,to=202,done=false,side=1;
const {mid,text}=api, pink='#FFA7CA',sky='#82EEED',cream='#FFF8E8',navy='#171836';
api.progress(1,3);
function pos(){return mix(from,to,S(clock,moved,moved+.59))}
function controls(){
 if(endings[node]||clock-moved<.64)return [];
 return [0,1].map(i=>({x:25,y:580+83*i,w:382,h:64,label:graph[node][4+i][0]}))
}
function tap(x,y){
 let index=controls().findIndex(p=>x>=p.x&&x<=p.x+p.w&&y>=p.y&&y<=p.y+p.h);
 if(index<0)return false;
 let choice=graph[node][4+index];from=pos();to=choice[2];side=to>from?1:-1;moved=clock;node=choice[1];
 if(!endings[node]){api.progress(++step,3);api.sfx('flutter')}else{api.sfx(endings[node][0]===30?'reward':'tick')}
 return true
}
function roomBase(g){
 box(g,0,0,432,768,0,lin(g,0,0,0,550,'#211940','#301A49','#211C43'));
 // Ribbed acoustic panels.
 for(let i=0;i<17;i++){let x=i*28-5;box(g,x,57,16,307,4,'#472C5E');box(g,x,64,4,307,2,'#603D6F')}
 box(g,30,98,372,250,21,'#160F33','#895597',3);
 box(g,39,107,354,231,15,lin(g,0,107,0,319,'#433D98','#B964A9','#FF9484','#F5BF8A'));
 g.save();g.beginPath();g.roundRect(39,107,354,231,15);g.clip();
 // A city backed by a striped dusk sun.
 el(g,293,208,43,43,'#FFE1A6');for(let i=0;i<5;i++)box(g,249,212+i*7,88,1+i*.6,1,'#FF9881');
 for(let i=0;i<25;i++){
  let x=i*17,y=217+17*cos(i*7)+19*sin(i*4.4);
  box(g,x,y,21,155,0,'#9D558C');box(g,x+5,y-5,10,8,1,'#9D558C')
 }
 for(let i=0;i<18;i++){
  let x=i*26,y=236+38*sin(i*5.12)+25*cos(i*4.2);
  let type=i%2?'#543777':'#62376F';
  box(g,x,y,28,160,0,type);box(g,x+4,y-7,19,8,1,type);
  if(i%3===0){line(g,x+16,y,x+16,y-30,2,type);el(g,x+16,y-29,2,2,'#FFDED0')}
  for(let k=0;k<16;k++)if((k*i+3)%5)box(g,x+4+5*(k%4),y+7+12*Math.floor(k/4),2.3,5,1,(i+k)%2?'#F1B995':'#E58E9E');
 }
 // Antenna on the neighboring roof.
 path(g,'M116 281L136 146L155 281Z',null,'#33295E',3);
 line(g,136,148,136,128,2,'#392554');line(g,129,187,143,187,3,'#392554');
 for(let j=0;j<4;j++){let y=201+j*18;line(g,123,y,149,y+16,2,'#392554');line(g,123,y+16,149,y,2,'#392554')}
 path(g,'M32 291L69 291L69 270H110V294H179V258H206V245H218V298H288V278H344V242H401V374H32Z','#312953');
 for(let x of [52,180,297])path(g,'M'+x+' 107 h33l-77 228h-33Z','#FFF5EF14');
 g.restore();
 for(let x of [166,266])box(g,x,104,7,223,2,'#211837');
 // Wall-mounted speakers.
 for(let x of [35,397]){
  box(g,x-28,200,56,135,10,'#262345','#9F5E94',2);box(g,x-24,204,48,127,6,'#15142F');
  for(let [cy,r]of [[229,15],[272,20],[313,11]]){
   el(g,x,cy,r,r,'#9C64A4');el(g,x,cy,r-2,r-2,rg(g,x,cy,r,'#322D66','#1D1C3D','#493468'));el(g,x,cy,r*.38,r*.38,'#161832')
  }
 }
 box(g,0,392,432,91,0,lin(g,0,391,0,487,'#241E48','#584173','#382B55'));
 for(let i=-4;i<=4;i++)line(g,215+i*42,394,215+i*64,468,1.6,'#2D2148');
 box(g,0,315,432,82,0,lin(g,0,315,0,405,'#34294C','#21172D'));box(g,0,313,432,5,1,'#BF729A');
 box(g,0,349,432,5,1,'#4C385D');
 for(let x of [11,144,275]){box(g,x,360,125,29,5,'#181831');for(let j=0;j<9;j++){el(g,x+11+j*13,375,4,4,'#42385E');el(g,x+11+j*13,372,1.4,1.4,'#FFBC9B')}}
 // Mixing boards angle in toward Merc.
 for(let s of [1,-1]){
  g.save();if(s===-1){g.translate(432,0);g.scale(-1,1)}
  path(g,'M-15 334H44L62 396V443H-14Z','#181932');
  path(g,'M-10 333H44L62 395H-10Z','#514570','#AB7299',1.3);
  for(let j=0;j<4;j++){
    let x=j*10+5;line(g,x,341,x+6,375,2,'#201E42');
    let d=(j*41)%26;
    box(g,x-2+d*.15,341+d,8,5,1.25,'#D1CAEF');box(g,x+5,381,8,6,2,j%2?pink:sky)
  }
  g.restore()
 }
 box(g,0,474,432,294,0,lin(g,0,474,0,768,'#282348','#181632'))
}
let room;
function stage(t,won,d,finish){
 if(!room){room=api.canvas(1080,1920);const dest=room.getContext('2d');dest.scale(2.5,2.5);roomBase(dest)}
 c.drawImage(room,0,0,432,768);
 let on=finish||step===3,signal=on?pink:sky;
 el(c,136,128,3,3,sin(t*4)>.35?'#FFF6BB':'#EE6482');
 // Suspension sign.
 for(let x of [161,271])line(c,x,74,x,96,2,'#181329');
 box(c,132,93,168,50,11,'#131630',signal,1.4);
 box(c,137,98,158,40,8,on?'#582844':'#1D3451');el(c,157,118,5.5,5.5,signal);
 mid(on?'ON AIR':'STUDIO 7',225,118,19,signal,700,119,'Inter',2);
 // Sound meter.
 for(let j=0;j<68;j++){
  let h=3+17*(.5+.5*sin(t*9+j)*cos(t*3+j*2.6));
  box(c,j*6.5+1,345-h,3.8,h,1.8,j%5===2?'#FFD3A7':signal)
 }
 let x=pos(),run=sin(Math.PI*U(d,0,.59)),jump=sin(Math.PI*U(d,.57,1.18))*(finish&&won?24:0);
 let stand=mix(272,to<160?142:to<248?268:248,S(t,moved,moved+.65));
 // Boom arm and microphone stay beside the host.
 stand=to<160?142:to<248?268:248;
 let before=from<160?142:from<248?268:248;
 stand=mix(before,stand,S(t,moved,moved+.64));
 c.save();c.translate(stand,436);
 box(c,-3,-94,6,96,3,'#302748');el(c,0,1,22,5,'#17162F');
 box(c,-1,-96,2,96,1,'#BA94CC');
 path(c,'M-17 -109V-94Q0 -73 17 -94V-109',null,'#E8A861',4);
 box(c,-12,-126,24,36,11,'#373056','#FFE0AE',2);
 for(let i=0;i<5;i++)line(c,-8,-117+i*4,8,-117+i*4,1.4,'#D1B0CF');box(c,-10,-100,20,4,2,signal);c.restore();
 shadow(c,x,444,67,10,.85,'16102d');
 c.save();c.translate(x,444);if(side<0&&run>.05)c.scale(-1,1);
 poseMerc(c,0,-jump-2*run,189,{t,phase:d*20,run,turn:to>270?-.8:.5,look:-.1,wait:finish&&!won?.95:0,cheer:won&&d>.59?1:0,wave:!finish&&step>1?.96*sin(Math.PI*U(d,.55,1.22)):0,land:.45*sin(Math.PI*U(d,.52,.82))});
 c.restore()
}
function draw(t,dt){
 clock=t;c.save();c.lineCap='round';c.lineJoin='round';
 const scene=graph[node],res=endings[node],won=res&&res[0]===30,d=t-moved;
 stage(t,won,d,!!res);
 box(c,0,466,432,310,0,lin(c,0,466,0,768,'#271E46','#18152F'));
 box(c,17,451,398,23,11,'#271E46');
 c.save();c.translate(0,14*(1-S(d,0,.36)));
 if(!res){
  mid(scene[0],216,/*WAS 482*/480/*NOW*/,24,cream,700,380,'Fraunces',-.6);
  mid(scene[1],216,/*WAS 518,17*/511,19/*NOW*/,cream,500,380);mid(scene[2],216,/*WAS 541,17*/533,19/*NOW*/,cream,500,380);
  mid(scene[3],216,/*WAS 564,15.7*/558,19/*NOW*/,pink,700,385);
  for(let i=0;i<2;i++){
   let y=580+83*i,accent=i?pink:sky;
   box(c,25,y+4,382,64,17,'#0F112D');box(c,25,y,382,64,17,lin(c,25,y,25,y+64,i?'#4D2D53':'#22395A',i?'#412448':'#233153'),accent,1.8);
   box(c,41,y+16,33,32,10,accent);mid(i?'B':'A',57.5,y+32,/*WAS 16*/19/*NOW*/,navy);/*WAS text(scene[i+4][0],88,y+32,16.8,cream,700,'left',300)*/api.lines(scene[i+4][0],88,y+32,19,cream,700,308,'left')/*NOW*/
  }
 }else{
  mid('BROADCAST COMPLETE',216,516,/*WAS 12*/19/*NOW*/,sky,700,389,'Inter',1.8);
  mid(res[1],216,565,30,won?cream:pink,700,380,'Fraunces',-.65);
  mid(res[2],216,616,19.6,cream,500,377);mid(res[3],216,644,19.6,cream,500,377);
  for(let j=0;j<26;j++){let h=4+18*(.54+.4*sin(j*.68+t*7));box(c,115+j*8,700-h*.5,4,h,2,j%2?sky:pink)}
 }
 c.restore();c.restore();
 if(res&&!done&&d>2.65){done=true;api.end({score:res[0],max:30,title:res[1],detail:res[4]})}
}
function hintText(){const a=endings[node]||graph[node];return endings[node]?a.slice(1,4).join(' '):a.slice(0,4).join(' ')}
return {draw,tap,controls,demo,hintText}
