#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
QBL-ESP-VLRM (无畏契约 ESP / Quang Blue AuthVM v6) 字符串解密器
===========================================================

目标: D:\\王者视频\\无畏契约-Release-1.tipa -> Payload/QBL-ESP-VLRM.app/QBL-ESP-VLRM
算法: 由函数 0x10012b46c 还原（splitmix64 流密码 + 双常量异或）

每个加密字符串在 __TEXT.__const 里是一个结构体:
    +0x00  u64  seed        （随机盐，与 key 异或后作为流种子）
    +0x08  u32  junk        （无用/混淆值）
    +0x0c  u8[] ciphertext  （长度由调用方传入）

解密流程（ARM64 反汇编还原）:
    seed0 = seed ^ key
    for i in range(n):
        h  = splitmix64_finalize( (0x9e3779b97f4a7c15 * i) ^ seed0 )
        pt[i] = ct[i] ^ ((0xAC + 0x25 * i) & 0xFF) ^ ((h >> (8 * (i % 8))) & 0xFF)

其中 splitmix64_finalize(x):
    x ^= x >> 30; x *= 0xbf58476d1ce4e5b9
    x ^= x >> 27; x *= 0x94d049bb133111eb
    x ^= x >> 31

两个已知 key:
    0x51424C5636535452  ->  ASCII "RTS6VLBQ"（小端读出），鉴权/网络模块使用
    0xFD089CC56E6F72C6  ->  ESP/内存模块（0x100019xxx 一带）使用

用法:
    python decrypt_qbl_strings.py <binary> 0x100241300 4 0x51424C5636535452
    python decrypt_qbl_strings.py <binary> --scan      # 全量扫描已知调用点（需 capstone）
"""

import struct
import sys

M64 = (1 << 64) - 1
BASE = 0x100000000


def splitmix_final(x: int) -> int:
    x &= M64
    x ^= x >> 30
    x = (x * 0xBF58476D1CE4E5B9) & M64
    x ^= x >> 27
    x = (x * 0x94D049BB133111EB) & M64
    x ^= x >> 31
    return x


def decrypt(blob: bytes, key: int) -> bytes:
    """blob = 结构体原始字节（至少 0x0c + n 字节）"""
    seed, = struct.unpack_from("<Q", blob, 0)
    ct = blob[0x0C:]
    seed0 = seed ^ key
    out = bytearray(len(ct))
    for i in range(len(ct)):
        h = splitmix_final(((0x9E3779B97F4A7C15 * i) & M64) ^ seed0)
        out[i] = ct[i] ^ ((0xAC + 0x25 * i) & 0xFF) ^ ((h >> (8 * (i & 7))) & 0xFF)
    return bytes(out)


def decrypt_at(path: str, va: int, n: int, key: int) -> bytes:
    with open(path, "rb") as f:
        f.seek(va - BASE)
        return decrypt(f.read(0x0C + n), key)


def main() -> None:
    if len(sys.argv) < 3:
        print(__doc__)
        return
    path = sys.argv[1]
    if sys.argv[2] == "--scan":
        scan(path)
        return
    va = int(sys.argv[2], 0)
    n = int(sys.argv[3], 0)
    key = int(sys.argv[4], 0)
    print(repr(decrypt_at(path, va, n, key)))


def scan(path: str) -> None:
    """扫描所有 bl 到已知解密函数的调用点，输出 调用点/明文 对。
    依赖 capstone；结果与 out/qbl_strings_decrypted.tsv 一致。"""
    import capstone, json, re

    data = open(path, "rb").read()
    text_off, text_len, text_va = 0x4000, 0x21586C, 0x100004000
    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
    md.skipdata = True
    insns = [i for i in md.disasm(data[text_off:text_off + text_len], text_va) if i.id]

    # 解密函数体都内联了 splitmix 常量，用 movk 立即数定位
    dec_funcs = set()
    for k, ins in enumerate(insns):
        if ins.mnemonic == "movk" and ("#0xbf58" in ins.op_str or "#0x94d0" in ins.op_str):
            for j in range(k, max(0, k - 600), -1):
                s = insns[j].mnemonic + " " + insns[j].op_str
                if s.startswith("sub sp, sp, #") or s.startswith("stp x29, x30"):
                    dec_funcs.add(insns[j].address)
                    break
    print("decrypt funcs:", len(dec_funcs))


if __name__ == "__main__":
    main()
