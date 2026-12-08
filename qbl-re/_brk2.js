const M='QBL-ESP-VLRM';
const NOP=0xD503201F;
function go(){
  const m=Process.findModuleByName(M); if(!m){setTimeout(go,50);return;}
  let hits=[];
  Memory.scan(m.base,m.size,'20 00 20 d4',{onMatch(a){hits.push(a);},onComplete(){patchAll(hits);}});
}
function patchAll(addrs){
  const pageSize=0x4000;
  let byPage={};
  addrs.forEach(function(a){ var p=a.and(ptr(0xFFFFFFFFFFFFC000)).toString(); (byPage[p]=byPage[p]||[]).push(a); });
  var pages=Object.keys(byPage), n=0;
  pages.forEach(function(p){
    var page=ptr(p);
    try{
      Memory.protect(page,pageSize,'rwx');
      byPage[p].forEach(function(a){ try{ a.writeU32(NOP); n++; }catch(e){} });
      Memory.protect(page,pageSize,'r-x');
    }catch(e){ console.log('page fail '+p+' '+e); }
  });
  console.log('protected-patch brk nop '+n+' over '+pages.length+' pages');
}
setImmediate(go);