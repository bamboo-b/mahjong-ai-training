#!/bin/sh
# 確認用 APK（Mortal probe 画面が起動する）を godot/build/mortal_probe.apk に書き出す。
# 先に sh godot/native/mortal/build.sh android を済ませておく。
# GODOT に Godot 4.7.2 のコンソール版 exe を指定できる（既定は Downloads の中の 4.7.2）。
# 署名はエディタ設定の debug keystore（%APPDATA%/Godot/keystores/debug.keystore）を使う。
set -e
here="$(cd "$(dirname "$0")" && pwd)"
proj="$(cd "$here/../.." && pwd)"
godot="${GODOT:-godot_console}"
[ -f "$proj/addons/mortal/bin/libmortal_gd.so" ] || { echo "libmortal_gd.so が無い（build.sh android を先に）"; exit 1; }
[ -f "$proj/models/mortal-s42.onnx" ] || { echo "models/mortal-s42.onnx が無い（build.sh で写す）"; exit 1; }
mkdir -p "$proj/build"
"$godot" --headless --path "$proj" --import
"$godot" --headless --path "$proj" --export-debug "Android" build/mahjong.apk
ls -l "$proj/build/mahjong.apk"
