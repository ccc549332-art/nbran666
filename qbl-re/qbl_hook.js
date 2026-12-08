/*
 * qbl_hook.js —— QBL-ESP-VLRM (Quang Blue AuthVM v6) 运行时侦察 / 绕过框架
 * ---------------------------------------------------------------------------
 * 目标进程: QBL-ESP-VLRM  (CFBundleIdentifier: quangblue.QBL-ESP-VLRM)
 * 前置:     先跑 qbl_early.js（反调试中和），否则 attach 会被 ptrace 判定后自杀
 *
 * 为什么这套脚本是必须的:
 *   这个壳的方法列表在 __objc_methlist 里几乎是空的，所有真实方法都是
 *   +load 里通过 class_replaceMethod(sel_registerName("xxx"), imp) 动态注入的，
 *   静态 class-dump 只能看到 +load。脚本第一步拦这两个符号，把
 *   「类名 / selector / IMP 偏移 / type encoding」全部打印出来 —— 一次运行
 *   就能还原完整类-方法表，也是后面所有定点 hook / patch 的地基。
 *
 * CONF 开关:
 *   dump       : 打印动态方法注入表（默认开）
 *   logAuth    : 打印鉴权模块关键函数的入参/返回（默认开）
 *   hardBypass : 强制把鉴权判定改成通过（默认关，先看清日志再开）
 */

'use strict';

const CONF = {
    dump: true,
    logAuth: true,
    hardBypass: false,
    namePattern: /(valid|verify|licen|auth|session|lease|active|expire|gate|unlock|ready|logged)/i,
};

const MODULE = 'QBL-ESP-VLRM';

/* Frida 17 移除了 Module.findExportByName，兼容两种写法 */
function findExport(name) {
    try { if (Module.findGlobalExportByName) return Module.findGlobalExportByName(name); } catch (e) {}
    try { return Module.findExportByName(null, name); } catch (e) {}
    return null;
}

function base() {
    const m = Process.findModuleByName(MODULE);
    if (!m) throw new Error('module not found: ' + MODULE);
    return m.base;
}

function off(addr, b) {
    try { return '0x' + addr.sub(b).toString(16); } catch (e) { return '?'; }
}

/* ------------------------------------------------------------------ *
 * 1. 动态方法注入表：class_replaceMethod / sel_registerName
 * ------------------------------------------------------------------ */
let injectHookDone = false;

function hookInjection() {
    let b = null;
    try { b = base(); } catch (e) {}

    const cr = findExport('class_replaceMethod');
    if (cr) {
        Interceptor.attach(cr, {
            onEnter(args) {
                try {
                    const cls = args[0], sel = args[1], imp = args[2], types = args[3];
                    let cname = '?';
                    try {
                        // class_t.data -> class_ro_t ; ro+24 = name
                        let ro = cls.add(32).readPointer().and(ptr('0xfffffffffffffff8'));
                        cname = ro.add(24).readPointer().readUtf8String();
                    } catch (e) {}
                    let sname = '?';
                    try { sname = sel.readUtf8String(); } catch (e) {}
                    let t = '';
                    try { t = types.readUtf8String(); } catch (e) {}
                    const bb = b || base();
                    console.log('[INJECT] ' + cname + '  ' + sname + '  imp=' + off(imp, bb) + '  types=' + t);
                } catch (e) { console.log('[INJECT] err ' + e); }
            }
        });
        console.log('[*] hooked class_replaceMethod');
    } else {
        console.log('[!] class_replaceMethod not found');
    }
    injectHookDone = true;
}

/* ------------------------------------------------------------------ *
 * 2. 鉴权模块定点钩子（偏移来自静态分析）
 * ------------------------------------------------------------------ */
const AUTH_FUNCS = {
    '0x0fab70': 'endpoint_router',
    '0x100084': 'device_status_parse',
    '0x10e408': 'credential_store',
    '0x1159c8': 'denial_classify',
    '0x122584': 'session_revalidate',
    '0x12cd64': 'authvm_dispatch',
    '0x132778': 'http_transport_tls',
    '0x134da8': 'server_error_map',
    '0x176cf0': 'session_integrity',
    '0x178410': 'lease_install',
    '0x17a900': 'credential_load_a',
    '0x182c88': 'credential_load_b',
    '0x18d5f8': 'credential_load_helper',
};

function hookAuthFuncs() {
    const b = base();
    for (const o of Object.keys(AUTH_FUNCS)) {
        try {
            Interceptor.attach(b.add(ptr(o)), {
                onEnter(args) {
                    this.tag = AUTH_FUNCS[o];
                    const pretty = [args[0], args[1], args[2]].map(a => {
                        try {
                            const s = a.readUtf8String();
                            if (s && /^[\x20-\x7e]{2,40}$/.test(s)) return '"' + s + '"';
                        } catch (e) {}
                        return a.toString();
                    }).join(', ');
                    console.log('[AUTH] -> ' + this.tag + '(' + pretty + ')');
                },
                onLeave(r) {
                    console.log('[AUTH] <- ' + this.tag + ' ret=' + r);
                }
            });
            console.log('[*] hooked ' + AUTH_FUNCS[o] + ' @ ' + o);
        } catch (e) {
            console.log('[!] hook failed ' + o + ': ' + e);
        }
    }
}

/* ------------------------------------------------------------------ *
 * 3. 门禁替换：命中正则且返回 BOOL/char 的实例方法一律返回 1
 * ------------------------------------------------------------------ */
function forceGates() {
    const b = base();
    let n = 0;
    for (const name in ObjC.classes) {
        let c;
        try { c = ObjC.classes[name]; } catch (e) { continue; }
        let methods;
        try { methods = c.$ownMethods; } catch (e) { continue; }
        for (const sig of methods) {
            if (sig[0] !== '-') continue;
            const sel = sig.slice(2);
            if (!CONF.namePattern.test(sel)) continue;
            if (/^(set|init|dealloc|copy|mutableCopy|description)/.test(sel)) continue;
            let imp, types;
            try {
                const m = ObjC.api.class_getInstanceMethod(
                    ObjC.api.objc_getClass(name), ObjC.api.sel_registerName(sel));
                imp = ObjC.api.method_getImplementation(m);
                types = ObjC.api.method_getTypeEncoding(m).readUtf8String();
            } catch (e) { continue; }
            if (!imp || imp.isNull()) continue;
            if (types[0] !== 'B' && types[0] !== 'c') continue;
            try {
                Interceptor.attach(imp, {
                    onLeave(r) { try { r.replace(ptr(1)); } catch (e) {} }
                });
                console.log('[FORCE] ' + name + ' -' + sel + ' @' + off(imp, b) + ' -> 1');
                n++;
            } catch (e) {}
        }
    }
    console.log('[*] forced ' + n + ' gate methods to TRUE');
}

/* ------------------------------------------------------------------ *
 * 4. 决定性地标（v6 响应签名校验）
 * ------------------------------------------------------------------ *
 *   0x100133d34  cmp  x23, #0        ; x23 = 校验结果对象 (NSError*)，nil = 通过
 *   0x100133d38  cset w19, eq
 *   0x100133d44  cbnz x23, 0x100133dfc
 *   0x100133e18  cbnz x23, 0x100134b34
 *   0x100133e50  cbz  w19, 0x100134bb0
 */
const LANDMARKS = [
    { off: '0x133d44', reg: 'x23', note: 'v6 响应签名校验 -> 通过' },
    { off: '0x133e18', reg: 'x23', note: '校验结果二次判定 -> 通过' },
];

function hookLandmarks() {
    const b = base();
    for (const l of LANDMARKS) {
        try {
            Interceptor.attach(b.add(ptr(l.off)), {
                onEnter() { this.context[l.reg] = ptr(0); }
            });
            console.log('[*] landmark ' + l.off + ' : ' + l.note);
        } catch (e) {
            console.log('[!] landmark ' + l.off + ' failed: ' + e);
        }
    }
}

/* ------------------------------------------------------------------ *
 * 5. 启动
 * ------------------------------------------------------------------ */
function main() {
    if (!injectHookDone) {
        try { hookInjection(); } catch (e) { console.log('[!] inject hook retry: ' + e); }
    }
    // spawn 早期 ObjC bridge 还没就绪
    if (typeof ObjC === 'undefined' || !ObjC.available) {
        setTimeout(main, 100);
        return;
    }
    console.log('[*] base = ' + base());
    if (CONF.logAuth) hookAuthFuncs();
    if (CONF.hardBypass) hookLandmarks();

    setTimeout(() => {
        if (CONF.hardBypass) forceGates();
        else console.log('[*] recon only. 把 CONF.hardBypass 改成 true 再跑一次即启用强制通过。');
    }, 3000);
}

function waitModule(cb, tries) {
    tries = tries || 0;
    if (Process.findModuleByName(MODULE)) { cb(); return; }
    if (tries > 1200) { console.log('[!] module never loaded'); return; }
    setTimeout(() => waitModule(cb, tries + 1), 50);
}

setImmediate(() => {
    if (!injectHookDone) {
        try { hookInjection(); } catch (e) { console.log('[!] inject hook retry: ' + e); }
    }
    waitModule(main);
});
