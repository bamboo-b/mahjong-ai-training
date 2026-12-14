// SPDX-License-Identifier: AGPL-3.0-or-later
//! web/mortal-worker.js の evaluate / act を Rust に写したもの。Godot には依存しない
//! （照合用の src/bin/parity.rs からも同じものを使う）。
//!
//! 返す JSON の形は mortal-worker.js（と server/mortal_bot.py）と同じ:
//!   evaluate → {can_act, reaction, candidates, shanten, eval_ms, riichi_discard?, riichi_candidates?}
//!   act      → {action, greedy, q_loss}
use anyhow::{Context, Result, bail, ensure};
use rand::Rng;
use riichi_wasm::bot::Bot;
use serde_json::{Map, Value, json};
use std::time::Instant;
use tract_onnx::prelude::*;

const OBS_ROWS: usize = 1012;
const OBS_COLS: usize = 34;
const VA_LEN: usize = 47;

const TILE_NAMES: [&str; 34] = [
    "1m", "2m", "3m", "4m", "5m", "6m", "7m", "8m", "9m", "1p", "2p", "3p", "4p", "5p", "6p", "7p",
    "8p", "9p", "1s", "2s", "3s", "4s", "5s", "6s", "7s", "8s", "9s", "E", "S", "W", "N", "P", "F",
    "C",
];
const EXTRA_NAMES: [&str; 12] = [
    "5mr", "5pr", "5sr", "reach", "chi_low", "chi_mid", "chi_high", "pon", "kan", "hora",
    "ryukyoku", "none",
];
fn action_name(i: usize) -> &'static str {
    if i < 34 { TILE_NAMES[i] } else { EXTRA_NAMES[i - 34] }
}

/// ネット（ONNX）。推論は &self で走るので、複数スレッドから同時に呼んでよい。
/// 出力 'va' は S42 の頭。性格の頭を足したモデル（mobile/export_onnx.py --heads）は 2 つ目の出力に [1, K, 47] を持つ。
pub struct Mortal {
    plan: std::sync::Arc<TypedSimplePlan>,
    heads: usize,
}

/// 打ち手の性格。training/style.py と同じ規則（局面に応じた癖）。測定は training/calib_style.py。
///   {"head": 0, "bias": {"reach": 2.0}, "safe": 2.0, "keep": 0.0, "w": [1, 1, 1],
///    "rules": [{"when": {"oorasu": true, "rank_in": [1, 2, 3], "gap_top_le": 2000}, "bias": {"chi": 2.0}}],
///    "no_ron_from": 1}
/// bias は行動の種類の Q に足す。他家が立直しているときの打牌に 現物 +safe×w_i・向聴を落とさない牌 +keep。
/// rules は条件に合うものを全部足す（w は掛け合わせ）。no_ron_from は相対席（1 = 下家）からはロンしない（接待）。
#[derive(Clone, Debug, Default)]
pub struct Style {
    pub head: usize,
    base: Part,
    rules: Vec<(When, Part)>,
    pub no_ron_from: Option<usize>,
}

#[derive(Clone, Debug)]
struct Part {
    bias: [f32; 46],
    safe: f32,
    keep: f32,
    w: Option<[f32; 3]>,
}

impl Default for Part {
    fn default() -> Self {
        Self { bias: [0.; 46], safe: 0., keep: 0., w: None }
    }
}

#[derive(Clone, Debug, Default)]
struct When {
    south: bool,
    oorasu: bool,
    rank_in: Option<Vec<u64>>,
    gap_top_le: Option<f32>,
    gap_top_gt: Option<f32>,
    below: Option<usize>,
    top_is: Option<usize>,
}

/// 観測テンソル（1012×34）の行。training/obs_feat.py と同じ（そちらの test_obs_feat.py で答え合わせ済み）
mod rows {
    pub const SCORES: [usize; 4] = [7, 9, 11, 13];
    pub const RANK: usize = 15;
    pub const KYOKU: usize = 19;
    pub const BAKAZE: usize = 25;
    pub const KAWA_OVERVIEW: usize = 723;
    pub const RIICHI_ACCEPTED: usize = 857;
    pub const AT_KAN_SELECT: usize = 870;
    pub const KEEP_SHANTEN: usize = 875;
}

fn kind_idx(k: &str) -> Result<&'static [usize]> {
    Ok(match k {
        "reach" => &[37],
        "chi" => &[38, 39, 40],
        "pon" => &[41],
        "kan" => &[42],
        "none" => &[45],
        _ => bail!("style.bias の知らないキー: {k}"),
    })
}

fn num(v: &Value, what: &str) -> Result<f32> {
    Ok(v.as_f64().with_context(|| format!("style の {what} が数でない"))? as f32)
}

impl Part {
    fn from_json(v: &Value) -> Result<Self> {
        let mut p = Part::default();
        if let Some(m) = v.get("bias").and_then(Value::as_object) {
            for (k, x) in m {
                let b = num(x, k)?;
                for &i in kind_idx(k)? {
                    p.bias[i] += b;
                }
            }
        }
        p.safe = v.get("safe").map(|x| num(x, "safe")).transpose()?.unwrap_or(0.);
        p.keep = v.get("keep").map(|x| num(x, "keep")).transpose()?.unwrap_or(0.);
        if let Some(a) = v.get("w").and_then(Value::as_array) {
            ensure!(a.len() == 3, "style の w は 3 つ");
            p.w = Some([num(&a[0], "w")?, num(&a[1], "w")?, num(&a[2], "w")?]);
        }
        Ok(p)
    }
}

impl Style {
    /// 空文字なら既定（S42・補正なし）
    pub fn from_json(text: &str) -> Result<Self> {
        if text.trim().is_empty() {
            return Ok(Self::default());
        }
        let v: Value = serde_json::from_str(text).context("style の JSON を読めない")?;
        let mut rules = Vec::new();
        for r in v.get("rules").and_then(Value::as_array).into_iter().flatten() {
            let w = r.get("when").cloned().unwrap_or(json!({}));
            let f = |k: &str| w.get(k).map(|x| num(x, k)).transpose();
            let when = When {
                south: w.get("south").and_then(Value::as_bool).unwrap_or(false),
                oorasu: w.get("oorasu").and_then(Value::as_bool).unwrap_or(false),
                rank_in: w.get("rank_in").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_u64).collect()),
                gap_top_le: f("gap_top_le")?,
                gap_top_gt: f("gap_top_gt")?,
                below: w.get("below").and_then(Value::as_u64).map(|x| x as usize),
                top_is: w.get("top_is").and_then(Value::as_u64).map(|x| x as usize),
            };
            rules.push((when, Part::from_json(r)?));
        }
        Ok(Self {
            head: v.get("head").and_then(Value::as_u64).unwrap_or(0) as usize,
            base: Part::from_json(&v)?,
            rules,
            no_ron_from: v.get("no_ron_from").and_then(Value::as_u64).map(|x| x as usize),
        })
    }

    pub fn is_plain(&self) -> bool {
        self.rules.is_empty() && self.base.safe == 0. && self.base.keep == 0. && self.base.bias.iter().all(|&b| b == 0.)
    }

    /// 観測（1012×34）→ 行動ごとに Q に足す量（46 個）。training/style.py の style_add と同じ
    pub fn add(&self, obs: &[f32]) -> [f32; 46] {
        let at = |r: usize, c: usize| obs[r * OBS_COLS + c];
        let scores: Vec<f32> = rows::SCORES.iter().map(|&r| at(r, 0) * 100_000.).collect();
        let argmax = |rs: std::ops::Range<usize>, col: usize| {
            rs.clone().max_by(|&a, &b| at(a, col).total_cmp(&at(b, col))).unwrap() - rs.start
        };
        let rank = argmax(rows::RANK..rows::RANK + 4, 0) as u64;
        let kyoku = argmax(rows::KYOKU..rows::KYOKU + 4, 0);
        let bakaze = (27..31).max_by(|&a, &b| at(rows::BAKAZE, a).total_cmp(&at(rows::BAKAZE, b))).unwrap() - 27;
        let top = scores.iter().cloned().fold(f32::MIN, f32::max);
        // style.py と同じく、点数が同じなら若い席をトップとみなす
        let top_seat = (0..4).find(|&i| scores[i] == top).unwrap();
        let gap = top - scores[0];
        let matches = |w: &When| {
            (!w.south || bakaze >= 1)
                && (!w.oorasu || bakaze >= 2 || (bakaze == 1 && kyoku == 3))
                && w.rank_in.as_ref().is_none_or(|r| r.contains(&rank))
                && w.gap_top_le.is_none_or(|g| gap <= g)
                && w.gap_top_gt.is_none_or(|g| gap > g)
                && w.below.is_none_or(|i| scores[0] < scores[i])
                && w.top_is.is_none_or(|i| top_seat == i)
        };
        let mut add = self.base.bias;
        let (mut safe, mut keep) = (self.base.safe, self.base.keep);
        let mut w = self.base.w.unwrap_or([1.; 3]);
        for (when, p) in &self.rules {
            if matches(when) {
                for i in 0..46 {
                    add[i] += p.bias[i];
                }
                safe += p.safe;
                keep += p.keep;
                if let Some(pw) = p.w {
                    for i in 0..3 {
                        w[i] *= pw[i];
                    }
                }
            }
        }
        let riichi: Vec<bool> = (0..3).map(|i| at(rows::RIICHI_ACCEPTED + i, 0) > 0.5).collect();
        if riichi.iter().any(|&r| r) && at(rows::AT_KAN_SELECT, 0) <= 0.5 {
            for a in 0..37 {
                let t = match a {
                    34 => 4,
                    35 => 13,
                    36 => 22,
                    _ => a,
                };
                let safe_score: f32 = (0..3)
                    .filter(|&i| riichi[i] && at(rows::KAWA_OVERVIEW + 7 * (i + 1), t) > 0.5)
                    .map(|i| w[i])
                    .sum();
                let k = if at(rows::KEEP_SHANTEN, t) > 0.5 { 1. } else { 0. };
                add[a] += safe * safe_score + keep * k;
            }
        }
        add
    }
}

#[derive(Clone, Debug)]
pub struct Cand {
    pub action: &'static str,
    pub index: usize,
    pub q: f32,
}

/// 強さ（server/mortal_bot.py の LEVELS と同じ）
struct Level {
    eps: f64,
    temp: f64,
    top_p: f64,
}
fn level_of(name: &str) -> Option<Level> {
    let (eps, temp, top_p) = match name {
        "max" => (0.0, 1.0, 1.0),
        "strong" => (0.2, 0.5, 0.9),
        "normal" => (0.4, 0.8, 0.95),
        "easy" => (0.7, 1.2, 0.98),
        _ => return None,
    };
    Some(Level { eps, temp, top_p })
}

impl Mortal {
    /// ONNX のバイト列から読み込む（Android では res:// がファイルではないので、
    /// Godot の FileAccess で読んだバイト列を渡す）。
    pub fn from_onnx_bytes(bytes: &[u8]) -> Result<Self> {
        // 向聴数・和了形の表をここで展開しておく（wasm では start 関数がやっていること）
        riichi_wasm::init();
        let plan = tract_onnx::onnx()
            .model_for_read(&mut std::io::Cursor::new(bytes))
            .context("ONNX を読めない")?
            .with_input_fact(0, f32::fact([1, OBS_ROWS, OBS_COLS]).into())?
            .into_optimized()
            .context("ONNX の最適化に失敗")?
            .into_runnable()?;
        let heads = match plan.model().outputs.len() {
            1 => 0,
            2 => {
                let fact = plan.model().outlet_fact(plan.model().outputs[1])?;
                let n: usize = fact.shape.as_concrete().context("heads の形が決まらない")?.iter().product();
                ensure!(n % VA_LEN == 0, "heads の大きさが 47 の倍数でない: {n}");
                n / VA_LEN
            }
            k => bail!("出力の数が想定外: {k}"),
        };
        Ok(Self { plan: plan.into(), heads })
    }

    /// 足した頭の数（S42 の頭は数えない）
    pub fn head_count(&self) -> usize {
        self.heads
    }

    /// obs（1012×34）→ 頭 head の va（47 個）。head 0 は S42
    pub fn infer(&self, obs: Vec<f32>, head: usize) -> Result<Vec<f32>> {
        ensure!(obs.len() == OBS_ROWS * OBS_COLS, "obs の長さが違う: {}", obs.len());
        ensure!(head <= self.heads, "頭 {head} は無い（足した頭は {} 個）", self.heads);
        let input = Tensor::from_shape(&[1, OBS_ROWS, OBS_COLS], &obs)?;
        let out = self.plan.run(tvec!(input.into()))?;
        let all = out[if head == 0 { 0 } else { 1 }].try_as_plain_ram()?.as_slice::<f32>()?;
        let off = head.saturating_sub(1) * VA_LEN;
        let va = all.get(off..off + VA_LEN).context("va が足りない")?.to_vec();
        Ok(va)
    }

    /// 行動できる局面で推論して、libriichi と同じ反応（meta 付き）を返す
    fn decide(&self, bot: &mut Bot, need_kan_select: bool, head: usize) -> Result<Value> {
        let t0 = Instant::now();
        let va = self.infer(bot.obs(false)?, head)?;
        let kan_va = if need_kan_select { Some(self.infer(bot.obs(true)?, head)?) } else { None };
        let ns = (t0.elapsed().as_secs_f64() * 1e9).round();
        let r = bot.react_json(&va, kan_va.as_deref(), Some(ns))?;
        Ok(serde_json::from_str(&r)?)
    }

    /// イベント列を流し込み、最後のイベントへの反応を返す（最後以外は can_act:false で状態だけ進める）
    fn run(&self, seat: u8, events: &[Value], head: usize) -> Result<(Bot, Option<Value>)> {
        let (last, init) = events.split_last().context("イベントが空")?;
        let mut bot = Bot::new_native(seat)?;
        for ev in init {
            let mut ev = ev.clone();
            ev.as_object_mut()
                .context("イベントがオブジェクトでない")?
                .insert("can_act".into(), Value::Bool(false));
            bot.update_json(&ev.to_string())?;
        }
        let u: Value = serde_json::from_str(&bot.update_json(&last.to_string())?)?;
        let reaction = if u["can_act"] == true {
            Some(self.decide(&mut bot, u["need_kan_select"] == true, head)?)
        } else {
            None
        };
        Ok((bot, reaction))
    }

    /// リーチを宣言したあと、どれを切るか
    fn after_reach(&self, bot: &mut Bot, seat: u8, head: usize) -> Result<Option<Value>> {
        let u: Value = serde_json::from_str(
            &bot.update_json(&json!({"type": "reach", "actor": seat}).to_string())?,
        )?;
        if u["can_act"] == true {
            Ok(Some(self.decide(bot, u["need_kan_select"] == true, head)?))
        } else {
            Ok(None)
        }
    }

    pub fn evaluate(&self, seat: u8, events_json: &str) -> Result<String> {
        let events = parse_events(events_json)?;
        let (mut bot, reaction) = self.run(seat, &events, 0)?;
        let Some(reaction) = reaction else {
            return Ok(json!({"can_act": false, "reaction": null, "candidates": []}).to_string());
        };
        let (rest, meta) = split_meta(reaction);
        let candidates = cands_json(&decode_meta_opt(&meta)?);
        let has_reach = candidates.iter().any(|c| c["action"] == "reach");
        let mut res = Map::new();
        res.insert("can_act".into(), true.into());
        res.insert("reaction".into(), rest.clone());
        res.insert("candidates".into(), Value::Array(candidates));
        if let Some(s) = meta.get("shanten") {
            res.insert("shanten".into(), s.clone());
        }
        let ns = meta.get("eval_time_ns").and_then(Value::as_f64).unwrap_or(0.);
        res.insert("eval_ms".into(), json!(ns / 1e6));
        // リーチできる場面なら、宣言後にどれを切るかも聞く（ダマを選んだときも、リーチとダマを比べられるように）
        if has_reach {
            if let Some(f) = self.after_reach(&mut bot, seat, 0)? {
                let (fr, fm) = split_meta(f);
                if rest["type"] == "reach" {
                    res.insert("riichi_discard".into(), fr);
                }
                res.insert(
                    "riichi_candidates".into(),
                    Value::Array(cands_json(&decode_meta_opt(&fm)?)),
                );
            }
        }
        Ok(Value::Object(res).to_string())
    }

    /// `rng` は乱数源（テストで固定できるように外から渡す）。level が max なら乱数は使わない
    pub fn act(&self, seat: u8, events_json: &str, level: &str, rng: &mut impl Rng) -> Result<String> {
        self.act_style(seat, events_json, level, &Style::default(), rng)
    }

    /// act に性格をつけたもの。style.head の頭で考え、style.bias を Q に足してから選ぶ
    pub fn act_style(
        &self,
        seat: u8,
        events_json: &str,
        level: &str,
        style: &Style,
        rng: &mut impl Rng,
    ) -> Result<String> {
        let p = level_of(level).with_context(|| format!("unknown level: {level}"))?;
        let events = parse_events(events_json)?;
        let (mut bot, reaction) = self.run(seat, &events, style.head)?;
        let Some(reaction) = reaction else {
            return Ok(json!({"action": null}).to_string());
        };
        let meta = reaction.get("meta").cloned().unwrap_or_else(|| json!({}));
        let mut cands: Vec<Cand> =
            decode_meta(&meta)?.into_iter().filter(|c| c.action != "ryukyoku").collect();
        if !style.is_plain() {
            let add = style.add(&bot.obs(false)?);
            for c in &mut cands {
                c.q += add[c.index];
            }
            cands.sort_by(|a, b| b.q.total_cmp(&a.q));
        }
        // 接待: 客（相対席 no_ron_from）の打牌ではロンしない（見逃して次の手へ）
        let last = events.last().unwrap();
        if let Some(r) = style.no_ron_from {
            if last["type"] == "dahai" && last["actor"].as_u64() == Some(((seat as usize + r) % 4) as u64) {
                cands.retain(|c| c.action != "hora");
            }
        }
        if cands.iter().any(|c| c.action == "hora") {
            return Ok(json!({"action": {"type": "hora"}, "greedy": true, "q_loss": 0}).to_string());
        }
        if cands.is_empty() {
            return Ok(json!({"action": null}).to_string());
        }
        let best = 0;
        let choice = if rng.random::<f64>() < p.eps { sample_human(&cands, &p, rng) } else { best };
        let mut out = Map::new();
        out.insert("greedy".into(), (choice == best).into());
        out.insert("q_loss".into(), json!(cands[best].q as f64 - cands[choice].q as f64));
        let name = cands[choice].action;
        let own_turn = last["actor"] == seat
            && matches!(last["type"].as_str(), Some("tsumo" | "chi" | "pon"));
        let action = if name == "reach" {
            match self.after_reach(&mut bot, seat, style.head)? {
                Some(f) if f["type"] == "dahai" => json!({"type": "reach", "pai": f["pai"]}),
                _ => bail!("リーチ後の打牌が得られない"),
            }
        } else if TILE_NAMES.contains(&name) || matches!(name, "5mr" | "5pr" | "5sr") {
            json!({"type": "dahai", "pai": name})
        } else if name == "kan" {
            if !own_turn {
                json!({"type": "daiminkan"})
            } else if reaction["type"] == "ankan" {
                json!({"type": "kan", "pai": reaction["consumed"][0]})
            } else if reaction["type"] == "kakan" {
                json!({"type": "kan", "pai": reaction["pai"]})
            } else {
                json!({"type": "kan"})
            }
        } else if let Some(v) = name.strip_prefix("chi_") {
            json!({"type": "chi", "variant": v})
        } else if name == "pon" {
            json!({"type": "pon"})
        } else if name == "none" {
            json!({"type": "none"})
        } else {
            Value::Null
        };
        out.insert("action".into(), action);
        Ok(Value::Object(out).to_string())
    }
}

fn parse_events(events_json: &str) -> Result<Vec<Value>> {
    let mut v: Value = serde_json::from_str(events_json).context("events_json を読めない")?;
    ints_from_floats(&mut v);
    match v {
        Value::Array(a) if !a.is_empty() => Ok(a),
        _ => bail!("events_json は空でない配列にする"),
    }
}

/// Godot の JSON は数を全部 float にする（JSON.stringify すると 0 が 0.0 になる）。
/// mjai のイベントに小数は無いので、整数の値の float は整数に戻す（libriichi は 0.0 を u8 として読めない）
fn ints_from_floats(v: &mut Value) {
    match v {
        Value::Number(n) if !n.is_i64() && !n.is_u64() => {
            if let Some(f) = n.as_f64() {
                if f.fract() == 0. && f.abs() < 9.0e15 {
                    *v = Value::from(f as i64);
                }
            }
        }
        Value::Array(a) => a.iter_mut().for_each(ints_from_floats),
        Value::Object(o) => o.values_mut().for_each(ints_from_floats),
        _ => {}
    }
}

/// 反応から meta を外したもの（イベント本体）と meta（無ければ {}）
fn split_meta(mut r: Value) -> (Value, Value) {
    let meta = r
        .as_object_mut()
        .and_then(|o| o.shift_remove("meta"))
        .unwrap_or_else(|| json!({}));
    (r, meta)
}

/// mortal-worker.js の decodeMeta。合法手を Q の高い順に（同じ Q なら添字順）並べる
pub fn decode_meta(meta: &Value) -> Result<Vec<Cand>> {
    let bits = meta.get("mask_bits").and_then(Value::as_u64).context("meta.mask_bits が無い")?;
    let qs = meta.get("q_values").and_then(Value::as_array).context("meta.q_values が無い")?;
    let mut out = Vec::new();
    let mut j = 0;
    for i in 0..46 {
        if bits >> i & 1 == 1 {
            let q = qs.get(j).and_then(Value::as_f64).context("q_values が足りない")? as f32;
            out.push(Cand { action: action_name(i), index: i, q });
            j += 1;
        }
    }
    ensure!(j == qs.len(), "mask_bits と q_values の数が合わない: {j} vs {}", qs.len());
    out.sort_by(|a, b| b.q.total_cmp(&a.q));
    Ok(out)
}
fn decode_meta_opt(meta: &Value) -> Result<Vec<Cand>> {
    if meta.get("mask_bits").is_some_and(|b| !b.is_null()) { decode_meta(meta) } else { Ok(vec![]) }
}
fn cands_json(c: &[Cand]) -> Vec<Value> {
    c.iter().map(|c| json!({"action": c.action, "index": c.index, "q": c.q})).collect()
}

/// mortal-worker.js の sampleHuman（温度付き softmax の top-p から 1 つ選ぶ）。返り値は cands の添字
fn sample_human(cands: &[Cand], p: &Level, rng: &mut impl Rng) -> usize {
    let qs: Vec<f64> = cands.iter().map(|c| c.q as f64 / p.temp).collect();
    let m = qs.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
    let ws: Vec<f64> = qs.iter().map(|q| (q - m).exp()).collect();
    let total: f64 = ws.iter().sum();
    let mut keep = Vec::new();
    let mut acc = 0.;
    for (i, w) in ws.iter().enumerate() {
        keep.push((i, w / total));
        acc += w / total;
        if acc >= p.top_p {
            break;
        }
    }
    let mut x = rng.random::<f64>() * keep.iter().map(|k| k.1).sum::<f64>();
    for &(i, pr) in &keep {
        x -= pr;
        if x <= 0. {
            return i;
        }
    }
    keep.last().unwrap().0
}
