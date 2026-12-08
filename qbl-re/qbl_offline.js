/*
 * qbl_offline.js —— 离线回放：不连服务器也能进功能列表
 * ------------------------------------------------------------------------
 * 前置：qbl_early.js（中和反调试）+ 一份收割好的 /var/mobile/qbl_cache.json
 *
 * 做的事：
 *   1. 地标改写：0x133d44 / 0x133e18 处 x23 = 0 → 响应签名校验视为通过
 *   2. 记录当前请求动作（从请求体 JSON 的 path/action 拿）
 *   3. 响应解析出口（+[NSJSONSerialization JSONObjectWithData:options:error:]）
 *      直接返回缓存里的同路径应答 —— 完全跳过「解密 + 签名验证」两段密码学
 *   4. 把缓存里的 license_end / end / status 改造成"永久有效"
 *
 * 用法：
 *   frida -U -f quangblue.QBL-ESP-VLRM \
 *          -l out/qbl-re/qbl_early.js \
 *          -l out/qbl-re/qbl_offline.js --no-pause
 * 或 attach：
 *   frida -U -n QBL-ESP-VLRM -l out/qbl-re/qbl_early.js -l out/qbl-re/qbl_offline.js
 */

'use strict';

const CACHE_PATH = '/var/mobile/qbl_cache.json';
const FAR_END = 4102444799;              // 2099-12-31 23:59:59 UTC (epoch 秒)
const FAR_END_STR = '2099-12-31 23:59:59';

let CACHE = null;
let currentAction = null;
let returning = false;                   // 防止 hook 自递归

function loadCache() {
    try {
        const f = new File(CACHE_PATH, 'r');
        const txt = f.readAll();
        f.close();
        CACHE = JSON.parse(txt);
        console.log('[*] cache loaded: ' + Object.keys(CACHE).join(', '));
    } catch (e) {
        console.log('[!] 读不到 ' + CACHE_PATH + ' : ' + e);
        console.log('    先用 qbl_harvest.js 收割，再用 make_cache.py 生成，scp 到 /var/mobile/');
    }
}

/* 把授权字段改成永久 */
function immortalise(obj) {
    if (!obj || typeof obj !== 'object') return obj;
    for (const k of Object.keys(obj)) {
        const v = obj[k];
        if (v && typeof v === 'object') { immortalise(v); continue; }
        const lk = k.toLowerCase();
        if (lk === 'license_end' || lk === 'end' || lk === 'available_at' || lk === 'expires' || lk === 'expire') {
            obj[k] = (typeof v === 'number') ? FAR_END : FAR_END_STR;
        }
        if (lk === 'status') {
            if (typeof v === 'string') obj[k] = 'ok';
        }
        if (lk === 'license' && typeof v === 'string') obj[k] = 'ok';
    }
    return obj;
}

/* ---------------- 1. 地标改写 ---------------- */
const LANDMARKS = [
    { off: '0x133d44', reg: 'x23', note: 'v6 响应签名校验 -> 通过' },
    { off: '0x133e18', reg: 'x23', note: '校验结果二次判定 -> 通过' },
];

function armLandmarks() {
    const m = Process.findModuleByName('QBL-ESP-VLRM');
    if (!m) { setTimeout(armLandmarks, 50); return; }
    for (const l of LANDMARKS) {
        try {
            Interceptor.attach(m.base.add(ptr(l.off)), {
                onEnter() { this.context[l.reg] = ptr(0); }
            });
            console.log('[*] landmark ' + l.off + ' : ' + l.note);
        } catch (e) { console.log('[!] landmark ' + l.off + ' ' + e); }
    }
}

/* ---------------- 2. 请求侧：记录 action ---------------- */
function hookRequestSide() {
    const NSJSON = ObjC.classes.NSJSONSerialization;
    const ser = NSJSON['+ dataWithJSONObject:options:error:'];
    Interceptor.attach(ser.implementation, {
        onEnter(args) {
            if (returning) return;
            try {
                const o = new ObjC.Object(args[2]);
                const p = o.objectForKey_('path');
                const a = o.objectForKey_('action');
                const v = (!p.isNull()) ? p.toString() : (!a.isNull() ? a.toString() : null);
                if (v) { currentAction = v; console.log('[REQ] ' + v); }
            } catch (e) {}
        }
    });
}

/* ---------------- 3. 响应侧：直接喂缓存 ---------------- */
function pickCache(action) {
    if (!CACHE) return null;
    if (!action) return null;
    for (const k of Object.keys(CACHE)) {
        if (action.indexOf(k) >= 0 || k.indexOf(action) >= 0) return CACHE[k];
    }
    if (action.indexOf('renew') >= 0) return CACHE['/api/v6/auth/renew'] || CACHE['/api/v6/auth/login'];
    if (action.indexOf('license') >= 0) return CACHE['/api/v6/auth/license.time'];
    if (action.indexOf('profile') >= 0) return CACHE['/api/v6/auth/profile/list'];
    if (action.indexOf('vm') >= 0) return CACHE['/api/v6/auth/vm-compile'];
    return null;
}

function hookResponseSide() {
    const NSJSON = ObjC.classes.NSJSONSerialization;
    const parse = NSJSON['+ JSONObjectWithData:options:error:'];
    Interceptor.attach(parse.implementation, {
        onEnter(args) {
            this.inject = null;
            if (returning || !CACHE) return;
            const cached = pickCache(currentAction);
            if (!cached) return;
            try {
                const payload = immortalise(JSON.parse(JSON.stringify(cached)));
                const data = JSON.stringify(payload);
                // 用未挂钩的原始实现构造 NSDictionary，避免递归
                returning = true;
                const ns = NSString.alloc().initWithUTF8String_(data);
                const d = ns.dataUsingEncoding_(4);   // NSUTF8StringEncoding
                const dict = parse(d, 0, NULL);
                returning = false;
                this.inject = dict;
                console.log('[CACHE] ' + currentAction + ' -> 返回缓存应答 (' + data.length + 'B)');
            } catch (e) {
                returning = false;
                console.log('[!] inject failed: ' + e);
            }
        },
        onLeave(retval) {
            if (this.inject && !this.inject.isNull()) {
                try { retval.replace(this.inject); } catch (e) {}
            }
        }
    });
    console.log('[*] response side armed');
}

function main() {
    if (!ObjC.available) { console.log('[!] not ObjC'); return; }
    loadCache();
    armLandmarks();
    hookRequestSide();
    hookResponseSide();
    console.log('[*] offline mode ready —— 现在点登录，应完全走缓存');
}

setImmediate(main);
