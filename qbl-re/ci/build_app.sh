#!/bin/bash
# build_app.sh —— 编 App 主程序（打包成 tipa 的那层）
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/selfbuild"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="${OUT_DIR:-$ROOT/build}"
mkdir -p "$OUT"

clang++ \
  -arch arm64 \
  -O2 \
  -fobjc-arc -std=c++17 \
  -isysroot "$SDK" -miphoneos-version-min=14.0 \
  -I"$SRC" -I"$ROOT" \
  "$ROOT/app/main.mm" \
  "$ROOT/app/inject_libjailbreak.mm" \
  "$SRC/settings_view.mm" \
  -framework UIKit -framework Foundation \
  -o "$OUT/QBLESP"

echo "OK -> $OUT/QBLESP"
ls -la "$OUT/QBLESP"
