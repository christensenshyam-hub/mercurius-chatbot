// Background playback for the supplied recordings. Keep only the current decoded theme.
function soundtrack(){
 let id=0,ctx=null,buffer=null,voice=null,level=null,started=0,offset=0,active=false,rev=0;
 function stop(immediate,fade=.035){
  if(!voice)return;
  let old=voice,vol=level,now=ctx.currentTime;
  offset=(Math.max(0,now-started)+offset)%buffer.duration;
  voice=level=null;
  try{
   vol.gain.cancelScheduledValues(now);
   vol.gain.setValueAtTime(immediate?0:vol.gain.value,now);
   vol.gain.linearRampToValueAtTime(0,now+fade);
   old.stop(now+(immediate?0:fade+.005));
  }catch(_){try{old.stop()}catch(_){}}
 }
 function begin(){
  if(!active||!buffer||voice||!ctx||!id)return;
  const src=ctx.createBufferSource(),gain=ctx.createGain(),now=ctx.currentTime;
  src.buffer=buffer;src.loop=true;
  gain.gain.setValueAtTime(0,now);gain.gain.linearRampToValueAtTime(.35,now+.14);
  src.connect(gain);gain.connect(ctx.destination);
  src.onended=()=>{src.disconnect();gain.disconnect()};
  src.start(now,offset);voice=src;level=gain;started=now
 }
 function sync(ac,num,enabled,finished){
  if(!ac)return;
  try{
   ctx=ac;active=enabled&&num>0&&!finished;
   if(id!==num){
    stop(false);buffer=null;offset=0;id=num;rev++;
    if(!id)return;
    const mine=rev;
    const bytes=Uint8Array.from(atob(themeFiles[num-1]),ch=>ch.charCodeAt(0));
    ctx.decodeAudioData(bytes.buffer,b=>{
      if(rev!==mine)return;
      buffer=b;
      try{begin()}catch(_){}
    },()=>{})
   }
   if(active)begin();else if(finished&&enabled)stop(false,.48);else stop(true)
  }catch(_){}
 }
 return {sync,reset(){active=false;stop(false);offset=0},freeze(){active=false;stop(true)}}
}
