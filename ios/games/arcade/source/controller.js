// Standalone host: one loop and one active scene. XP stays in memory.
const slugs=['arcade','catch-merc','prompt-builder','bias-buster','token-rush','privacy-patrol','fact-detective','ethics-adventure','battle-merc'];
function arcadeController(c,send,play){
 let game=null,num=0,time=0,after=0,nrun=0,held=false,muted=false,music=true,api=design(c),press=null,records={},tries=Array(9).fill(0),actionTime=-1;
 const session=Date.now().toString(36)+'-'+Math.random().toString(36).slice(2,10);
 function tone(name){if(!muted)play(name)}
 function record(r){
  const count=(records[num]?.count||0)+1,points=Math.max(r.score,records[num]?.score||0);
  records[num]={count,score:points};
  const result={game:slugs[num],run:session+'-'+(++nrun),score:r.score,max:r.max,title:r.title};
  if(num===1){result.mode=r.mode;result.firstTry=r.perfect}
  send('complete',result)
 }
 function launch(k,reset=false){
  if(!Number.isInteger(k)||k<0||k>8)return false;
  time=after=0;press=null;held=false;num=k;actionTime=-1;
  if(reset&&k)tries[k]=max(0,tries[k]-1);
  api=design(c,tries[k]);api.home=()=>launch(0);api.pause=()=>pause(true);
  api.sfx=tone;api.record=record;api.isQuiet=()=>muted;api.mute=mute;
  game=k?factories[k](c,api):null;if(k)tries[k]++;
  send('open',{game:slugs[k]});
  frame(0);return true
 }
 function toggleMusic(){music=!music}
 function mute(){muted=!muted;if(!muted)tone('tap')}
 function pause(value){
   if(!num||api.state.final)return;
   held=!!value;press=null;send(held?'pause':'resume',{game:slugs[num]});
 }
 function frame(dt){
  if(!held)time+=dt;
  c.save();c.lineJoin='round';c.lineCap='round';
  if(!game){hub(c,api,muted,time,records,music)}
  else if(api.state.final){award(c,api,num,api.state.final,time-after)}
  else if(!held){
   c.save();game.draw(time,dt);c.restore();
   if(num!==1)toolbar(c,api,num,muted);
   if(api.state.final){
    after=time;record(api.state.final);tone('reward');award(c,api,num,api.state.final,0)
   }
  }
  if(held){box(c,0,0,432,768,0,'#111635');pausedPage(c,api,num,music,muted)}
  if(press&&!held)touchFeedback(c,press.x,press.y,(time-press.at)/.37);
  c.restore()
 }
 const rect=(label,x,y,w,h,id,run)=>({x,y,w,h,label,id,run});
 function actions(){
  if(!num)return library.slice(1).map((a,i)=>rect(a[0]+' — '+a[1],16+205*(i%2),203+125*floorNum(i/2),195,113,'game'+(i+1),()=>launch(i+1))).concat(rect(muted?'Unmute all':'Mute all',376,19,54,56,'sound',mute),rect(music?'Turn music off':'Turn music on',260,698,156,65,'music',toggleMusic));
  if(held)return [
   rect('Resume',42,339,348,66,'resume',()=>pause(false)),
   rect('Restart run',42,414,348,64,'restart',()=>launch(num,true)),
   rect('Back to arcade',42,490,348,68,'home',()=>launch(0)),
   rect(music?'Turn music off':'Turn music on',41,568,165,58,'music',toggleMusic),
   rect(muted?'Unmute all':'Mute all',224,568,165,58,'sound',mute)];
  if(api.state.final)return [
   rect('Play again',42,587,348,67,'again',()=>launch(num)),
   rect('Back to arcade',42,663,348,65,'home',()=>launch(0))];
  const list=game.controls().map((ctrl,i)=>({...ctrl,id:'choice'+i,run:(x,y)=>game.tap(x,y)}));
  if(num!==1)list.push(rect('Pause',6,5,62,65,'pause',()=>pause(true)),rect(muted?'Sound on':'Mute sound',362,5,66,65,'sound',mute));
  return list
 }
 function floorNum(v){return Math.floor(v)}
 function activate(b,x=b.x+b.w/2,y=b.y+b.h/2){
   if(!b)return;
   let was=num,wasHeld=held;
   if(num&&b.id.startsWith('choice')&&time-actionTime<.095)return;
   if(b.id!=='sound'&&(num!==1||held||api.state.final))tone('tap');
   b.run(x,y);
   if(was===num&&!held&&!wasHeld){press={x,y,at:time};actionTime=time}
 }
 function at(x,y){const a=actions().find(b=>x>=b.x&&y>=b.y&&x<=b.x+b.w&&y<=b.y+b.h);if(a)activate(a,x,y)}
 function key(k){
  if(k==='b'){toggleMusic();return}
  if(k==='m'){mute();return}
  if(k==='escape'||k==='p'){if(api.state.final)launch(0);else if(num)pause(!held);return}
  let list=actions(),ix='12345678'.indexOf(k);if(k.length!==1)ix=-1;
  if(!game){if(ix>=0)activate(list[ix]);return}
  if(held||api.state.final){if(k===' '||k==='enter')ix=0;if(ix>=0&&ix<list.length)activate(list[ix]);return}
  if(['arrowup','w','arrowleft','a'].includes(k))ix=0;
  if(['arrowdown','s','arrowright','d'].includes(k))ix=1;
  if(num===4&&k==='arrowright')ix=2;
  if(num===1&&(k===' '||k==='enter')&&(list[0]?.label==='10-second sprint'||list[0]?.label==='Play again'))ix=0;
  if(ix>=0&&list[ix]?.id.startsWith('choice')&&list[ix].label!=='Pause')activate(list[ix])
 }
 function speech(){
  if(!game)return 'Mercurius Arcade. Pick a game.';
  if(held)return 'Paused. Select Resume, Restart run or Back to arcade.';
  const r=api.state.final;
  if(r)return r.title+' '+r.detail+' '+r.score+' of '+r.max+' XP.';
  return library[num][0]+'. '+(game.hintText?.()||'')
 }
 return {frame,launch,at,actions,activate,key,pause,speech,read:()=>({num,time,held,muted,music,records,round:api.round,result:api.state.final,finished:!!api.state.final||!!game?.finished?.(),step:api.state.step}),plan:()=>game?.demo}
}
