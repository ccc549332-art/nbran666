const m = Process.findModuleByName('QBL-ESP-VLRM');
const a = m.base.add(0x100084);
console.log('app-text hook @ ' + a);
Interceptor.attach(a, { onEnter(){}, onLeave(){} });
console.log('armed inside app __TEXT');