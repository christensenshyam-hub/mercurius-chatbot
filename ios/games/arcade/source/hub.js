function seal(c,n,x,y,r,t) {
 c.save();c.translate(x,y);c.scale(r/32,r/32);
 const tone=library[n][2],dk='#151537',white='#fff9ec';
 el(c,0,0,32,32,tone+'1A');
 c.rotate(.045*sin(t*1.8+n));
 switch(n){
  case 1:
   c.rotate(-.22);box(c,-13,-15,26,30,2,'#FFF0BB');for(let i of [-1,1])box(c,-17,15*i-3,34,7,3,'#FFB750');
   for(let i=0;i<3;i++)line(c,-7,-8+5*i,i===2?0:8,-8+5*i,2,'#BD7C46');
   path(c,'M0 12L0 24L6 19L13 24L12 12Z','#CE3560');el(c,6,12,6,6,'#F95E65');break;
  case 2:
   box(c,-18,-14,36,31,5,'#BF713B','#FFDC9F',2.4);
   line(c,-15,-10,15,13,4,'#F8C687');line(c,-15,12,15,-10,4,'#F8C687');
   box(c,-14,-18,30,22,6,tone);path(c,'M-4 1L-4 9L4 3Z',tone);
   for(let j=-1;j<=1;j++)el(c,1+7*j,-7,2.1,2.1,dk);break;
  case 3:
   for(let j of [-1,1]){
    c.save();c.scale(j,1);
    path(c,'M10 -3L26 -11Q26 8 12 8Z','#FFEBAC');c.restore()
   }
   c.rotate(-.18);box(c,-16,-13,32,28,8,'#FA9D53');box(c,-13,-10,26,22,6,'#551E51');
   for(let j of [-1,1])el(c,6*j,-2,2.7,4.7,white);path(c,'M-3 5Q0 9 3 5',null,white,1.6);break;
  case 4:
   c.rotate(.62);path(c,'M-6 7L0 27L6 7Z','#FFB84A');path(c,'M-8 -4Q-20 7 -14 14L0 9L14 14Q20 7 8 -4Z','#E46071');
   path(c,'M0 -24Q-15 -11 -8 10H8Q15 -11 0 -24Z',white);el(c,0,-4,5,5,'#6989EF');path(c,'M0 -24Q-5 -20 -7 -14H7Q6 -18 0 -24','#FF806F');break;
  case 5:
   path(c,'M0 -20L17 -13V0Q17 12 0 22Q-17 12 -17 0V-13Z',tone,'#CCFFE5',2);path(c,'M0 -17V19Q15 11 15 1V-11Z','#48BCB4');
   box(c,-8,-3,16,13,3,dk);path(c,'M-5 -2V-6A5 5 0 0 1 5 -6V-2',null,dk,3);el(c,0,3,2,2,tone);break;
  case 6:
   line(c,5,5,19,20,7,'#BE8059');el(c,-4,-5,15,15,'#FFCB69');el(c,-4,-5,11.5,11.5,'#5286B7');path(c,'M-11 -5Q-9 -12 -4 -12',null,'#D9FFFF',3);break;
  case 7:
   box(c,-9,-22,18,31,9,tone);for(let i=0;i<3;i++)line(c,-3,-14+i*5,3,-14+i*5,2,'#A93973');
   path(c,'M-15 -2Q-15 15 0 15Q15 15 15 -2M0 15V21M-9 21H9',null,white,3);break;
  case 8:
   path(c,'M-20 -18L-9 -13Q0 -17 9 -13L20 -18L18 5Q0 28 -18 5Z','#65D8C2');
   for(let j of [-1,1]){el(c,8.3*j,-2,9,10,'#FFF9DB');el(c,8.3*j,-2,4,5,dk)}
   path(c,'M-4 5H4L0 11Z','#EFA142');break;
 }
 c.restore()
}
function musicSwitch(c,api,x,y,w,music){
 const col=music?'#90F0D5':'#D2D8F5';
 box(c,x,y,w,42,18,music?'#1C3C49':'#29345A',music?'#38827C':'#485681',1);
 c.save();c.translate(x+w/2-/*WAS 36*/44/*NOW*/,y+21);
 path(c,'M-6 5V-7L5 -9V3M-6 -4L5 -6',null,col,2);
 el(c,-8,5,3.5,2.6,col);el(c,3,3,3.5,2.6,col);c.restore();
 api.mid(music?'Music on':'Music off',x+w/2+/*WAS 13*/14/*NOW*/,y+21,/*WAS 14*/19/*NOW*/,col)
}
function hub(c,api,quiet,t,records,music){
 const {text,mid}=api;
 box(c,0,0,432,768,0,lin(c,0,0,0,768,'#222A62','#121734','#0D122A'));
 el(c,325,77,249,249,rg(c,320,91,248,'#7C62D88C','#644AB62F','#5537B000'));
 for(let j=0;j<72;j++){
  const x=(j*111.67)%432,y=(j*66.83)%317;
  el(c,x,y,.85,.85,'#F2F4FF58')
 }
 for(const [x,y,s] of [[256,51,6],[382,83,4],[261,144,4],[388,17,4],[210,27,3]])star(c,x,y,s+.95*sin(t*3+y),'#FBE0A6');
 /*WAS text('M E R C U R I U S',23,47,13,'#FEDA8F',700,'left',192);*//*NOW*/
 text('Arcade',20,99,55,'#FFF9EF',700,'left',213,'Fraunces',-2.5);
 text('Pick a game to play.',24,150,/*WAS 16*/19/*NOW*/,'#D3DEFF',400);
 el(c,322,181,67,9,'#1C2047');el(c,322,177,62,9,'#636ECD');
 const high=8*sin(t*2.9);
 poseMerc(c,322,176-high*.35,154,{t,wave:pulse(t%5,.04,.35,1.56,1.89),intro:1,look:sin(t*1.6)*.3,turn:-.39});
 drawVolume(c,401,46,quiet);
 let complete=0;
 for(let i=1;i<=8;i++){
  let y=203+125*Math.floor((i-1)/2),x=16+205*((i-1)%2),tone=library[i][2];
  uiPanel(c,x,y,195,113,lin(c,x,y,x+178,y+120,'#262F61','#1C254A'),'#384679');
  /*WAS seal(c,i,x+31,y+31,22,t);text('0'+i,x+63,y+31,12.7,tone,700,'left',49,'Inter',.8);*/seal(c,i,x+29,y+24,18,t);/*NOW*/
  if(records[i]){
   complete++;box(c,x+106,/*WAS y+19*/y+12/*NOW*/,76,24,12,'#14203B');mid(records[i].score+' XP',x+144,/*WAS y+31,12.8*/y+24,18/*NOW*/,'#91F3CD')
  }else path(c,'M'+(x+167)+' '+(y+25)+'l6 6l-6 6',null,'#A0B2E1',2.3);
  text(library[i][0],x+14,/*WAS y+71,18.3*/y+53,20/*NOW*/,'#FFF7EF',700,'left',169,'Inter',-.55);
  /*WAS text(library[i][1],x+14,y+94,13.3,'#BDCAF0',400,'left',169,'Inter',-.20);*/api.lines(library[i][1],x+14,y+85,19,'#BDCAF0',400,169,'left',21);/*NOW*/
 }
 /*WAS text(complete+' of 8 played this session',22,731,13.6,'#ACBDE8',400);*//*NOW*/
 musicSwitch(c,api,269,710,141,music);
}
function pausedPage(c,api,n,music,muted){
 box(c,0,0,432,768,0,'#050B24D6');
 uiPanel(c,22,154,388,501,'#192249','#495787');
 api.mid(library[n][0],216,245,/*WAS 17*/19/*NOW*/,library[n][2]);
 api.mid('Paused',216,294,39,'#FFFFFF',700,380,'Fraunces');
 uiButton(c,api,343,'Resume');
 uiButton(c,api,417,'Restart run',false);
 api.mid('Back to arcade',216,525,/*WAS 17*/19/*NOW*/,'#C2CFFA');
 musicSwitch(c,api,45,576,157,music);
 box(c,229,576,157,42,18,'#29345A','#485681',1);
 drawVolume(c,/*WAS 265*/253/*NOW*/,597,muted);
 api.mid(muted?'Unmute all':'Mute all',/*WAS 322,597,14*/324,597,19/*NOW*/,'#F6F6FA')
}
