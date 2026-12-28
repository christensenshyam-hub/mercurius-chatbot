const buttons=document.getElementById('controls'),live=document.getElementById('live'),can=document.getElementById('screen');
const high=Math.max(1.5,Math.min(2.5,window.devicePixelRatio||1.5));
can.width=Math.round(432*high);can.height=Math.round(768*high);
const c=can.getContext('2d',{alpha:false});c.scale(can.width/432,can.height/768);
/*HOST+*/
if(document.fonts){
// A stage wider than a phone's (iPad) gets as many pixels as a phone's 3x one.
{const long=Math.max(screen.width,screen.height),short=Math.min(screen.width,screen.height),
 sharp=Math.min(2.5,Math.min(short,long*.5625)*(window.devicePixelRatio||1)/432);
 if(sharp>high){can.width=Math.round(432*sharp);can.height=Math.round(768*sharp);c.scale(can.width/432,can.height/768)}}
// Every face up front, so no line first shows in the system font.
for(const f of ['700 16px Inter','400 16px Inter','700 16px Fraunces'])document.fonts.load(f).catch(()=>{});
// WebKit without canvas letterSpacing ignores the property, so its text came
// out wider or tighter than the approved art. Same layout, glyph by glyph.
if(!('letterSpacing' in CanvasRenderingContext2D.prototype)){
 const proto=CanvasRenderingContext2D.prototype,{measureText:measure,fillText:fill,save,restore}=proto,known=new Map(),kept=new WeakMap();
 const layout=(ctx,text)=>{
  const gap=parseFloat(ctx.letterSpacing)||0,key=ctx.font+'|'+gap+'|'+text;let l=known.get(key);if(l)return l;
  const glyphs=Array.from(text),at=[];let run='';
  for(const g of glyphs){run+=g;at.push(measure.call(ctx,run).width-measure.call(ctx,g).width+gap*at.length)}
  l={glyphs,at,width:measure.call(ctx,text).width+gap*glyphs.length};
  // Not while a font is still loading: those are another font's widths.
  if(document.fonts.status==='loaded'){if(known.size>600)known.clear();known.set(key,l)}
  return l
 };
 document.fonts.addEventListener('loadingdone',()=>known.clear());
 proto.letterSpacing='0px';
 // Part of what save() keeps, as the real property is.
 proto.save=function(){if(!kept.has(this))kept.set(this,[]);kept.get(this).push(this.letterSpacing);return save.call(this)};
 proto.restore=function(){const k=kept.get(this);if(k&&k.length)this.letterSpacing=k.pop();return restore.call(this)};
 proto.measureText=function(text){return parseFloat(this.letterSpacing)?{width:layout(this,String(text)).width}:measure.call(this,text)};
 proto.fillText=function(text,x,y){
  if(!parseFloat(this.letterSpacing))return fill.call(this,text,x,y);
  const l=layout(this,String(text)),align=this.textAlign,x0=x-(align==='center'?l.width/2:align==='right'?l.width:0);
  this.textAlign='left';l.glyphs.forEach((g,i)=>fill.call(this,g,x0+l.at[i],y));this.textAlign=align
 }
}
}
/*+HOST*/
let ac=null,buffers={},loaded=false,playing=new Set(),last=0,signature='',spoken='',pausePaint=false;
function enableAudio(){
 const Engine=window.AudioContext||window.webkitAudioContext;
 try{
  if(!ac&&Engine)ac=new Engine();
  if(!ac)return;
  if(ac.state==='suspended')ac.resume().catch(()=>{});/*HOST+*/if(ac.state==='interrupted')ac.resume().catch(()=>{});/*+HOST*/
  if(!loaded){
   loaded=true;
   for(const [key,data] of Object.entries(soundFiles)){
    const bytes=Uint8Array.from(atob(data),ch=>ch.charCodeAt(0));
    ac.decodeAudioData(bytes.buffer,b=>{buffers[key]=b},()=>{})
   }
  }
 }catch(_){}
}
function sound(key){
 if(!ac||!buffers[key])return;
 try{let s=ac.createBufferSource(),amp=ac.createGain();s.buffer=buffers[key];amp.gain.value=key==='land'?.6:key==='flutter'?1.45:key==='tap'?.72:.96;s.connect(amp);amp.connect(ac.destination);s.onended=()=>{playing.delete(s);s.disconnect();amp.disconnect()};playing.add(s);s.start()}catch(_){}
}
function stopSounds(){playing.forEach(s=>{try{s.stop()}catch(_){}});playing.clear()}
const bg=soundtrack();
function send(type,data){if(type==='open')bg.reset();if(type==='pause')bg.freeze();if(type==='pause'||type==='open')stopSounds();window.dispatchEvent(new CustomEvent('mercurius-arcade',{detail:{type,...data}}))}
const host=arcadeController(c,send,sound);
/*HOST+*/
// The student's sound choices: set by the app before the page runs, and told
// to it when they change.
{const start=window.arcadeStart||{};if(start.muted===true)host.key('m');if(start.music===false)host.key('b')}
let toldSound=host.read().muted+'|'+host.read().music;
/*+HOST*/
function sync(){
 const list=host.actions(),s=host.read(),say=host.speech(),id=[s.num,s.held,s.muted,s.music,s.step,!!s.result,...list.map(b=>b.id+'-'+b.label+'-'+b.x+'-'+b.y)].join('|');
 bg.sync(ac,s.num,s.music&&!s.muted&&!s.held&&!document.hidden,s.finished);
 if(s.muted&&playing.size)stopSounds();
/*HOST+*/
 if(toldSound!==s.muted+'|'+s.music){toldSound=s.muted+'|'+s.music;window.dispatchEvent(new CustomEvent('mercurius-arcade',{detail:{type:'sound',muted:s.muted,music:s.music}}))}
/*+HOST*/
 if(say!==spoken){live.textContent=spoken=say}
 if(id===signature)return;signature=id;
 const old=document.activeElement,byKey=buttons.contains(old)&&old.matches(':focus-visible');
 buttons.replaceChildren();
 for(const b of list){
  const el=document.createElement('button');el.type='button';el.setAttribute('aria-label',b.label);
  el.style.cssText='left:'+b.x/432*100+'%;top:'+b.y/768*100+'%;width:'+b.w/432*100+'%;height:'+b.h/768*100+'%';
  el.onclick=e=>{
   enableAudio();
   if(e.detail&&e.clientX){
    const r=can.getBoundingClientRect(),x=(e.clientX-r.left)*432/r.width,y=(e.clientY-r.top)*768/r.height;
    host.activate(b,clamp(x,b.x+1,b.x+b.w-1),clamp(y,b.y+1,b.y+b.h-1))
   }else host.activate(b);
   sync();pausePaint=false
  };
  buttons.append(el)
 }
 if(byKey)buttons.firstElementChild?.focus({preventScroll:true});
}
function animate(ms){
 const dt=last?clamp((ms-last)/1000,0,.12):0;last=ms;
 if(!document.hidden){
  if(!host.read().held||!pausePaint){host.frame(dt);sync();pausePaint=host.read().held}
 }
 requestAnimationFrame(animate)
}
function freeze(){last=0;bg.freeze();host.pause(true);stopSounds();sync();pausePaint=false}
document.addEventListener('visibilitychange',()=>{if(document.hidden)freeze();last=0});
window.addEventListener('pagehide',freeze);
document.addEventListener('keydown',e=>{
 if(e.repeat||e.altKey||e.ctrlKey||e.metaKey)return;
 const k=e.key.toLowerCase();
 if(document.activeElement?.tagName==='BUTTON'&&(k==='enter'||k===' '))return;
 if(!['escape','p','m','b','arrowleft','arrowright','arrowup','arrowdown','w','a','s','d','enter',' ','1','2','3','4','5','6','7','8'].includes(k))return;
 e.preventDefault();enableAudio();host.key(k);sync();pausePaint=false
});
const openGame=slug=>{const n=slugs.indexOf(slug);if(n<0)return false;host.launch(n);sync();last=0;pausePaint=false;return true};
window.MercuriusArcade=Object.freeze({open:openGame,pause:freeze,home:()=>openGame('arcade')});
if(!openGame(location.hash.slice(1)))openGame('arcade');
requestAnimationFrame(animate);
