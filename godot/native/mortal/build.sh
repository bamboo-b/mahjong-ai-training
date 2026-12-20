#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Mortal の GDExtension をビルドし、Godot プロジェクト（godot/）に置く。モデルも写す。
#
#   sh godot/native/mortal/build.sh [windows|android|all]   （省略すると all）
#
# 置き場所（どれも git には入れない）:
#   godot/addons/mortal/bin/mortal_gd.dll       Windows（エディタ・PC で動かす用）
#   godot/addons/mortal/bin/libmortal_gd.so     Android arm64-v8a
#   godot/models/mortal-s42.onnx                モデル（APK に詰める）
#   godot/models/riichi-4p-2612.safetensors     Miai（Mikiri）のモデル（同上）
#
# 要るもの:
#   Windows: Rust（MSVC）
#   Android: rustup target add aarch64-linux-android と Android NDK
#            （ANDROID_NDK_HOME。無ければ %LOCALAPPDATA%/Android/Sdk/ndk/ の一番新しいもの）
# モデルは MORTAL_MODEL（無ければ mobile/model/mortal-s42.onnx）から写す。
set -e
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
bin="$repo/godot/addons/mortal/bin"
what="${1:-all}"
mkdir -p "$bin"
cd "$here"

build_windows() {
  cargo build --release --lib
  cp target/release/mortal_gd.dll "$bin/"
  ls -l "$bin/mortal_gd.dll"
}

build_android() {
  ndk="${ANDROID_NDK_HOME:-}"
  if [ -z "$ndk" ]; then
    sdk="${ANDROID_HOME:-$(cygpath -u "${LOCALAPPDATA}")/Android/Sdk}"
    ndk="$(ls -d "$sdk"/ndk/*/ 2>/dev/null | sort -V | tail -1)"
  fi
  [ -d "$ndk" ] || { echo "Android NDK が見つからない（ANDROID_NDK_HOME を設定する）"; exit 1; }
  tc="$ndk/toolchains/llvm/prebuilt/windows-x86_64/bin"
  [ -d "$tc" ] || tc="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
  ext=""; [ -f "$tc/aarch64-linux-android24-clang.cmd" ] && ext=".cmd"
  # API 24（Android 7.0）以上。tract の arm64 用アセンブリも cc クレート経由でこの clang で組む
  export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$tc/aarch64-linux-android24-clang$ext"
  export CC_aarch64_linux_android="$tc/aarch64-linux-android24-clang$ext"
  export CXX_aarch64_linux_android="$tc/aarch64-linux-android24-clang++$ext"
  export AR_aarch64_linux_android="$tc/llvm-ar"
  cargo build --release --lib --target aarch64-linux-android
  "$tc/llvm-strip" -o "$bin/libmortal_gd.so" target/aarch64-linux-android/release/libmortal_gd.so
  ls -l "$bin/libmortal_gd.so"
}

copy_model() {
  model="${MORTAL_MODEL:-$repo/mobile/model/mortal-s42.onnx}"
  if [ -f "$model" ]; then
    mkdir -p "$repo/godot/models"
    cp "$model" "$repo/godot/models/mortal-s42.onnx"
    ls -l "$repo/godot/models/mortal-s42.onnx"
    # 性格の頭の名前の一覧（export_onnx.py --heads が出す）。無ければ古い一覧を消す（頭の数と合わないと Godot は全員 S42 にする）
    if [ -f "${model%.onnx}.heads.txt" ]; then
      cp "${model%.onnx}.heads.txt" "$repo/godot/models/mortal-s42.heads.txt"
    else
      rm -f "$repo/godot/models/mortal-s42.heads.txt"
    fi
  else
    echo "注意: モデル $model が無いので写さなかった（MORTAL_MODEL で場所を指定できる）"
  fi
  # Miai（Mikiri）の四麻モデルとそのライセンス。https://github.com/nanomena/mikiri/releases/tag/v2612 から落として置く
  miai="${MIKIRI_MODEL:-$repo/mobile/model/riichi-4p-2612.safetensors}"
  if [ -f "$miai" ]; then
    mkdir -p "$repo/godot/models"
    cp "$miai" "$repo/godot/models/riichi-4p-2612.safetensors"
    cp "$(dirname "$miai")/MODEL-LICENSE.txt" "$repo/godot/models/MIAI-MODEL-LICENSE.txt"
    ls -l "$repo/godot/models/riichi-4p-2612.safetensors"
  else
    echo "注意: Miai のモデル $miai が無いので写さなかった（MIKIRI_MODEL で場所を指定できる）"
  fi
}

case "$what" in
  windows) build_windows ;;
  android) build_android ;;
  all) build_windows; build_android ;;
  *) echo "usage: build.sh [windows|android|all]"; exit 2 ;;
esac
copy_model
