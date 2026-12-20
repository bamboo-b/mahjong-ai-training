// SPDX-License-Identifier: AGPL-3.0-or-later
//! 麻雀 AI「Miai」の推論エンジン Mikiri（godot/native/mikiri、MIT）を Godot から使う。
//!
//! ```gdscript
//! var bot := MikiriBot.new()
//! var err := bot.load_model(FileAccess.get_file_as_bytes("res://models/riichi-4p-2612.safetensors"))  # "" なら成功
//! var s: MikiriSession = bot.new_session(seat, east_only, "B")
//! var res = JSON.parse_string(s.feed(JSON.stringify(new_events)))  # {"reply": {...mjai...}, "top_k": [...]}
//! ```
//! Mortal と違い、セッションは局の流れを覚えている（毎回全部を送らず、増えたイベントだけ送る）。
//! 1 イベントに PC で 0.1 秒ほどかかるので、別スレッドで呼ぶこと。1 つのセッションは同時に 1 スレッドから。
use godot::prelude::*;
use std::ffi::{CStr, CString, c_char};
use std::sync::{Arc, Mutex};

#[repr(C)]
struct RawModel([u8; 0]);
#[repr(C)]
struct RawSession([u8; 0]);

unsafe extern "C" {
    fn mikiri_last_error() -> *const c_char;
    fn mikiri_model_load_bytes(data: *const u8, size: usize) -> *mut RawModel;
    fn mikiri_model_destroy(model: *mut RawModel);
    fn mikiri_session_create_v2(model: *const RawModel, seat: i32, east_only: i32, bot: *const c_char, top_k: i32) -> *mut RawSession;
    fn mikiri_session_destroy(session: *mut RawSession);
    fn mikiri_session_feed_json(session: *mut RawSession, mjai_json: *const c_char, with_outcome: i32) -> *const c_char;
}

fn last_error() -> String {
    let p = unsafe { mikiri_last_error() };
    if p.is_null() { "mikiri: 不明なエラー".into() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() }
}

/// 読み込んだモデル。推論は読み取りだけなので、複数のセッション・スレッドから同時に使ってよい（Mikiri の README）
pub struct Model(*mut RawModel);
unsafe impl Send for Model {}
unsafe impl Sync for Model {}
impl Drop for Model {
    fn drop(&mut self) {
        unsafe { mikiri_model_destroy(self.0) }
    }
}
impl Model {
    pub fn load(bytes: &[u8]) -> Result<Model, String> {
        let p = unsafe { mikiri_model_load_bytes(bytes.as_ptr(), bytes.len()) };
        if p.is_null() { Err(last_error()) } else { Ok(Model(p)) }
    }
}

/// 1 席ぶんの対局の記憶。中でモデルを共有して持つ（モデルより長生きしてよい）
pub struct Session(*mut RawSession);
unsafe impl Send for Session {}
impl Drop for Session {
    fn drop(&mut self) {
        unsafe { mikiri_session_destroy(self.0) }
    }
}
impl Session {
    pub fn new(model: &Model, seat: i32, east_only: bool, bot: &str) -> Result<Session, String> {
        let bot = CString::new(bot).map_err(|e| e.to_string())?;
        let p = unsafe { mikiri_session_create_v2(model.0, seat, east_only as i32, bot.as_ptr(), 64) };
        if p.is_null() { Err(last_error()) } else { Ok(Session(p)) }
    }
    /// mjai イベント 1 つか配列。最後のイベントに対する答え（JSON）を返す
    pub fn feed(&mut self, mjai_json: &str) -> Result<String, String> {
        let s = CString::new(mjai_json).map_err(|e| e.to_string())?;
        let p = unsafe { mikiri_session_feed_json(self.0, s.as_ptr(), 0) };
        // 返り値はスレッドごとの使い回しの領域なので、すぐ写す
        if p.is_null() { Err(last_error()) } else { Ok(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()) }
    }
}

fn error_json(e: impl std::fmt::Display) -> GString {
    GString::from(&serde_json::json!({ "error": e.to_string() }).to_string())
}

#[derive(GodotClass)]
#[class(base = RefCounted)]
pub struct MikiriBot {
    model: Mutex<Option<Arc<Model>>>,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for MikiriBot {
    fn init(base: Base<RefCounted>) -> Self {
        Self { model: Mutex::new(None), base }
    }
}

#[godot_api]
impl MikiriBot {
    /// safetensors のバイト列を読み込む。成功なら ""、失敗ならエラーの文
    #[func]
    fn load_model(&self, bytes: PackedByteArray) -> GString {
        match Model::load(bytes.as_slice()) {
            Ok(m) => {
                *self.model.lock().unwrap() = Some(Arc::new(m));
                GString::new()
            }
            Err(e) => GString::from(&e),
        }
    }

    /// seat は mjai の席（0〜3）。bot は mikiri.json の A / B / C / H（順位点の重み）。失敗なら null
    #[func]
    fn new_session(&self, seat: i64, east_only: bool, bot: GString) -> Option<Gd<MikiriSession>> {
        let m = self.model.lock().unwrap().clone()?;
        match Session::new(&m, seat as i32, east_only, &bot.to_string()) {
            Ok(s) => Some(Gd::from_init_fn(|base| MikiriSession { session: Mutex::new(s), base })),
            Err(e) => {
                godot_warn!("Mikiri のセッションを作れません: {e}");
                None
            }
        }
    }
}

#[derive(GodotClass)]
#[class(no_init, base = RefCounted)]
pub struct MikiriSession {
    session: Mutex<Session>,
    base: Base<RefCounted>,
}

#[godot_api]
impl MikiriSession {
    /// 増えた mjai イベント（JSON の配列）を送る。答えは {"reply": mjai か null, "top_k": [{"mjai", "prob", ...}]}。失敗なら {"error"}
    #[func]
    fn feed(&self, events_json: GString) -> GString {
        let ev = events_json.to_string();
        let mut s = self.session.lock().unwrap();
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| s.feed(&ev))) {
            Ok(Ok(r)) => GString::from(&r),
            Ok(Err(e)) => error_json(e),
            Err(_) => error_json("panic"),
        }
    }
}
