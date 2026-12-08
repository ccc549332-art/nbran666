#!/bin/bash
# build_payload.sh —— 编 payload dylib（要注入进游戏的那部分）
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/selfbuild"
IMGUI="${IMGUI_DIR:-$ROOT/../imgui}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="${OUT_DIR:-$ROOT/build}"
mkdir -p "$OUT"

echo "SDK   = $SDK"
echo "SRC   = $SRC"
echo "IMGUI = $IMGUI"

clang++ \
  -arch arm64 \
  -dynamiclib \
  -O2 \
  -fobjc-arc -std=c++17 \
  -isysroot "$SDK" -miphoneos-version-min=14.0 \
  -I"$SRC" -I"$IMGUI" -I"$IMGUI/backends" -I"$ROOT" \
  "$ROOT/payload_entry.mm" \
  "$SRC/esp.mm" \
  "$SRC/overlay.mm" \
  "$SRC/aimbot.mm" \
  "$SRC/aimbot_touch.mm" \
  "$SRC/items.mm" \
  "$SRC/projectile.mm" \
  "$SRC/visibility.mm" \
  "$SRC/scanner.cpp" \
  "$SRC/settings_glue.mm" \
  "$IMGUI/imgui.cpp" \
  "$IMGUI/imgui_draw.cpp" \
  "$IMGUI/imgui_tables.cpp" \
  "$IMGUI/imgui_widgets.cpp" \
  "$IMGUI/backends/imgui_impl_metal.mm" \
  -framework UIKit -framework Foundation \
  -framework Metal -framework MetalKit -framework QuartzCore \
  -o "$OUT/libespcustom.dylib"

echo "OK -> $OUT/libespcustom.dylib"
ls -la "$OUT/libespcustom.dylib"
