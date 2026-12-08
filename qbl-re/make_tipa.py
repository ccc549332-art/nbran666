#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
make_tipa.py —— 把编译产物打包成 .tipa（跟原版一个结构）

用法:
    python make_tipa.py <app_binary> <payload_dylib> [输出名]

需要的输入:
    app_binary    : 编译出来的 App 可执行文件（QBLESP）
    payload_dylib : 注入游戏用的 dylib（libespcustom.dylib）

输出:
    Payload/QBLESP.app/... 打成 QBLESP-Release-1.tipa
"""

import os, sys, shutil, zipfile

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC_APP = os.path.join(ROOT, "app")           # Info.plist / main.mm 所在
OUT = os.path.join(ROOT, "build")


def main() -> None:
    if len(sys.argv) < 3:
        print(__doc__)
        return
    binary, dylib = sys.argv[1], sys.argv[2]
    name = sys.argv[3] if len(sys.argv) > 3 else "QBLESP-Release-1"

    app = os.path.join(OUT, "Payload", "QBLESP.app")
    if os.path.isdir(os.path.join(OUT, "Payload")):
        shutil.rmtree(os.path.join(OUT, "Payload"))
    os.makedirs(app, exist_ok=True)

    # 1) 可执行文件
    shutil.copy2(binary, os.path.join(app, "QBLESP"))
    os.chmod(os.path.join(app, "QBLESP"), 0o755)

    # 2) Info.plist
    shutil.copy2(os.path.join(SRC_APP, "Info.plist"), os.path.join(app, "Info.plist"))

    # 3) payload dylib（注入游戏用）
    shutil.copy2(dylib, os.path.join(app, "libespcustom.dylib"))

    # 4) PkgInfo / 图标（有就带上）
    open(os.path.join(app, "PkgInfo"), "w").write("APPL????")
    for icon in ("AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"):
        p = os.path.join(SRC_APP, icon)
        if os.path.exists(p):
            shutil.copy2(p, os.path.join(app, icon))

    # 5) 打 zip（.tipa 本质就是 zip）
    tipa = os.path.join(OUT, name + ".tipa")
    with zipfile.ZipFile(tipa, "w", zipfile.ZIP_DEFLATED) as z:
        for dirpath, _, files in os.walk(os.path.join(OUT, "Payload")):
            for f in files:
                full = os.path.join(dirpath, f)
                rel = os.path.relpath(full, OUT)
                z.write(full, rel)

    print("OK ->", tipa)
    print("结构:")
    for dirpath, _, files in os.walk(os.path.join(OUT, "Payload")):
        for f in files:
            print("   ", os.path.relpath(os.path.join(dirpath, f), OUT))


if __name__ == "__main__":
    main()
