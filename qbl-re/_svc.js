const M='QBL-ESP-VLRM';
function go(){const m=Process.findModuleByName(M); if(!m){setTimeout(go,50);return;}
let n=0,o=0;
Memory.scan(m.base,m.size,'01 10 00 d4',{onMatch(a){try{let p=false;for(let k=1;k<=8;k++){let w;try{w=a.sub(k*4).readU32();}catch(e){break;}
if(((w&0xFFE0001F)>>>0)===0x52800000&&((w>>>5)&0xFFFF)===0x1A){p=true;break;}
if(((w&0xFFE0001F)>>>0)===0xD2800010&&((w>>>5)&0xFFFF)===0x1A){p=true;break;}}
if(p){Memory.patchCode(a,4,c=>c.writeU32(0x52800000));n++;}else{o++;}}catch(e){}},onComplete(){console.log('svc spoof '+n+' other '+o);}});}
setImmediate(go);