// Coast of the Muses. Distant hill, middle islands and nearer bluffs roll by at separate speeds.
const drawSky = (() => {
  const PI = Math.PI, {sin,cos} = Math;
  const memo = new Map();
  let c;
  function rect(x,y,w,h,color){c.fillStyle=color;c.fillRect(x,y,w,h)}
  function path(d,color){c.fillStyle=color;c.fill(new Path2D(d))}
  function ellipse(x,y,w,h,color,angle=0){c.fillStyle=color;c.beginPath();c.ellipse(x,y,w,h,angle,0,0,2*PI);c.fill()}
  function line(d,col,w){c.strokeStyle=col;c.lineWidth=w;c.lineJoin='round';c.lineCap='round';c.stroke(new Path2D(d))}
  function grad(y,Y,...colors){let g=c.createLinearGradient(0,y,0,Y);colors.forEach((x,i)=>g.addColorStop(i/(colors.length-1),x));return g}
  function layer(id,w,y,h,scroll,paint) {
    if(!memo.has(id)){
      const canvas=makeCanvas(Math.round(w*2.5),Math.round(h*2.5)),save=c;
      c=canvas.getContext('2d');c.scale(canvas.width/w,canvas.height/h);c.translate(0,-y);paint();c=save;
      memo.set(id,canvas);
    }
    c.drawImage(memo.get(id),-scroll,y,w,h)
  }
  function at(x,y,s,paint){c.save();c.translate(x,y);c.scale(s,s);paint();c.restore()}
  function cloud(x,y,s) {
    at(x,y,s,()=>{
      path('M0 0 Q5 -7 17 -8 Q19 -17 34 -16 Q42 -31 60 -25 C72 -49 107 -46 118 -26 Q137 -27 146 -11 Q155 -15 164 -5 Q177 -6 183 0Z',grad(-40,0,'#FFFAE9','#FFE6C7','#FFD3BC'));
      path('M0 0 Q19 -5 32 -3 Q42 -12 68 -8 C75 -17 92 -17 98 -11 Q107 -16 117 -7 L133 -7 Q143 -2 166 -2 L182 0Z','#FBC1B1');
      ellipse(78,3,50,1.3,'#FFE3C4');ellipse(143,6,24,.95,'#FFF3D8')
    })
  }
  function cypress(x,y,h,col,lit){
    at(x,y,h/40,()=>{
      path('M-1 1L-1 -5C-11 -5 -3 -38 0 -40C4 -36 9 -5 1 -5L1 1Z',col);
      if(lit)path('M-5 -14Q-4 -32 0 -40Q-2 -24 -1 -22Z',lit)
    })
  }
  function house(x,y,s) {
    at(x,y,s,()=>{
      rect(-10,-10,22,11,'#AD859B');rect(-10,-10,13,10,'#FFE0B6');
      path('M-12 -10L-5 -15L7 -15L15 -10Z','#D28175');
      path('M-12 -10L-5 -15L4 -10Z','#F4B18B');
      rect(-6,-7,3,4,'#BD8591');rect(0,-5,2,5,'#BF929C');
    })
  }
  function shrine(x,y,s) {
    at(x,y,s,()=>{
      // The west colonnade, with the roof receding around to the right.
      rect(-45,-4,91,5,'#A77485'); rect(-47,-7,94,4,'#E8A582');
      rect(-47,-7,67,3,'#FFF0B8');rect(-49,-3,69,2,'#FFCD9E');
      rect(-40,-33,84,26,'#BD7D80');rect(-41,-33,57,26,grad(-33,-7,'#8F6481','#C9867D','#EBA376'));
      for(let i=0;i<6;i++){
        let u=-42+10.9*i;
        rect(u,-33,5,26,'#E7A170');rect(u,-32,3.3,24,'#FFF4CA');
        rect(u-1,-33,7,2.5,'#F9CC98');rect(u-1,-9,7,2,'#FFE7AB')
      }
      for(let i=0;i<4;i++){let u=20+7*i;rect(u,-33,3.3,26,'#EFAD85');rect(u,-33,1.7,26,'#F9C88E')}
      rect(-45,-39,90,6,'#DC8772');rect(-45,-39,63,6,'#FFDC97');
      rect(-45,-36,63,1,'#FFF0BD');
      path('M-50 -38L-14 -54L15 -54L48 -38Z','#C77470');
      path('M-50 -38L-14 -54L23 -38Z','#FFF3B9');
      path('M-42 -40L-14 -52L15 -40Z','#F4AF74');
      path('M-34 -41L-14 -49L7 -41Z','#C47977');
      line('M-50 -38L-14 -54L23 -38','#FFFBDB',2.2)
    })
  }
  function backdrop(){
    rect(0,0,432,768,grad(0,396,'#366CC4','#71B9EF','#95D9F5','#F8D9BD','#FFC29A'));
    let glow=c.createRadialGradient(108,280,30,108,280,171);
    glow.addColorStop(0,'#FFF2B8DE');glow.addColorStop(.42,'#FFE59E77');glow.addColorStop(1,'#FFF1A600');
    rect(0,0,432,440,glow);
    ellipse(108,280,43,43,'#FFF9D9');ellipse(108,280,50,50,'#FFF8D12A')
  }
  function far(){
    path('M0 302L23 285Q31 281 45 293L72 311L89 305L130 332L170 306L185 315L224 298L263 334L295 319L326 331L404 280L443 304L480 275L509 298V410H0Z',grad(290,390,'#DBA2AB','#EDAEA0','#F9CE9A'));
    path('M0 328L30 312L86 346L98 340L133 358L174 339L224 366L346 310L399 343L437 313L508 348V409H0Z',grad(296,388,'#BA94AF','#CC96A5','#FFC597'));
    path('M23 285L45 293L72 311L90 305L138 337L92 316L82 330Z M404 280L443 304L422 297Z','#FFCEAC5C')
  }
  function hill(){
    // The Acropolis stands above a small waterfront town.
    path('M0 377L41 372L73 352L88 362L126 366L161 359L180 348L201 345L217 329L235 327L248 321L260 306L353 307L363 319L388 319L412 345L463 348L487 361L542 337L567 343L634 324L662 351L730 334V421H0Z',grad(306,405,'#B87985','#967FAD','#D3A1A8'));
    for(let [x,y,h] of [[216,337,20],[224,339,26],[233,338,34],[240,333,18],[250,329,23],[368,320,35],[376,322,22],[387,326,34],[402,339,27],[397,331,15],[515,358,29],[525,352,28],[530,353,16],[141,365,14],[150,360,19]]){
      cypress(x,y,h,'#916F95','#DC978C')
    }
    for(let i=0;i<14;i++)ellipse(200+i*19,345+18*cos(i*.67),12,10,'#997394');
    path('M192 352L217 330L245 323L254 307L357 307L370 324L402 335L449 370L437 391L182 371Z',grad(307,373,'#B67F8A','#957491','#B08DAB'));
    path('M201 354L217 330L245 323L254 307L284 307L260 317L257 327L232 333L227 340Z M272 338L283 311L309 307L304 315L288 319Z M326 312L346 307L353 332L339 319L338 332Z','#F1A67F');
    line('M249 309H361','#F6C69B',3);
    shrine(305,307,1.02);
    for(let [x,y,s] of [[182,351,.65],[210,353,1],[224,350,.75],[252,345,.71],[270,348,.88],[288,346,.7],[309,355,1.03],[341,357,.83],[374,349,.96],[397,360,1.12],[409,353,.65],[430,364,.87],[465,366,.8],[510,365,.95],[537,357,1.18],[558,351,1.51],[582,358,.73],[616,353,.92]]){
      house(x,y,s)
    }
    path('M0 368Q46 363 70 380L175 368Q242 335 282 354Q304 342 364 361L377 356Q411 347 462 370Q522 355 604 351L669 364L728 345V418H0Z',grad(350,403,'#987A97','#AD8CA8','#EBA797'));
    for(let i=0;i<28;i++)house(173+i*17,367+10*sin(i*1.47)+4*sin(i*.24),.5+.41*(1+cos(i*4.1))/2);
    for(let i=0;i<59;i++){
      let x=174+i*8.9,h=10+7*sin(i*1.28),y=374+2*sin(i*2)+3*sin(i*.5);
      if(!(i%6))cypress(x,y,h+12,'#7D749A');
      ellipse(x,y,9,h*.55,'#837293')
    }
    path('M0 371L14 374L85 378L146 388L220 372L290 378L335 371L500 372L700 359L740 359V411H0Z',grad(371,412,'#847797','#CAA0B0'));
    path('M0 387L99 391L142 401H80L0 399Z M177 396L221 379L315 399L400 381L680 379L740 378V401H164Z','#9081AD');
  }
  function ocean(){
    rect(0,399,432,379,grad(399,747,'#96D9D7','#49BCD1','#387CA9','#235886','#26386F','#111F50'));
    const r=c.createLinearGradient(17,0,200,0);r.addColorStop(0,'#F7D5A000');r.addColorStop(.49,'#FFE7A5BD');r.addColorStop(1,'#FDD49000');
    rect(0,399,432,369,r);
    rect(0,399,432,369,grad(399,755,'#429DCD00','#157CB182','#206392','#181A49'));
    for(let i=1;i<74;i++)ellipse((i*43.4)%432,401+Math.pow((i*11.341)%13,2),4+9*(1+sin(i*41)),.8+.45*sin(i*19.2),'#D6FAFF57')
  }
  function aqueduct(){
    c.save();c.translate(0,351);
    for(let i=0;i<=18;i++){
      let x=i*52-18;
      at(x,0,1,()=>{
        path('M0 0 H52 V87 H45 V38 C45 9 7 9 7 38V87H0Z',grad(0,88,'#D08D80','#A37384','#76678E'));
        path('M0 0H52V87H49V40C49 6 3 6 3 40V87H0Z',grad(0,83,'#FFD69A','#DF9880','#98819D'));
        rect(-6,34,14,4,'#C98B7D'); rect(-6,34,9,2,'#F2BD8C');
        rect(-8,81,16,7,'#827191');rect(-8,81,11,2,'#ECC196');
        rect(-5,88,24,2,'#72A6C0');ellipse(6,90,17,1,'#D1FAF2')
      })
    }
    rect(0,-1,917,5,'#A46F77');rect(0,-4,917,4,'#F3B385');rect(0,-5,917,1,'#FFEFBC')
    c.restore()
  }
  function bluff(x,y,s,dir) {
    c.save();c.translate(x,y);c.scale(dir*s,s);
    for(let [X,Y,h] of [[12,-35,78],[42,-35,95],[63,-32,54],[86,-26,82],[97,-15,43],[147,-4,32]])cypress(X,Y,h,'#344879','#416085');
    for(let i=0;i<14;i++)ellipse(9+i*11,-36+i*2.88,14+8*sin(i*3.2),9+7*cos(i*1.3),'#40677F');
    path('M0 -45Q55 -47 89 -26L135 -16L157 -6L176 10L149 22L118 26L120 33L40 41L0 34Z','#235879');
    path('M0 -29L85 -24L94 -18L125 -14L154 -4L158 12L182 18L198 41L174 44L141 44L123 55L0 55Z',grad(-27,49,'#4E537E','#344375','#24476B'));
    path('M152 -3L158 12L180 18L197 41L164 36L169 25L146 14L143 -2L127 0Z M63 0L92 10L104 37L88 34Z','#727098');
    path('M7 -45Q88 -17 153 -5Q106 -3 105 8L74 4L36 -7L4 1Z','#2D426A');
    path('M0 15L53 26L105 34L124 53L139 58L107 53L69 59L0 53Z','#263D62');
    ellipse(65,55,74,2,'#ADD7D9');
    ellipse(147,45,44,1.3,'#ADD7D9');
    ellipse(187,49,20,1,'#D3EFF0');
    ellipse(162,58,28,1.1,'#D3EFF0');
    c.restore()
  }
  return function drawSky(c2,travel,time){
    c=c2;c.save();let x=Math.max(0,Math.min(2540,travel));c.beginPath();c.rect(0,0,432,768);c.clip();
    layer('sky',432,0,768,0,backdrop);
    layer('cloud',512,152,154,x*.013+14+12*sin(time*.13),()=>{
      cloud(-38,250,1.01);cloud(165,260,.44);cloud(200,224,.7);cloud(371,236,1.33);
      cloud(50,282,.47);cloud(402,284,.72)
    });
    layer('far',510,258,150,x*.026,far);
    layer('hill',716,244,164,x*.082,hill);
    layer('sea',432,399,369,0,ocean);
    for(let i=0;i<25;i++){
      const size=4+3*cos(i+time*2.9);ellipse(108+36*sin(7*i)+12*sin(i+time*.35),401+i*3.4,size,.8,'#FFF7C2CF')
    }
    layer('bridge',908,322,134,x*.18,()=>{
      c.save();c.translate(-128,23);c.scale(1.15,.98);aqueduct();c.restore()
    });
    at(194+32*sin(time*.045)-93*Math.sin(x*.0022),523+1.4*cos(time*1.8),.8,()=>{
      ellipse(0,5,37,1.3,'#FDEACEB8');ellipse(10,10,11,1,'#FDEACE9A')
      path('M-16 -4 L15 -4L11 1H-10Z','#6C5E87')
      path('M-1 -6 H-16 Q-10 -11 -1 -26Z','#FFF4C8')
      path('M1 -6 L3 -21 Q12 -11 12 -6Z','#FFC38C')
    });
    layer('headland',1202,240,350,x*.30,()=>{
      bluff(-98,422,1.14,1);bluff(585,426,1.07,-1);bluff(561,424,.85,1);bluff(990,430,.86,-1);bluff(941,424,.90,1);bluff(1252,432,1,-1)
    });
    for(let i=0;i<3;i++){
      let x=(899+time*3.7-travel*.045+16*i)%550-24,y=230+7*sin(time*.68+i)+3*i;
      at(x,y,.75-i*.14,()=>line('M-8 '+(-2+2*sin(time*5+i))+' Q-3 -3 0 2 Q2 -3 8 '+(-2+2*sin(time*5+i)),'#826F8C',1.9))
    }
    c.restore();
  }
})();
