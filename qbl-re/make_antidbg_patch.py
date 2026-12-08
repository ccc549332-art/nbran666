#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
QBL-ESP-VLRM 反调试中和器（静态）
=================================

样本在 2474 处内联了 `svc #0x80`（裸系统调用，绕过 libc，所以 hook `ptrace()` 没用），
其中:
    x16 = 1            -> exit(0x6c)           自杀
    x0  = 26, x1 = 31  -> ptrace(PT_DENY_ATTACH) 反调试
    679 处 `brk #1`    -> 受控崩溃

本脚本把「exit 型 svc」全部改成 NOP，并把 `brk #1` 改成 NOP，
产物 = 可被 Frida/LLDB 正常调试（以及可 patch 其他逻辑）的二进制。

用法:
    python make_antidbg_patch.py <in_binary> <out_binary>

输出:
    <out_binary>          NOP 化后的二进制
    <out_binary>.noplist  被改写的文件偏移清单（便于回滚/审计）
"""

import sys
import struct

TEXT_OFF = 0x4000
TEXT_LEN = 0x21586C
TEXT_VA = 0x100004000
BASE = 0x100000000

NOP = b"\x1f\x20\x03\xd5"      # nop
SVC = b"\x01\x10\x00\xd4"      # svc #0x80
BRK = b"\x20\x00\x20\xd4"      # brk #1


def scan_svc(seg: bytes):
    """返回 [(file_off, x16)]，x16 为该 svc 之前最近一次 mov x16,#imm 的值。"""
    out = []
    i = 0
    n = len(seg)
    while True:
        i = seg.find(SVC, i)
        if i < 0:
            break
        if i % 4 == 0:
            # 往前最多 8 条指令找 mov x16, #imm / movz x16
            x16 = None
            for step in range(1, 9):
                o = i - step * 4
                if o < 0:
                    break
                w = struct.unpack_from("<I", seg, o)[0]
                # MOVZ X16, #imm  : 0xD2800000 | imm16<<5 | 16
                if (w & 0xFFE0001F) == 0xD2800010:
                    x16 = (w >> 5) & 0xFFFF
                    break
            out.append((i, x16))
        i += 1
    return out


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return
    src, dst = sys.argv[1], sys.argv[2]
    data = bytearray(open(src, "rb").read())

    seg = data[TEXT_OFF:TEXT_OFF + TEXT_LEN]
    patched = []

    # 1) exit 型 svc -> nop
    svcs = scan_svc(seg)
    exit_sites = [(i, x) for i, x in svcs if x == 1]
    for i, _ in exit_sites:
        data[TEXT_OFF + i:TEXT_OFF + i + 4] = NOP
        patched.append(("svc_exit", TEXT_VA + i, TEXT_OFF + i))

    # 2) brk #1 -> nop
    j = 0
    while True:
        j = seg.find(BRK, j)
        if j < 0:
            break
        if j % 4 == 0:
            data[TEXT_OFF + j:TEXT_OFF + j + 4] = NOP
            patched.append(("brk", TEXT_VA + j, TEXT_OFF + j))
        j += 1

    open(dst, "wb").write(bytes(data))
    with open(dst + ".noplist", "w") as f:
        f.write("kind\tva\tfile_off\n")
        for kind, va, off in patched:
            f.write("%s\t0x%x\t0x%x\n" % (kind, va, off))

    print("svc #0x80 total = %d, exit-type neutralized = %d" % (len(svcs), len(exit_sites)))
    print("brk #1 neutralized = %d" % (len(patched) - len(exit_sites)))
    print("wrote %s (+ .noplist, %d sites)" % (dst, len(patched)))


if __name__ == "__main__":
    main()
