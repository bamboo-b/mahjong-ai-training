// SPDX-License-Identifier: AGPL-3.0-or-later
//! Godot から見えるクラス `MortalBot`（RefCounted）。
//!
//! ```gdscript
//! var bot := MortalBot.new()
//! var err := bot.load_model(FileAccess.get_file_as_bytes("res://models/mortal-s42.onnx"))  # "" なら成功
//! var res = JSON.parse_string(bot.evaluate(seat, JSON.stringify(events)))
//! var a = JSON.parse_string(bot.act(seat, JSON.stringify(events), "normal"))
//! ```
//! - 返り値は JSON 文字列（web/mortal-worker.js と同じ形）。失敗したときは `{"error": "..."}`。
//! - どのメソッドも別スレッド（WorkerThreadPool / Thread）から呼んでよい。1 つのインスタンスを
//!   複数スレッドから同時に使ってもよい（推論は読み取りだけ。load_model だけは書き込みロック）。
//!   1 局面に数十〜数百 ms かかるので、メインスレッドからは呼ばないこと。
use crate::core::{Mortal, Style};
use godot::prelude::*;
use std::sync::{Arc, RwLock};

struct MortalExtension;

#[gdextension]
unsafe impl ExtensionLibrary for MortalExtension {}

#[derive(GodotClass)]
#[class(base = RefCounted)]
pub struct MortalBot {
    model: RwLock<Option<Arc<Mortal>>>,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for MortalBot {
    fn init(base: Base<RefCounted>) -> Self {
        Self { model: RwLock::new(None), base }
    }
}

fn error_json(e: impl std::fmt::Display) -> GString {
    GString::from(&serde_json::json!({ "error": e.to_string() }).to_string())
}

fn panic_text(p: Box<dyn std::any::Any + Send>) -> String {
    p.downcast_ref::<String>()
        .cloned()
        .or_else(|| p.downcast_ref::<&str>().map(|s| s.to_string()))
        .unwrap_or_default()
}

impl MortalBot {
    fn with_model(&self, f: impl FnOnce(&Mortal) -> anyhow::Result<String>) -> GString {
        let m = match self.model.read() {
            Ok(g) => g.clone(),
            Err(_) => return error_json("model lock poisoned"),
        };
        let Some(m) = m else {
            return error_json("モデルが読み込まれていない（load_model を先に呼ぶ）");
        };
        // Rust 側の panic で Godot ごと落とさない
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| f(&m))) {
            Ok(Ok(s)) => GString::from(&s),
            Ok(Err(e)) => error_json(format!("{e:#}")),
            Err(p) => error_json(format!("panic: {}", panic_text(p))),
        }
    }
}

#[godot_api]
impl MortalBot {
    /// ONNX のバイト列を読み込む。成功なら ""、失敗ならエラーの文。数秒かかることがある。
    #[func]
    fn load_model(&self, bytes: PackedByteArray) -> GString {
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            Mortal::from_onnx_bytes(bytes.as_slice())
        }));
        match r {
            Ok(Ok(m)) => match self.model.write() {
                Ok(mut g) => {
                    *g = Some(Arc::new(m));
                    GString::new()
                }
                Err(_) => GString::from("model lock poisoned"),
            },
            Ok(Err(e)) => GString::from(&format!("{e:#}")),
            Err(p) => GString::from(&format!("panic: {}", panic_text(p))),
        }
    }

    #[func]
    fn is_loaded(&self) -> bool {
        self.model.read().map(|g| g.is_some()).unwrap_or(false)
    }

    /// mortal-worker.js の evaluate と同じ JSON
    #[func]
    fn evaluate(&self, seat: i64, events_json: GString) -> GString {
        let ev = events_json.to_string();
        self.with_model(|m| m.evaluate(seat_of(seat)?, &ev))
    }

    /// mortal-worker.js の act と同じ JSON。level は max / strong / normal / easy
    #[func]
    fn act(&self, seat: i64, events_json: GString, level: GString) -> GString {
        let ev = events_json.to_string();
        let lv = level.to_string();
        self.with_model(|m| m.act(seat_of(seat)?, &ev, &lv, &mut rand::rng()))
    }

    /// act に性格をつけたもの。style_json は {"head": 1, "bias": {"reach": 0.1, ...}}（core::Style）
    #[func]
    fn act_style(&self, seat: i64, events_json: GString, level: GString, style_json: GString) -> GString {
        let ev = events_json.to_string();
        let lv = level.to_string();
        let st = style_json.to_string();
        self.with_model(|m| m.act_style(seat_of(seat)?, &ev, &lv, &Style::from_json(&st)?, &mut rand::rng()))
    }

    /// モデルに足した性格の頭の数（0 なら S42 だけ）
    #[func]
    fn head_count(&self) -> i64 {
        self.model.read().ok().and_then(|g| g.as_ref().map(|m| m.head_count() as i64)).unwrap_or(0)
    }
}

fn seat_of(seat: i64) -> anyhow::Result<u8> {
    anyhow::ensure!((0..4).contains(&seat), "seat {seat} は 0〜3 でない");
    Ok(seat as u8)
}
