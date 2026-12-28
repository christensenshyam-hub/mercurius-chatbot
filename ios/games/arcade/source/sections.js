/*HOST+*/
// The section the student is on (window.arcadeStart.sections, lesson ids from
// the app), as each game's own rows. No section, or none with questions: null,
// and the game keeps its own deck.
const sectionPool=%%QUESTIONS%%;
const sectionMix=Math.random();
function sectionDeck(game,round){
 const told=(window.arcadeStart||{}).sections||{},ids=v=>Array.isArray(v)?v.filter(id=>Object.hasOwn(sectionPool,id)):[];
 const now=ids(told.now),before=ids(told.before),quizzes=game==='battle-merc',need={'catch-merc':3,'prompt-builder':1,'token-rush':4,'battle-merc':5}[game];
 const rows=list=>{
  const all=[...new Set(list.flatMap(id=>[id,...(sectionPool[id].of||[])]))].map(id=>sectionPool[id]);
  const lines=all.flatMap(s=>(s.lines||[]).map(row=>({row,about:s.about}))),quiz=all.flatMap(s=>(s.quiz||[]).map(q=>({q})));
  const out=quizzes?quiz.concat(lines):lines;
  if(all.length<2)return out;
  // Several lessons at once (a review, a finished course): a new mix each visit.
  let seed=Math.floor(sectionMix*233280);const rnd=()=>(seed=(seed*9301+49297)%233280)/233280;
  for(let i=out.length-1;i>0;i--){const j=Math.floor(rnd()*(i+1));[out[i],out[j]]=[out[j],out[i]]}
  return out
 };
 for(const list of [now,...before.map(id=>[id])]){
  const deck=rows(list);if(deck.length<need)continue;
  // A battle often ends after three, so its next one starts three on.
  const from=round*(quizzes?3:need);
  return Array.from({length:need},(_,i)=>({...deck[(from+i)%deck.length],side:+'0110100'[(round*3+i)%7]}))
 }
 return null
}
/*+HOST*/
