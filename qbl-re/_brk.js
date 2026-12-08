const M='QBL-ESP-VLRM';
function go(){const m=Process.findModuleByName(M); if(!m){setTimeout(go,50);return;}
let n=0;
Memory.scan(m.base,m.size,'20 00 20 d4',{onMatch(a){try{Memory.patchCode(a,4,c=>c.writeU32(0xD503201F));n++;}catch(e){}},onComplete(){console.log('brk nop '+n);}});}
setImmediate(go);