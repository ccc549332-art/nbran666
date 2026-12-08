/*
 * qbl_harvest2.js —— 无过滤全量抓包（JSON 层 + URLSession 层）
 * 目的：不猜字段，把所有 JSON 解析/序列化、所有请求 URL/body 全部打出来，
 *       再从里面挑 login / renew / vm-compile。
 * 所有输出走 send()，保证能被 host 侧写进日志文件。
 */
'use strict';

const MARK = '###QBL2###';

function S(obj) {
    try { send(MARK + JSON.stringify(obj)); } catch (e) {}
}

function str(v, n) {
    try {
        const s = String(v);
        return s.length > n ? s.slice(0, n) + '...(' + s.length + ')' : s;
    } catch (e) { return '?'; }
}

function nsDataToStr(d) {
    try {
        const o = new ObjC.Object(d);
        const len = o.length();
        if (len <= 0 || len > 4194304) return null;
        const buf = o.bytes().readByteArray(Math.min(len, 4096));
        const u8 = new Uint8Array(buf);
        let s = '';
        for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
        return s;
    } catch (e) { return null; }
}

function main() {
    if (typeof ObjC === 'undefined' || !ObjC.available) { setTimeout(main, 100); return; }
    const NSJSON = ObjC.classes.NSJSONSerialization;

    /* 1) 解析：+[NSJSONSerialization JSONObjectWithData:options:error:] */
    try {
        const parse = NSJSON['+ JSONObjectWithData:options:error:'];
        Interceptor.attach(parse.implementation, {
            onEnter(args) {
                const s = nsDataToStr(args[2]);
                if (s) S({ ev: 'parse_in', len: s.length, head: str(s, 400) });
            },
            onLeave(retval) {
                if (retval.isNull()) return;
                try {
                    const d = NSJSON['+ dataWithJSONObject:options:error:'](new ObjC.Object(retval), 0, NULL);
                    const s = d.isNull() ? null : nsDataToStr(d.handle);
                    if (s) S({ ev: 'parse_out', json: s });
                } catch (e) {}
            }
        });
        S({ ev: 'hook', what: 'NSJSONSerialization.parse' });
    } catch (e) { S({ ev: 'err', what: 'parse hook', msg: String(e) }); }

    /* 2) 序列化：+[NSJSONSerialization dataWithJSONObject:options:error:] */
    try {
        const ser = NSJSON['+ dataWithJSONObject:options:error:'];
        Interceptor.attach(ser.implementation, {
            onEnter(args) {
                try {
                    const o = new ObjC.Object(args[2]);
                    if (!o.$className || o.$className.indexOf('NSConcrete') < 0 && o.$className.indexOf('Dictionary') < 0 && o.$className.indexOf('Array') < 0) {
                        // 仍然打印，只是标记类型
                    }
                    const d = NSJSON['+ dataWithJSONObject:options:error:'](o, 0, NULL);
                    const s = d.isNull() ? null : nsDataToStr(d.handle);
                    if (s) S({ ev: 'ser_out', json: s });
                } catch (e) {}
            }
        });
        S({ ev: 'hook', what: 'NSJSONSerialization.serialize' });
    } catch (e) { S({ ev: 'err', what: 'ser hook', msg: String(e) }); }

    /* 3) 请求：-[NSURLSession dataTaskWithRequest:completionHandler:] */
    try {
        const cls = ObjC.classes.NSURLSession;
        const m = cls['- dataTaskWithRequest:completionHandler:'];
        if (m) {
            Interceptor.attach(m.implementation, {
                onEnter(args) {
                    try {
                        const req = new ObjC.Object(args[2]);
                        const url = req.URL().toString();
                        const meth = req.HTTPMethod() ? req.HTTPMethod().toString() : '?';
                        const body = req.HTTPBody();
                        const bs = body.isNull() ? null : nsDataToStr(body.handle);
                        S({ ev: 'req', url: url, method: meth, body: bs ? str(bs, 3000) : null });
                    } catch (e) { S({ ev: 'err', what: 'req', msg: String(e) }); }
                }
            });
            S({ ev: 'hook', what: 'NSURLSession.dataTask' });
        }
    } catch (e) { S({ ev: 'err', what: 'datatask hook', msg: String(e) }); }

    /* 4) 落盘文件：Documents / Application Support / App Group */
    setTimeout(() => {
        try {
            const home = new ObjC.Object(ObjC.classes.NSHomeDirectory()).toString();
            const fm = ObjC.classes.NSFileManager.defaultManager();
            const entries = fm.contentsOfDirectoryAtPath_error_(home + '/Documents', NULL);
            if (!entries.isNull()) {
                for (let i = 0; i < entries.count(); i++)
                    S({ ev: 'file', path: home + '/Documents/' + entries.objectAtIndex_(i).toString() });
            }
            const lib = fm.contentsOfDirectoryAtPath_error_(home + '/Library/Application Support', NULL);
            if (!lib.isNull()) {
                for (let i = 0; i < lib.count(); i++)
                    S({ ev: 'file', path: home + '/Library/Application Support/' + lib.objectAtIndex_(i).toString() });
            }
        } catch (e) {}
    }, 2500);

    S({ ev: 'ready' });
}

setImmediate(main);
