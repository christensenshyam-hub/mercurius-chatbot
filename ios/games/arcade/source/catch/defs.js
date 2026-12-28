const W=432,H=768,cream='#fff8e6',night='#101637',deep='#202750',gold='#ffcb5a',sea='#7DF5CB',ink='#161c48';
const pulseAt=(d,n)=>sin(PI*clamp(d/n)),smooth=S;
function word(s,x,y,sz=17,clr='white',align='left',w=700,maxW=400,fam='Inter',space=-.22){
 c.save();c.textAlign=align;c.textBaseline='alphabetic';c.fillStyle=clr;c.letterSpacing=space+'px';
 c.font=w+' '+sz+'px '+fam+',sans-serif';const width=c.measureText(s).width;
 if(width>maxW){sz*=maxW/width;c.font=w+' '+sz+'px '+fam+',sans-serif'}
 c.fillText(s,x,y+sz*.354);c.restore();
}
const center=(s,x,y,z,col='white',w=700,mw=380,fam='Inter',sp=-.25)=>word(s,x,y,z,col,'center',w,mw,fam,sp);
const big=(s,y,z,col=cream,mw=400)=>center(s,216,y,z,col,700,mw,'Fraunces',-.95);
function small(s,x,y,col,align='left',size=11){word(s,x,y,size,col,align,700,366,'Inter',1.3)}
function trans(x,y,scale,rot=0){c.translate(x,y);c.scale(scale,scale);c.rotate(rot)}
function ring(x,y,r,col,w,a=1){c.beginPath();c.arc(x,y,r,-PI/2,tau*a-PI/2);c.lineWidth=w;c.strokeStyle=col;c.stroke()}
function animScroll(x,y,s,ang=.06){
 c.save();trans(x,y,s,ang);
 box(c,-10,-12,20,26,2,'#af5a30');
 box(c,-10,-12,20,23,2,'#fff6d3');box(c,-13,-14,26,6,3,'#ffc564');box(c,-12,8,24,6,3,'#ec9d41');
 line(c,-5,-3,5,-3,1.6,'#b5733a');line(c,-5,1,2,1,1.6,'#b5733a');
 path(c,'M2 11L2 19L5 17L8 19L8 11Z','#cf3946');el(c,5,10,4.3,4.3,'#f05150');
 c.restore()
}
function checkmark(x,y,col,size=1){c.save();trans(x,y,size);path(c,'M-7 0L-2 5L8-6',null,col,3);c.restore()}
function leaf(x,y,scale,angle,color){c.save();trans(x,y,scale,angle);path(c,'M0 0Q-13 -11 1 -28Q10 -9 0 0',color);c.restore()}
function laurel(x,y,size){
 c.save();trans(x,y,size);
 for(let s of [-1,1]){
  c.save();c.scale(s,1);
  path(c,'M0 27Q29 17 23 -15',null,gold,1.8);
  for(let j=0;j<5;j++){
   let a=j*.32+.05,xx=sin(a)*23,yy=cos(a)*32-7;
   leaf(xx,yy,.49,a-.28,'#FFCF52');leaf(xx,yy,.55,1.58-a*.70,'#FFE18B');
  }c.restore()
 }
 c.restore()
}
function stone(x,y,w,h,top=false){
 c.save();c.beginPath();c.rect(x,y,w,h);c.clip();box(c,x,y,w,h,0,lin(c,x,y,x+w,y,'#CD8A74','#F5BC93','#FFDBAD','#DD9177'));
 for(let i=x+7;i<x+w;i+=22){box(c,i,y,11,h,5,'#9f545733');box(c,i,y,3,h,2,'#803d4d26');line(c,i+12,y,i+12,y+h,1.7,'#ffdfae94')}
 c.restore()
}
function field(x,y,w,front=true){
 c.save();c.translate(x,y);
 const tan=lin(c,0,0,0,260,'#FFDBAD','#EB9F84','#AD5E68','#824B62');
 let archW=w/Math.round(w/140);
 for(let u=0;u<w-2;u+=archW){
  const v=Math.min(w,u+archW),m=archW/2;
  c.save();c.translate(u,0);
  path(c,'M0 10H'+archW+'V390H'+(archW-20)+'V106Q'+(archW-20)+' 54 '+m+' 54Q20 54 20 106V390H0Z',tan);
  path(c,'M17 104Q17 49 '+m+' 49Q'+(archW-17)+' 49 '+(archW-17)+' 104',null,'#BB6C65',6);
  path(c,'M9 104Q9 38 '+m+' 38Q'+(archW-9)+' 38 '+(archW-9)+' 104',null,'#ffe8b2',4);
  c.restore()
 }
 for(let u=0;u<=w+1;u+=archW){
  box(c,u-16,102,32,360,3,'#B87570');stone(u-14,113,28,340);
  box(c,u-23,101,46,13,4,'#FFD7A4');box(c,u-20,112,40,7,3,'#CC7D66');
 }
 box(c,-2,9,w+4,13,2,'#AE6153');
 box(c,-4,1,w+8,14,4,'#ECA477');
 box(c,-5,-1.5,w+10,7,3,'#FFF0BF');
 for(let j=1;j<w/54;j++)line(c,j*54,1,j*54,13,1.5,'#A86158A0');
 c.restore()
}
function plant(x,y,s,k){
 c.save();trans(x,y,s);
 for(let i=0;i<8;i++)leaf(0,0,.75+.37*cos(i*5.47),i*.39-1.35+.07*sin(k*3+i),['#157C78','#228D72','#3BBE89','#98D271'][i%4])
 for(let j=0;j<3;j++){el(c,10*cos(j*3),-4-j*8,3.4,3.5,j%2?'#FFF195':'#FF8556')}
 c.restore()
}
function platform(x,y,str,mode=0,upper=false,floorW=172){
 const w=floorW;c.save();c.translate(x,y);
 // Suspended blocks have a separate tread so Merc can stand above the lettering.
 const base=mode==1?'#0F654E':mode==2?'#84394D':'#2E3F92',light=mode==1?'#19A574':mode==2?'#CC5252':'#5267C3';
 box(c,-w/2+15,45,w-30,20,8,'#975666');box(c,-w/2+11,48,w-22,14,5,'#DEA37F');
 box(c,-w/2+4,3,w-8,54,9,'#633E5E');box(c,-w/2+5,0,w-10,53,8,lin(c,0,1,0,54,light,base),'#FFE2AD',2.5);
 box(c,-w/2,1,w,12,5,'#B3695E');box(c,-w/2,-2,w,10,4,'#FFCF91');box(c,-w/2,-3,w,5,3,'#FFFFE3');
 for(let j of [-1,1])el(c,j*(w/2-15),32,1.7,1.7,'#FFD184');
 center(str,0,31,/*WAS 18.3*/19/*NOW*/,'#fff',700,w-44);
 if(mode===0){let by=upper?.01:0;c.save();trans(-w/2-10,30,1);path(c,upper?'M-13 4L-7 -3L0 4':'M-13 -3L-7 4L0 -3',null,'#15264B',5);path(c,upper?'M-13 4L-7 -3L0 4':'M-13 -3L-7 4L0 -3',null,cream,2.7);c.restore()}
 c.restore()
}
const all=[
 {src:'Friday’s game moved to 7 p.m.',says:'“A storm moved the game to 7 p.m.”',opt:['A storm','7 p.m.'],k:0,hint:'The notice gives a time. Does it say why?',why:'The notice gives a time, but no reason.'},
 {src:'The team won by three points.',says:'“They won by three in overtime.”',opt:['Three points','Overtime'],k:1,hint:'Look for when the game ended.',why:'The score doesn’t tell us about overtime.'},
 {src:'The library added 50 new books.',says:'“The library added 50 new novels.”',opt:['Novels','50 books'],k:0,hint:'Did the library name a kind of book?',why:'The library never specified novels.'},
 {src:'Club photos will be taken Friday.',says:'“Club photos are Friday at noon.”',opt:['Friday','Noon'],k:1,hint:'Does the notice give a time?',why:'Friday is confirmed. Noon is a guess.'},
 {src:'Leo biked six miles to school.',says:'“Leo biked six miles in the rain.”',opt:['Six miles','Rain'],k:1,hint:'Is there anything about the weather?',why:'We know the distance. The weather is unknown.'},
 {src:'The bus will leave at 8 a.m.',says:'“Bus 12 leaves at 8 a.m.”',opt:['Bus 12','8 a.m.'],k:0,hint:'Look for the bus number.',why:'The time is listed. The bus number isn’t.'},
 {src:'The garden has 20 new plants.',says:'“All 20 new plants are roses.”',opt:['Roses','20 plants'],k:0,hint:'Is the type of plant listed?',why:'Twenty plants could include many species.'},
 {src:'The museum opens on Sunday.',says:'“Sunday admission is free.”',opt:['Sunday','Free entry'],k:1,hint:'Does the museum mention a price?',why:'Sunday is confirmed. The price is missing.'},
 {src:'The class visited a farm by bus.',says:'“The class rode a bus to a dairy farm.”',opt:['A bus','Dairy farm'],k:1,hint:'Did they name the kind of farm?',why:'The source says “farm” without a type.'}
];
