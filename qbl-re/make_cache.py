#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 qbl_harvest.js 的日志整理成 qbl_offline.js 能吃的缓存文件。

用法:
    python make_cache.py harvest.log qbl_cache.json

输入行形如:
    ###QBL### {"seq":3,"kind":"json","path":"/api/v6/auth/login","data":"{...}"}
    （data 可能已经是对象，两种都兼容）

输出:  {"/api/v6/auth/login": {...}, "/api/v6/auth/vm-compile": {...}, ...}
      —— 同名路径保留最后一次（登录多次时以最新为准）
"""

import json
import sys


def main() -> None:
    if len(sys.argv) < 3:
        print(__doc__)
        return
    src, dst = sys.argv[1], sys.argv[2]

    cache = {}
    n = 0
    with open(src, encoding="utf-8", errors="replace") as f:
        for line in f:
            i = line.find("###QBL###")
            if i < 0:
                continue
            try:
                rec = json.loads(line[i + len("###QBL###"):].strip())
            except Exception:
                continue
            if rec.get("kind") != "json":
                continue
            path = rec.get("path") or "unknown"
            data = rec.get("data")
            if isinstance(data, str):
                try:
                    data = json.loads(data)
                except Exception:
                    continue
            if not isinstance(data, dict):
                continue
            cache[path] = data
            n += 1

    json.dump(cache, open(dst, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("harvested %d records -> %d paths" % (n, len(cache)))
    for k in cache:
        print("  " + k)


if __name__ == "__main__":
    main()
