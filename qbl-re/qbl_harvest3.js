/*
 * qbl_harvest3.js —— 全量抓取（无递归版）
 * v2 崩在递归：钩子里又去调被钩的同一个方法（dataWithJSONObject -> 自己）。
 * 这一版只用 -description / 原始 NSData 读取，绝不在钩子里回调用被钩的方法。
 */
'use strict';

const MARK = '###QBL3###';
function S(o) { try { send(MARK + JSON.stringify(o)); } catch (e) {} }
function cut(s, n) { s = String(s); return s.length > n ? s.slice(0, n) + '...(' + s.length + ')' : s; }

function dataHead(d) {
    try {
        const o = new ObjC.Object(d);
        const len = o.length();
        if (len <= 0 || len > 8388608) return null;
        const take = Math.min(len, 8192);
        const u8 = new Uint8Array(o.bytes().readByteArray(take));
        let s = '';
        for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
        return { len: len, head: s };
    } catch (e) { return null; }
}

function main() {
    if (typeof ObjC === 'undefined' || !ObjC.available) { setTimeout(main, 150); return; }
    const NSJSON = ObjC.classes.NSJSONSerialization;

    try {
        const parse = NSJSON['+ JSONObjectWithData:options:error:'];
        Interceptor.attach(parse.implementation, {
            onEnter(args) {
                this.d = dataHead(args[2]);
                if (this.d) S({ ev: 'parse_in', len: this.d.len, head: cut(this.d.head, 1200) });
            },
            onLeave(retval) {
                if (retval.isNull()) { S({ ev: 'parse_out', val: 'nil' }); return; }
                try { S({ ev: 'parse_out', desc: cut(new ObjC.Object(retval).toString(), 6000) }); }
                catch (e) { S({ ev: 'parse_out', desc: '?' }); }
            }
        });
        S({ ev: 'hook', what: 'json.parse' });
    } catch (e) { S({ ev: 'err', what: 'parse', msg: String(e) }); }

    try {
        const cls = ObjC.classes.NSURLSession;
        const m = cls['- dataTaskWithRequest:completionHandler:'];
        if (m) {
            Interceptor.attach(m.implementation, {
                onEnter(args) {
                    try {
                        const req = new ObjC.Object(args[2]);
                        const url = req.URL() ? req.URL().toString() : '?';
                        const meth = req.HTTPMethod() ? req.HTTPMethod().toString() : '?';
                        const body = req.HTTPBody();
                        const bh = body.isNull() ? null : dataHead(body.handle);
                        S({ ev: 'req', url: url, method: meth, body: bh ? cut(bh.head, 6000) : null });
                    } catch (e) { S({ ev: 'req_err', msg: String(e) }); }
                }
            });
            S({ ev: 'hook', what: 'nsurlsession' });
        }
    } catch (e) { S({ ev: 'err', what: 'datatask', msg: String(e) }); }

    setTimeout(() => {
        try {
            const home = new ObjC.Object(ObjC.classes.NSHomeDirectory()).toString();
            const fm = ObjC.classes.NSFileManager.defaultManager();
            ['/Documents', '/Library', '/Library/Application Support', '/Library/Preferences'].forEach(p => {
                const e = fm.contentsOfDirectoryAtPath_error_(home + p, NULL);
                if (e.isNull()) return;
                for (let i = 0; i < e.count(); i++)
                    S({ ev: 'file', path: home + p + '/' + e.objectAtIndex_(i).toString() });
            });
        } catch (e) {}
    }, 2500);

    S({ ev: 'ready' });
}

setImmediate(main);
