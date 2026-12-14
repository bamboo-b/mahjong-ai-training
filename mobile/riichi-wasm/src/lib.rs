// SPDX-License-Identifier: AGPL-3.0-or-later
//! Mortal の libriichi から、ブラウザで Mortal を動かすのに要る部分だけを写したクレート。
//!
//! - `src/libriichi/` 以下は上流（Equim-chan/Mortal, commit 0cff2b5）の libriichi の写し。
//!   pyo3 の属性と Python 向けの関数だけを消してあり、ロジックは手を入れていない。
//! - `src/bot.rs` は libriichi の `agent/mortal.rs`（MortalBatchAgent）と `mjai/bot.rs`（Bot）を
//!   1席・1局面ずつ・NN は JS 側で回す形に組み直したもの。
#![allow(dead_code, clippy::all)]

#[path = "libriichi/macros.rs"]
mod macros;

#[path = "libriichi/algo/mod.rs"]
pub mod algo;
#[path = "libriichi/array.rs"]
mod array;
#[path = "libriichi/chi_type.rs"]
pub mod chi_type;
#[path = "libriichi/consts.rs"]
pub mod consts;
#[path = "libriichi/hand.rs"]
pub mod hand;
#[path = "libriichi/rankings.rs"]
mod rankings;
#[path = "libriichi/state/mod.rs"]
pub mod state;
#[path = "libriichi/tile.rs"]
pub mod tile;
#[path = "libriichi/vec_ops.rs"]
mod vec_ops;

pub mod mjai {
    #[path = "../libriichi/mjai/event.rs"]
    mod event;
    pub use event::{Event, EventExt, EventWithCanAct, Metadata, OutOfBoundError};
}

pub mod bot;

/// モジュールを読み込んだときに一度だけ走る。向聴数・和了形の表（gzip で埋め込み）を
/// ここで展開しておき、最初の update で待たされないようにする（上流の pymodule 初期化と同じ）。
#[wasm_bindgen::prelude::wasm_bindgen(start)]
pub fn init() {
    algo::shanten::ensure_init();
    algo::agari::ensure_init();
}
