class_name MortalClient
extends Node
## Mortal の呼び出し口。web/mortal-local.js と同じく post('/act' | '/evaluate', body) だけを見せる。
##   native : GDExtension の MortalBot（この端末で計算。スマホではこちら）
##   http   : PC の server/app.py（127.0.0.1:8787）
## どちらも同じ形の Dictionary を返す。使えないときは null。

const API := "http://127.0.0.1:8787"

const MODEL_PATH := "res://models/mortal-s42.onnx"

var kind := ""  ## "native" / "http" / "none"
var status := "" ## 画面に出す状態（読み込み中・失敗の理由など）
var _bot: Object = null
var _loading := false
## サーバーに届かなかったら、しばらく聞かない（毎手番 timeout まで待たされて卓が止まるので）。
## 止まっている間に戻ったかは、RETRY_MS ごとに /health を短い timeout で確かめ直す（推論そのものは遅くても待つ）
const RETRY_MS := 10000
var _down_until := 0
var _was_down := false

## 端末内（GDExtension＋モデル同梱）を優先。無ければ PC のサーバー
func _ready() -> void:
	if ClassDB.class_exists("MortalBot") and FileAccess.file_exists(MODEL_PATH):
		kind = "native"
		_load_native()
	else:
		kind = "http"
		status = "PC のサーバーで計算"

## モデルの読み込み（1秒前後）も別スレッドで。終わるまで post は待つ
func _load_native() -> void:
	_loading = true
	status = "Mortal を読み込み中…"
	var t0 := Time.get_ticks_msec()
	var out := [""]
	var bot: Object = ClassDB.instantiate("MortalBot")
	var task := WorkerThreadPool.add_task(func():
		out[0] = bot.load_model(FileAccess.get_file_as_bytes(MODEL_PATH)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_loading = false
	if out[0] != "":
		push_warning("Mortal を読み込めません: " + out[0])
		status = "Mortal を読み込めません：" + out[0]
		kind = "http"
		return
	_bot = bot
	status = "この端末で計算（読み込み %d ms）" % (Time.get_ticks_msec() - t0)

const HEADS_PATH := "res://models/mortal-s42.heads.txt"

## モデルに足した性格の頭の名前（並び順 = 頭の番号 1, 2, ...）。一覧とモデルの頭の数が合わなければ空（全員 S42）
func head_names() -> Array:
	if _bot == null or not _bot.has_method("head_count") or not FileAccess.file_exists(HEADS_PATH):
		return []
	var names := Array(FileAccess.get_file_as_string(HEADS_PATH).strip_edges().split("\n"))
	return names if names.size() == _bot.head_count() else []

func post(path: String, body: Dictionary) -> Variant:
	while _loading:
		await get_tree().process_frame
	if kind == "native" and _bot != null:
		return await _native(path, body)
	return await _http(path, body)

## 推論は別スレッドで（画面を止めない）。MortalBot は複数スレッドから同時に呼べる
func _native(path: String, body: Dictionary) -> Variant:
	var events := JSON.stringify(body.get("events", []))
	var seat: int = body.get("seat", 0)
	var level: String = body.get("level", "max")
	## 性格（core/personality.gd）。古い拡張には act_style が無いので、そのときは素の act
	var style := JSON.stringify(body["style"]) if body.has("style") and _bot.has_method("act_style") else ""
	var out := [""]
	var bot := _bot
	var task := WorkerThreadPool.add_task(func():
		if path != "/act":
			out[0] = bot.evaluate(seat, events)
		elif style != "":
			out[0] = bot.act_style(seat, events, level, style)
		else:
			out[0] = bot.act(seat, events, level))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	var res = JSON.parse_string(out[0])
	if res is Dictionary and res.has("error"):
		push_warning("Mortal のエラー: " + str(res.error))
		return null
	return res if res is Dictionary else null

func _http(path: String, body: Dictionary) -> Variant:
	if Time.get_ticks_msec() < _down_until:
		return null
	if _was_down:
		if (await _request("/health", HTTPClient.METHOD_GET, "", 1.5)) == null:
			_down()
			return null
		_was_down = false
	var r = await _request(path, HTTPClient.METHOD_POST, JSON.stringify(body), 8.0)
	if r == null:
		_down()
		return null
	var res = JSON.parse_string((r[3] as PackedByteArray).get_string_from_utf8())
	return res if res is Dictionary else null

## 1回の HTTP。届かなければ null、届けば request_completed の中身
func _request(path: String, method: int, data: String, timeout: float) -> Variant:
	var req := HTTPRequest.new()
	req.timeout = timeout
	add_child(req)
	if req.request(API + path, ["Content-Type: application/json"], method, data) != OK:
		req.queue_free()
		return null
	var r: Array = await req.request_completed
	req.queue_free()
	if r[0] != HTTPRequest.RESULT_SUCCESS or r[1] != 200:
		push_warning("Mortal サーバーに届きません: %s result=%s code=%s" % [path, r[0], r[1]])
		return null
	return r

func _down() -> void:
	_was_down = true
	_down_until = Time.get_ticks_msec() + RETRY_MS
