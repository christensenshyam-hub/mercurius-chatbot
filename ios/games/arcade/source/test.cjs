'use strict';
// Exercise the compiled arcade itself, including its HTML controls, with a deterministic clock.
// Pure Node by default. Set ARCADE_DRAW=1 to also paint using @napi-rs/canvas if installed.
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path'),assert=require('node:assert/strict');
const html=fs.readFileSync(process.argv[2]||path.join(__dirname,'../runtime/Mercurius-Arcade.html'),'utf8');
const source=html.split('<script>')[1].split('</script>')[0];
const real=process.env.ARCADE_DRAW?require('@napi-rs/canvas'):null;
if(real){
 fs.mkdirSync('frames',{recursive:true});
 for(const f of ['inter/Inter_700Bold.ttf','inter/Inter_400Regular.ttf','fraunces/Fraunces_700Bold.ttf'])real.GlobalFonts.registerFromPath(path.join(__dirname,'fonts',f));
}
function dummyCanvas(){
 const noop=()=>{};
 let gfx=new Proxy({measureText:s=>({width:s.length*9}),createLinearGradient:()=>({addColorStop:noop}),createRadialGradient:()=>({addColorStop:noop})},{get:(o,k)=>o[k]||noop});
 return {getContext:()=>gfx}
}
const events={},messages=[],newCanvas=()=>real?real.createCanvas(432,768):dummyCanvas(),can=newCanvas(),live={};
let list=[],ms=10,keyCount=0;
const ctrls={append:b=>list.push(b),replaceChildren:()=>list=[],contains:()=>false};
const document={activeElement:null,hidden:false,addEventListener:(name,cb)=>events[name]=cb,
 createElement:n=>n==='canvas'?newCanvas():{style:{},setAttribute(k,v){this[k]=v},focus:()=>{}},
 getElementById:n=>n==='screen'?can:n==='controls'?ctrls:live};
// Simulate Web Audio routing, with delayed music decode callbacks to exercise
// rapid game changes. The real waveform and speaker output need separate checks.
const themes=[],queued=[],inPlay=new Set(),heard=[];
for(let i=1;i<=8;i++)themes.push(fs.readFileSync(path.join(__dirname,'music/0'+i+'.mp3')));
class MockAudio {
 get currentTime(){return ms/1000}
 decodeAudioData(arr,ok){
  const bytes=Buffer.from(arr);
  if(bytes.toString('ascii',0,4)==='RIFF')ok({duration:.25});
  else queued.push(()=>ok({duration:28,id:themes.findIndex(v=>v.equals(bytes))+1}));
 }
 createGain(){return {gain:{value:0,cancelScheduledValues(){},setValueAtTime(v){this.value=v},linearRampToValueAtTime(v){this.value=v}},connect(){},disconnect(){}}}
 createBufferSource(){
  return {connect(){},disconnect(){},start(at,offset){
    if(this.loop){inPlay.add(this);heard.push([this.buffer.id,offset])}else this.onended()
   },stop(){inPlay.delete(this);this.onended()}}
 }
}
const resolveAudio=()=>{while(queued.length)queued.shift()()};
const window={AudioContext:MockAudio,devicePixelRatio:1.5,addEventListener:(n,cb)=>events[n]=cb,dispatchEvent:e=>messages.push(e.detail)};
const testEnv={document,window,atob:s=>Buffer.from(s,"base64").toString("binary"),Path2D:real?real.Path2D:class{},location:{hash:''},requestAnimationFrame:cb=>events.draw=cb,
 CustomEvent:class { constructor(name,p){this.detail=p.detail} },console};
const code=source.replace("const openGame=slug=>","window._test=host;const openGame=slug=>");
vm.runInNewContext(code,testEnv);
const h=window._test,api=window.MercuriusArcade;
const frame=(s=.1)=>{ms+=s*1000;events.draw(ms);if(real)can.data()};
const advance=(s)=>{while(s>.0001){let d=Math.min(.1,s);frame(d);s-=d}};
const click=i=>{assert.ok(list[i],'No button '+i+' '+live.textContent);list[i].onclick({detail:0});};
const key=k=>{events.keydown({key:k,preventDefault(){}});keyCount++};
const cap=tag=>{if(real)fs.writeFileSync('frames/test-'+tag+'.png',can.toBuffer('image/png'))};
const completions=()=>messages.filter(m=>m.type==='complete');
const scores=[0,40,40,40,40,40,30,30,30];
frame();cap('home');assert.equal(list.length,10);click(9);assert.equal(h.read().music,false);key('b');assert.equal(h.read().music,true);
assert.equal(api.open('bad-id'),false);
key('m');assert.ok(h.read().muted);key('m');
for(let n=1;n<=8;n++){
 assert.equal(h.read().num,0);click(n-1);assert.equal(h.read().num,n);
 resolveAudio();assert.equal(inPlay.size,1);assert.equal(heard.at(-1)[0],n);
 const plan=h.plan();let i=0,seen=false;
 frame(.03);
 api.pause();assert.equal(inPlay.size,0);frame();let past=h.read().time;advance(.4);assert.equal(h.read().time,past);
 if(n===2){click(3);frame();cap('music');assert.ok(!h.read().music);click(3);assert.ok(h.read().music);click(4);assert.ok(h.read().muted);click(4)}
 click(0);assert(!h.read().held);assert.equal(inPlay.size,1);assert.ok(heard.at(-1)[1]>0);frame(.03);
 if(n===5){key('b');assert.equal(inPlay.size,0);key('b');assert.equal(inPlay.size,1);key('m');assert.equal(inPlay.size,0);key('m');assert.equal(inPlay.size,1)}
 for(let f=0;f<420;f++){
  let t=h.read().time;
  if(i<plan.length&&t+.00001>=plan[i][0]){
   const [,x,y]=plan[i++],match=h.actions().findIndex(b=>x>=b.x&&x<b.x+b.w&&y>=b.y&&y<b.y+b.h);
   assert.ok(match>=0,'no matching action at '+[n,x,y,t,live.textContent]);
   click(match)
  }
  frame();
  if(!seen&&h.read().time>1.18){cap(n);seen=true}
  if(completions().length===n)break
 }
 const r=completions().at(-1);assert.equal(completions().length,n,'finish count for '+n);
 assert.equal(inPlay.size,0);assert.equal(r.score,scores[n]);assert.equal(i,plan.length);
 advance(.25);cap('win'+n);assert.equal(completions().length,n);
 console.log(r.game+' '+r.score+'/'+r.max+' · '+i+' inputs');
 if(n===1)click(2);else click(1);
 frame();
}
assert.equal(Object.keys(h.read().records).length,8);cap('records');
api.open('catch-merc');click(0);advance(11.9);assert.ok(live.textContent.includes('Does it say why'));api.home();
api.open('token-rush');advance(8);assert.equal(h.read().step,1);key('p');assert.ok(h.read().held);click(2);assert.equal(h.read().num,0);
key('8');advance(36);assert.equal(h.read().result.score,0);assert.equal(completions().length,9);click(0);assert.equal(h.read().num,8);
document.hidden=true;events.visibilitychange();assert(h.read().held);document.hidden=false;events.visibilitychange();assert(h.read().held);
api.home();assert.equal(completions().length,9);
api.open('privacy-patrol');api.open('bias-buster');api.open('prompt-builder');resolveAudio();
assert.equal(inPlay.size,1);assert.equal(heard.at(-1)[0],2);
api.home();assert.equal(inPlay.size,0);
console.log('PASS: all eight bundled themes, resume position, music toggle, global mute and delayed decoding.');
console.log('PASS: all eight runs, navigation, pause/resume, timeout, replay, pause on hide, and completion events.');
