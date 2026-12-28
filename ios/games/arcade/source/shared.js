const library=[null,
 ['Catch Merc','Spot unsupported claims','#FFD779','Aqueducts'],
 ['Prompt Builder','Construct a clear request','#98ECE9',''],
 ['Bias Buster','Challenge assumptions','#FFB396',''],
 ['Token Rush','Predict the next word','#A9C1FF',''],
 ['Privacy Patrol','Protect sensitive data','#8DDFC2',''],
 ['Fact Detective','Check the source','#F1C692',''],
 ['Ethics Adventure','Navigate consent','#F8ABCC',''],
 ['Battle Merc','Test your AI knowledge','#D7BAFF','']
];
function design(c,round=0){
 const state={step:0,total:0,final:null};
 function text(str,x,y,size=17,color='#fff',weight=700,align='left',maxWidth=400,family='Inter',letterSpacing=-.25){
  c.save();c.textBaseline='alphabetic';c.textAlign=align;c.fillStyle=color;c.letterSpacing=letterSpacing+'px';
  c.font=weight+' '+size+'px '+family+', sans-serif';
  let len=c.measureText(String(str)).width;
  if(len>maxWidth&&maxWidth>0){size*=maxWidth/len;c.font=weight+' '+size+'px '+family+', sans-serif'}
  c.fillText(String(str),x,y+size*.352);c.restore()
 }
 function mid(str,x,y,size=17,color='#fff',weight=700,maxWidth=400,family='Inter',letterSpacing=-.25){
   text(str,x,y,size,color,weight,'center',maxWidth,family,letterSpacing)
 }
/*HOST+*/
 // A line too long for its size takes two, about the same middle, not smaller type.
 function lines(str,x,y,size,color,weight=700,maxWidth=400,align='center',gap=size*1.16){
  const words=String(str).split(' '),part=(i,j)=>words.slice(i,j).join(' ');
  c.save();c.font=weight+' '+size+'px Inter, sans-serif';c.letterSpacing='-0.25px';
  const wide=(i,j)=>c.measureText(part(i,j)).width,longer=i=>max(wide(0,i),wide(i));let k=0;
  if(wide(0)>maxWidth)for(let i=1;i<words.length;i++)if(!k||longer(i)<longer(k))k=i;
  c.restore();
  if(!k)return text(str,x,y,size,color,weight,align,maxWidth);
  text(part(0,k),x,y-gap/2,size,color,weight,align,maxWidth);text(part(k),x,y+gap/2,size,color,weight,align,maxWidth)
 }
/*+HOST*/
 return {state,text,mid,/*HOST+*/lines,/*+HOST*/round,sfx:()=>{},canvas:makeCanvas,progress(step,total){state.step=step;state.total=total},end(o){if(!state.final)state.final=o}};
}
function drawVolume(c,x,y,quiet){
 c.save();c.translate(x,y);path(c,'M-11 -3H-7L-1 -9V9L-7 3H-11Z','#FFF6DC');
 path(c,quiet?'M4 -3L10 3M10 -3L4 3':'M3 -3Q7 0 3 3M7 -6Q14 0 7 6',null,'#FFF7EE',2);c.restore()
}
function toolbar(c,api,n,quiet){
 const info=api.state;
 c.save();box(c,0,0,432,76,0,'#111837');line(c,0,75.6,432,75.6,1,'#FFFFFF29');
 box(c,14,16,44,44,15,'#26305A');box(c,30,31,4,15,2,'#EDF3FF');box(c,38,31,4,15,2,'#EDF3FF');
 api.text(library[n][0],73,38,22,'#FFF9ED',700,'left',208,'Fraunces',-.6);
 if(info.total){box(c,291,22,67,32,16,'#222D53');api.mid(info.step+' / '+info.total,324.5,38,/*WAS 14*/19/*NOW*/,library[n][2],700,54)}
 drawVolume(c,393,38,quiet);c.restore()
}
function touchFeedback(c,x,y,p){
 if(p<0||p>1)return;wrap(c,1-p,()=>{
  el(c,x,y,15-3*p,15-3*p,'#ffffff82');
  c.beginPath();c.arc(x,y,14+26*p,0,tau);c.strokeStyle='#FFFFFF';c.lineWidth=2.3-1.8*p;c.stroke();
 })
}
function uiPanel(c,x,y,w,h,col,edge){
 box(c,x,y+4,w,h,18,'#070D27A3');box(c,x,y,w,h,18,col,edge,1.2);
}
function uiButton(c,api,y,label,primary=true,width=344){
 const x=(432-width)/2;
 box(c,x,y+5,width,57,16,primary?'#A86326':'#101532');
 box(c,x,y,width,57,16,primary?'#FFD57A':'#333E70',primary?'#FFE9A8':'#6275AD',1.2);
 api.mid(label,216,y+28,/*WAS 17.5*/19/*NOW*/,primary?'#362449':'#F5F4FF');
}
function award(c,api,n,r,d){
 const {mid}=api,good=r.score>=r.max*.5;
 box(c,0,0,432,768,0,lin(c,0,0,0,768,'#101435','#282D68','#111530'));
 el(c,216,304,203,196,rg(c,216,304,219,'#8662E184','#798DFF20','#5659BE00'));
 for(let i=0;i<39;i++){const x=24+(91*i)%391,y=93+((i*193)%307);star(c,x,y,2+1.6*sin(i+d*2.4),'#FFF3C597',.14)}
 mid('M E R C U R I U S',216,57,/*WAS 12*/19/*NOW*/,'#E4E5FF');
 mid(library[n][0],216,97,24,library[n][2],700,375,'Fraunces',-.45);
 el(c,216,391,94,12,'#080D2E90');el(c,216,385,102,13,'#6477CE');el(c,216,381,103,13,'#AFBFFF');
 const lift=good?30*sin(PI*clamp((d-.13)/.65)):0;
 poseMerc(c,216,380-lift,223,{t:d,cheer:good?pulse(d,.07,.24,1.42,1.7):0,wave:pulse(d%3,1.65,1.87,2.45,2.8),flying:lift/90,intro:1})
 if(good)for(let j=0;j<36;j++){let p=clamp((d-.06*(j%6))/1.6);wrap(c,sin(PI*p),()=>el(c,216+sin(j*8)*(.3+p)*189,315-p*(610+130*cos(j*7))+680*p*p,2.5,5,['#F8A374','#93F1CD','#FAEAB8','#CCA6F8'][j%4],132*d+32*j))}
 mid(r.title,216,441,32,'#FFF9EB',700,389,'Fraunces',-.75);
 /*WAS mid(r.detail,216,482,16,'#E5E7FF',400,385);*/api.lines(r.detail,216,485,19,'#E5E7FF',400,385);/*NOW*/
 mid(r.score+' / '+r.max+' XP',216,533,23,library[n][2]);
 uiButton(c,api,592,'Play again');uiButton(c,api,665,'Back to arcade',false)
}
