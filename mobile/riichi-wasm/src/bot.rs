// SPDX-License-Identifier: AGPL-3.0-or-later
//! JS から呼ぶ Mortal の席。libriichi の `mjai/bot.rs`（Bot）と `agent/mortal.rs`
//! （MortalBatchAgent）を、NN の推論だけ JS（onnxruntime-web）に任せる形に組み直したもの。
//!
//! PC 版（inference.py の load_engine）と同じ設定を前提にしている:
//! version = 4, enable_quick_eval = false, enable_rule_based_agari_guard = true,
//! boltzmann_epsilon = 0（常に最善手。is_greedy は常に true）。
use crate::consts::ACTION_SPACE;
use crate::mjai::{Event, EventExt, EventWithCanAct, Metadata};
use crate::state::PlayerState;
use crate::{must_tile, tu8};

use anyhow::{Context, Result, bail, ensure};
use serde_json as json;
use wasm_bindgen::prelude::*;

/// Mortal S42 の観測の版。
const VERSION: u32 = 4;
/// NN の出力 `va` の長さ（V が 1 個、A が 46 個）。
const VA_LEN: usize = 1 + ACTION_SPACE;

fn js_err(e: anyhow::Error) -> JsError {
    JsError::new(&format!("{e:#}"))
}

/// 1 回の推論の結果。MortalEngine.react_batch が返す 1 行分に当たる。
#[derive(Clone, Copy)]
struct Evaluated {
    action: usize,
    q_values: [f32; ACTION_SPACE],
    mask: [bool; ACTION_SPACE],
}

/// model.py の DQN.forward（version 4）と同じ計算で、V と A から Q を作る。
/// Q = V + A - mean(A over mask)。合法でない手は -inf。
/// 行動は torch の argmax と同じく、最大値のうち最初の添字を選ぶ。
fn evaluate(va: &[f32], mask: &[bool; ACTION_SPACE]) -> Result<Evaluated> {
    ensure!(va.len() == VA_LEN, "va の長さが {} でない: {}", VA_LEN, va.len());
    let v = va[0];
    let a = &va[1..];
    let mut a_sum = 0f32;
    let mut mask_sum = 0f32;
    for (&x, &m) in a.iter().zip(mask) {
        if m {
            a_sum += x;
            mask_sum += 1.;
        }
    }
    ensure!(mask_sum > 0., "合法手が 1 つも無い");
    let a_mean = a_sum / mask_sum;
    let mut q_values = [f32::NEG_INFINITY; ACTION_SPACE];
    let mut action = 0;
    for i in 0..ACTION_SPACE {
        if mask[i] {
            q_values[i] = v + a[i] - a_mean;
        }
        if q_values[i] > q_values[action] {
            action = i;
        }
    }
    Ok(Evaluated {
        action,
        q_values,
        mask: *mask,
    })
}

/// mortal.rs の gen_meta と同じ。Q 値は合法手だけに詰め、どの手かは mask_bits で表す。
fn gen_meta(state: &PlayerState, ev: &Evaluated) -> Metadata {
    let mut mask_bits = 0u64;
    let q_values_compact = ev
        .q_values
        .into_iter()
        .zip(ev.mask)
        .enumerate()
        .filter(|&(_, (_, m))| m)
        .map(|(i, (q, _))| {
            mask_bits |= 0b1 << i;
            q
        })
        .collect();
    Metadata {
        q_values: Some(q_values_compact),
        mask_bits: Some(mask_bits),
        is_greedy: Some(true),
        shanten: Some(state.shanten()),
        at_furiten: Some(state.at_furiten()),
        ..Default::default()
    }
}

/// 観測 1 つ分（obs と合法手マスク）。
struct Encoded {
    obs: Option<Vec<f32>>,
    mask: [bool; ACTION_SPACE],
}

#[wasm_bindgen]
pub struct Bot {
    seat: u8,
    state: PlayerState,
    /// 直前の update で行動できるようになったか。
    can_act: bool,
    /// 暗槓・加槓ができる局面か。できるなら libriichi は「どの牌で槓するか」の推論も先にしておく。
    need_kan_select: bool,
    /// [通常, 槓の牌選び] の観測のキャッシュ。update のたびに捨てる。
    encoded: [Option<Encoded>; 2],
}

#[wasm_bindgen]
impl Bot {
    /// `seat` は 0〜3（mjai の actor 番号）。
    #[wasm_bindgen(constructor)]
    pub fn new(seat: u8) -> Result<Bot, JsError> {
        if seat > 3 {
            return Err(JsError::new(&format!("seat {seat} は 0〜3 でない")));
        }
        Ok(Self {
            seat,
            state: PlayerState::new(seat),
            can_act: false,
            need_kan_select: false,
            encoded: [None, None],
        })
    }

    /// mjai イベント 1 つ（JSON 文字列）で状態を進める。
    ///
    /// 返り値は JSON 文字列 `{"can_act": bool, "need_kan_select": bool, "cans": {...}}`。
    /// イベントに `"can_act": false` が付いていれば、状態だけ進めて can_act は false にする
    /// （libriichi の Bot.react と同じ）。
    pub fn update(&mut self, line: &str) -> Result<String, JsError> {
        self.update_inner(line).map_err(js_err)
    }

    /// 観測（1012×34 を行優先に並べた Float32Array）。
    /// `at_kan_select` が true なら「どの牌で槓するか」を選ぶための観測。
    pub fn encode_obs(&mut self, at_kan_select: bool) -> Result<Vec<f32>, JsError> {
        // 2 回目以降はもう一度作る（obs は大きいので持ち続けない）
        self.obs(at_kan_select).map_err(js_err)
    }

    /// 合法手のマスク（長さ 46、1 = 合法）。
    pub fn mask(&mut self, at_kan_select: bool) -> Result<Vec<u8>, JsError> {
        self.ensure_encoded(at_kan_select).map_err(js_err)?;
        let slot = self.encoded[at_kan_select as usize].as_ref().unwrap();
        Ok(slot.mask.iter().map(|&b| b as u8).collect())
    }

    /// NN の出力 `va`（47 個: V, A_0..A_45）から行動を決め、mjai の反応（JSON 文字列）を返す。
    ///
    /// - `kan_va`: 槓の牌選び用の観測（`encode_obs(true)`）に対する NN の出力。
    ///   update が `need_kan_select: true` を返したときに渡すと、libriichi と同じく
    ///   meta.kan_select まで含めた完全に同じ反応になる。
    ///   渡さずに呼んで、選んだ手が槓だったときは `{"need_kan_select":true}` を返すので、
    ///   kan_va を付けてもう一度呼ぶ。槓以外を選んだときは meta.kan_select が付かない。
    /// - `eval_time_ns`: meta.eval_time_ns に入れる推論時間（省略すると 0）。
    pub fn react(
        &mut self,
        va: &[f32],
        kan_va: Option<Vec<f32>>,
        eval_time_ns: Option<f64>,
    ) -> Result<String, JsError> {
        self.react_inner(va, kan_va.as_deref(), eval_time_ns)
            .map_err(js_err)
    }

    /// 現在の向聴数（meta.shanten と同じ値）。
    pub fn shanten(&self) -> i8 {
        self.state.shanten()
    }

    /// デバッグ用。libriichi の PlayerState.brief_info と同じ文字列。
    pub fn brief_info(&self) -> String {
        self.state.brief_info()
    }

    #[wasm_bindgen(getter)]
    pub fn seat(&self) -> u8 {
        self.seat
    }
}

/// Rust から直接使うための API（ネイティブ版 godot/native/mortal が使う）。
/// wasm 向けの関数と中身は同じで、エラーを JsError ではなく anyhow で返す。
impl Bot {
    pub fn new_native(seat: u8) -> Result<Bot> {
        ensure!(seat <= 3, "seat {seat} は 0〜3 でない");
        Ok(Self {
            seat,
            state: PlayerState::new(seat),
            can_act: false,
            need_kan_select: false,
            encoded: [None, None],
        })
    }

    /// `update` と同じ。
    pub fn update_json(&mut self, line: &str) -> Result<String> {
        self.update_inner(line)
    }

    /// `encode_obs` と同じ（1012×34 を行優先に並べたもの）。
    pub fn obs(&mut self, at_kan_select: bool) -> Result<Vec<f32>> {
        self.ensure_encoded(at_kan_select)?;
        let slot = self.encoded[at_kan_select as usize].as_mut().unwrap();
        Ok(slot.obs.take().unwrap_or_else(|| {
            let (obs, _) = self.state.encode_obs(VERSION, at_kan_select);
            obs.into_raw_vec_and_offset().0
        }))
    }

    /// `react` と同じ。
    pub fn react_json(
        &mut self,
        va: &[f32],
        kan_va: Option<&[f32]>,
        eval_time_ns: Option<f64>,
    ) -> Result<String> {
        self.react_inner(va, kan_va, eval_time_ns)
    }
}

impl Bot {
    fn update_inner(&mut self, line: &str) -> Result<String> {
        let data: EventWithCanAct =
            json::from_str(line).with_context(|| format!("failed to parse event {line}"))?;
        // start_game / end_kyoku / end_game で MortalBatchAgent がすることは無い（既定の no-op）。
        self.encoded = [None, None];
        self.can_act = false;
        self.need_kan_select = false;

        let cans = self.state.update(&data.event)?;
        self.can_act = !matches!(data.can_act, Some(false)) && cans.can_act();
        if self.can_act {
            // enable_quick_eval = false なので、暗槓か加槓ができれば必ず牌選びの推論をする
            self.need_kan_select = cans.can_ankan || cans.can_kakan;
        }
        let out = json::json!({
            "can_act": self.can_act,
            "need_kan_select": self.need_kan_select,
            "cans": cans,
        });
        Ok(out.to_string())
    }

    fn ensure_encoded(&mut self, at_kan_select: bool) -> Result<()> {
        ensure!(self.can_act, "行動できない局面で観測を求められた");
        let i = at_kan_select as usize;
        if self.encoded[i].is_none() {
            let (obs, mask) = self.state.encode_obs(VERSION, at_kan_select);
            let mut m = [false; ACTION_SPACE];
            for (d, &s) in m.iter_mut().zip(mask.iter()) {
                *d = s;
            }
            self.encoded[i] = Some(Encoded {
                obs: Some(obs.into_raw_vec_and_offset().0),
                mask: m,
            });
        }
        Ok(())
    }

    fn mask_of(&mut self, at_kan_select: bool) -> Result<[bool; ACTION_SPACE]> {
        self.ensure_encoded(at_kan_select)?;
        Ok(self.encoded[at_kan_select as usize].as_ref().unwrap().mask)
    }

    fn react_inner(
        &mut self,
        va: &[f32],
        kan_va: Option<&[f32]>,
        eval_time_ns: Option<f64>,
    ) -> Result<String> {
        ensure!(self.can_act, "行動できない局面で react が呼ばれた");
        let main = evaluate(va, &self.mask_of(false)?)?;
        let kan = match kan_va {
            Some(kva) => {
                ensure!(
                    self.need_kan_select,
                    "槓の牌選びが要らない局面で kan_va が渡された"
                );
                Some(evaluate(kva, &self.mask_of(true)?)?)
            }
            None => None,
        };

        let action = self.choose_action(&main);
        if action == 42 && self.need_kan_select && kan.is_none() {
            return Ok(r#"{"need_kan_select":true}"#.to_owned());
        }

        let event = self.action_to_event(action, kan.as_ref())?;
        let state = &self.state;
        let mut meta = gen_meta(state, &main);
        meta.eval_time_ns = Some(eval_time_ns.map_or(0, |t| t.max(0.) as u64));
        meta.batch_size = Some(if kan.is_some() { 2 } else { 1 });
        meta.kan_select = kan.as_ref().map(|k| Box::new(gen_meta(state, k)));
        Ok(json::to_string(&EventExt {
            event,
            meta: Some(meta),
        })?)
    }

    /// mortal.rs の get_reaction 冒頭の「ルールによる和了ガード」まで含めた行動選択。
    fn choose_action(&self, main: &Evaluated) -> usize {
        let orig_action = main.action;
        if orig_action == 43 && !self.state.rule_based_agari() {
            // NN は和了したいが、ルール上は和了しないほうがよい（オーラスで和了っても
            // 着順が上がらない等）。和了以外で最も Q の高い手にする。
            let mut q_values = main.q_values;
            q_values[43] = f32::MIN;
            q_values
                .iter()
                .enumerate()
                .max_by(|(_, l), (_, r)| l.total_cmp(r))
                .unwrap()
                .0
        } else {
            orig_action
        }
    }

    /// mortal.rs の get_reaction の後半（行動番号 → mjai イベント）をそのまま写したもの。
    fn action_to_event(&self, action: usize, kan: Option<&Evaluated>) -> Result<Event> {
        let state = &self.state;
        let actor = self.seat;
        let akas_in_hand = state.akas_in_hand();
        let cans = state.last_cans();

        let event = match action {
            0..=36 => {
                ensure!(
                    cans.can_discard,
                    "failed discard check: {}",
                    state.brief_info()
                );

                let pai = must_tile!(action);
                let tsumogiri = state.last_self_tsumo().is_some_and(|t| t == pai);
                Event::Dahai {
                    actor,
                    pai,
                    tsumogiri,
                }
            }

            37 => {
                ensure!(
                    cans.can_riichi,
                    "failed riichi check: {}",
                    state.brief_info()
                );

                Event::Reach { actor }
            }

            38 => {
                ensure!(
                    cans.can_chi_low,
                    "failed chi low check: {}",
                    state.brief_info()
                );

                let pai = state
                    .last_kawa_tile()
                    .context("invalid state: no last kawa tile")?;
                let first = pai.next();

                let can_akaize_consumed = match pai.as_u8() {
                    tu8!(3m) | tu8!(4m) => akas_in_hand[0],
                    tu8!(3p) | tu8!(4p) => akas_in_hand[1],
                    tu8!(3s) | tu8!(4s) => akas_in_hand[2],
                    _ => false,
                };
                let consumed = if can_akaize_consumed {
                    [first.akaize(), first.next().akaize()]
                } else {
                    [first, first.next()]
                };
                Event::Chi {
                    actor,
                    target: cans.target_actor,
                    pai,
                    consumed,
                }
            }
            39 => {
                ensure!(
                    cans.can_chi_mid,
                    "failed chi mid check: {}",
                    state.brief_info()
                );

                let pai = state
                    .last_kawa_tile()
                    .context("invalid state: no last kawa tile")?;

                let can_akaize_consumed = match pai.as_u8() {
                    tu8!(4m) | tu8!(6m) => akas_in_hand[0],
                    tu8!(4p) | tu8!(6p) => akas_in_hand[1],
                    tu8!(4s) | tu8!(6s) => akas_in_hand[2],
                    _ => false,
                };
                let consumed = if can_akaize_consumed {
                    [pai.prev().akaize(), pai.next().akaize()]
                } else {
                    [pai.prev(), pai.next()]
                };
                Event::Chi {
                    actor,
                    target: cans.target_actor,
                    pai,
                    consumed,
                }
            }
            40 => {
                ensure!(
                    cans.can_chi_high,
                    "failed chi high check: {}",
                    state.brief_info()
                );

                let pai = state
                    .last_kawa_tile()
                    .context("invalid state: no last kawa tile")?;
                let last = pai.prev();

                let can_akaize_consumed = match pai.as_u8() {
                    tu8!(6m) | tu8!(7m) => akas_in_hand[0],
                    tu8!(6p) | tu8!(7p) => akas_in_hand[1],
                    tu8!(6s) | tu8!(7s) => akas_in_hand[2],
                    _ => false,
                };
                let consumed = if can_akaize_consumed {
                    [last.prev().akaize(), last.akaize()]
                } else {
                    [last.prev(), last]
                };
                Event::Chi {
                    actor,
                    target: cans.target_actor,
                    pai,
                    consumed,
                }
            }

            41 => {
                ensure!(cans.can_pon, "failed pon check: {}", state.brief_info());

                let pai = state
                    .last_kawa_tile()
                    .context("invalid state: no last kawa tile")?;

                let can_akaize_consumed = match pai.as_u8() {
                    tu8!(5m) => akas_in_hand[0],
                    tu8!(5p) => akas_in_hand[1],
                    tu8!(5s) => akas_in_hand[2],
                    _ => false,
                };
                let consumed = if can_akaize_consumed {
                    [pai.akaize(), pai.deaka()]
                } else {
                    [pai.deaka(); 2]
                };
                Event::Pon {
                    actor,
                    target: cans.target_actor,
                    pai,
                    consumed,
                }
            }

            42 => {
                ensure!(
                    cans.can_daiminkan || cans.can_ankan || cans.can_kakan,
                    "failed kan check: {}",
                    state.brief_info()
                );

                let ankan_candidates = state.ankan_candidates();
                let kakan_candidates = state.kakan_candidates();

                let tile = if let Some(kan) = kan {
                    let tile = must_tile!(kan.action);
                    ensure!(
                        ankan_candidates.contains(&tile) || kakan_candidates.contains(&tile),
                        "kan choice not in kan candidates: {}",
                        state.brief_info()
                    );
                    tile
                } else if cans.can_daiminkan {
                    state
                        .last_kawa_tile()
                        .context("invalid state: no last kawa tile")?
                } else if cans.can_ankan {
                    ankan_candidates[0]
                } else {
                    kakan_candidates[0]
                };

                if cans.can_daiminkan {
                    let consumed = if tile.is_aka() {
                        [tile.deaka(); 3]
                    } else {
                        [tile.akaize(), tile, tile]
                    };
                    Event::Daiminkan {
                        actor,
                        target: cans.target_actor,
                        pai: tile,
                        consumed,
                    }
                } else if cans.can_ankan && ankan_candidates.contains(&tile.deaka()) {
                    Event::Ankan {
                        actor,
                        consumed: [tile.akaize(), tile, tile, tile],
                    }
                } else {
                    let can_akaize_target = match tile.as_u8() {
                        tu8!(5m) => akas_in_hand[0],
                        tu8!(5p) => akas_in_hand[1],
                        tu8!(5s) => akas_in_hand[2],
                        _ => false,
                    };
                    let (pai, consumed) = if can_akaize_target {
                        (tile.akaize(), [tile.deaka(); 3])
                    } else {
                        (tile.deaka(), [tile.akaize(), tile.deaka(), tile.deaka()])
                    };
                    Event::Kakan {
                        actor,
                        pai,
                        consumed,
                    }
                }
            }

            43 => {
                ensure!(
                    cans.can_agari(),
                    "failed hora check: {}",
                    state.brief_info(),
                );

                Event::Hora {
                    actor,
                    target: cans.target_actor,
                    deltas: None,
                    ura_markers: None,
                }
            }

            44 => {
                ensure!(
                    cans.can_ryukyoku,
                    "failed ryukyoku check: {}",
                    state.brief_info()
                );

                Event::Ryukyoku { deltas: None }
            }

            45 => Event::None,

            _ => bail!("invalid action {action}"),
        };
        Ok(event)
    }
}
