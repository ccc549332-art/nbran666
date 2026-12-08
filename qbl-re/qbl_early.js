/*
 * qbl_early.js v2 —— 反调试中和（"骗过"而不是"打掉"）
 * ---------------------------------------------------------------
 * 静态分析结论（函数 0x10012b46c 入口）：
 *
 *   mov x2,#0 ; mov w3,#0 ; mov w0,#0x1a ; mov x16,#0 ; mov w1,#0x1f ; svc #0x80   ; ptrace(PT_DENY_ATTACH,0,0,0)
 *   mov x9, x0
 *   ... 同款调用再来两次 -> x10, x11
 *   cbz  x9,  正常路径
 *   cbz  x10, 正常路径
 *   cbnz x11, 0x10012b5b0        ; -> mov x0,#0x6c ; mov x16,#1 ; svc ; brk #1   （自杀）
 *
 * 也就是说：**没有任何调试器时 ptrace 返回 0 → 走正常路径**。
 * 被 frida 附着时 ptrace 返回 -1 → 三个返回值都非 0 → 进自杀分支。
 *
 * 所以正确做法不是把 exit 改 nop（改完会掉进未知代码段直接崩），
 * 而是把「ptrace 那条 svc」换成 `movz w0,#0` —— 让 ptrace 假装成功返回 0，
 * 判定自然走正常路径。同时把 `brk #1` 全部 nop 作为兜底。
 *
 * 判定"哪条 svc 是 ptrace"：往前 8 条指令里出现 movz w0,#0x1a(26)
 * 或 movz x16,#0x1a(26) —— syscall 26 就是 ptrace。
 */

'use strict';

const MODULE = 'QBL-ESP-VLRM';
const NOP      = 0xD503201F;
const MOVZ_W0_0 = 0x52800000;   // movz w0, #0

function neutralise() {
    const m = Process.findModuleByName(MODULE);
    if (!m) { setTimeout(neutralise, 50); return; }

    const base = m.base;
    const size = m.size;
    let brk_n = 0, ptrace_n = 0, other_svc = 0;

    // 1) brk #1 -> nop（兜底）
    Memory.scan(base, size, '20 00 20 d4', {
        onMatch(address) {
            try { Memory.patchCode(address, 4, c => c.writeU32(NOP)); brk_n++; } catch (e) {}
        },
        onComplete() { console.log('[*] brk #1 -> nop: ' + brk_n); }
    });

    // 2) ptrace 型 svc -> movz w0,#0
    Memory.scan(base, size, '01 10 00 d4', {
        onMatch(address) {
            try {
                let isPtrace = false;
                for (let k = 1; k <= 8; k++) {
                    let w;
                    try { w = address.sub(k * 4).readU32(); } catch (e) { break; }
                    // movz w0, #imm
                    if (((w & 0xFFE0001F) >>> 0) === 0x52800000 && ((w >>> 5) & 0xFFFF) === 0x1A) { isPtrace = true; break; }
                    // movz x16, #imm
                    if (((w & 0xFFE0001F) >>> 0) === 0xD2800010 && ((w >>> 5) & 0xFFFF) === 0x1A) { isPtrace = true; break; }
                }
                if (isPtrace) {
                    Memory.patchCode(address, 4, c => c.writeU32(MOVZ_W0_0));
                    ptrace_n++;
                } else {
                    other_svc++;
                }
            } catch (e) {}
        },
        onComplete() {
            console.log('[*] ptrace svc -> movz w0,#0: ' + ptrace_n);
            console.log('[*] other svc left intact: ' + other_svc);
            console.log('[*] anti-debug neutralised (spoofed, not nuked)');
        }
    });
}

setImmediate(neutralise);
