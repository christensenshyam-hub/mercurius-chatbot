'use strict';
// Assemble the portable, offline arcade. Build-time dependencies: Node only.
const fs = require('node:fs'), path = require('node:path');
const read = f=>fs.readFileSync(path.join(__dirname,f),'utf8');
const encoded = f=>fs.readFileSync(path.join(__dirname,f)).toString('base64');
const list = ['merc.js','shared.js','sections.js','hub.js','controller.js','score.js'];
const games = [['catch/scenery.js','catch/defs.js','catch/game.js','catch/adapter.js'].map(read).join('\n')];
for(let n=2;n<=8;n++) games.push(read('g'+n+'.js'));
const factories = 'const factories=[null,\n'+games.map((src,i)=>'function game'+(i+1)+'(c,api){\n'+src+'\n}').join(',\n')+'];';
// No newline at its end: tests strip the marked hooks and compare the rest byte for byte.
const source = list.map(f=>f==='sections.js'?read(f).trimEnd():read(f)).concat(factories,read('browser.js')).join('\n');
const audio = {};
for(const key of ['tap','land','jump','flutter','tick','reward'])audio[key]=encoded('sfx/'+key+'.wav');
const themes=Array.from({length:8},(_,i)=>encoded('music/0'+(i+1)+'.mp3'));
let fonts='';
for(const [name,w] of [['Inter','700Bold'],['Inter','400Regular'],['Fraunces','700Bold']]){
 const f='fonts/'+name.toLowerCase()+'/'+name+'_'+w+'.ttf';
 fonts+='@font-face{font-family:"'+name+'";font-weight:'+w.slice(0,3)+';src:url(data:font/ttf;base64,'+encoded(f)+') format("truetype");font-display:swap;}\n';
}
let html=read('template.html').replace('%%MUSIC%%',()=>JSON.stringify(themes)).replace('%%AUDIO%%',()=>JSON.stringify(audio)).replace('%%SOURCE%%',()=>source.replace('%%QUESTIONS%%',()=>JSON.stringify(JSON.parse(read('questions.json'))))).replace('%%FONTS%%',()=>fonts);
for(let id of ['inter','fraunces'])html+='\n<!-- '+read('fonts/'+id+'/OFL.txt').replaceAll('--','—')+' -->';
const bytes=Buffer.from(html);
const [mode='--check',file]=process.argv.slice(2);
const dst=file?path.resolve(file):path.resolve(__dirname,'../runtime/Mercurius-Arcade.html');
if(mode==='--check'){
 if(!bytes.equals(fs.readFileSync(dst)))throw Error('The source and runtime differ.');
 console.log('Exact match: '+bytes.length+' bytes');
}else if(mode==='--out'){
 fs.mkdirSync(path.dirname(dst),{recursive:true});fs.writeFileSync(dst,bytes);console.log('Built '+dst);
}else throw Error('Expected --out or --check, followed by optional filename');
