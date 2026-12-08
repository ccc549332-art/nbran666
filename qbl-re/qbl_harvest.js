/*
 * qbl_harvest.js —— 用你手上那张正版卡密，把「离线化」需要的东西一次性收全
 * ------------------------------------------------------------------------
 * 收割目标（全部在客户端明文可拿到，不需要破解服务端）：
 *   1. /api/v6/auth/login        的 解密后 JSON   → license / session_id / lease / license_end
 *   2. /api/v6/auth/license.time 的 解密后 JSON   → 到期时间
 *   3. /api/v6/auth/profile/list 的 解密后 JSON   → 你账号的 profile 列表
 *   4. /api/v6/auth/vm-compile   的 解密后 JSON   → vm_seed / vm_iv / vm_tag / vm_ct / recipe_version
 *      ↑ 这是本体：服务端编译好的"游戏适配配方"（偏移/特征码 → 字节码），离线能不能跑全看它
 *   5. App Group 里的 credential.v6 / device.v6 / authlease.v6 / launch.v6 落盘文件
 *
 * 原理：服务端响应虽然是 sig+加密的，但客户端总要在本地解密后交给
 *       +[NSJSONSerialization JSONObjectWithData:options:error:] 去解析。
 *       在这一层拦，拿到的就是明文 JSON —— 不需要碰任何密码学。
 *
 * 用法（先正常登录，并且点一次"开始/启动功能"让 vm-compile 真的发生）:
 *   frida -U -n QBL-ESP-VLRM -l out/qbl-re/qbl_early.js -l out/qbl-re/qbl_harvest.js 2>&1 | tee harvest.log
 *
 * 产物：harvest.log 里以 "###QBL###" 开头的行为资产，形如
 *   ###QBL### {"kind":"json","path":"/api/v6/auth/vm-compile","data":{...}}
 * 把每一行后面那段 JSON 抠出来，按 kind/path 存成文件，喂给 qbl_offline.js。
 */

'use strict';

const MODULE = 'QBL-ESP-VLRM';
const MARK = '###QBL###';

const INTEREST = [
    'vm_ct', 'vm_seed', 'vm_iv', 'vm_tag', 'recipe_version',
    'license', 'license_end', 'end', 'session_id', 'launch_id', 'lease',
    'status', 'profile', 'profiles', 'modes', 'level', 'audience',
    'sid', 'binding', 'generation', 'epoch'
];

let inParse = false;
let seen = 0;

function base() {
    const m = Process.findModuleByName(MODULE);
    return m ? m.base : null;
}

function nsDataToString(obj) {
    try {
        const d = new ObjC.Object(obj);
        const n = d.length();
        if (n <= 0 || n > 4 * 1024 * 1024) return null;
        const raw = d.bytes().readByteArray(n);
        return String.fromCharCode.apply(null, new Uint8Array(raw));
    } catch (e) { return null; }
}

function objToJson(o) {
    try {
        const dict = new ObjC.Object(o);
        const NSJSON = ObjC.classes.NSJSONSerialization;
        const d = NSJSON['+ dataWithJSONObject:options:error:'](dict, 0, NULL);
        if (d.isNull()) return null;
        return nsDataToString(d.handle);
    } catch (e) { return null; }
}

function looksInteresting(json) {
    if (!json || json.length < 8) return false;
    let hits = 0;
    for (const k of INTEREST) if (json.indexOf('"' + k + '"') >= 0) hits++;
    return hits >= 2;
}

function guessPath(json) {
    // 请求体里通常带 path/action；响应里没有，就按特征猜
    let m = json.match(/"path"\s*:\s*"([^"]+)"/);
    if (m) return m[1];
    m = json.match(/"action"\s*:\s*"([^"]+)"/);
    if (m) return m[1];
    if (json.indexOf('"vm_ct"') >= 0) return '/api/v6/auth/vm-compile';
    if (json.indexOf('"license_end"') >= 0 || json.indexOf('"modes"') >= 0) return '/api/v6/auth/license.time';
    if (json.indexOf('"profiles"') >= 0) return '/api/v6/auth/profile/list';
    if (json.indexOf('"lease"') >= 0 && json.indexOf('"session_id"') >= 0) return '/api/v6/auth/login';
    return 'unknown';
}

function hookJSON() {
    const NSJSON = ObjC.classes.NSJSONSerialization;
    if (!NSJSON) { console.log('[!] NSJSONSerialization not found'); return; }

    // 解析入口：onEnter 拿原始 data（请求体 or 解密后的响应体），onLeave 拿解析结果
    const parse = NSJSON['+ JSONObjectWithData:options:error:'];
    Interceptor.attach(parse.implementation, {
        onEnter(args) {
            this.raw = inParse ? null : nsDataToString(args[2]);
            this.wasIn = inParse;
            inParse = true;
        },
        onLeave(retval) {
            inParse = this.wasIn;
            if (!this.raw) return;
            if (!looksInteresting(this.raw)) return;

            const path = guessPath(this.raw);
            seen++;
            console.log(MARK + ' ' + JSON.stringify({
                seq: seen, kind: 'json_in', path: path, len: this.raw.length
            }));
            console.log(MARK + ' ' + JSON.stringify({
                seq: seen, kind: 'json', path: path, data: this.raw
            }));
        }
    });
    console.log('[*] hooked +[NSJSONSerialization JSONObjectWithData:options:error:]');
}

/* 落盘文件收割：App Group 容器 + Documents */
function dumpContainers() {
    try {
        const NSHomeDirectory = ObjC.classes.NSHomeDirectory;
        const home = new ObjC.Object(NSHomeDirectory()).toString();
        const fm = ObjC.classes.NSFileManager.defaultManager();
        const walk = (dir, depth) => {
            if (depth > 3) return;
            const items = fm.contentsOfDirectoryAtPath_error_(dir, NULL);
            if (items.isNull()) return;
            const n = items.count();
            for (let i = 0; i < n; i++) {
                const name = items.objectAtIndex_(i).toString();
                const full = dir + '/' + name;
                const isDir = alloc_p(0);
                console.log(MARK + ' ' + JSON.stringify({ kind: 'file', path: full }));
                walk(full, depth + 1);
            }
        };
        console.log(MARK + ' ' + JSON.stringify({ kind: 'home', path: home }));
        walk(home + '/Documents', 0);
        walk(home + '/Library/Application Support', 0);
    } catch (e) { console.log('[!] container walk failed: ' + e); }
}

/* App Group 路径（entitlements 里是 group.quangblue.QBL-ESP） */
function dumpAppGroup() {
    try {
        const fm = ObjC.classes.NSFileManager.defaultManager();
        const root = '/var/mobile/Containers/Shared/AppGroup';
        const subs = fm.contentsOfDirectoryAtPath_error_(root, NULL);
        if (subs.isNull()) return;
        for (let i = 0; i < subs.count(); i++) {
            const p = root + '/' + subs.objectAtIndex_(i).toString();
            const meta = p + '/.com.apple.mobile_container_manager.metadata.plist';
            const d = ObjC.classes.NSDictionary.dictionaryWithContentsOfFile_(meta);
            if (d.isNull()) continue;
            const ident = d.objectForKey_('MCMMetadataIdentifier');
            if (ident.isNull()) continue;
            const s = ident.toString();
            if (s.indexOf('quangblue') >= 0) {
                console.log(MARK + ' ' + JSON.stringify({ kind: 'appgroup', id: s, path: p }));
                const items = fm.contentsOfDirectoryAtPath_error_(p, NULL);
                for (let k = 0; k < items.count(); k++) {
                    console.log(MARK + ' ' + JSON.stringify({
                        kind: 'file', path: p + '/' + items.objectAtIndex_(k).toString()
                    }));
                }
            }
        }
    } catch (e) { console.log('[!] appgroup walk failed: ' + e); }
}

function alloc_p(v) { return Memory.alloc(8); }

function main() {
    if (typeof ObjC === 'undefined' || !ObjC.available) { setTimeout(main, 100); return; }
    console.log('[*] harvest start, base=' + base());
    hookJSON();
    setTimeout(() => { dumpContainers(); dumpAppGroup(); }, 1500);
    console.log('[*] 现在用卡密正常登录，并点一次"启动功能"，让 vm-compile 真正发生');
}

setImmediate(main);
