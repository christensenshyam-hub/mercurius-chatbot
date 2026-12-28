// The approved Catch Merc renderer + rules above run unchanged. This adapter
// adds a route to the arcade and lets the common host control sound and pause.
const doSound=key=>api.sfx(key);
let lastFinished=-1;
function arcadeDraw(now,delta){
 quiet=api.isQuiet();
 // Maintain the original gameplay clock when the launcher freezes.
 if(!paused)update(t+delta);
 paint();
 if(st==='finish' && lastFinished!==course){
  lastFinished=course;
  api.record({score,max:mode==='sprint'?45:30,title:'Course complete',detail:perfect+' of 3 caught before the clue',mode,perfect});
 }
 if(st==='menu'||st==='finish'){
  box(c,21,32,44,42,16,'#14234BBA');
  path(c,'M46 44 L37 53 L46 62 M38 53 H52',null,cream,2.4)
 }
}
function arcadeTap(x,y){
 if((st==='menu'||st==='finish')&&x<79&&y<89){api.home();return}
 if(st==='menu'&&x>354&&y<80){api.mute();quiet=api.isQuiet();return}
 if(!paused&&st!=='finish'&&st!=='menu'&&x<78&&y<77){api.pause();return}
 input(x,y);
}
function arcadeControls(){
 const out=(x,y,w,h,label)=>({x,y,w,h,label});
 const back=out(10,20,66,68,'Back to arcade');
 if(st==='menu')return [out(24,582,384,72,'10-second sprint'),out(24,665,384,68,'Untimed practice'),back,out(357,23,63,55,'Toggle sound')];
 if(st==='finish')return [out(24,584,384,68,'Play again'),out(24,666,384,63,'Change mode'),back];
 const m=order[n],list=st==='pick'?[out(195,350,234,151,'Jump up to '+m.opt[0]),out(195,503,234,164,'Jump down to '+m.opt[1])]:[];
 return [...list,out(9,9,65,65,'Pause')];
}
function hintText(){
 if(st==='pick')return (hint?hint+' ':'')+'Source. '+order[n].src+' Merc’s recap. '+order[n].says+' Choose the invented detail.';
 if(st==='win')return 'Correct. '+order[n].why;
 if(st==='miss')return hint;
 if(st==='finish')return 'Course complete. '+score+' XP.';
 return st==='menu'?'Select a mode.':'';
}
return {finished:()=>st==='finish',draw:arcadeDraw,tap:arcadeTap,controls:arcadeControls,hintText,demo:[[2.12,284,622],[7.35,382,449],[15.25,377,453],[18.45,394,610],[26.90,377,449]]};
