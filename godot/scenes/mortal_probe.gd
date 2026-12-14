extends Control
## Mortal（GDExtension）が動くかを確かめる画面。本番の画面ではない。
## 記録した局ログを流し込み、別スレッド（WorkerThreadPool）で evaluate / act を何回か呼んで、
## 選んだ手と 1 局面あたりの時間を画面に出す。失敗も全部画面に出す（スマホでログを見られなくても分かるように）。

const MODEL_PATH := "res://models/mortal-s42.onnx"
const LOG_PATH := "res://scenes/mortal_probe_log.json"
const N_DECISIONS := 8

@onready var _label: RichTextLabel = $Text

var _task_id := -1


func _ready() -> void:
	_say("[b]Mortal probe[/b]  %s / %s / %d threads" % [OS.get_name(), Engine.get_architecture_name(), OS.get_processor_count()])
	if not ClassDB.class_exists("MortalBot"):
		_say("[color=red]MortalBot クラスが無い：GDExtension（addons/mortal）が読み込まれていない[/color]")
		return
	_task_id = WorkerThreadPool.add_task(_work, false, "mortal probe")


func _exit_tree() -> void:
	if _task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(_task_id)


## 別スレッドで走る。画面への書き込みは call_deferred でメインスレッドに渡す
func _work() -> void:
	var t0 := Time.get_ticks_usec()
	var bytes := FileAccess.get_file_as_bytes(MODEL_PATH)
	if bytes.is_empty():
		_say_bg("[color=red]モデルを読めない: %s (%s)[/color]" % [MODEL_PATH, error_string(FileAccess.get_open_error())])
		return
	_say_bg("モデル %.1f MB を読んだ (%d ms)" % [bytes.size() / 1048576.0, (Time.get_ticks_usec() - t0) / 1000])

	var bot: Object = ClassDB.instantiate("MortalBot")
	t0 = Time.get_ticks_usec()
	var err: String = bot.load_model(bytes)
	if err != "":
		_say_bg("[color=red]load_model 失敗: %s[/color]" % err)
		return
	_say_bg("load_model %d ms" % ((Time.get_ticks_usec() - t0) / 1000))

	var log_text := FileAccess.get_file_as_string(LOG_PATH)
	var game_log = JSON.parse_string(log_text)
	if typeof(game_log) != TYPE_DICTIONARY:
		_say_bg("[color=red]局ログを読めない: %s[/color]" % LOG_PATH)
		return
	var seat: int = game_log["seat"]
	var events: Array = game_log["events"]

	# 自分のツモ直後を N_DECISIONS 個
	var points: Array[int] = []
	for i in events.size():
		var e: Dictionary = events[i]
		if e["type"] == "tsumo" and int(e["actor"]) == seat:
			points.append(i)
	points = points.slice(0, N_DECISIONS)

	var total_ms := 0.0
	var n := 0
	for i in points:
		var ev_json := JSON.stringify(events.slice(0, i + 1))
		var t := Time.get_ticks_usec()
		var res = JSON.parse_string(bot.evaluate(seat, ev_json))
		var ms := (Time.get_ticks_usec() - t) / 1000.0
		if typeof(res) != TYPE_DICTIONARY or res.has("error"):
			_say_bg("[color=red]evaluate 失敗: %s[/color]" % str(res))
			return
		var a = JSON.parse_string(bot.act(seat, ev_json, "max"))
		if typeof(a) != TYPE_DICTIONARY or a.has("error"):
			_say_bg("[color=red]act 失敗: %s[/color]" % str(a))
			return
		var top := ""
		for c in (res["candidates"] as Array).slice(0, 3):
			top += "%s %.2f  " % [c["action"], c["q"]]
		_say_bg("#%d  act=%s  向聴=%s  %.0f ms  [%s]" % [i, JSON.stringify(a["action"]), str(res.get("shanten", "?")), ms, top])
		if n > 0:  # 1 回目は温まっていないので平均から外す
			total_ms += ms
		n += 1
	if n > 1:
		_say_bg("[b]evaluate 平均 %.1f ms / 局面[/b]（%d 局面、1 回目を除く）" % [total_ms / (n - 1), n - 1])
	_say_bg("[color=green]完了[/color]")


func _say_bg(text: String) -> void:
	_say.call_deferred(text)


func _say(text: String) -> void:
	print_rich(text)
	_label.append_text(text + "\n")
