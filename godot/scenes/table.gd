extends Control
## 卓の画面：MjGame を回し、人間の操作（打牌・リーチ・鳴き・和了）と Mortal の相手・推奨をつなぐ。
## web/ui.js の流れを移したもの。アドバイザー欄・手牌の上の推奨・自動和了/鳴き/ツモ切り・設定・音もここでつなぐ。
## 確認用の引数（`--` のあと）:
##   --shot=path.png  数秒後（--shot-at=秒）か、自分の手番で Mortal の推奨が出たとき（--shot-on-turn）の画面を保存して終わる
##   --auto           自分の席も自動で打つ
##   --watch          「AIにおまかせ」を入れた状態で始める
##   --opp-ai=miai    相手の AI（mortal / miai / mix）
##   --teacher=miai   アドバイスの AI（mortal / miai / both）
##   --panel / --no-panel / --settings  アドバイザー欄・設定を開いた状態で始める

const HUMAN := 0
const LEVEL_NAMES := {"max": "最強", "strong": "強い", "normal": "ふつう", "easy": "やさしい"}
const DRAWER_W := 400.0
const AUTOS_W := 150.0
const SETTINGS_PATH := "user://settings.cfg"

@onready var board: Board = $Board
@onready var actions: HBoxContainer = $Actions
@onready var status_label: Label = $Advice
@onready var mortal: MortalClient = MortalAI  ## タイトル画面のうちから読み込んでいる
@onready var miai: MikiriClient = MiaiAI      ## 相手の AI のもう1つ（Miai）。PC・スマホだけ
@onready var result: PanelContainer = $Result
@onready var result_text: RichTextLabel = $Result/V/Text
@onready var result_next: Button = $Result/V/Next

var G: MjGame
var settings := {"advice": true, "hint": true, "open": false, "mortal": true, "level": "normal", "speed": 0.55, "tg_dim": true, "aka": true, "length": 1, "chara": 0, "hands": true, "tips": true, "rival": "random", "settai": "you", "opp_ai": "mortal", "teacher": "mortal"}
## 手牌の横の切り替え。call は on（鳴く・聞く）/ off（鳴きなし）/ mortal（Mortal が鳴くと判断したときだけ聞く）
var autos := {"win": false, "call": "on", "giri": false}
var watch := false        ## AIにおまかせ：自分の席も先生のAIが打つ（眺めて勉強する）。推奨は見せたまま、少し間を置いて打つ
var stats := {"n": 0, "match": 0}
var pending = null        ## {kind, data}：人間の答え待ち
var riichi_mode := false
var analysis = null       ## G.analyze(HUMAN)（自分の手番だけ）
var mortal_res = null     ## Mortal の /evaluate の答え（いまの pending に対するもの）
var mortal_loading := false
var miai_res = null       ## 先生「両方」のとき、Miai の /evaluate と同じ形の答え（棒グラフの2本目）
var mortal_off := false   ## 相手の問い合わせが失敗した（簡易AIで代打ち中）
var _seen := 0            ## 演出を出した events の数
var _shot := ""
var _shot_at := 0.0
var _auto := false
var _shot_result := false
var _reveal_skip := false ## 結果を順に見せている途中でタップされた
var _stamp: Label = null  ## 結果の枠に押した「満貫」などの判子
var _result_char: Control = null  ## 和了の結果の左に立つ、和了った人のキャラ
var _result_card: Panel = null    ## キャラと結果を1枚にのせる背景のカード（このあいだ結果の枠は透明）
var _shot_delay := 0.3    ## --shot-delay=秒：撮る条件がそろってから待つ時間（手の動きが落ち着くまで）
var _shot_when := ""      ## --shot-when=riichi|call：その場面で Mortal の答えが出たら撮る
var _t := 0.0

# 画面の部品（コードで作る）
var drawer: PanelContainer
var panel_rt: RichTextLabel
var mini_rt: RichTextLabel
var legend_rt: RichTextLabel
var score_pop: PanelContainer
var score_rt: RichTextLabel
var score_flip := false  ## 点数表を自分と逆（子なら親）の表にする
var score_fu := false    ## 点数表の欄で符の表を見せる
var topbar: HBoxContainer
var autos_box: VBoxContainer
var waits_btn: Button   ## 押しているあいだだけ今の待ちを出す（テンパイのときだけ見える）
var settings_pop: PanelContainer
var toast_label: Label
var confirm: ConfirmationDialog
var sound: Sound
var drawer_open := false
var _panel_dirty := true

signal acted(a)
signal _never  ## 終わった対局の待ちを止めておくため（発火しない）

func _ready() -> void:
	_load_settings()
	watch = get_tree().get_meta("watch", false) or "--watch" in OS.get_cmdline_user_args()   # タイトルの「AIの対局を見る」から来たか
	Cast.pick(int(settings.chara))
	sound = Sound.new()
	sound.name = "Sound"
	add_child(sound)
	_build_ui()
	var open_panel := get_viewport_rect().size.x >= 1500.0
	var open_settings := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			_shot = a.substr(7)
		elif a == "--shot-on-turn":
			_shot_at = -1.0
		elif a.begins_with("--shot-at="):
			_shot_at = float(a.substr(10))
		elif a == "--auto":
			_auto = true
		elif a == "--hanchan":  # 確認用：設定を保存せずに半荘戦にする
			settings.length = 2
		elif a.begins_with("--opp-ai="):  # 確認用：相手の AI（mortal / miai / mix）を設定を保存せずに
			settings.opp_ai = a.substr(9)
		elif a.begins_with("--teacher="):
			settings.teacher = a.substr(10)
		elif a.begins_with("--speed="):  # 確認用：AI の考える間（秒）
			settings.speed = float(a.substr(8))
		elif a.begins_with("--shot-delay="):
			_shot_delay = float(a.substr(13))
		elif a.begins_with("--shot-when="):
			_shot_when = a.substr(12)
			_shot_at = -1.0
		elif a == "--shot-on-result":
			_shot_result = true
			_shot_at = -1.0
		elif a == "--panel":
			open_panel = true
		elif a == "--no-panel":
			open_panel = false
		elif a == "--settings":
			open_settings = true
	if _shot != "" and _shot_at == 0.0:
		_shot_at = 6.0
	board.me = HUMAN
	board.tile_pressed.connect(_on_tile)
	board.hand_left = AUTOS_W + 16.0
	status_label.text = mortal.status
	result.set_anchors_preset(Control.PRESET_TOP_LEFT)
	result_text.custom_minimum_size = Vector2(620, 0)
	UI.style_button(result_next, "gold", 22, 56)
	result_next.custom_minimum_size.x = 220
	result.add_theme_stylebox_override("panel", UI.panel())
	UI.style_rich(result_text, 19)
	result.hide()
	result.gui_input.connect(_on_result_input)
	_set_drawer(open_panel)
	if open_settings:
		settings_pop.show()
	get_viewport().size_changed.connect(_layout)
	new_game()
	var fade := ColorRect.new()
	fade.color = UI.BG_DEEP
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(fade)
	var ftw := fade.create_tween()
	ftw.tween_property(fade, "color:a", 0.0, 0.35)
	ftw.tween_callback(fade.queue_free)

func _process(d: float) -> void:
	_t += d
	if _panel_dirty:
		_panel_dirty = false
		_refresh_panels()
	if waits_btn.visible != board.waits_ready:
		waits_btn.visible = board.waits_ready
		if not waits_btn.visible:
			board.waits_hold = false
	board.top_right_x = topbar.global_position.x - board.global_position.x
	if status_label.text != mortal.status:
		status_label.text = mortal.status
	status_label.visible = not mortal.status.begins_with("この端末で計算") and not mortal.status.begins_with("PC の")
	status_label.position.y = 118.0 if board.show_ura else 70.0  # 裏ドラの段が出ている間はその下へ
	if _shot == "":
		return
	var on_turn := _shot_at < 0.0 and pending != null and mortal_res != null and _t > 1.0 and not _shot_result
	on_turn = on_turn and (settings.teacher != "both" or miai_res != null)
	if _shot_result:
		on_turn = result.visible and not result_next.disabled and _stamp_settled()
	elif _shot_when == "riichi":
		on_turn = on_turn and pending.kind == "turn" and analysis != null and analysis.canRiichi
	elif _shot_when == "call":
		on_turn = on_turn and pending.kind == "call"
	elif _shot_when == "mid":  # 局の中盤の自分の手番（河が並んでいて、推奨が割れている場面）
		on_turn = on_turn and _mid_turn()
	if on_turn or (_shot_at > 0.0 and _t >= _shot_at):
		var path := _shot
		_shot = ""
		await get_tree().create_timer(_shot_delay).timeout
		get_viewport().get_texture().get_image().save_png(path)
		print("saved ", path)
		get_tree().quit()

# ---------- 画面の部品 ----------
func _build_ui() -> void:
	# 右のアドバイザー欄
	drawer = PanelContainer.new()
	drawer.add_theme_stylebox_override("panel", UI.wood(UI.WOOD, 14, 18, 14))
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	drawer.add_child(sc)
	panel_rt = _rich(18)
	panel_rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(panel_rt)
	add_child(drawer)
	# 手牌の上の1行
	mini_rt = _rich(18)
	mini_rt.autowrap_mode = TextServer.AUTOWRAP_OFF
	mini_rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(mini_rt)
	legend_rt = _rich(15)   # 先生「両方」のとき、手牌の上の2本の棒の見分け方
	legend_rt.autowrap_mode = TextServer.AUTOWRAP_OFF
	legend_rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend_rt.size = Vector2(220, 30)
	legend_rt.text = "[bgcolor=#0d1f18cc] [color=#e07a52]■[/color] Mortal　[color=#4f8fe6]■[/color] Miai [/bgcolor]"
	legend_rt.visible = false
	add_child(legend_rt)
	# 右上のボタン
	topbar = HBoxContainer.new()
	topbar.add_theme_constant_override("separation", 8)
	topbar.add_child(_small_button("点数表", func():
		score_pop.visible = not score_pop.visible
		_panel_dirty = true))
	topbar.add_child(_small_button("助言", func(): _set_drawer(not drawer_open)))
	topbar.add_child(_small_button("設定", func():
		settings_pop.visible = not settings_pop.visible
		_layout()))
	topbar.add_child(_small_button("新しい対局", func(): confirm.popup_centered()))
	add_child(topbar)
	# 点数表（右上の「点数表」で開け閉め）
	score_pop = PanelContainer.new()
	var ssb := UI.panel()
	ssb.content_margin_left = 14
	ssb.content_margin_right = 14
	ssb.content_margin_top = 10
	ssb.content_margin_bottom = 10
	score_pop.add_theme_stylebox_override("panel", ssb)
	score_pop.hide()
	score_rt = _rich(16)
	score_rt.autowrap_mode = TextServer.AUTOWRAP_OFF
	score_rt.add_theme_constant_override("table_h_separation", 14)
	score_rt.add_theme_constant_override("table_v_separation", 0)
	score_rt.meta_clicked.connect(func(m):
		if str(m) == "fu": score_fu = not score_fu
		else: score_flip = not score_flip
		_panel_dirty = true)
	score_pop.add_child(score_rt)
	add_child(score_pop)
	# 左下の切り替え（自動和了・鳴き・ツモ切り）
	autos_box = VBoxContainer.new()
	autos_box.add_theme_constant_override("separation", 6)
	add_child(autos_box)
	_build_autos()
	waits_btn = Button.new()
	waits_btn.text = "待ち"
	waits_btn.custom_minimum_size = Vector2(96, 52)
	UI.style_button(waits_btn, "", 19, 52)
	waits_btn.visible = false
	waits_btn.button_down.connect(func(): board.waits_hold = true; board.dirty = true)
	waits_btn.button_up.connect(func(): board.waits_hold = false; board.dirty = true)
	add_child(waits_btn)
	_build_settings()
	toast_label = Label.new()
	toast_label.add_theme_font_size_override("font_size", 19)
	toast_label.add_theme_font_override("font", UI.FONT_MED)
	toast_label.add_theme_stylebox_override("normal", UI.panel())
	toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.hide()
	add_child(toast_label)
	confirm = ConfirmationDialog.new()
	confirm.dialog_text = "いまの対局をやめて、新しく始めますか？"
	confirm.ok_button_text = "はじめる"
	confirm.cancel_button_text = "やめる"
	confirm.confirmed.connect(new_game)
	confirm.min_size = Vector2i(460, 170)
	confirm.get_label().add_theme_font_size_override("font_size", 20)
	confirm.add_theme_stylebox_override("panel", UI.panel())
	confirm.borderless = true
	UI.style_button(confirm.get_ok_button(), "primary", 20, 52)
	UI.style_button(confirm.get_cancel_button(), "", 20, 52)
	for bt in [confirm.get_ok_button(), confirm.get_cancel_button()]:
		bt.custom_minimum_size.x = 140
	add_child(confirm)
	move_child(result, -1)

func _rich(fs: int) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UI.style_rich(rt, fs)
	return rt

func _box(bg: Color, border: Color, radius: int, bw: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb

func _small_button(text: String, f: Callable, kind := "") -> Button:
	var b := UI.make_button(text, func():
		UI.buzz(12)
		f.call(), kind, 19, 52)
	b.custom_minimum_size.x = 96
	return b

func _build_autos() -> void:
	for c in autos_box.get_children():
		autos_box.remove_child(c)
		c.queue_free()
	var call_label: String = {"on": "鳴きあり", "off": "鳴きなし", "mortal": "鳴き：" + teacher()}[autos.call]
	var list := [["AIにおまかせ", "watch", watch]]
	if not watch:   # おまかせ中は、ほかの切り替えは効かないので出さない
		list += [["自動和了", "win", autos.win], [call_label, "call", autos.call != "on"], ["ツモ切り", "giri", autos.giri]]
	for e in list:
		var b := Button.new()
		b.text = e[0]
		b.custom_minimum_size = Vector2(AUTOS_W, 52)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_paint_toggle(b, e[2])
		b.icon = _lamp(e[2])
		var key: String = e[1]
		b.pressed.connect(func(): _toggle_auto(key))
		autos_box.add_child(b)
	# 「鳴き：Mortal」などで幅が変わるので、手牌の位置も合わせ直す
	_layout.call_deferred()

func _paint_toggle(b: Button, on: bool) -> void:
	UI.style_button(b, "gold" if on else "", 17, 48)
	if not on:
		for c in ["font_color", "font_hover_color", "font_pressed_color"]:
			b.add_theme_color_override(c, Color(UI.SUMI, 0.6))   # 木札の上なので墨の薄い色

static var _lamps := {}
## 切り替えの小さな灯り（オンは明るい緑、オフは暗い丸）
func _lamp(on: bool) -> Texture2D:
	if _lamps.has(on):
		return _lamps[on]
	var n := 18
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	var col := Color("2f8f4e") if on else Color("4a3a2c")
	for y in n:
		for x in n:
			var d := Vector2(x - n / 2.0 + 0.5, y - n / 2.0 + 0.5).length()
			if d <= n / 2.0 - 0.5:
				var c := col if d < n / 2.0 - 2.5 else (Color("2a1a0e") if on else Color("2e1f14"))
				if on and d < 3.0:
					c = Color("b9f5c8")
				img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	_lamps[on] = tex
	return tex

func _toggle_auto(key: String) -> void:
	if key == "watch":
		watch = not watch
		_build_autos()
		_turn_buttons()
		if watch and pending != null:   # 押した時点の手番から打つ
			_watch_play(pending)
		return
	if key == "call":
		autos.call = {"on": "off", "off": "mortal", "mortal": "on"}[autos.call]
	else:
		autos[key] = not autos[key]
	_build_autos()
	# 押した時点の手番にも効かせる
	if pending != null:
		var P: Dictionary = G.players[HUMAN]
		if pending.kind == "turn" and key == "giri" and autos.giri and P.drawn != null and pending.data.tsumoEval == null and not P.riichi:
			_act({"type": "discard", "k": P.drawn, "red": P.drawnRed})
		elif pending.kind == "call" and key == "call" and autos.call == "off":
			_act({"type": "pass"})
		elif pending.kind == "turn" and key == "win" and autos.win and pending.data.tsumoEval != null:
			_act({"type": "tsumo"})
		elif pending.kind == "ron" and key == "win" and autos.win:
			_act({"type": "ron"})

func _build_settings() -> void:
	settings_pop = PanelContainer.new()
	settings_pop.add_theme_stylebox_override("panel", UI.panel())
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	settings_pop.add_child(outer)
	# 見出しの行（閉じるは常に見える）
	var head := HBoxContainer.new()
	var title := UI.label("設定", UI.FS_TITLE, UI.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(_small_button("閉じる", func(): settings_pop.hide(), "gold"))
	outer.add_child(head)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 8)
	sc.add_child(v)
	var grid := [null]  # ラムダは変数を値で取り込むので、入れ物に入れて渡す
	var section := func(text: String) -> void:
		var l := UI.label(text, 17, UI.GOLD)
		v.add_child(l)
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 12)
		g.add_theme_constant_override("v_separation", 8)
		v.add_child(g)
		grid[0] = g
	var check := func(text: String, on: bool, f: Callable) -> void:
		var c := CheckButton.new()
		c.text = text
		c.button_pressed = on
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.custom_minimum_size = Vector2(0, 54)
		c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		c.add_theme_font_override("font", UI.FONT_MED)
		c.add_theme_font_size_override("font_size", 18)
		for cc in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			c.add_theme_color_override(cc, UI.INK)
		c.add_theme_icon_override("checked", _switch(true))
		c.add_theme_icon_override("unchecked", _switch(false))
		var row := UI.box(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), 12, 0)
		row.content_margin_top = 6
		row.content_margin_bottom = 6
		for st in ["normal", "hover", "pressed", "hover_pressed"]:
			c.add_theme_stylebox_override(st, row)
		c.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		c.mouse_filter = Control.MOUSE_FILTER_PASS
		c.toggled.connect(func(x):
			UI.buzz(10)
			f.call(x))
		grid[0].add_child(c)
	section.call("アドバイス")
	check.call("アドバイスを表示", settings.advice, func(on): _set_opt("advice", on))
	check.call("おすすめ牌を手牌で示す", settings.hint, func(on): _set_opt("hint", on))
	check.call(teacher() + " に聞く", settings.mortal, func(on):
		_set_opt("mortal", on)
		if on and pending != null and pending.kind != "ron":
			_ask_mortal(pending))
	check.call("AIの手牌を見る（練習用）", settings.open, func(on): _set_opt("open", on))
	check.call("相手のツモ切りを暗く表示", settings.tg_dim, func(on): _set_opt("tg_dim", on))
	check.call("打牌でキャラの手を出す", settings.hands, func(on): _set_opt("hands", on))
	check.call("説明の文を表示（操作の案内・ルールの説明）", settings.tips, func(on): _set_opt("tips", on))
	section.call("対局")
	check.call("赤ドラあり（次の対局から）", settings.aka, func(on): _set_opt("aka", on))
	v.add_child(_chara_row())
	v.add_child(_segment("対局（次から）", [["東風戦", 1], ["半荘戦", 2]], "length"))
	if miai.available():
		v.add_child(_segment("相手のAI（次から）", [["Mortal", "mortal"], ["Miai", "miai"], ["まぜる", "mix"]], "opp_ai"))
		v.add_child(_segment("アドバイスのAI（次から）", [["Mortal", "mortal"], ["Miai", "miai"], ["両方", "both"]], "teacher"))
	v.add_child(_segment("相手の強さ（Mortal）", [["やさしい", "easy"], ["ふつう", "normal"], ["強い", "strong"], ["最強", "max"]], "level"))
	v.add_child(_segment("ライバルの相手", [["あなた", "you"], ["ランダム", "random"]], "rival"))
	v.add_child(_segment("接待の相手", [["あなた", "you"], ["ランダム", "random"]], "settai"))
	v.add_child(_segment("AIの速さ", [["じっくり", 1.6], ["ゆっくり", 0.95], ["ふつう", 0.55], ["速い", 0.2]], "speed"))
	section.call("音")
	check.call("BGM", sound.opt.bgm, func(on): sound.set_opt("bgm", on))
	var sget := func(k): return sound.opt[k]
	var sset := func(k, x): sound.set_opt(k, x)
	v.add_child(_segment("ふだんの曲", [["交互", 0], ["Parlor", 1], ["Party", 2]], "normal", sget, sset))
	v.add_child(_segment("リーチの曲", [["交互", 0], ["Final Hand", 1], ["Koto Chase", 2]], "riichi_bgm", sget, sset))
	check.call("効果音", sound.opt.sfx, func(on): sound.set_opt("sfx", on))
	check.call("掛け声・役の読み上げ", sound.opt.voice, func(on): sound.set_opt("voice", on))
	var hv := HBoxContainer.new()
	var lv := UI.label("音量", 18, UI.INK, false)
	lv.custom_minimum_size = Vector2(120, 0)
	hv.add_child(lv)
	var sl := HSlider.new()
	sl.min_value = 0
	sl.max_value = 100
	sl.step = 5
	sl.value = roundi(float(sound.opt.volume) * 100.0)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size = Vector2(0, 44)
	var track := UI.box(Color("1b110a"), Color(0, 0, 0, 0), 6, 0)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	var fill := UI.box(UI.GOLD, Color(0, 0, 0, 0), 6, 0)
	fill.content_margin_top = 4
	fill.content_margin_bottom = 4
	sl.add_theme_stylebox_override("slider", track)
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	sl.add_theme_icon_override("grabber", _knob())
	sl.add_theme_icon_override("grabber_highlight", _knob())
	sl.value_changed.connect(func(x): sound.set_opt("volume", x / 100.0))
	hv.add_child(sl)
	v.add_child(hv)
	var note := UI.label("ルール：東風戦・半荘戦（30,000点返し。届かなければ南入・西入のサドンデス、オーラスは親トップで終了）／鳴き・カンあり（喰いタンあり）／赤ドラは各色の5に1枚／持ち点25,000。アドバイザーは麻雀AI「Mortal」か「Miai」、相手の3人は「Mortal」か「Miai」（Miai Mahjong by nanomena, https://riichi.miai.moe/ 。モデルは Miai Model License 1.0）です。\n声：VOICEVOX:ずんだもん・VOICEVOX:春日部つむぎ・VOICEVOX:東北きりたん・VOICEVOX:四国めたん・VOICEVOX:東北ずん子・VOICEVOX:東北イタコ・VOICEVOX:WhiteCUL・VOICEVOX:あんこもん・VOICEVOX:冥鳴ひまり", 16, UI.SUB, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(300, 0)
	v.add_child(note)
	_set_status_note = UI.label("", 16, UI.SUB, false)
	v.add_child(_set_status_note)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(_small_button("タイトルへ戻る", func(): get_tree().change_scene_to_file("res://scenes/title.tscn")))
	v.add_child(row)
	settings_pop.hide()
	add_child(settings_pop)

var _set_status_note: Label
static var _switches := {}
## 設定の切り替えの形（丸いつまみが左右に動く）
func _switch(on: bool) -> Texture2D:
	if _switches.has(on):
		return _switches[on]
	var W := 60
	var H := 32
	var img := Image.create_empty(W, H, false, Image.FORMAT_RGBA8)
	var track := UI.GOLD if on else Color("3a2a1c")
	var knob_x := W - H / 2.0 if on else H / 2.0
	for y in H:
		for x in W:
			var cx := clampf(x + 0.5, H / 2.0, W - H / 2.0)
			var d := Vector2(x + 0.5 - cx, y + 0.5 - H / 2.0).length()
			if d <= H / 2.0:
				var c := track
				var kd := Vector2(x + 0.5 - knob_x, y + 0.5 - H / 2.0).length()
				if kd <= H / 2.0 - 3.0:
					c = Color("fff6e6") if on else Color("b8a47f")
				var a := clampf(H / 2.0 - d + 0.5, 0.0, 1.0)
				img.set_pixel(x, y, Color(c, a))
	var tex := ImageTexture.create_from_image(img)
	_switches[on] = tex
	return tex

var _knob_tex: Texture2D
func _knob() -> Texture2D:
	if _knob_tex != null:
		return _knob_tex
	var n := 30
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5 - n / 2.0, y + 0.5 - n / 2.0).length()
			if d <= n / 2.0:
				var c := Color("fff6e6") if d < n / 2.0 - 3.0 else UI.GOLD_DK
				img.set_pixel(x, y, Color(c, clampf(n / 2.0 - d + 0.5, 0.0, 1.0)))
	_knob_tex = ImageTexture.create_from_image(img)
	return _knob_tex

## 自分のキャラ：顔のボタンを並べる（名前は選んだものだけ横に出す）。対局の途中でも変えられ、
## そのキャラが相手に座っていれば入れ替わる
func _chara_row() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	var l := UI.label("", 18, UI.INK, false)
	l.custom_minimum_size = Vector2(170, 0)
	h.add_child(l)
	var btns: Array[Button] = []
	var paint := func() -> void:
		l.text = "自分のキャラ
" + CharData.CHARS[int(settings.chara)].name
		for i in btns.size():
			_paint_toggle(btns[i], int(settings.chara) == i)
	for i in CharData.CHARS.size():
		var b := Button.new()
		b.icon = load("res://assets/chars/%s_icon.png" % CharData.CHARS[i].key)
		b.expand_icon = true
		b.tooltip_text = CharData.CHARS[i].name
		b.custom_minimum_size = Vector2(60, 56)
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		btns.append(b)
		h.add_child(b)
		b.pressed.connect(func():
			_set_opt("chara", i)
			Cast.set_me(i)
			for p in 4:
				if p != HUMAN:
					G.players[p].name = Cast.of(p).name
			paint.call())
	paint.call()
	return h

## getter/setter を渡すと settings 以外（音の設定など）に使える
func _segment(label: String, items: Array, key: String, getter := Callable(), setter := Callable()) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var l := UI.label(label, 18, UI.INK, false)
	l.custom_minimum_size = Vector2(120, 0)
	h.add_child(l)
	var btns: Array[Button] = []
	for it in items:
		var b := Button.new()
		b.text = it[0]
		b.custom_minimum_size = Vector2(104, 50)
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		btns.append(b)
		h.add_child(b)
	var paint := func() -> void:
		for i in items.size():
			_paint_toggle(btns[i], (getter.call(key) if getter.is_valid() else settings[key]) == items[i][1])
	for i in items.size():
		var val = items[i][1]
		btns[i].pressed.connect(func():
			if setter.is_valid(): setter.call(key, val)
			else: _set_opt(key, val)
			paint.call())
	paint.call()
	return h

func _set_opt(key: String, value) -> void:
	settings[key] = value
	_save_settings()
	board.open_hands = settings.open
	board.tg_mode = settings.tg_dim
	board.show_hands = settings.hands
	if pending != null and pending.kind == "turn":
		_update_rec()
	_panel_dirty = true
	board.dirty = true

func _load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		for k in settings.keys():
			settings[k] = cf.get_value("s", k, settings[k])
	if int(settings.chara) >= CharData.CHARS.size():   # キャラが減ったとき（前に選んだ番号が無い）
		settings.chara = 0

func _save_settings() -> void:
	var cf := ConfigFile.new()
	for k in settings.keys():
		cf.set_value("s", k, settings[k])
	cf.save(SETTINGS_PATH)

func _set_drawer(open: bool) -> void:
	drawer_open = open
	drawer.visible = open
	_panel_dirty = true
	_layout()

## 部品の位置（画面の大きさとアドバイザー欄の開閉で決まる）
func _layout() -> void:
	var sz := get_viewport_rect().size
	var dw := DRAWER_W if drawer_open else 0.0
	board.offset_right = -dw
	drawer.position = Vector2(sz.x - DRAWER_W, 0)
	drawer.size = Vector2(DRAWER_W, sz.y)
	var bw := sz.x - dw
	var safe := UI.safe_margins(self)
	board.safe = safe
	# 右上のボタン：アドバイザー欄を開いているときは欄の上に載せる（卓の上に残すと対面の手牌を隠す）
	for b in topbar.get_children():
		b.custom_minimum_size.x = 0.0 if drawer_open else 96.0
	topbar.add_theme_constant_override("separation", 4 if drawer_open else 8)
	topbar.reset_size()
	(drawer.get_theme_stylebox("panel") as StyleBox).content_margin_top = topbar.size.y + 22.0
	if drawer_open:
		topbar.position = Vector2(sz.x - DRAWER_W + (DRAWER_W - topbar.size.x) / 2.0, 12 + safe.top)
		board.reserve_top_right = 0.0
	else:
		topbar.position = Vector2(bw - topbar.size.x - 12 - safe.right, 10 + safe.top)
		board.reserve_top_right = topbar.size.x + 24.0
	autos_box.reset_size()
	autos_box.position = Vector2(10 + safe.left, sz.y - autos_box.size.y - 12 - safe.bottom)
	# 手牌は左下の切り替えボタンの実際の右端より右から並べる（文字や灯りで幅が広がっても重ねない）
	var autos_r := autos_box.position.x + autos_box.size.x
	board.hand_left = autos_r + 18.0
	var hand_top := board.hand_top(Vector2(bw, sz.y))
	actions.set_anchors_preset(Control.PRESET_TOP_LEFT)
	actions.size = Vector2(bw - autos_r - 30, 56)
	actions.position = Vector2(autos_r + 14, hand_top - 64 - (Board.BAR_H + 14.0 if not board.rec_pcts.is_empty() else 0.0))
	mini_rt.position = Vector2(autos_r + 14, hand_top - 40)
	legend_rt.position = Vector2(autos_box.position.x, autos_box.position.y - 34)
	_set_waits_bottom()
	waits_btn.reset_size()
	waits_btn.position = Vector2(bw - waits_btn.size.x - 14 - safe.right, actions.position.y - waits_btn.size.y - 10)
	mini_rt.size = Vector2(maxf(200, bw - autos_r - 34), 34)
	if score_pop.visible:
		score_pop.reset_size()
		score_pop.position = Vector2(10 + safe.left, 70 + safe.top)
	if settings_pop.visible:
		settings_pop.size = Vector2(minf(820, bw - 32), sz.y - 24)
		settings_pop.position = Vector2((bw - settings_pop.size.x) / 2.0, 12)
		if _set_status_note != null:
			_set_status_note.text = "計算：" + mortal.status
	toast_label.size = Vector2(minf(640, bw - 40), 0)
	toast_label.reset_size()
	toast_label.size.x = minf(640, bw - 40)
	toast_label.position = Vector2((bw - toast_label.size.x) / 2.0, 70)
	if result.visible:
		result.reset_size()
		result.position = Vector2((bw - result.size.x) / 2.0, maxf(10, (sz.y - result.size.y) / 2.0))
		# 和了った人のキャラを左に立たせ、結果の枠はその右へ（入らない幅なら出さない）
		# キャラはカードの枠の中に収める（絵は 360 四方いっぱいに描かれているので、枠より大きくするとはみ出す）
		if _result_char != null:
			const PAD := 10.0
			var cw := minf(result.size.y - PAD * 2.0, bw - result.size.x - PAD * 3.0)
			var on := cw >= 240.0
			_result_char.visible = on
			_result_card.visible = on
			# カードがあるあいだ、結果の枠は透明にしてカードの上に字だけのせる
			result.add_theme_stylebox_override("panel", _clear_panel() if on else UI.panel())
			if on:
				_result_char.size = Vector2(cw, cw)
				var x0 := (bw - (PAD + cw + result.size.x)) / 2.0
				result.position.x = x0 + PAD + cw
				_result_card.position = Vector2(x0, result.position.y)
				_result_card.size = Vector2(PAD + cw + result.size.x, result.size.y)
				_result_char.position = Vector2(x0 + PAD, result.position.y + (result.size.y - cw) / 2.0)

func toast(msg: String) -> void:
	toast_label.text = msg
	toast_label.show()
	_layout()
	await get_tree().create_timer(4.0).timeout
	if toast_label.text == msg:
		toast_label.hide()

## アドバイザー欄と手牌の上の1行を書き直す（状態が変わったら _panel_dirty を立てる）
func _refresh_panels() -> void:
	if G == null:
		return
	if drawer_open:
		AdvisorView.write_panel(panel_rt, self)
	mini_rt.visible = AdvisorView.write_mini(mini_rt, self)
	legend_rt.visible = not board.rec_pcts2.is_empty() and board.can_discard
	if score_pop.visible:
		AdvisorView.write_score_table(score_rt, self)
	_layout()

# ---------- 対局の流れ ----------
func new_game() -> void:
	pending = null
	riichi_mode = false
	analysis = null
	mortal_res = null
	miai_res = null
	mortal_loading = false
	stats = {"n": 0, "match": 0}
	result.hide()
	_free_result_char()
	if _stamp != null:
		_stamp.queue_free()
		_stamp = null
	_set_buttons([])
	board.can_discard = false
	Cast.pick(int(settings.chara), true)   # 相手の3人は対局ごとにランダム
	Personality.pick_targets(Cast.seats, HUMAN, {"rival": settings.rival, "settai": settings.settai})   # ライバル・接待の相手
	_pick_miai()
	if sound.opt.bgm:
		sound.bgm_start()   # 終局の決め台詞で止めた曲を戻す
	var g := MjGame.new({"humanSeat": HUMAN, "names": Cast.names(), "hooks": {}, "aka": settings.aka, "length": int(settings.length), "extend": true})
	g.hooks = {"render": _h_render.bind(g), "sleep": _h_sleep.bind(g), "human": _h_human.bind(g), "ai": _h_ai.bind(g), "riichi": _h_riichi.bind(g), "dealt": _h_dealt.bind(g)}
	G = g
	board.game = G
	board.open_hands = settings.open
	board.tg_mode = settings.tg_dim
	board.show_hands = settings.hands
	_panel_dirty = true
	_loop(G)

# 終わった（やめた）対局のフックは何もせず止めておく
func _h_render(g) -> void:
	if g == G:
		miai.prefeed(g)   # Miai の席は、増えたイベントを先に読ませておく（手番で待たないように）
		if _auto:
			var err: String = g.checkReds()
			if err != "":
				push_error(err)
		_render()

## AI の「考える間」。毎回同じだと機械っぽいので、ばらつかせて、ときどき長考する
## （この間に Mortal の計算も進む）
func _h_sleep(g) -> void:
	var t: float = settings.speed * randf_range(0.8, 1.5)
	if randf() < 0.15:
		t += randf_range(0.4, 0.9) * settings.speed / 0.55
	await get_tree().create_timer(t).timeout
	if g != G:
		await _never

func _h_human(kind: String, data, g):
	if g != G:
		await _never
	return await _human(kind, data)

## 配牌の演出：4枚ずつ配る（卓が描く。board.dealt）。配り終わって自分の手が表に返るまで待つ
func _h_dealt(g) -> void:
	if g != G:
		return
	board.deal_t0 = board._t
	for c in 8:
		sound.discard(false)
		await get_tree().create_timer(Board.DEAL_STEP * 2.0).timeout
	await get_tree().create_timer(board.deal_total() - Board.DEAL_STEP * 16.0 + 0.35).timeout

## 流局の演出：「流局」の判子 → テンパイの人だけ手を倒し、各席に「テンパイ」「ノーテン」
func _draw_fx(res: Dictionary) -> void:
	var g := G
	var vs := get_viewport_rect().size
	var layer := Control.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.size = vs
	add_child(layer)
	var st := _Stamp.new()
	st.text = "流局"
	st.position = board.position + board._center()
	st.rotation = -0.1
	st.scale = Vector2(2.4, 2.4)
	st.modulate.a = 0.0
	layer.add_child(st)
	var ts := create_tween().set_parallel(true)
	ts.tween_property(st, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	ts.tween_property(st, "modulate:a", 1.0, 0.08)
	await ts.finished
	UI.buzz(40)
	_shake(st, 6.0)
	await get_tree().create_timer(0.6).timeout
	if g != G:
		layer.queue_free()
		return
	board.reveal = res.tenpai.duplicate()
	board.dirty = true
	sound.discard(true)
	for p in 4:
		var t: bool = res.tenpai[p]
		var at := board.position + board.seat_point(p)
		at.x = clampf(at.x, 120.0, vs.x - 120.0)
		at.y = clampf(at.y, 60.0, vs.y - 120.0)
		var lab := _cutin_label("テンパイ" if t else "ノーテン", 34, Color("ffd27a") if t else Color("b8ada0"), 240)
		lab.position = at - lab.size / 2.0
		lab.modulate.a = 0.0
		layer.add_child(lab)
		create_tween().tween_property(lab, "modulate:a", 1.0, 0.15).set_delay(p * 0.06)
	await get_tree().create_timer(1.5).timeout
	var tf := create_tween()
	tf.tween_property(layer, "modulate:a", 0.0, 0.25)
	await tf.finished
	layer.queue_free()

## リーチの演出（宣言牌を切ったところ）：千点棒が上から落ちて卓の真ん中に叩きつけられ、衝撃の輪が外へ広がる
## （和了のためは輪が内へ集まるので、その逆）。同時に棒の左上へ「立直」の判子が押され、宣言した人のキャラが跳ねて棒の上に立つ。
## 最後に棒はその人の前へ滑って消える
func _h_riichi(p: int, g) -> void:
	if g != G:
		return
	var vs := get_viewport_rect().size
	var layer := Control.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.size = vs
	add_child(layer)
	var dark := ColorRect.new()
	dark.color = Color(0, 0, 0, 0)
	dark.size = vs
	dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(dark)
	var mid := board.position + board.size / 2.0
	var seat := board.position + board.seat_point(p)
	seat.x = clampf(seat.x, 200.0, vs.x - 200.0)
	seat.y = clampf(seat.y, 150.0, vs.y - 150.0)
	# 千点棒：上から回りながら落ちる
	var stick := _Tenbou.new()
	stick.len = minf(vs.x * 0.42, 460.0)
	stick.position = Vector2(mid.x, -80.0)
	stick.rotation = -0.5
	layer.add_child(stick)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(dark, "color:a", 0.45, 0.15)
	tw.tween_property(stick, "position", mid, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(stick, "rotation", 0.0, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tw.finished
	if g != G:
		layer.queue_free()
		return
	# ドン：衝撃の輪が外へ・揺れ・判子・キャラ
	UI.buzz(60)
	_shake(board, 10.0)
	var wave := _Charge.new()
	wave.position = mid
	wave.r = 30.0
	wave.w = 12.0
	layer.add_child(wave)
	var stamp := _Stamp.new()
	stamp.position = mid + Vector2(-stick.len * 0.3, -95.0)   # 棒の左上
	stamp.rotation = -0.14
	stamp.scale = Vector2(2.6, 2.6)
	stamp.modulate.a = 0.0
	layer.add_child(stamp)
	var chara := _CharAnim.new()
	chara.setup(Cast.of(p))
	chara.size = Vector2(200, 200)
	chara.pivot_offset = Vector2(100, 190)
	chara.position = mid + Vector2(stick.len * 0.26 - 100.0, -190.0 - stick.len * 0.03)   # 棒の右寄りに立つ（足が棒の上）
	chara.scale = Vector2(0.2, 0.2)
	chara.modulate.a = 0.0
	layer.add_child(chara)
	var t2 := create_tween().set_parallel(true)
	t2.tween_property(wave, "r", vs.length() * 0.6, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t2.tween_property(wave, "modulate:a", 0.0, 0.5)
	t2.tween_property(stamp, "scale", Vector2.ONE, 0.12).set_delay(0.06).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t2.tween_property(stamp, "modulate:a", 1.0, 0.08).set_delay(0.06)
	t2.tween_property(chara, "scale", Vector2.ONE, 0.3).set_delay(0.1).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t2.tween_property(chara, "modulate:a", 1.0, 0.1).set_delay(0.1)
	t2.chain().tween_interval(0.5)
	await t2.finished
	# 棒はその人の前へ滑って小さくなり、全体が消える（左右の席なら縦向きに）
	var t3 := create_tween().set_parallel(true)
	t3.tween_property(stick, "position", seat, 0.25).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t3.tween_property(stick, "scale", Vector2(0.3, 0.3), 0.25)
	t3.tween_property(stick, "rotation", PI / 2.0 if board.rel(p) % 2 == 1 else 0.0, 0.25)
	t3.tween_property(layer, "modulate:a", 0.0, 0.25).set_delay(0.05)
	await t3.finished
	layer.queue_free()

func _h_ai(p: int, kind: String, data, g):
	if g != G:
		return null
	return await _opp_act(p, kind, data)

func _loop(g: MjGame) -> void:
	var first := true
	while not g.over:
		_seen = 0
		board.show_all = false
		board.reveal = [false, false, false, false]
		board.show_ura = false
		board.ron_glow = false
		if _auto:
			printerr("auto: kyoku=%d honba=%d t=%.0f" % [g.kyoku, g.honba, _t])
		else:
			await _round_intro(g, first)
			if g != G:
				return
		first = false
		var res: Dictionary = await g.playHand()
		if g != G:
			return
		# 和了・流局のイベントは playHand の最後に足され、そのあと描き直しが来ない。ここで演出（ロン・ツモの声）を出す
		_render()
		pending = null
		_set_buttons([])
		board.can_discard = false
		board.show_all = false   # 和了は演出の「ドン」で手牌を倒す。流局はテンパイの人だけ（_draw_fx）
		board.show_ura = res.type != "draw" and g.players[res.winner].riichi
		board.ron_glow = res.type == "ron" and not res.get("chankan", false) and g.lastDiscard != null
		_panel_dirty = true
		await get_tree().create_timer(0.1 if res.type != "draw" else 0.7).timeout
		if g != G:
			return
		if res.type != "draw":
			await _win_cutin(res)
			if g != G:
				return
			await _reveal_result(res)
			if g != G:
				return
		else:
			await _draw_fx(res)
			if g != G:
				return
			AdvisorView.write_result(result_text, self, res)
		await _show_result("次へ")
		if g != G:
			return
		await _score_move(res)
		if g != G:
			return
		if g.advance(res):
			if _auto:
				printerr("auto: 終局 kyoku=%d honba=%d scores=%s" % [g.kyoku, g.honba, str(g.players.map(func(P): return P.score))])
			if _auto:
				AdvisorView.write_final(result_text, self)
				await _show_result("もう一度遊ぶ")
			else:
				await _final_screen()   # 1位のキャラと決め台詞・順位と点数
			if g == G:
				new_game()
			return

func _render() -> void:
	board.dirty = true
	_panel_dirty = true
	# 新しいイベントの演出（音・掛け声・大きな文字）
	while _seen < G.events.size():
		var e: Dictionary = G.events[_seen]
		_seen += 1
		var word := ""
		var vw := ""
		match e.type:
			"start_kyoku":
				sound.new_round()
				# 自動和了・ツモ切りはその局だけ（次の局まで残っていると驚く）。鳴きの設定は残す
				if autos.win or autos.giri:
					autos.win = false
					autos.giri = false
					_build_autos()
			"dahai":
				sound.discard(e.p == HUMAN)
			"pon":
				word = "ポン"; vw = "pon"
			"chi":
				word = "チー"; vw = "chi"
			"daiminkan", "ankan", "kakan":
				word = "カン"; vw = "kan"
			"reach":
				word = "リーチ"; vw = "riichi"
				sound.riichi()
				sound.riichi_overwrite()   # もう誰かがリーチ中なら、曲をこのリーチ者のものに上書き
			"hora":
				sound.hush()   # 声と大きな文字は和了のカットイン（_win_cutin）で
			"ryukyoku":
				sound.hush()
				sound.draw_sfx()
		if word != "":
			board.callout(e.p, word)
			if vw in ["pon", "chi", "kan"]:
				sound.call_sfx()
			sound.voice(e.p, vw)
	var tense: bool = G.kyoku == G.length * 4 - 1   # オーラスはずっと緊張の曲
	for P in G.players:
		tense = tense or P.riichi
	sound.set_tense(tense)

## 「きりたん → ずんだもんがライバル」の一行
func _relations(g) -> String:
	var parts := []
	for p in Personality.targets:
		var t: int = Personality.targets[p]
		var who: String = g.players[t].name
		var b := Personality.brain_of(Cast.of(p).key)
		parts.append("%s → %s%s" % [g.players[p].name, who, "がライバル" if b == "rival" else "を接待"])
	return "　".join(parts)

## この対局で Miai が打つ席を決める（設定の「相手のAI」。まぜる = 1 人ずつ半々）。Miai の席にはライバル・接待の癖は付かない
func _pick_miai() -> void:
	var bots := {}
	if miai.available():
		for p in 4:
			if p != HUMAN and (settings.opp_ai == "miai" or (settings.opp_ai == "mix" and randf() < 0.5)):
				bots[p] = Personality.miai_bot(Cast.of(p).key)
				Personality.targets.erase(p)
	if miai.available() and settings.teacher != "mortal":
		bots[HUMAN] = "B"
	miai.start(bots)

# ---------- Mortal ----------
func _opp_act(p: int, kind: String, data):
	if miai.uses(p):
		var a = await miai.act(G, p, kind, data)
		if a != null:
			return a
	var res = await mortal.post("/act", {"seat": Mjai.mjaiSeat(G, p), "events": Mjai.toMjai(G, p), "level": settings.level,
		"style": Personality.style_of(Cast.of(p).key, mortal.head_names(), p)})
	if res == null:
		if not mortal_off:
			mortal_off = true
			_panel_dirty = true
		return null
	mortal_off = false
	return Mjai.fromMortalAct(res.get("action"), kind, data)

## アドバイスを出す AI の名前（設定の「アドバイスのAI」）
func teacher() -> String:
	return "Miai" if settings.teacher == "miai" and miai.uses(HUMAN) else "Mortal"

func _eval_mortal():
	if teacher() == "Miai":
		return await miai.evaluate(G, HUMAN)
	var res = await mortal.post("/evaluate", {"seat": Mjai.mjaiSeat(G, HUMAN), "events": Mjai.toMjai(G, HUMAN)})
	return res if res is Dictionary and res.get("can_act", false) else null

## いまの pending について Mortal の推奨を聞く（答えが来たときに pending が変わっていたら捨てる）
func _ask_mortal(p) -> void:
	if not settings.mortal and not watch:
		return
	mortal_res = null
	miai_res = null
	mortal_loading = true
	_panel_dirty = true
	var g := G
	var res = await _eval_mortal()
	if g != G or pending != p:
		return
	mortal_loading = false
	mortal_res = res
	if p.kind == "turn":
		_update_rec()
	elif p.kind == "call":
		_turn_buttons()
	_panel_dirty = true
	# 先生「両方」：Mortal を出したあとに Miai も聞いて、棒グラフに2本目を足す
	if p.kind in ["turn", "call"] and settings.teacher == "both" and miai.uses(HUMAN):
		var r2 = await miai.evaluate(G, HUMAN)
		if g != G or pending != p:
			return
		miai_res = r2
		if p.kind == "turn":
			_update_rec()
		_panel_dirty = true

func plan():
	if not settings.mortal or pending == null or pending.kind != "turn":
		return null
	return Advice.mortal_plan(mortal_res)

## いま「おすすめ」として示す牌（Mortal が無ければ牌効率の1位）
func rec_tile() -> int:
	var m = plan()
	if m != null and m.k != null:
		return m.k
	return analysis.opts[0].k if analysis != null else -1

## おすすめの打牌がツモ切りか（Mortal の答えに tsumogiri があればそれ）
func rec_giri(k: int) -> bool:
	var P: Dictionary = G.players[HUMAN]
	if P.drawn == null or P.drawn != k:
		return false
	if not P.hand.has(k):
		return true
	if mortal_res != null:
		var a = mortal_res.reaction
		if a.type == "reach":
			a = mortal_res.get("riichi_discard")
		if a != null and a.type == "dahai" and Mjai.tileFromMjai(str(a.pai)) == k and a.has("tsumogiri"):
			return bool(a.tsumogiri)
	return true

func giri_tag(k: int, first: bool) -> String:
	var P: Dictionary = G.players[HUMAN]
	if P.drawn == null:
		return ""
	var g: bool = rec_giri(k) if first else (P.drawn == k and not P.hand.has(k))
	return "ツモ切り" if g else "手出し"

func source_text() -> String:
	var opp := "相手：簡易AI（Mortal が使えないため）" if mortal_off else "相手：Mortal（%s%s）" % [LEVEL_NAMES[settings.level], "・この端末で計算" if mortal.kind == "native" else ""]
	var mi := []
	for p in 4:
		if p != HUMAN and miai.uses(p):
			mi.append(G.players[p].name)
	if mi.size():
		opp += "
Miai：" + "・".join(mi)
	var adv := ("麻雀AI「" + teacher() + "」の判断に、牌効率と安全度の数字を添えて表示します。") if settings.mortal else "牌効率と、リーチ者への安全度から考えます。"
	return (adv + "\n" if settings.tips else "") + opp   # 説明の文（設定でオフにできる）

## 手牌の上の棒グラフ用：牌ごとの推奨度。リーチを押したあとは「宣言後に何を切るか」の割合
func _tile_pcts(res = mortal_res) -> Dictionary:
	var out := {}
	if pending == null or pending.kind != "turn" or not settings.advice or not settings.hint or G.players[HUMAN].riichi:
		return out
	var m = Advice.mortal_plan(res) if settings.mortal else null
	if m == null:
		return out
	var cands: Array = m.tiles
	if riichi_mode:
		var rc := []
		for c in res.get("riichi_candidates", []):
			if Mjai.tileFromMjai(str(c.action)) != null:
				rc.append(c)
		if rc.size():
			cands = rc
	var pct := Advice.percents(cands)
	for a in pct:
		var k = Mjai.tileFromMjai(str(a))
		if k != null:
			out[k + (100 if Mjai.isRedMjai(a) else 0)] = pct[a]
	return out

func _update_rec() -> void:
	board.rec_k = -1
	board.rec_pcts = _tile_pcts()
	board.rec_pcts2 = _tile_pcts(miai_res) if miai_res != null and not board.rec_pcts.is_empty() else {}
	if pending != null and pending.kind == "turn" and settings.advice and settings.hint and not G.players[HUMAN].riichi:
		var k := rec_tile()
		board.rec_k = k
		board.rec_giri = rec_giri(k) if k >= 0 else false
		var m = plan()
		board.rec_red = m != null and m.k == k and bool(m.get("red", false))
	board.dirty = true
	if pending != null and pending.kind == "turn":
		_turn_buttons()

# ---------- 人間 ----------
func _human(kind: String, data):
	# 鳴きなし：ボタンを出さずにすぐ見送る（Mortal なら鳴いていた場面だけあとで知らせる）
	if kind == "call" and autos.call == "off" and not watch:
		_note_skipped_call(data)
		return {"type": "pass"}
	pending = {"kind": kind, "data": data}
	var p = pending
	riichi_mode = false
	mortal_res = null
	miai_res = null
	mortal_loading = false
	analysis = null
	board.rec_k = -1
	board.rec_pcts = {}
	board.rec_pcts2 = {}
	board.sel_i = -1
	var P: Dictionary = G.players[HUMAN]
	var auto_a = null
	if kind == "ron" and autos.win and not watch:
		auto_a = {"type": "ron"}
	elif kind == "call":
		if autos.call == "mortal" and not watch:
			_decide_call_by_mortal(p)
		else:
			_ask_mortal(p)
	elif kind == "turn":
		if data.tsumoEval != null and autos.win and not watch:
			auto_a = {"type": "tsumo"}
		elif autos.giri and not watch and P.drawn != null and data.tsumoEval == null and not P.riichi:
			auto_a = {"type": "discard", "k": P.drawn, "red": P.drawnRed}
		elif P.riichi and data.tsumoEval == null and data.kans.is_empty():
			# リーチ後はツモ切り
			_set_buttons([])
			_panel_dirty = true
			await get_tree().create_timer(maxf(0.35, settings.speed)).timeout
			pending = null
			_panel_dirty = true
			return {"type": "discard", "k": P.drawn, "red": P.drawnRed}
		else:
			analysis = G.analyze(HUMAN)
			board.can_discard = true
			board.discardable = _can_discard
			_ask_mortal(p)
			_update_rec()
	_turn_buttons()
	_panel_dirty = true
	if auto_a != null:
		_auto_after(p, auto_a, 0.4)
	elif _auto:
		_auto_answer()
	elif watch:
		_watch_play(p)
	if auto_a == null and not _auto and not watch and (kind == "call" or kind == "ron" or (kind == "turn" and data.tsumoEval != null)):
		UI.buzz(30)
	var a = await acted
	if kind == "turn" and a.type == "discard" and not P.riichi and analysis != null and not watch:
		stats.n += 1
		if rec_tile() == a.k:
			stats.match += 1
	pending = null
	analysis = null
	mortal_res = null
	miai_res = null
	mortal_loading = false
	riichi_mode = false
	board.can_discard = false
	board.rec_k = -1
	board.rec_pcts = {}
	board.rec_pcts2 = {}
	board.sel_i = -1
	_set_buttons([])
	_panel_dirty = true
	return a

func _auto_after(p, a: Dictionary, sec: float) -> void:
	await get_tree().create_timer(sec).timeout
	if pending == p:
		_act(a)

## AIにおまかせ：先生の答えを待ち、推奨を読める間を置いてから、そのとおりに打つ。途中で切られたら何もしない（人間の番に戻る）
func _watch_play(p) -> void:
	if p.kind != "ron" and mortal_res == null and not mortal_loading:
		_ask_mortal(p)
	while is_same(pending, p) and mortal_loading:
		await get_tree().process_frame
	var res = mortal_res   # 待つ間に手番が変わっていれば、下の is_same で捨てる
	await get_tree().create_timer(0.6 + settings.speed * 1.5).timeout
	if watch and is_same(pending, p):
		_act(_watch_action(p, res))

## 先生の答えをエンジンの行動に直す。和了れるなら和了（相手の AI と同じ）。答えが無い・使えないときは内蔵AI
func _watch_action(p, res) -> Dictionary:
	if p.kind == "ron":
		return {"type": "ron"}
	if p.kind == "call":
		var c = Advice.call_plan(res, p.data)
		if c != null:
			return c.best.act
		var r = G.aiCall(HUMAN, p.data.k, p.data.opts)
		return r if r != null else {"type": "pass"}
	if p.data.tsumoEval != null:
		return {"type": "tsumo"}
	var m = Advice.mortal_plan(res)
	var a = null
	if m != null:
		a = G.checkAiAct(HUMAN, m.kan if m.kan != null else {"type": "discard", "k": m.k, "riichi": m.riichi, "red": m.get("red", false)})
	return a if a != null else G.aiDiscard(HUMAN)

## 鳴き：Mortal判断。Mortal が鳴くと判断したときだけボタンを出す（聞けなければ通常どおり聞く）
func _decide_call_by_mortal(p) -> void:
	mortal_loading = true
	_panel_dirty = true
	var res = (await _eval_mortal()) if settings.mortal else null
	if pending != p:
		return
	mortal_loading = false
	if res != null:
		var m = Advice.call_plan(res, p.data)
		if m == null or m.best.name == "none":
			_act({"type": "pass"})
			return
	mortal_res = res
	_turn_buttons()
	_panel_dirty = true

## 鳴きなし中：Mortal なら鳴いていた場面だけ、画面の上に短く知らせる
func _note_skipped_call(data: Dictionary) -> void:
	if not settings.mortal:
		return
	var g := G
	var res = await _eval_mortal()
	if res == null or g != G:
		return
	var m = Advice.call_plan(res, data)
	if m == null or m.best.name == "none":
		return
	var b: Dictionary = m.best
	var ts := ""
	if b.has("tiles"):
		ts = "（" + Mj.tileName(b.tiles[0]) + Mj.tileName(b.tiles[1]) + "）"
	toast(("鳴きなしで見送りました。" + teacher() + " なら%sを%s%s（%s）") % [Mj.tileName(data.k), b.label, ts, Advice.pct_text(b.pct)])

func _act(a) -> void:
	if pending != null:
		acted.emit(a)

func _can_discard(k: int) -> bool:
	var P: Dictionary = G.players[HUMAN]
	if P.riichi:
		return k == P.drawn
	if not G.canDiscard(P, k):
		return false
	if riichi_mode:
		var c := Mj.counts(G.tilesOf(P))
		c[k] -= 1
		return Mj.shanten(c) == 0
	return true

func _on_tile(k: int, i: int) -> void:
	if watch:
		toast("AIにおまかせ中です。自分で打つときは、左下の「AIにおまかせ」を押してください。")
		return
	if pending != null and pending.kind == "turn":
		_act({"type": "discard", "k": k, "riichi": riichi_mode, "red": board.red_at(i)})

func _turn_buttons() -> void:
	if pending == null:
		_set_buttons([])
		return
	var b := []
	var d = pending.data
	var P: Dictionary = G.players[HUMAN]
	match pending.kind:
		"turn":
			if d.tsumoEval != null:
				b.append(["ツモ", {"type": "tsumo"}, "win"])
			# カンも Mortal の「カンする」の推奨度を添える（リーチ中の暗槓なら、ツモ切りは残り）
			var km = plan() if settings.advice and d.kans.size() else null
			var kp = km.kanPct if km != null else null
			for kn in d.kans:
				b.append([("暗槓 " if kn.type == "ankan" else "加槓 ") + Mj.tileName(kn.k) + (" " + Advice.pct_text(kp) if kp != null else ""), kn, ""])
			if P.riichi:
				if d.tsumoEval != null or d.kans.size():
					b.append(["ツモ切り" + (" " + Advice.pct_text(100.0 - kp) if kp != null and d.tsumoEval == null else ""), {"type": "discard", "k": P.drawn, "red": P.drawnRed}, ""])
			elif riichi_mode:
				b.append(["やめる", "cancel", ""])
			elif analysis != null and analysis.canRiichi:
				# Mortal の「リーチする」の推奨度をボタンに添える
				var m = plan()
				var rl := "リーチ"
				if m != null and m.reachPct != null and settings.advice:
					rl += " " + Advice.pct_text(m.reachPct)
				b.append([rl, "riichi", "riichi"])
		"ron":
			b.append(["ロン（槍槓）" if d.get("chankan", false) else "ロン", {"type": "ron"}, "win"])
			b.append(["見送る", {"type": "pass"}, ""])
		"call":
			if watch or not (autos.call == "mortal" and mortal_loading):
				# Mortal の推奨度をボタンに添える（リーチのボタンと同じ）
				var cp = Advice.call_plan(mortal_res, d) if settings.advice else null
				var pcts := {}
				if cp != null:
					for r in cp.rows: pcts[r.name] = r.pct
				for c in Advice.call_choices(d):
					var label: String = c.label
					if c.has("tiles"):
						label += " " + Mj.tileName(c.tiles[0]) + Mj.tileName(c.tiles[1])
					if pcts.has(c.name):
						label += " " + Advice.pct_text(pcts[c.name])
					b.append([label, c.act, "call" if c.name != "none" else ""])
	_set_buttons(b)

## 待ちの表示はボタンの段より上に出す（ボタンが無いときは手牌のすぐ上）
func _set_waits_bottom() -> void:
	board.waits_bottom = actions.position.y - 8.0 if actions.get_child_count() > 0 else -1.0

func _set_buttons(list: Array) -> void:
	board.dirty = true
	for c in actions.get_children():
		actions.remove_child(c)
		c.queue_free()
	for e in list:
		var btn := Button.new()
		btn.text = e[0]
		btn.custom_minimum_size = Vector2(124, 60)
		if watch:   # おまかせ中は推奨度を見せるだけ
			btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
			btn.focus_mode = Control.FOCUS_NONE
		UI.style_button(btn, {"win": "primary", "riichi": "gold", "call": "call"}.get(e[2], ""), 24, 60)
		var a = e[1]
		btn.pressed.connect(func():
			UI.buzz(15)
			_on_button(a))
		actions.add_child(btn)
		btn.pivot_offset = btn.custom_minimum_size / 2.0
		btn.scale = Vector2(0.85, 0.85)
		btn.modulate.a = 0.0
		var tw := btn.create_tween().set_parallel(true)
		tw.tween_property(btn, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(btn, "modulate:a", 1.0, 0.1)
	_set_waits_bottom()

func _btn_style(kind: String, hot: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var col := Color("2a1a0e")
	if kind == "win":
		col = Color("c43a2a")
	elif kind == "riichi":
		col = Color("b5532a")
	elif kind == "call":
		col = Color("2f6b52")
	sb.bg_color = col.lightened(0.15) if hot else col
	sb.border_color = Color("e07a52")
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	return sb

func _on_button(a) -> void:
	if a is String:
		riichi_mode = a == "riichi"
		board.sel_i = -1
		board.rec_pcts = _tile_pcts()
		board.rec_pcts2 = _tile_pcts(miai_res) if miai_res != null and not board.rec_pcts.is_empty() else {}
		board.dirty = true
		_turn_buttons()
		_panel_dirty = true
		return
	_act(a)

## --shot-when=mid の場面：残り 45 枚以下の自分の手番で、リーチの判断がないとき
func _mid_turn() -> bool:
	return pending != null and pending.kind == "turn" and analysis != null and not analysis.canRiichi and G.wall.size() <= 45

## --auto：自分の席も適当に打つ（画面確認と通しの動作確認用）
func _auto_answer() -> void:
	# 撮りたい場面では、撮り終わるまで答えない
	var wait := 0.3
	if _shot_at < 0.0 and not _shot_result:
		wait = 3.0
		if _shot_when == "call" and pending.kind != "call":
			wait = 0.3
		elif _shot_when == "riichi" and not (pending.kind == "turn" and analysis != null and analysis.canRiichi):
			wait = 0.3
		elif _shot_when == "mid":
			wait = 8.0 if _mid_turn() else 0.3   # 推奨が出て手が落ち着くまで待つ
	await get_tree().create_timer(wait).timeout
	if pending == null:
		return
	match pending.kind:
		"turn":
			if pending.data.tsumoEval != null:
				_act({"type": "tsumo"})
			else:
				var a: Dictionary = G.aiDiscard(HUMAN)
				_act({"type": "discard", "k": a.k, "riichi": a.get("riichi", false)})
		"ron":
			_act({"type": "ron"})
		"call":
			_act({"type": "pass"})

# ---------- 結果 ----------
func _on_result_input(ev: InputEvent) -> void:
	if (ev is InputEventMouseButton or ev is InputEventScreenTouch) and ev.pressed:
		_reveal_skip = true

## 終局の画面：卓を隠して、1位のキャラを大きく出し（曲は止めて決め台詞の声）、右に順位と点数を並べる。
## 「もう一度遊ぶ」で次の対局へ
func _final_screen() -> void:
	var g := G
	var order := [0, 1, 2, 3]
	order.sort_custom(func(a, b): return G.players[a].score > G.players[b].score)
	var top: int = order[0]
	var c: Dictionary = Cast.of(top)
	sound.bgm_stop()
	var vs := get_viewport_rect().size
	var layer := Control.new()
	layer.size = vs
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(layer)
	# 背景：卓が見えない一枚。斜めの朱から墨へのグラデーションと、キャラの後ろで回る光
	var bg := TextureRect.new()
	var gt := GradientTexture2D.new()
	gt.width = 64
	gt.height = 64
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(1, 1)
	gt.gradient = Gradient.new()
	gt.gradient.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	gt.gradient.colors = PackedColorArray([Color("7a2416"), Color("2a140b"), Color("0e0805")])
	bg.texture = gt
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.size = vs
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(bg)
	# キャラは画面の左半分に丸ごと収める（絵は 360 四方いっぱいに描かれているので、はみ出させると頭や手が切れる）
	var cs := minf(vs.y * 0.94, vs.x * 0.46 - 32.0)
	var rays := _Rays.new()
	rays.position = Vector2(16.0 + cs / 2.0, vs.y / 2.0)
	rays.radius = vs.length()
	rays.col = Color(1.0, 0.7, 0.4, 0.10)
	layer.add_child(rays)
	var ch := _CharAnim.new()
	ch.setup(c, "win", randi() % c.win.size())
	ch.size = Vector2(cs, cs)
	var cx := 16.0
	ch.position = Vector2(cx - 160.0, (vs.y - cs) / 2.0)
	ch.modulate.a = 0.0
	layer.add_child(ch)
	# 右：順位と点数
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rx := maxf(cs * 0.72, vs.x * 0.46)
	col.position = Vector2(rx, 0)
	col.size = Vector2(vs.x - rx - 40.0, vs.y)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	layer.add_child(col)
	var head := _cutin_label("終局", 34, Color("e8b48a"), col.size.x)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	col.add_child(head)
	var medal := [Color("ffcf5a"), Color("e3e3e3"), Color("d79a5a"), Color("a08c70")]
	var rows := []
	for j in 4:
		var q: int = order[j]
		var big := j == 0
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var rk := _cutin_label("%d位" % (j + 1), 92 if big else 50, medal[j], 150 if big else 110)
		rk.add_theme_font_override("font", UI.FONT_TITLE)
		rk.custom_minimum_size = Vector2(150 if big else 110, 0)
		rk.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.add_child(rk)
		var ic := TextureRect.new()
		ic.texture = load("res://assets/chars/%s_icon.png" % Cast.of(q).key)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.custom_minimum_size = Vector2(1, 1) * (84 if big else 56)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(ic)
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", -4)
		nv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var nm := _cutin_label(G.players[q].name + ("（あなた）" if q == HUMAN and G.players[q].name != "あなた" else ""), 30 if big else 22, Color("f2e8d2"), 340)
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		nm.custom_minimum_size = Vector2(0, (30 if big else 22) * 1.35)
		nv.add_child(nm)
		var sc: int = G.players[q].score
		var df := sc - 25000
		var pt := _cutin_label("%s点　%s" % [Advice.fmt(sc), ("+" if df > 0 else "") + (Advice.fmt(df) if df != 0 else "±0")], 40 if big else 26,
			Color("fff0d0") if big else Color("d8ccb4"), 420)
		pt.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		pt.custom_minimum_size = Vector2(0, (40 if big else 26) * 1.35)
		nv.add_child(pt)
		row.add_child(nv)
		row.modulate.a = 0.0
		col.add_child(row)
		rows.append(row)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 14)
	var again := UI.make_button("もう一度遊ぶ", func(): pass, "primary", 24, 60.0)
	again.custom_minimum_size.x = 220
	btns.add_child(again)
	btns.add_child(UI.make_button("タイトルへ", func(): get_tree().change_scene_to_file("res://scenes/title.tscn"), "", 22, 60.0))
	btns.modulate.a = 0.0
	col.add_child(btns)
	# 出す順：キャラが滑り込み → 決め台詞 → 4位から順に
	var tw := create_tween().set_parallel(true)
	tw.tween_property(ch, "modulate:a", 1.0, 0.25)
	tw.tween_property(ch, "position:x", cx, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var burst := _burst(2, false)
	burst.position = Vector2(cs * 0.42, vs.y * 0.45)
	layer.add_child(burst)
	burst.emitting = true
	sound.win()
	await get_tree().create_timer(0.45).timeout
	sound.voice(top, "kime")
	for j in range(3, -1, -1):
		var tr := create_tween().set_parallel(true)
		tr.tween_property(rows[j], "modulate:a", 1.0, 0.2)
		rows[j].position.x += 40.0
		tr.tween_property(rows[j], "position:x", rows[j].position.x - 40.0, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		if j == 0:
			_shake(layer, 10.0)
		await get_tree().create_timer(0.35 if j > 0 else 0.6).timeout
	create_tween().tween_property(btns, "modulate:a", 1.0, 0.25)
	await again.pressed
	if g != G:
		return
	var tf := create_tween()
	tf.tween_property(layer, "modulate:a", 0.0, 0.25)
	await tf.finished
	layer.queue_free()

## 和了の画面のキャラと背景のカードを片づけ、結果の枠の見た目を戻す
func _free_result_char() -> void:
	for n in [_result_char, _result_card]:
		if n != null:
			n.queue_free()
	_result_char = null
	_result_card = null
	result.add_theme_stylebox_override("panel", UI.panel())

## 結果の枠を透明にする（字の余白は UI.panel と同じ）
func _clear_panel() -> StyleBox:
	var sb := StyleBoxEmpty.new()
	var base := UI.panel()
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		sb.set_content_margin(side, base.get_content_margin(side))
	return sb

func _show_result(label: String) -> void:
	result_next.text = label
	result_next.modulate.a = 1.0
	result_next.disabled = false
	result.show()
	_layout()
	if _auto:
		await get_tree().create_timer(3.0 if _shot_result else 1.0).timeout
	else:
		var tw: Tween = null
		if watch:   # おまかせ中は、読める間を置いて自分で次へ
			var g := G
			tw = create_tween()
			tw.tween_method(func(v: float): result_next.text = "%s（%d）" % [label, ceili(v)] if watch else label, WATCH_NEXT, 0.0, WATCH_NEXT)
			tw.tween_callback(func(): if watch and g == G and result.visible: result_next.pressed.emit())
		await result_next.pressed
		if tw != null:
			tw.kill()
	result.hide()
	_free_result_char()
	if _stamp != null:
		_stamp.queue_free()
		_stamp = null

## 和了の演出（順番とテンポは雀魂の通常の和了に合わせた。暗くはしない）：
## 少し間 → 宣言（声と、和了った人の席に「ツモ」「ロン」、約0.7秒）→ 満貫以上はキャラのカットイン
## → ツモはキャラの手がツモ牌を持ち上げて叩きつける／ロンは短い間 → 和了牌に光が落ちて手牌が倒れる → 和了形を見せて結果へ。
## ロンはツモより早い（叩きつけがない）
func _win_cutin(res: Dictionary) -> void:
	var vs := get_viewport_rect().size
	var base: int = res.ev.base
	var yakuman: bool = res.ev.get("yakuman", 0) > 0
	var tier := 2 if base >= 6000 or yakuman else (1 if base >= 2000 else 0)
	var tsumo: bool = res.type == "tsumo"
	var rg := board.ron_glow   # 河のロン牌を光らせるのは、光が落ちてから
	board.ron_glow = false
	while not tsumo and not board.discard_settled():
		await get_tree().process_frame
	await get_tree().create_timer(0.6 if tsumo else 0.3).timeout
	var layer := Control.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.size = vs
	add_child(layer)
	# 宣言
	var seat := board.position + board.seat_point(res.winner)
	seat.x = clampf(seat.x, 240.0, vs.x - 240.0)
	seat.y = clampf(seat.y, 110.0, vs.y - 150.0)
	var word := _cutin_label("ツモ" if tsumo else "ロン", 120, Color("fff0d0"), 480)
	word.position = seat - word.size / 2.0
	word.pivot_offset = word.size / 2.0
	word.scale = Vector2(1.8, 1.8)
	word.modulate.a = 0.0
	layer.add_child(word)
	sound.voice(res.winner, "tsumo" if tsumo else "ron")
	UI.buzz(50)
	var tww := create_tween().set_parallel(true)
	tww.tween_property(word, "scale", Vector2.ONE, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tww.tween_property(word, "modulate:a", 1.0, 0.08)
	tww.chain().tween_interval(0.55)
	tww.chain().tween_property(word, "modulate:a", 0.0, 0.15)
	await tww.finished
	if str(res.ev.get("limit", "")) != "":
		await _char_cutin(layer, res.winner, yakuman, base >= 6000)
	# 和了牌
	var focus := seat
	var show: _TsumoShow = null
	var W: Dictionary = G.players[res.winner]
	if tsumo and W.drawn != null and board.drawn_at.has(res.winner):
		show = _TsumoShow.new()
		show.board = board
		show.r = board.rel(res.winner)
		show.k = W.drawn
		show.red = W.get("drawnRed", false)
		show.from = board.drawn_at[res.winner].pos
		show.w = board.drawn_at[res.winner].w
		show.position = board.position
		show.size = board.size
		layer.add_child(show)
		board.hide_drawn = res.winner
		focus = show.tile_center()
		var tl := create_tween()
		tl.tween_property(show, "e", 1.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)   # 持ち上げる
		tl.tween_interval(0.15)
		tl.tween_property(show, "e", 0.0, 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)   # 叩きつける
		await tl.finished
	else:
		await get_tree().create_timer(0.4).timeout
		if rg and board.last_disc_at.x >= 0.0:
			focus = board.position + board.last_disc_at
	# 光が落ちて、手牌が倒れる
	var strike := _Strike.new()
	strike.position = focus
	layer.add_child(strike)
	board.show_all = true
	board.ron_glow = rg
	board.dirty = true
	var burst := _burst(tier, yakuman)
	burst.position = focus
	layer.add_child(burst)
	burst.emitting = true
	sound.win()
	UI.buzz(90)
	_shake(board, 6.0 + tier * 4.0)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(strike, "t", 1.0, 0.6)
	if show != null:
		tw.tween_property(show, "glow", 1.0, 0.1)
		tw.tween_property(show, "hand_a", 0.0, 0.12)   # 置いたら手を引く
	tw.chain().tween_interval(1.1)   # 和了形を見せる
	await tw.finished
	var tw3 := create_tween()
	tw3.tween_property(layer, "modulate:a", 0.0, 0.3)
	await tw3.finished
	board.hide_drawn = -1
	layer.queue_free()

## 和了牌に上から落ちる光（t: 0 → 1。最初に縦の光の柱が落ち、牌のまわりに光の輪が広がって消える）
class _Strike extends Control:
	var t := 0.0
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(_d: float) -> void:
		queue_redraw()
	func _draw() -> void:
		var a := 1.0 - t
		var bw := 26.0 * (1.0 - t)
		if bw > 0.5:   # 柱：画面の上から牌まで
			draw_rect(Rect2(-bw / 2.0, -position.y, bw, position.y), Color(1.0, 0.95, 0.75, a * 0.8))
			draw_rect(Rect2(-bw * 0.15, -position.y, bw * 0.3, position.y), Color(1, 1, 1, a))
		draw_circle(Vector2.ZERO, 30.0 + 40.0 * t, Color(1.0, 0.85, 0.45, a * 0.35))
		draw_arc(Vector2.ZERO, 20.0 + 90.0 * t, 0.0, TAU, 48, Color(1.0, 0.9, 0.6, a), 6.0 * a + 1.0)

## 金の粒（満貫以上は多く、役満は虹色）
func _burst(tier: int, yakuman: bool) -> CPUParticles2D:
	var burst := CPUParticles2D.new()
	burst.one_shot = true
	burst.emitting = false
	burst.explosiveness = 1.0
	burst.amount = [70, 140, 220][tier]
	burst.lifetime = 1.6
	burst.spread = 180.0
	burst.direction = Vector2(0, -1)
	burst.initial_velocity_min = 280.0
	burst.initial_velocity_max = 820.0 + tier * 200.0
	burst.gravity = Vector2(0, 700)
	burst.damping_min = 40.0
	burst.damping_max = 120.0
	burst.scale_amount_min = 4.0
	burst.scale_amount_max = 10.0
	burst.angular_velocity_min = -360.0
	burst.angular_velocity_max = 360.0
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.93, 0.55))
	grad.set_color(1, Color(1.0, 0.6, 0.15, 0.0))
	burst.color_ramp = grad
	if yakuman:   # 粒ごとに虹色のどれかを選ぶ（時間の変化は白→透明）
		grad.set_color(0, Color(1, 1, 1))
		grad.set_color(1, Color(1, 1, 1, 0))
		var rainbow := Gradient.new()
		rainbow.offsets = PackedFloat32Array([0.0, 0.2, 0.4, 0.6, 0.8, 1.0])
		rainbow.colors = PackedColorArray([Color("ff5a5a"), Color("ffb347"), Color("fff35a"), Color("6aff8a"), Color("5ab4ff"), Color("c77dff")])
		burst.color_initial_ramp = rainbow
	return burst

## 満貫以上のカットイン（雀魂のような）：画面を斜めに横切る帯（流れる光の線と花びら）が右から差し込み、
## 和了った人のキャラが帯からはみ出して滑り込み、左へ抜ける（カットインが出た時点で満貫以上なので、文字は出さない）
## big：跳満以上（長めに見せる）
func _char_cutin(layer: Control, seat: int, yakuman: bool, big := false) -> void:
	var vs := get_viewport_rect().size
	var bh := clampf(vs.y * 0.42, 220.0, 360.0)
	var bl := vs.length() + 400.0   # 傾けても端が見えない長さ
	var cut := Control.new()
	cut.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cut.rotation = -0.16
	layer.add_child(cut)
	var band := TextureRect.new()
	var gt := GradientTexture2D.new()
	gt.width = 4
	gt.height = 64
	gt.fill_to = Vector2(0, 1)   # 縦のグラデーション
	gt.gradient = Gradient.new()
	gt.gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gt.gradient.colors = PackedColorArray([Color("6a3a10"), Color("e8a83a"), Color("5a2a08")]) if yakuman else PackedColorArray([Color("3a2a6a"), Color("c25a9a"), Color("2f5fc0")])
	band.texture = gt
	band.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	band.stretch_mode = TextureRect.STRETCH_SCALE
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.size = Vector2(bl, bh)
	band.position = Vector2(-bl / 2.0, -bh / 2.0)
	cut.add_child(band)
	var streaks := _Streaks.new()
	streaks.size = band.size
	streaks.position = band.position
	cut.add_child(streaks)
	var edges := []
	for y in [-bh / 2.0 - 6.0, bh / 2.0]:
		var edge := ColorRect.new()
		edge.color = Color(1, 0.97, 0.92, 0.95)
		edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		edge.position = Vector2(-bl / 2.0, y)
		edge.size = Vector2(bl, 6)
		cut.add_child(edge)
		edges.append(edge)
	# 花びら：帯の上を右から左へ流れる
	var petals := CPUParticles2D.new()
	petals.amount = 46
	petals.lifetime = 1.6
	petals.preprocess = 1.0
	petals.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	petals.emission_rect_extents = Vector2(vs.x * 0.7, bh * 0.75)
	petals.direction = Vector2(-1, 0.15)
	petals.spread = 20.0
	petals.gravity = Vector2.ZERO
	petals.initial_velocity_min = 380.0
	petals.initial_velocity_max = 760.0
	petals.angular_velocity_min = -300.0
	petals.angular_velocity_max = 300.0
	petals.scale_amount_min = 5.0
	petals.scale_amount_max = 11.0
	petals.color = Color("ffe0a0") if yakuman else Color("ffc4dc")
	cut.add_child(petals)
	# キャラ（帯より大きく、上下にはみ出す）
	var cs := minf(bh * 1.6, vs.y * 0.95)
	# キャラは帯と一緒に動き、下の方は帯の下の縁で切れる（頭だけ帯の上にはみ出す）
	var clip := ColorRect.new()   # この四角の形でキャラを切り抜く（傾いた帯でも効くように clip_children で）
	clip.color = Color.WHITE
	clip.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.position = Vector2(-bl / 2.0, -bh / 2.0 - 1000.0)
	clip.size = Vector2(bl, bh + 1000.0)
	cut.add_child(clip)
	var chara := _CharAnim.new()
	var cc: Dictionary = Cast.of(seat)
	chara.setup(cc, "cut", randi() % cc.cut.size())   # カットインの絵から毎回ランダム
	chara.size = Vector2(cs, cs)
	chara.pivot_offset = chara.size / 2.0
	chara.rotation = -cut.rotation   # 帯は傾いているが、キャラはまっすぐ立たせる
	var cx := bl / 2.0 + vs.x * 0.12 - cs / 2.0
	chara.position = Vector2(cx + vs.x * 0.5, bh / 2.0 + 1000.0 - cs / 2.0)   # 帯の真ん中の高さ。帯の下の縁より下（足）は切れる
	clip.add_child(chara)
	cut.move_child(edges[1], -1)   # 下の縁の線だけキャラより手前（上の線ははみ出した頭の後ろ）
	var burst := _burst(2 if yakuman else 1, yakuman)
	burst.position = Vector2(vs.x * 0.26, vs.y / 2.0)   # 帯の左寄り（キャラの反対側）
	layer.add_child(burst)
	# 差し込む
	var mid := vs / 2.0
	var along := Vector2.RIGHT.rotated(cut.rotation) * vs.x * 1.3   # 帯の傾きに沿って出入りする（真横だと斜めの帯が上下にずれて見える）
	cut.position = mid + along
	sound.cutin_sfx()   # ズバシャー（「ドン」は帯とキャラが止まるところ）
	var tw := create_tween().set_parallel(true)
	tw.tween_property(cut, "position", mid, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(chara, "position:x", cx, 0.3).set_delay(0.06).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain().tween_property(chara, "position:x", cx - 40.0, 1.6)   # 止まりきらずにゆっくり流れる
	var tb := create_tween().set_parallel(true)
	tb.tween_interval(0.32)
	tb.chain().tween_callback(func():
		UI.buzz(120)   # 「満貫」などの読み上げは、結果で役を読み終えたあと（_reveal_result）
		burst.emitting = true
		_shake(layer, 22.0))
	tb.chain().tween_interval(1.3 + (0.4 if yakuman or big else 0.0))
	await tb.finished
	# 帯の中心の線へ向かって、帯もキャラも縦につぶれて消える（cut の原点が帯の中心なので scale:y だけでよい）
	var to := create_tween()
	to.tween_property(cut, "scale:y", 0.0, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	await to.finished

## 局の始まりの導入。first（対局の最初）は「東風戦／半荘戦」と4人の席を順に見せてから。
## そのあと毎局「東1局」「0本場　親：○○」の帯。画面をタップすると飛ばす
var _intro_skip := false

func _round_intro(g: MjGame, first: bool) -> void:
	var vs := get_viewport_rect().size
	var bw := vs.x - (DRAWER_W if drawer_open else 0.0)   # 卓の幅（右のアドバイザー欄を除く）
	var center := Vector2(bw / 2.0, vs.y / 2.0)
	_intro_skip = false
	if first:
		board.game = null   # まだ配牌前。卓は布だけ描く（終わったら戻す）
	var layer := Control.new()
	layer.size = vs
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed: _intro_skip = true)
	add_child(layer)
	var dark := ColorRect.new()
	dark.color = Color(0.01, 0.03, 0.02, 0.0)
	dark.size = vs
	dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(dark)
	var wait := func(sec: float) -> void:
		var t0 := _t
		while _t - t0 < sec and not _intro_skip and g == G:
			await get_tree().process_frame
	create_tween().tween_property(dark, "color:a", 0.78 if first else 0.5, 0.25)
	if first:
		var mode := _cutin_label("半荘戦" if g.length == 2 else "東風戦", 96, Color("fff0d0"), bw)
		mode.position = Vector2(0, center.y - 170)
		mode.pivot_offset = mode.size / 2.0
		mode.scale = Vector2(2.2, 2.2)
		mode.modulate.a = 0.0
		layer.add_child(mode)
		var rule := _cutin_label("持ち点 25,000　30,000点返し　喰いタン・赤ドラ%s" % ("あり" if settings.aka else "なし"), 22, Color("c4b08f"), bw)
		rule.position = Vector2(0, center.y - 50)
		rule.modulate.a = 0.0
		layer.add_child(rule)
		var rel := _cutin_label(_relations(g), 22, Color("f0c890"), bw)   # ライバル・接待の相手（この対局の間ずっと）
		rel.position = Vector2(0, center.y - 18)
		rel.modulate.a = 0.0
		layer.add_child(rel)
		var tw := create_tween().set_parallel(true)
		tw.tween_property(mode, "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(mode, "modulate:a", 1.0, 0.15)
		tw.tween_property(rule, "modulate:a", 1.0, 0.3).set_delay(0.2)
		tw.tween_property(rel, "modulate:a", 1.0, 0.3).set_delay(0.3)
		sound.riichi()
		await wait.call(0.5)
		# 4人の席：東から順に、下から滑り込む
		var pw := minf(250.0, (bw - 80.0) / 4.0)
		var px0 := (bw - pw * 4.0) / 2.0
		for k in 4:
			if _intro_skip or g != G: break
			var p := (g.dealer + k) % 4
			var plate := PanelContainer.new()
			plate.add_theme_stylebox_override("panel", UI.panel(Color("e07a52") if p == HUMAN else Color("7a5534")))
			plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var lab := _cutin_label("%s　%s" % [Mj.HONOR[k], g.players[p].name], 30, Color("f2e8d2"), pw - 48)
			lab.size = Vector2(pw - 48, 44)
			plate.add_child(lab)
			plate.size = Vector2(pw - 12, 0)
			plate.position = Vector2(px0 + k * pw + 6, center.y + 40 + 60)
			plate.modulate.a = 0.0
			layer.add_child(plate)
			var tp := create_tween().set_parallel(true)
			tp.tween_property(plate, "position:y", center.y + 40, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tp.tween_property(plate, "modulate:a", 1.0, 0.15)
			sound.discard(p == HUMAN)
			await wait.call(0.16)
		await wait.call(0.9)
		for c in layer.get_children():
			if c != dark: c.queue_free()
	if g != G:
		layer.queue_free()
		board.game = G
		return
	# 局の帯
	var bh := 170.0
	var band := ColorRect.new()
	band.color = Color(0.1, 0.06, 0.03, 0.92)
	band.position = Vector2(0, center.y - bh / 2.0)
	band.size = Vector2(bw, bh)
	band.pivot_offset = Vector2(bw / 2.0, bh / 2.0)
	band.scale = Vector2(1, 0)
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(band)
	for y in [0.0, bh - 4.0]:
		var edge := ColorRect.new()
		edge.color = Color("e07a52")
		edge.position = Vector2(0, y)
		edge.size = Vector2(bw, 4)
		band.add_child(edge)
	var last: bool = g.kyoku == g.length * 4 - 1
	var rname := "オーラス" if last else "%s%d局" % [Mj.HONOR[g.kyoku / 4 % 4], g.kyoku % 4 + 1]
	var word := _cutin_label(rname, 100, Color("fff0d0"), bw)
	word.position = Vector2(-bw, center.y - 92)
	layer.add_child(word)
	var sub := _cutin_label("%d本場　親：%s" % [g.honba, g.players[g.dealer].name] + ("　供託 %d本" % g.sticks if g.sticks > 0 else ""), 24, Color("f2e8d2"), bw)
	sub.position = Vector2(bw, center.y + 40)
	layer.add_child(sub)
	if last:   # オーラス：帯の下に今の順位
		var ord := [0, 1, 2, 3]
		ord.sort_custom(func(a, b): return g.players[a].score > g.players[b].score)
		var line := ""
		for j in 4:
			line += "%s%d位 %s %s" % ["　　" if j > 0 else "", j + 1, g.players[ord[j]].name, Advice.fmt(g.players[ord[j]].score)]
		var rk := _cutin_label(line, 22, Color("ffd27a"), bw)
		rk.position = Vector2(0, center.y + bh / 2.0 + 14.0)
		rk.modulate.a = 0.0
		layer.add_child(rk)
		create_tween().tween_property(rk, "modulate:a", 1.0, 0.3).set_delay(0.3)
		UI.buzz(60)
	sound.call_sfx()
	var tb := create_tween().set_parallel(true)
	tb.tween_property(band, "scale:y", 1.0, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tb.tween_property(word, "position:x", 0.0, 0.3).set_delay(0.06).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tb.tween_property(sub, "position:x", 0.0, 0.3).set_delay(0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	await wait.call(1.2 if first else (1.8 if last else 1.0))
	var tf := create_tween()
	tf.tween_property(layer, "modulate:a", 0.0, 0.2)
	await tf.finished
	layer.queue_free()
	board.game = G

## 揺らす（node の位置を小刻みに動かして元へ）
func _shake(node: Control, amp: float) -> void:
	var p0 := node.position
	var tw := create_tween()
	for k in 8:
		var a := amp * (1.0 - k / 8.0)
		tw.tween_property(node, "position", p0 + Vector2(randf_range(-a, a), randf_range(-a, a)), 0.035)
	tw.tween_property(node, "position", p0, 0.035)

## キャラのアニメ（assets/chars/{key}_anim.png：コマを横に並べた1枚）を順に見せる
class _CharAnim extends TextureRect:
	var _atlas := AtlasTexture.new()
	var _n := 1
	var _sec := 0.1
	var _t := 0.0
	## kind: "" でふだんのアニメ、"cut"（カットイン）/ "win"（和了の画面）は CharData の絵の i 番目
	func setup(c: Dictionary, kind := "", i := 0) -> void:
		if kind == "":
			_atlas.atlas = load("res://assets/chars/%s_anim.png" % c.key)
			_n = int(c.frames)
			_sec = float(c.frame_sec)
		else:
			_atlas.atlas = load("res://assets/chars/%s_%s%d.png" % [c.key, kind, i])
			_n = int(c[kind][i].frames)
			_sec = float(c[kind][i].sec)
		var fw := _atlas.atlas.get_width() / _n
		_atlas.region = Rect2(0, 0, fw, _atlas.atlas.get_height())
		texture = _atlas
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(d: float) -> void:
		_t += d
		var fw := _atlas.region.size.x
		_atlas.region.position.x = fw * (int(_t / _sec) % _n)

## カットインの帯の上を右から左へ速く流れる光の線
class _Streaks extends Control:
	var _lines := []   ## [y, x, 長さ, 速さ, 太さ, 濃さ]
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		for i in 70:
			_lines.append([randf() * size.y, randf() * size.x, randf_range(80, 520), randf_range(1800, 4200), randf_range(1.5, 5.0), randf_range(0.15, 0.7)])
	func _process(d: float) -> void:
		for l in _lines:
			l[1] -= l[3] * d
			if l[1] + l[2] < 0:
				l[1] = size.x
				l[0] = randf() * size.y
		queue_redraw()
	func _draw() -> void:
		for l in _lines:
			draw_line(Vector2(l[1], l[0]), Vector2(l[1] + l[2], l[0]), Color(1, 1, 1, l[5]), l[4])

## カットインの後ろで回る光の筋（原点から放射状に）
## ツモ和了のため：キャラの手がツモ牌をその場（手牌の右脇）でつまんで持ち上げ、叩きつける（卓と同じ位置・大きさの層に、その席の向きで描く）
class _TsumoShow extends Control:
	var board: Board
	var r := 0
	var k := 0
	var red := false
	var from := Vector2.ZERO   ## ツモ牌の左上（席の向きのローカル座標）
	var w := 33.0
	var e := 0.0               ## 持ち上げた高さ（0 = 卓の上、1 = いちばん上）
	var glow := 0.0
	var hand_a := 1.0
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(_d: float) -> void:
		queue_redraw()
	## 牌の中心（ローカル座標）。持ち上げると卓の中心のほうへ浮く
	func _local() -> Vector2:
		var h := w * TileArt.RATIO
		return from + Vector2(w, h) / 2.0 + Vector2(0, -h * 0.8 * e)
	## 置いた牌の中心（画面の座標。この層は卓と同じ位置）
	func tile_center() -> Vector2:
		var h := w * TileArt.RATIO
		return position + board._center() + (from + Vector2(w, h) / 2.0).rotated(Board.ROT[r])
	func _draw() -> void:
		var c := _local()
		var sc := 1.0 + 0.3 * e
		var h := w * TileArt.RATIO
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * 7.0)
		draw_set_transform(board._center() + c.rotated(Board.ROT[r]), Board.ROT[r], Vector2(sc, sc))
		if e > 0.0:   # 浮いているあいだの影
			draw_rect(Rect2(-Vector2(w, h) / 2.0 + Vector2(0, h * 0.8 * e / sc), Vector2(w, h)), Color(0, 0, 0, 0.35 * e))
		for i in 5:
			var g := (3.0 + i * 3.0 + pulse * 3.0) / sc
			draw_rect(Rect2(-Vector2(w, h) / 2.0 - Vector2(g, g), Vector2(w, h) + Vector2(g, g) * 2.0), Color(1.0, 0.5, 0.2, (0.5 - i * 0.09) * glow), false, 3.0 / sc)
		TileArt.draw(self, -Vector2(w, h) / 2.0, w, k, {"red": red})
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if board.show_hands:
			board._draw_hand_at(r, c + Vector2(0, w * sc * 0.75), w * sc * 0.8, hand_a, self)   # 手前の縁をつまむ（牌の面を隠さない）

## 千点棒（白い棒の真ん中に赤い点、両端に黒い点）
class _Tenbou extends Control:
	var len := 400.0
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		var t := len * 0.065
		var r := Rect2(-len / 2.0, -t / 2.0, len, t)
		var sh := StyleBoxFlat.new()   # 影
		sh.bg_color = Color(0, 0, 0, 0.35)
		sh.set_corner_radius_all(int(t / 2.0))
		draw_style_box(sh, Rect2(r.position + Vector2(4, 6), r.size))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("f4f1e8")
		sb.set_corner_radius_all(int(t / 2.0))
		sb.border_color = Color("c9c2b0")
		sb.set_border_width_all(2)
		draw_style_box(sb, r)
		draw_circle(Vector2.ZERO, t * 0.32, Color("d12a2a"))
		for sx in [-1, 1]:
			for i in 2:
				draw_circle(Vector2(sx * (len * 0.36 + i * t * 0.7), 0), t * 0.17, Color("222222"))

## 「立直」の判子（赤い四角の枠に縦書きの二文字）
class _Stamp extends Control:
	const S := 150.0
	var text := "立直"
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		var r := Rect2(-S / 2.0, -S / 2.0, S, S)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1.0, 0.96, 0.9, 0.92)
		sb.border_color = Color("c8231c")
		sb.set_border_width_all(9)
		sb.set_corner_radius_all(14)
		draw_style_box(sb, r)
		var f: Font = UI.FONT_TITLE
		var fs := 62
		for i in 2:
			var ch: String = text[i]
			var w := f.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(f, Vector2(-w / 2.0, -S * 0.08 + i * S * 0.42), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("c8231c"))

## ためのときに縮んでいく光の輪（r と w を tween で動かす）
class _Charge extends Control:
	var r := 600.0
	var w := 2.0
	var follow: Control   ## この位置に付いていく（ロン牌）
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(_d: float) -> void:
		if follow != null:
			position = follow.position
		queue_redraw()
	func _draw() -> void:
		draw_arc(Vector2.ZERO, r, 0.0, TAU, 96, Color(1.0, 0.85, 0.5, 0.9), w, true)
		draw_arc(Vector2.ZERO, r * 1.25, 0.0, TAU, 96, Color(1.0, 0.7, 0.35, 0.35), w * 0.6, true)

class _Rays extends Control:
	var radius := 1000.0
	var col := Color(1, 0.85, 0.35, 0.26)
	var rainbow := false
	const N := 18
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(d: float) -> void:
		rotation += d * 0.5
		queue_redraw()
	func _draw() -> void:
		var hue := Time.get_ticks_msec() / 1500.0
		for i in N:
			var a0 := TAU * i / N
			var a1 := a0 + TAU / N * 0.45
			var c := Color.from_hsv(fmod(hue + float(i) / N, 1.0), 0.6, 1.0, 0.35) if rainbow else col
			draw_colored_polygon(PackedVector2Array([Vector2.ZERO, Vector2(cos(a0), sin(a0)) * radius, Vector2(cos(a1), sin(a1)) * radius]), c)

func _cutin_label(text: String, fs: int, col: Color, w: float) -> Label:
	var l := Label.new()
	l.text = text
	l.size = Vector2(w, fs * 1.35)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", fs)
	if fs >= 90:
		l.add_theme_font_override("font", UI.FONT_TITLE)   # 大きな見出し（ロン・満貫・東1局など）は明朝
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.0))
	l.add_theme_constant_override("outline_size", maxi(6, fs / 8))
	return l

## 結果を順に見せる：役を1つずつ出して和了った人の声で読み上げ、最後に点数と「満貫」などの判子を押す。
## 結果の枠をタップすると残りを飛ばす。
func _reveal_result(res: Dictionary) -> void:
	var g := G
	var yk: Array = res.ev.yaku
	_reveal_skip = false
	AdvisorView.write_result(result_text, self, res, 0, false)
	var card := Panel.new()
	card.add_theme_stylebox_override("panel", UI.panel())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(card)
	move_child(card, result.get_index())   # カード → キャラ → 結果の字 の順に重ねる
	_result_card = card
	var ch := _CharAnim.new()
	var wc: Dictionary = Cast.of(res.winner)
	ch.setup(wc, "win", randi() % wc.win.size())   # 和了の画面の絵から毎回ランダム
	add_child(ch)
	move_child(ch, result.get_index())   # 結果の枠より奥
	ch.modulate.a = 0.0
	create_tween().tween_property(ch, "modulate:a", 1.0, 0.3)
	_result_char = ch
	result_next.modulate.a = 0.0
	result_next.disabled = true
	result.show()
	_layout()
	await get_tree().create_timer(0.3).timeout
	for i in yk.size():
		if g != G:
			return
		AdvisorView.write_result(result_text, self, res, i + 1, false)
		if _reveal_skip:
			continue
		var spoke: bool = sound.yaku_voice(res.winner, str(yk[i][0]), yk[i][1])
		await get_tree().create_timer(0.8 if spoke else 0.35).timeout
	if g != G:
		return
	AdvisorView.write_result(result_text, self, res)
	var limit: String = str(res.ev.get("limit", ""))
	if limit != "":
		_stamp_limit(limit)
		# 役を全部読み上げたあとに「満貫」「倍満」などを読み上げる
		var spoke: bool = sound.yaku_voice(res.winner, limit)
		if not _reveal_skip:
			await get_tree().create_timer(1.0 if spoke else 0.6).timeout

signal _score_tapped
const WATCH_NEXT := 8.0  ## AIにおまかせ中の和了・流局の結果：この秒数で次へ
const AUTO_NEXT := 5.0   ## 点数の移動の画面：この秒数たったらタップしなくても次の局へ

## 点数の移動（和了でも流局でも）：4人の札を卓の並び（自分が下）に置き、払う人 → もらう人へ光の流れを引いて
## 点棒を弧を描いて飛ばし、届くたびに札が光って点数が回る。供託（リーチ棒）は真ん中から和了った人へ。タップで次へ
func _score_move(res: Dictionary) -> void:
	var g := G
	var vs := get_viewport_rect().size
	var ch: Array = res.changes
	var layer := Control.new()
	layer.size = vs
	layer.gui_input.connect(func(ev: InputEvent):
		if (ev is InputEventMouseButton or ev is InputEventScreenTouch) and ev.pressed:
			_score_tapped.emit())
	add_child(layer)
	var c := board.position + board._center()   # 卓の真ん中（横長では右の助言の欄を除く）
	# 背景：暗くして、真ん中だけほんのり明るい
	var dark := ColorRect.new()
	dark.color = Color(0.02, 0.01, 0.0, 0.0)
	dark.size = vs
	dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(dark)
	var glow := TextureRect.new()
	var gt := GradientTexture2D.new()
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.gradient = Gradient.new()
	gt.gradient.set_color(0, Color(1.0, 0.7, 0.35, 0.16))
	gt.gradient.set_color(1, Color(1.0, 0.7, 0.35, 0.0))
	glow.texture = gt
	glow.size = Vector2(900, 900)
	glow.position = c - glow.size / 2.0
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.modulate.a = 0.0
	layer.add_child(glow)
	const CARD := Vector2(300, 92)
	var r := Vector2(minf(board.size.x / 2.0 - CARD.x / 2.0 - 10.0, 380.0), minf(vs.y * 0.28, 250.0))
	var pos := []
	var cards := []
	var nums := []
	var tw := create_tween().set_parallel(true)
	tw.tween_property(dark, "color:a", 0.8, 0.25)
	tw.tween_property(glow, "modulate:a", 1.0, 0.4)
	for p in 4:
		var dir := Vector2(0, 1).rotated(Board.ROT[board.rel(p)])
		var at := c + dir * r
		pos.append(at)
		var card := Panel.new()
		card.add_theme_stylebox_override("panel", UI.box(Color(0.1, 0.06, 0.03, 0.96), Color(0.85, 0.65, 0.35, 0.55), 14, 2, 12))
		card.size = CARD
		card.pivot_offset = CARD / 2.0
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(card)
		cards.append(card)
		var icon := TextureRect.new()
		icon.texture = Board._icon(p)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.size = Vector2(68, 68)
		icon.position = Vector2(12, 12)
		card.add_child(icon)
		var nm := _cutin_label(g.players[p].name, 17, Color(0.95, 0.9, 0.8, 0.8), 200)
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		nm.position = Vector2(92, 8)
		card.add_child(nm)
		var sc := _cutin_label(Advice.fmt(g.players[p].score - ch[p]), 32, Color("fff0d0"), 190)
		sc.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		sc.position = Vector2(92, 34)
		card.add_child(sc)
		nums.append(sc)
		# 自分の席の側から滑りこむ
		card.position = at - CARD / 2.0 + dir * 40.0
		card.modulate.a = 0.0
		tw.tween_property(card, "position", at - CARD / 2.0, 0.3).set_delay(0.05 * p).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(card, "modulate:a", 1.0, 0.2).set_delay(0.05 * p)
	await tw.finished
	if g != G:
		layer.queue_free()
		return
	# 誰から誰へいくら（もらう分は供託を除く）
	var w: int = res.get("winner", -1)
	var sticks: int = res.get("sticks", 0) * 1000
	var rec := []
	for j in 4:
		rec.append(maxi(0, ch[j] - (sticks if j == w else 0)))
	var flows := []   # {a, b, pts, to, from, label}
	var edge := func(a: Vector2, b: Vector2) -> Array:   # 札の縁から縁へ
		var d := b - a
		var k := minf(CARD.x / 2.0 / absf(d.x) if d.x != 0.0 else INF, CARD.y / 2.0 / absf(d.y) if d.y != 0.0 else INF) * 1.08
		return [a + d * k, b - d * k]
	# 払う人から近いもらう人へ順に、残りの分だけわたす（流局 2人ずつなら 1,500 を1本ずつ。按分はしない）
	var left := rec.duplicate()
	for i in 4:
		if ch[i] >= 0: continue
		var owe: int = -ch[i]
		var js := [0, 1, 2, 3]
		js.sort_custom(func(x, y): return pos[i].distance_to(pos[x]) < pos[i].distance_to(pos[y]))
		for j in js:
			if owe <= 0: break
			if left[j] <= 0: continue
			var amt := mini(owe, left[j])
			owe -= amt
			left[j] -= amt
			var e: Array = edge.call(pos[i], pos[j])
			flows.append({"a": e[0], "b": e[1], "pts": amt, "to": j, "from": i, "label": "", "d": 0.0})
	if sticks > 0 and w >= 0:
		var s0: Vector2 = c + (pos[w] - c).normalized().orthogonal() * 80.0
		flows.append({"a": s0, "b": edge.call(s0, pos[w])[1], "pts": sticks, "to": w, "from": -1, "label": "供託 ", "d": 0.0})
	if flows.is_empty():
		var none := _cutin_label("点数の移動はありません", 26, Color("f2e8d2"), 400)
		none.position = c - none.size / 2.0
		layer.add_child(none)
	# 光の流れが伸びて、金額の札が出る
	var tw1 := create_tween().set_parallel(true)
	for f in flows:
		var fl := _Flow.new()
		fl.a = f.a
		fl.b = f.b
		layer.add_child(fl)
		f.flow = fl
		tw1.tween_property(fl, "t", 1.0, 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		var pill := PanelContainer.new()
		pill.add_theme_stylebox_override("panel", UI.box(Color(0.08, 0.05, 0.02, 0.92), Color(1.0, 0.8, 0.4), 16, 2))
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var pl := Label.new()
		pl.text = "  %s%s  " % [f.label, Advice.fmt(f.pts)]
		pl.add_theme_font_size_override("font_size", 20)
		pl.add_theme_color_override("font_color", Color("ffd98a"))
		pill.add_child(pl)
		layer.add_child(pill)
		pill.position = (f.a + f.b) / 2.0 - pill.get_combined_minimum_size() / 2.0
		pill.pivot_offset = pill.get_combined_minimum_size() / 2.0
		pill.scale = Vector2(0.4, 0.4)
		pill.modulate.a = 0.0
		tw1.tween_property(pill, "scale", Vector2.ONE, 0.25).set_delay(0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw1.tween_property(pill, "modulate:a", 1.0, 0.15).set_delay(0.2)
		if f.from >= 0:
			_shake(cards[f.from], 5.0)
	if not flows.is_empty():
		await tw1.finished
	# 点棒が弧を描いて飛ぶ（千点ごとに1本、最大6本）。届くたびに札が光って「カチッ」
	var landed := {}
	var tw2 := create_tween().set_parallel(true)
	var last := 0.0
	for f in flows:
		var n := clampi(int(f.pts) / 1000, 1, 6)
		var bend: Vector2 = (f.b - f.a).orthogonal().normalized() * minf(60.0, (f.b - f.a).length() * 0.2)
		for k in n:
			var st := _Stick.new()
			st.position = f.a
			st.modulate.a = 0.0
			layer.add_child(st)
			var d: float = f.d + 0.08 * k + randf() * 0.04
			var a0: Vector2 = f.a
			var b0: Vector2 = f.b
			var to: int = f.to
			tw2.tween_property(st, "modulate:a", 1.0, 0.06).set_delay(d)
			tw2.tween_method(func(t: float):
				var q := a0.lerp(b0, t) + bend * 4.0 * t * (1.0 - t)
				st.rotation = (q - st.position).angle() if t > 0.01 else st.rotation
				st.position = q, 0.0, 1.0, 0.5).set_delay(d).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tw2.tween_callback(func():
				st.queue_free()
				sound.discard(false)
				var cd: Panel = cards[to]
				var tp := create_tween()
				tp.tween_property(cd, "scale", Vector2(1.06, 1.06), 0.05)
				tp.tween_property(cd, "scale", Vector2.ONE, 0.12)
				if not landed.has(to):
					landed[to] = true
					cd.add_theme_stylebox_override("panel", UI.box(Color(0.16, 0.1, 0.04, 0.96), Color(1.0, 0.82, 0.4), 14, 3, 18))
			).set_delay(d + 0.5)
			last = maxf(last, d + 0.5)
	if not flows.is_empty():
		await tw2.finished
	if g != G:
		layer.queue_free()
		return
	# 点数が回り、増減が札の右に出る
	var tw3 := create_tween().set_parallel(true)
	for p in 4:
		if ch[p] == 0: continue
		var sc: Label = nums[p]
		var s1: int = g.players[p].score
		sc.add_theme_color_override("font_color", Color("b8f5c8") if ch[p] > 0 else Color("ffb0a4"))
		tw3.tween_method(func(v: float): sc.text = Advice.fmt(roundi(v / 100.0) * 100), float(s1 - ch[p]), float(s1), 0.7).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		tw3.tween_callback(func(): sc.add_theme_color_override("font_color", Color("fff0d0"))).set_delay(0.75)
		var dl := _cutin_label(("+" if ch[p] > 0 else "") + Advice.fmt(ch[p]), 24, Color("8fe0a8") if ch[p] > 0 else Color("ff7b6b"), 120)
		dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		dl.position = pos[p] + Vector2(CARD.x / 2.0 - 136.0, 2.0)
		dl.pivot_offset = dl.size / 2.0
		dl.scale = Vector2(1.6, 1.6)
		dl.modulate.a = 0.0
		layer.add_child(dl)
		tw3.tween_property(dl, "modulate:a", 1.0, 0.12)
		tw3.tween_property(dl, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var hint := _cutin_label("タップで次へ", 18, Color(0.95, 0.91, 0.82, 0.6), 300)
	hint.position = Vector2(c.x - 150.0, vs.y - 40.0)
	layer.add_child(hint)
	if _auto:
		await get_tree().create_timer(3.0 if _shot_result else 1.0).timeout
	else:
		# タップか、5 秒たったら次へ（残りの秒を見せる）。古い局の時計は layer が消えていれば何もしない
		var tw5 := create_tween()
		tw5.tween_method(func(v: float): hint.text = "タップで次へ（%d）" % ceili(v), AUTO_NEXT, 0.0, AUTO_NEXT)
		tw5.tween_callback(func(): if is_instance_valid(layer): _score_tapped.emit())
		await _score_tapped
		tw5.kill()
	if is_instance_valid(layer):
		var tw4 := create_tween()
		tw4.tween_property(layer, "modulate:a", 0.0, 0.15)
		await tw4.finished
		layer.queue_free()

## 点数の移動の光の流れ：t（0→1）で伸び、伸びきったら光の粒がもらう人の方へ流れつづける（座標は親と同じ）
class _Flow extends Control:
	var a := Vector2.ZERO
	var b := Vector2.ZERO
	var t := 0.0
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(_d: float) -> void:
		queue_redraw()
	func _draw() -> void:
		if t <= 0.0: return
		var e := a.lerp(b, t)
		var d := (b - a).normalized()
		var n := d.orthogonal()
		draw_line(a, e, Color(1.0, 0.75, 0.35, 0.12), 18.0, true)
		draw_line(a, e, Color(1.0, 0.8, 0.45, 0.35), 6.0, true)
		draw_line(a, e, Color(1.0, 0.95, 0.8, 0.8), 2.0, true)
		# 流れる「＞」
		var len := a.distance_to(e)
		var off := fmod(Time.get_ticks_msec() / 1000.0 * 90.0, 34.0)
		var s := off
		while s < len - 14.0:
			var q := a + d * s
			var al := 0.25 + 0.6 * sin(PI * s / len)
			draw_polyline(PackedVector2Array([q - d * 6.0 + n * 7.0, q + d * 2.0, q - d * 6.0 - n * 7.0]), Color(1.0, 0.92, 0.7, al), 2.5, true)
			s += 34.0
		draw_colored_polygon(PackedVector2Array([e + d * 4.0, e - d * 16.0 + n * 11.0, e - d * 16.0 - n * 11.0]), Color(1.0, 0.88, 0.55))

## 点棒（千点棒：白い棒に赤い点）。うしろに淡い光
class _Stick extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		draw_circle(Vector2.ZERO, 20.0, Color(1.0, 0.8, 0.4, 0.18))
		draw_rect(Rect2(-22, -4, 44, 8), Color(0, 0, 0, 0.35))
		draw_style_box(_sb(), Rect2(-22, -5, 44, 9))
		draw_circle(Vector2.ZERO, 2.6, Color("d8322a"))
	static func _sb() -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = Color("fbf6ea")
		s.set_corner_radius_all(4)
		return s

## 「満貫」「跳満」「役満」などの判子：大きく出て結果の枠の右上に押される
func _stamp_limit(limit: String) -> void:
	_layout()
	var l := _cutin_label(limit, 54, Color("ff5a4a"), 260)
	l.add_theme_color_override("font_outline_color", Color(1.0, 0.95, 0.85))
	l.add_theme_constant_override("outline_size", 10)
	l.pivot_offset = l.size / 2.0
	l.position = result.position + Vector2(result.size.x - 230, 20)
	l.rotation = -0.2
	l.scale = Vector2(2.8, 2.8)
	l.modulate.a = 0.0
	add_child(l)
	_stamp = l
	sound.riichi()
	var tw := create_tween().set_parallel(true)
	tw.tween_property(l, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "modulate:a", 1.0, 0.12)

## 確認用：判子が押し終わったか（判子が無ければ true）
func _stamp_settled() -> bool:
	return _stamp == null or _stamp.scale.x < 1.01
