class_name MikiriClient
extends Node
## 麻雀AI「Miai」（Miai Mahjong by nanomena, https://riichi.miai.moe/ 。推論エンジン Mikiri）の呼び出し口。
## Mortal と違い、席ごとのセッションが局の流れを覚えている。1 イベントに PC で 0.07 秒ほどかかるので、
## 卓のイベントが増えるたびに prefeed で先に送っておき、手番が来たら残りだけ送って答えを読む。
## 使えるのは GDExtension（MikiriBot）とモデルがあるときだけ（Web には無い）。

const MODEL_PATH := "res://models/riichi-4p-2612.safetensors"

var status := ""
var _bot: Object = null
var _loading := false
## エンジンの席 → {s: MikiriSession, bot, fed: 送ったイベントの数, kyoku: 送っている局の start_kyoku, last: 最後の答え, busy}
var _seats := {}

func available() -> bool:
	return ClassDB.class_exists("MikiriBot") and FileAccess.file_exists(MODEL_PATH)

func _ready() -> void:
	if not available():
		return
	_loading = true
	status = "Miai を読み込み中…"
	var bot: Object = ClassDB.instantiate("MikiriBot")
	var out := [""]
	var task := WorkerThreadPool.add_task(func():
		out[0] = bot.load_model(FileAccess.get_file_as_bytes(MODEL_PATH)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_loading = false
	if out[0] != "":
		push_warning("Miai を読み込めません: " + out[0])
		status = "Miai を読み込めません：" + out[0]
		return
	_bot = bot
	status = ""

## 対局の初めに、Miai が打つ席を決める。bots: エンジンの席 → bot（A / B / C。mikiri.json の順位点の重み）
func start(bots: Dictionary) -> void:
	_seats = {}
	for p in bots:
		_seats[p] = {"s": null, "bot": bots[p], "fed": 0, "kyoku": "", "last": null, "busy": false}

func uses(p: int) -> bool:
	return _seats.has(p) and (_bot != null or _loading)

## 増えたイベントを先に送っておく（答えは待たない）
func prefeed(G) -> void:
	for p in _seats:
		if not _seats[p].busy:
			_sync(G, p)

## 席 p の行動（エンジンの形）。答えられなければ null
func act(G, p: int, kind: String, data):
	var r = await _sync(G, p)
	return Mjai.fromMikiri(r, kind, data) if r != null else null

## アドバイス用：席 p の答えを Mortal の /evaluate と同じ形 {can_act, reaction, candidates:[{action, q}], riichi_discard?, riichi_candidates?} にする。
## Miai の行動は「リーチ+打牌」「手出し/ツモ切り」まで分かれているので、Mortal の名前ごとに確率を足し、q = log(確率)（percents の softmax で元の割合に戻る）
func evaluate(G, p: int):
	var r = await _sync(G, p)
	if r == null or not (r.get("reply") is Dictionary) or r.get("top_k", []).is_empty():
		return null
	var sum := {}
	var rsum := {}
	var best_rd = null
	for c in r.top_k:
		var a = c.get("mjai")
		if not (a is Dictionary) or float(c.prob) <= 0.0:
			continue
		var name = {"dahai": a.get("pai"), "reach_dahai": "reach", "ankan": "kan", "kakan": "kan", "daiminkan": "kan", "hora": "hora", "pon": "pon", "none": "none"}.get(a.type)
		if a.type == "chi":
			name = "chi_" + Mjai.chiVariant(a)
		if name == null:
			continue
		sum[name] = sum.get(name, 0.0) + float(c.prob)
		if a.type == "reach_dahai":
			rsum[a.pai] = rsum.get(a.pai, 0.0) + float(c.prob)
			if best_rd == null:
				best_rd = a
	var res := {"can_act": true, "reaction": r.reply, "candidates": _qs(sum)}
	if rsum.size():
		res.riichi_candidates = _qs(rsum)
		res.riichi_discard = best_rd
	return res

static func _qs(d: Dictionary) -> Array:
	var out := []
	for k in d:
		out.append({"action": k, "q": log(d[k])})
	out.sort_custom(func(a, b): return a.q > b.q)
	return out

## 席 p のセッションに、まだ送っていないイベントを送る（別スレッド）。同じ席は 1 つずつ。最後の答えを返す
func _sync(G, p: int):
	while _loading:
		await get_tree().process_frame
	var st: Dictionary = _seats.get(p, {})
	if st.is_empty() or _bot == null:
		return null
	while st.busy:
		await get_tree().process_frame
	st.busy = true
	var ev := Mjai.toMjai(G, p)
	var kyoku := JSON.stringify(ev[1]) if ev.size() > 1 else ""
	if st.s == null:
		st.s = _bot.new_session(Mjai.mjaiSeat(G, p), G.length == 1, st.bot)
	if kyoku != st.kyoku:
		# 新しい局: start_game から送り直す（start_kyoku で Mikiri は局の記憶を消す）
		st.kyoku = kyoku
		st.fed = 0
		st.last = null
	if st.s != null and ev.size() > st.fed:
		var s: Object = st.s
		var body := JSON.stringify(ev.slice(st.fed))
		var out := [""]
		var task := WorkerThreadPool.add_task(func(): out[0] = s.feed(body))
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		st.fed = ev.size()
		var r = JSON.parse_string(out[0])
		if r is Dictionary and r.has("error"):
			push_warning("Miai のエラー: " + str(r.error))
			st.s = null   # 記憶が壊れたかもしれないので、次は作り直して局の頭から
			st.kyoku = ""
			r = null
		st.last = r if r is Dictionary else null
	st.busy = false
	return st.last
