const p = Module.findGlobalExportByName ? Module.findGlobalExportByName('getpid') : Module.findExportByName(null,'getpid');
console.log('hook target ' + p);
Interceptor.attach(p, { onEnter(){}, onLeave(){} });
console.log('interceptor armed');