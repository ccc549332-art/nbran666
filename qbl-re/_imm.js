setImmediate(function(){
  send("imm-ok");
  try { var n = ObjC.classes.NSJSONSerialization; send("cls=" + n); } catch(e) { send("cls-err:" + e); }
  try { throw new Error("boom"); } catch(e2) { send("caught:" + e2.message); }
});
