// SPDX-License-Identifier: AGPL-3.0-or-later
//! Mikiri（godot/native/mikiri、MIT）の C++ を組んで、この拡張に静的にリンクする。
//! 行列の計算（gemm.cpp）だけは命令セットを指定して別に組む（Windows: AVX2+FMA、Android: そのまま NEON の自動ベクトル化）。
use std::path::PathBuf;

fn main() {
    let root = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("../mikiri");
    let src = root.join("src");
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    let target = std::env::var("TARGET").unwrap();
    let msvc = target.contains("msvc");

    // bot の一覧（mikiri.json）を埋め込む（APK の中では .so の隣のファイルを読めないので）
    let bots = std::fs::read_to_string(root.join("mikiri.json")).unwrap();
    std::fs::write(
        out.join("mikiri_embedded_bots.h"),
        format!("static const char kEmbeddedBots[] = R\"MIKIRI({bots})MIKIRI\";\n"),
    )
    .unwrap();
    println!("cargo:rerun-if-changed={}", root.display());

    let base = || {
        let mut b = cc::Build::new();
        b.cpp(true).std("c++17").include(&src).include(&out).define("MIKIRI_EMBEDDED_BOTS", None).opt_level(3).warnings(false);
        if msvc {
            b.flag("/EHsc").flag("/utf-8");
        }
        if target.contains("android") {
            // Godot の APK に libc++_shared.so は入らないので静的に
            b.cpp_link_stdlib("c++_static");
        }
        b
    };

    let files = [
        "core/model.cpp",
        "core/sha256.cpp",
        "core/runtime.cpp",
        "core/c_api.cpp",
        "riichi/dp_distance.cpp",
        "riichi/projection.cpp",
        "riichi/bots.cpp",
        "riichi/mjai_session.cpp",
        "riichi/session_cache.cpp",
        "riichi/session_c_api.cpp",
    ];
    let mut b = base();
    for f in files {
        b.file(src.join("mikiri").join(f));
    }
    b.compile("mikiri");

    // ponytail: Windows は AVX2 決め打ち（2013 年以降の CPU）。古い CPU も要るなら公式の gemm_dispatch.cpp 方式（GCC/Clang 専用）に
    let mut g = base();
    if msvc {
        g.flag("/arch:AVX2").define("__FMA__", None);
    } else if target.starts_with("x86_64") {
        g.flag("-mavx2").flag("-mfma");
    }
    g.file(src.join("mikiri/core/gemm.cpp")).compile("mikiri_gemm");
    if target.contains("android") {
        println!("cargo:rustc-link-lib=c++abi");
    }
}
