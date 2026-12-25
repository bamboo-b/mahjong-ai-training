extends Control
## タイトル画面。卓の布の上に題名と牌を並べ、「対局をはじめる」・相手の強さ・遊び方・クレジットを置く。
## Mortal のモデルはこの画面にいる間に読み込んでおく（MortalAI は自動で読み込まれるノード）。
##
## 描く層：背景（布・周りの暗がり・織り目・金の縁。大きさが変わったときだけ描き直す）
##   → 題名 → 牌（ゆっくり揺れるので毎フレーム描く）→ ボタン類 → 遊び方の窓 → 暗転の幕
## 確認用の引数：--title-shot=<png>（3 秒後に保存）・--title-shot-t=<秒>（保存する時刻を変える）
##   --title-info=how|chara|credit|license（窓を開いた状態で始める）・--title-go（1.5 秒後に「対局をはじめる」を押す）

const TABLE := "res://scenes/table.tscn"
const SETTINGS_PATH := "user://settings.cfg"
const DECO := [27, 28, 29, 30, 31, 32, 33]  ## 飾りの牌：東南西北白發中
const LEVELS := [["やさしい", "easy"], ["ふつう", "normal"], ["強い", "strong"], ["最強", "max"]]
const LENGTHS := [["東風戦", 1], ["半荘戦", 2]]
const TILE_W := 74.0
const LOGO := preload("res://assets/ui/logo.png")
const CharAnim = preload("res://scenes/table.gd")._CharAnim
const FELT_HI := Color("2c6e52")   ## 布のいちばん明るいところ
const FELT := Color("1b4a37")

var _t := 0.0
var _leaving := false
var font: Font
var status: Label
var status_dot: Label
var sel := {"level": "normal", "length": 1, "chara": 0, "opp_ai": "mortal", "teacher": "mortal"}  ## タイトルで選ぶ設定（卓の設定ファイルと共有）
var bg: Control
var logo: Control
var tiles: Control
var menu: VBoxContainer
var corner: HBoxContainer
var status_row: HBoxContainer
var info: Control           ## 遊び方・クレジット（暗い幕＋パネル）
var info_panel: PanelContainer
var info_text: RichTextLabel
var info_scroll: ScrollContainer
var fade: ColorRect
var card: Control            ## 選んだキャラのカード（左上。選び直すと裏返って替わる）
var chara_art: TextureRect
var card_name: Label
var _vignette: GradientTexture2D
var _weave: ImageTexture
var _menu_y := 0.0
var _shot_t := 3.0

func _ready() -> void:
	# 確認用の引数（--shot / --auto など）が付いていたら、タイトルを飛ばして卓へ
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--shot") or a in ["--auto", "--watch"]:
			if not "--title" in args:
				get_tree().change_scene_to_file.call_deferred(TABLE)
				return
	font = UI.FONT_TITLE   # ロゴは明朝
	add_child(Sound.new())   # タイトルの曲（ふだんの曲。音の設定はそのまま使う）
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		for k in sel.keys():
			sel[k] = cf.get_value("s", k, sel[k])
	if int(sel.chara) >= CharData.CHARS.size():   # キャラが減ったとき（前に選んだ番号が無い）
		sel.chara = 0
	_make_textures()
	_build()
	get_viewport().size_changed.connect(_layout)
	_layout()
	for a in args:
		if a.begins_with("--title-shot-t="):
			_shot_t = float(a.substr(15))
		elif a == "--title-info=how":
			_show_info(_how_text())
		elif a == "--title-info=chara":
			_show_info(_chara_text())
		elif a == "--title-info=credit":
			_show_info(_credit_text())
		elif a == "--title-info=license":
			_show_info(_license_text())

func _process(d: float) -> void:
	if status == null:
		return
	_t += d
	tiles.queue_redraw()
	if _t < 1.6:
		logo.queue_redraw()
		_apply_intro()
	var st: String = MortalAI.status
	status.text = "Mortal：" + (st.get_slice("（読み込み", 0) if st != "" else "準備中…")   # 読み込みの ms は遊ぶ人には要らない
	if st.begins_with("Mortal を読み込めません"):
		status_dot.modulate = UI.DANGER
	elif st.contains("計算"):
		status_dot.modulate = UI.GREEN_OK
	else:
		status_dot.modulate = Color(UI.GOLD, 0.45 + 0.55 * absf(sin(_t * 3.0)))
	var args := OS.get_cmdline_user_args()
	if "--title-go" in args and _t > 1.5 and not _leaving:
		_start()
	for a in args:
		if a.begins_with("--title-shot=") and _t > _shot_t:
			get_viewport().get_texture().get_image().save_png(a.substr(13))
			get_tree().quit()

## 入場の動き：delay 秒後から dur 秒で 0→1（終わりはゆっくり）
func _ease_in(delay: float, dur: float) -> float:
	return 1.0 - pow(1.0 - clampf((_t - delay) / dur, 0.0, 1.0), 3.0)

func _apply_intro() -> void:
	var a := _ease_in(0.45, 0.45)
	menu.modulate.a = a
	menu.position.y = _menu_y + (1.0 - a) * 28.0
	var b := _ease_in(0.65, 0.4)
	corner.modulate.a = b
	status_row.modulate.a = b
	tiles.modulate.a = _ease_in(0.15, 0.35)
	card.modulate.a = _ease_in(0.3, 0.35)
	var f := 1.0 - _ease_in(0.0, 0.35)
	if not _leaving:
		fade.color = Color(UI.BG_DEEP, f)

# ---------------------------------------------------------------- 背景

## 背景の材料を一度だけ作る：周りが暗くなる丸いグラデーションと、小さな織り目（並べて敷く）
func _make_textures() -> void:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 0.8, 1.0])
	g.colors = PackedColorArray([FELT_HI, FELT, Color("123528"), UI.BG_DEEP])
	_vignette = GradientTexture2D.new()
	_vignette.gradient = g
	_vignette.fill = GradientTexture2D.FILL_RADIAL
	_vignette.fill_from = Vector2(0.5, 0.42)
	_vignette.fill_to = Vector2(1.08, 0.42)
	_vignette.width = 256
	_vignette.height = 256
	# 織り目：斜めの綾と細かいざらつき。白か黒をごく薄く重ねる（グラデーションの段差も消える）
	var n := 96
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in n:
		for x in n:
			var twill := 1.0 if (x + 2 * y) % 6 < 3 else -1.0
			var cross := 0.5 if (x % 2 == 0) != (y % 2 == 0) else -0.5
			var v := twill * 0.022 + cross * 0.012 + (rng.randf() - 0.5) * 0.06
			img.set_pixel(x, y, Color(1, 1, 1, v) if v > 0.0 else Color(0, 0, 0, -v * 1.4))
	_weave = ImageTexture.create_from_image(img)

func _draw_bg() -> void:
	var sz := bg.size
	bg.draw_rect(Rect2(Vector2.ZERO, sz), UI.BG_DEEP)
	bg.draw_texture_rect(_vignette, Rect2(Vector2(-sz.x * 0.05, -sz.y * 0.1), sz * Vector2(1.1, 1.2)), false)
	bg.draw_texture_rect(_weave, Rect2(Vector2.ZERO, sz), true)
	# 卓の縁：細い金の線を二重に、四隅に小さな菱形
	var m := 14.0
	var r := Rect2(Vector2(m, m), sz - Vector2(m, m) * 2.0)
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.anti_aliasing = true
	sb.set_corner_radius_all(22)
	sb.set_border_width_all(2)
	sb.border_color = Color(UI.GOLD, 0.32)
	sb.draw(bg.get_canvas_item(), r)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(16)
	sb.border_color = Color(UI.GOLD, 0.16)
	sb.draw(bg.get_canvas_item(), r.grow(-7))

# ---------------------------------------------------------------- 題名

func _draw_logo() -> void:
	var sz := logo.size
	var a := _ease_in(0.05, 0.5)
	var cx := sz.x / 2.0
	var y0 := _logo_y() - (1.0 - a) * 18.0
	# 筆文字のロゴ（tools/make_logo.py で作る）。影を二段に敷いてから本体
	var lw := 570.0
	var lh := lw * LOGO.get_height() / LOGO.get_width()
	var r := Rect2(cx - lw / 2.0, y0 - lh * 0.5, lw, lh)
	for s in [[Vector2(0, 7), 0.3], [Vector2(0, 3), 0.5]]:
		logo.draw_texture_rect(LOGO, Rect2(r.position + s[0], r.size), false, Color(0, 0, 0, s[1] * a))
	logo.draw_texture_rect(LOGO, r, false, Color(1, 1, 1, a))
	var base := y0 + 34.0
	# 副題を金の罫で挟む：──◆ おたすけAIつき麻雀 ◆──（罫は中央から伸びる）
	var sub := "おたすけAIつき麻雀"
	var fs := 22
	var sw := UI.FONT_MED.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var sy := base + 58.0
	logo.draw_string(UI.FONT_MED, Vector2(cx - sw / 2.0, sy + 1.5), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0, 0, 0, 0.4 * a))
	logo.draw_string(UI.FONT_MED, Vector2(cx - sw / 2.0, sy), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(UI.GOLD, a))
	var ly := sy - fs * 0.36
	var rule := 150.0 * _ease_in(0.25, 0.6)
	for side: float in [-1.0, 1.0]:
		var inner := cx + side * (sw / 2.0 + 18.0)
		var outer := inner + side * rule
		logo.draw_line(Vector2(inner, ly), Vector2(outer, ly), Color(UI.GOLD, 0.75 * a), 2.0, true)
		_diamond(logo, Vector2(inner - side * 2.0, ly), 5.0, Color(UI.GOLD, a))
		_diamond(logo, Vector2(outer, ly), 3.0, Color(UI.GOLD, 0.8 * a))

func _diamond(ci: CanvasItem, c: Vector2, r: float, col: Color) -> void:
	ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)]), col)

func _logo_y() -> float:
	return size.y * 0.13 + 20.0

func _tiles_y() -> float:
	return size.y * 0.41

# ---------------------------------------------------------------- 牌

## 手牌のように少し扇形に開いた字牌。ゆっくり上下し、ときどき光が端から端へ走る
func _draw_tiles() -> void:
	var c := Vector2(tiles.size.x / 2.0, _tiles_y())
	var w := TILE_W
	var h := w * TileArt.RATIO
	var n := DECO.size()
	# 足もとの柔らかい影（薄い楕円を重ねる）
	for k in 4:
		var f := 1.0 - k * 0.18
		var pts := PackedVector2Array()
		for i in 32:
			var th := TAU * i / 32.0
			pts.append(c + Vector2(0, h * 0.55) + Vector2(cos(th) * w * 4.2 * f, sin(th) * 16.0 * f))
		tiles.draw_colored_polygon(pts, Color(0, 0, 0, 0.07))
	var cyc := fmod(_t + 3.0, 6.0)  # 6 秒ごとに光が走る
	for i in n:
		var t := float(i) - (n - 1) / 2.0
		var drop := _ease_in(0.15 + i * 0.06, 0.45)
		var ang := t * 0.075
		var bob := sin(_t * 1.3 + i * 0.75) * 3.0
		var pos := c + Vector2(t * w * 1.06, t * t * 2.6 + bob - (1.0 - drop) * 40.0)
		var sc := 0.85 + 0.15 * drop
		tiles.draw_set_transform(pos, ang, Vector2(sc, sc))
		var shine := (cyc - i * 0.09) / 0.45
		TileArt.draw(tiles, Vector2(-w / 2.0, -h / 2.0), w, DECO[i], {"shine": shine if shine >= 0.0 and shine <= 1.0 else -1.0})
	tiles.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# ---------------------------------------------------------------- 部品

func _layer(f: Callable) -> Control:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(f)
	add_child(c)
	return c

func _build() -> void:
	bg = _layer(_draw_bg)
	bg.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	bg.resized.connect(bg.queue_redraw)
	logo = _layer(_draw_logo)
	logo.resized.connect(logo.queue_redraw)
	tiles = _layer(_draw_tiles)
	_build_card()

	menu = VBoxContainer.new()
	menu.add_theme_constant_override("separation", 12)
	menu.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(menu)
	var start := UI.make_button("対局をはじめる", _start, "primary", 30, 78.0)
	start.custom_minimum_size.x = 400
	var starts := HBoxContainer.new()
	starts.alignment = BoxContainer.ALIGNMENT_CENTER
	starts.add_theme_constant_override("separation", 16)
	starts.add_child(start)
	var see := UI.make_button("AIの対局を見る", _start.bind(true), "", 22, 78.0)
	see.custom_minimum_size.x = 210
	starts.add_child(see)
	menu.add_child(starts)
	var opts := HBoxContainer.new()
	opts.alignment = BoxContainer.ALIGNMENT_CENTER
	opts.add_theme_constant_override("separation", 36)
	opts.add_child(_seg_row("", LENGTHS, "length"))
	opts.add_child(_seg_row("相手の強さ", LEVELS, "level"))
	menu.add_child(opts)
	if MiaiAI.available():   # 相手・アドバイスの AI（Miai が使えるときだけ）
		var ai := HBoxContainer.new()
		ai.alignment = BoxContainer.ALIGNMENT_CENTER
		ai.add_theme_constant_override("separation", 36)
		ai.add_child(_seg_row("相手のAI", [["Mortal", "mortal"], ["Miai", "miai"], ["まぜる", "mix"]], "opp_ai"))
		ai.add_child(_seg_row("先生", [["Mortal", "mortal"], ["Miai", "miai"], ["両方", "both"]], "teacher"))
		menu.add_child(ai)
	var charas := []
	for i in CharData.CHARS.size():
		charas.append([CharData.CHARS[i].name, i])
	menu.add_child(_seg_row("選択キャラ", charas, "chara"))   # 顔だけ並べる（名前は左上のカードに出る）

	# 右上：遊び方・クレジット（控えめ）
	corner = HBoxContainer.new()
	corner.add_theme_constant_override("separation", 10)
	add_child(corner)
	for it in [["遊び方", _how_text], ["キャラ紹介", _chara_text], ["クレジット", _credit_text]]:
		var tf: Callable = it[1]
		var b := UI.make_button(it[0], func(): UI.buzz(); _show_info(tf.call()), "", 18, 52.0)
		b.custom_minimum_size.x = 136
		corner.add_child(b)

	# 下：Mortal の読み込み状態
	status_row = HBoxContainer.new()
	status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	status_row.add_theme_constant_override("separation", 8)
	status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(status_row)
	status_dot = UI.label("●", 16, Color.WHITE)
	status_row.add_child(status_dot)
	status = UI.label("", UI.FS_SMALL, UI.SUB, false)
	status_row.add_child(status)

	_build_info()

	fade = ColorRect.new()
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.color = UI.BG_DEEP
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fade)
	_apply_intro()

## 相手の強さ・対局の長さ：細長い溝の中で、選んだ 1 つだけ金の板が乗る
func _seg_row(label: String, items: Array, key: String) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	if label != "":
		var l := UI.label(label, UI.FS_BODY, UI.SUB)
		row.add_child(l)
	var track := PanelContainer.new()
	var tsb := UI.box(Color(0.1, 0.06, 0.03, 0.6), Color(UI.GOLD, 0.45), 30, 2)
	tsb.set_content_margin_all(5)
	track.add_theme_stylebox_override("panel", tsb)
	row.add_child(track)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	track.add_child(h)
	var btns: Array[Button] = []
	for it in items:
		var b := Button.new()
		b.text = it[0]
		b.custom_minimum_size = Vector2(112, 52)
		b.add_theme_font_override("font", UI.FONT_BOLD)
		b.add_theme_font_size_override("font_size", 19)
		b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		var v = it[1]
		b.set_meta("v", v)
		if key == "chara":   # キャラは顔だけ（9人並ぶので）。名前は見出しに出す
			b.icon = load("res://assets/chars/%s_icon.png" % CharData.CHARS[v].key)
			b.text = ""
			b.tooltip_text = it[0]
			b.add_theme_constant_override("icon_max_width", 44)
			b.custom_minimum_size = Vector2(62, 54)
		b.pressed.connect(func():
			UI.buzz()
			sel[key] = v
			_save_sel(key)
			_paint_seg(btns, key))
		btns.append(b)
		h.add_child(b)
	_paint_seg(btns, key)
	return row

func _paint_seg(btns: Array[Button], key: String) -> void:
	if key == "chara" and _t > 0.0:
		_pop_chara()
	for b in btns:
		var on: bool = b.get_meta("v") == sel[key]
		for st in ["normal", "hover", "pressed"]:
			var sb: StyleBoxFlat
			if on:
				sb = UI.box(UI.GOLD if st != "pressed" else UI.GOLD.darkened(0.1), UI.GOLD_DK, 24, 0)
				sb.border_width_bottom = 3
				sb.shadow_color = Color(0, 0, 0, 0.35)
				sb.shadow_size = 4
				sb.shadow_offset = Vector2(0, 2)
			else:
				sb = UI.box(Color(1, 1, 1, 0.0 if st == "normal" else (0.07 if st == "hover" else 0.12)), Color(0, 0, 0, 0), 24, 0)
			sb.content_margin_top = 4
			sb.content_margin_bottom = 4
			b.add_theme_stylebox_override(st, sb)
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(c, Color("1b1405") if on else UI.INK)

## 遊び方・クレジットの窓：画面を暗くして中央にパネル。本文はスクロールし、下に「閉じる」
func _build_info() -> void:
	info = ColorRect.new()
	(info as ColorRect).color = Color(0, 0, 0, 0.7)
	info.set_anchors_preset(Control.PRESET_FULL_RECT)
	info.mouse_filter = Control.MOUSE_FILTER_STOP
	info.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and not info_panel.get_global_rect().has_point(e.global_position):
			_hide_info())
	add_child(info)
	info_panel = PanelContainer.new()
	var psb := UI.panel()
	info_panel.add_theme_stylebox_override("panel", psb)
	info.add_child(info_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	info_panel.add_child(v)
	info_scroll = ScrollContainer.new()
	info_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	info_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(info_scroll)
	var bar := info_scroll.get_v_scroll_bar()
	bar.add_theme_stylebox_override("scroll", _thin(Color(1, 1, 1, 0.06)))
	for k in ["grabber", "grabber_highlight", "grabber_pressed"]:
		bar.add_theme_stylebox_override(k, _thin(Color(UI.GOLD, 0.55 if k == "grabber" else 0.85)))
	info_text = RichTextLabel.new()
	info_text.bbcode_enabled = true
	info_text.fit_content = true
	info_text.scroll_active = false
	info_text.mouse_filter = Control.MOUSE_FILTER_PASS  # 指でなぞったらスクロールへ渡す
	info_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.style_rich(info_text, UI.FS_BODY)
	info_text.add_theme_constant_override("line_separation", 6)
	info_text.meta_clicked.connect(func(m): if str(m) == "license": _show_info(_license_text()))
	info_scroll.add_child(info_text)
	var sep := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = Color(UI.GOLD, 0.35)
	line.thickness = 1
	sep.add_theme_stylebox_override("separator", line)
	v.add_child(sep)
	var close := UI.make_button("閉じる", func(): UI.buzz(); _hide_info(), "gold", UI.FS_BUTTON, 52.0)
	close.custom_minimum_size.x = 220
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(close)
	info.hide()

## スクロールバー用の細い角丸（幅 6）
func _thin(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(3)
	return sb

func _layout() -> void:
	var sz := get_viewport_rect().size
	var sm := UI.safe_margins(self)
	menu.reset_size()
	menu.size.x = sz.x
	menu.position.x = 0
	_menu_y = minf(sz.y * 0.64, sz.y - sm.bottom - 64.0 - menu.size.y)   # 下の読み込み状態に重ねない
	menu.position.y = _menu_y
	corner.reset_size()
	corner.position = Vector2(sz.x - sm.right - 30.0 - corner.size.x, sm.top + 28.0)
	status_row.reset_size()
	status_row.size.x = sz.x
	status_row.position = Vector2(0, sz.y - sm.bottom - 30.0 - status_row.size.y)
	var ch := clampf(_menu_y - sm.top - 60.0, 220.0, 340.0)   # カード：左上の空き（ロゴ・牌の左）
	card.size = Vector2(ch * 0.78, ch)
	card.position = Vector2(sm.left + 44.0, maxf(sm.top + 36.0, _menu_y - ch - 14.0))
	card.pivot_offset = card.size / 2.0
	var avail := Rect2(Vector2(sm.left, sm.top), sz - Vector2(sm.left + sm.right, sm.top + sm.bottom)).grow(-24)
	info_panel.size = Vector2(minf(820, avail.size.x), avail.size.y)
	info_panel.position = avail.position + (avail.size - info_panel.size) / 2.0
	info_panel.pivot_offset = info_panel.size / 2.0
	_apply_intro()

# ---------------------------------------------------------------- 動作

var _chara_tw: Tween

## カード：金の縁の暗い板に、キャラのアニメと名前の木札（打ち方の特徴は相手のときだけの話なので出さない）
func _build_card() -> void:
	card = Control.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(card)
	var bgp := Panel.new()
	var sb := UI.box(Color(0.03, 0.09, 0.06, 0.55), Color(UI.GOLD, 0.55), 18, 2, 10)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	bgp.add_theme_stylebox_override("panel", sb)
	bgp.set_anchors_preset(Control.PRESET_FULL_RECT)
	bgp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(bgp)
	chara_art = CharAnim.new()
	chara_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	chara_art.offset_left = 8
	chara_art.offset_right = -8
	chara_art.offset_top = 6
	chara_art.offset_bottom = -52
	card.add_child(chara_art)
	card_name = UI.label("", 22, UI.SUMI)
	card_name.add_theme_stylebox_override("normal", UI.wood(UI.PLAQUE, 10, 18, 2))
	card_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_name.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	card_name.grow_horizontal = Control.GROW_DIRECTION_BOTH
	card_name.offset_top = -52
	card_name.offset_bottom = -14
	card.add_child(card_name)
	_fill_card()

func _fill_card() -> void:
	var c: Dictionary = CharData.CHARS[int(sel.chara)]
	chara_art.setup(c)
	card_name.text = c.name

## 選び直したら、カードがくるっと裏返って次のキャラに（半分で中身を替える）
func _pop_chara() -> void:
	if _chara_tw:
		_chara_tw.kill()
	var tw := create_tween()
	_chara_tw = tw
	tw.tween_property(card, "scale", Vector2(0.0, 1.04), 0.09).set_ease(Tween.EASE_IN)
	tw.tween_callback(_fill_card)
	tw.tween_property(card, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func _save_sel(key: String) -> void:
	var cf := ConfigFile.new()
	cf.load(SETTINGS_PATH)
	cf.set_value("s", key, sel[key])
	cf.save(SETTINGS_PATH)

## 黒へ 0.25 秒で落としてから卓へ。幕が押下を止めるので二度押しされない
func _start(watch := false) -> void:
	if _leaving:
		return
	get_tree().set_meta("watch", watch)   # 卓が始めに読む（自分の席も AI が打つ）
	_leaving = true
	UI.buzz()
	fade.mouse_filter = Control.MOUSE_FILTER_STOP
	fade.color = Color(0, 0, 0, 0)
	var tw := create_tween()
	tw.tween_property(fade, "color:a", 1.0, 0.25)
	tw.tween_callback(func(): get_tree().change_scene_to_file(TABLE))

func _show_info(text: String) -> void:
	info_text.text = text
	info_scroll.scroll_vertical = 0
	info.show()
	info.modulate.a = 0.0
	info_panel.scale = Vector2(0.96, 0.96)
	var tw := create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(info, "modulate:a", 1.0, 0.16)
	tw.tween_property(info_panel, "scale", Vector2.ONE, 0.18)

func _hide_info() -> void:
	var tw := create_tween()
	tw.tween_property(info, "modulate:a", 0.0, 0.12)
	tw.tween_callback(info.hide)

func _how_text() -> String:
	return """[font_size=26][b]遊び方[/b][/font_size]

3人の麻雀AI「Mortal」と東風戦（東1局〜東4局）か半荘戦（東1局〜南4局）を打ちます。タイトルの「対局をはじめる」の下で選べます。あなたの手番では、もう1人の Mortal がおすすめの打牌を教えてくれます。

[b][color=#e3b23c]牌を切る[/color][/b]
スマホでは、牌を1回タップすると持ち上がり、もう1回タップで切れます。牌を上へはらって（スワイプして）も切れます（PC はクリック1回）。
切るとテンパイになる牌を選ぶと、手牌の上に待ちの牌と残り枚数が出ます。テンパイ中は今の待ちが手牌の左上に出ます。

[b][color=#e3b23c]点差を見る[/color][/b]
卓の中央の箱をタップすると、各家の点数が「あなたとの点差」に変わります（もう一度タップで戻る。PC はマウスを乗せている間も）。

[b][color=#e3b23c]おすすめの見方[/color][/b]
手牌の上の棒グラフが、Mortal の推奨度です。金色が一番のおすすめ。リーチできるときは、リーチボタンにリーチの推奨度も出ます。右上の「助言」を押すと、理由やリーチ判断表など詳しいアドバイスが開きます。

[b][color=#e3b23c]手出しとツモ切り[/color][/b]
相手が引いてきた牌（手牌から少し離れて置かれる1枚）をそのまま切るのが「ツモ切り」、手の中の牌を切るのが「手出し」です。ツモ切りは右に離して置いた牌がそのまま河へ飛びます。手出しは手の中から牌が出て、そのあと離して置いていたツモ牌が手の中へ入ります。河では、ツモ切りの牌は少し暗く表示されます（設定でオフにすると、動きだけを見て覚える練習になります）。手出しは手が変わった印なので、テンパイが近いかを読む手がかりになります。

[b][color=#e3b23c]左下のボタン[/color][/b]
・AIにおまかせ：あなたの席も先生のAIが打ちます。推奨度を見ながら眺めて勉強できます（タイトルの「AIの対局を見る」でも同じ）。もう一度押すと、その場から自分で打てます
・自動和了：和了れるときに自動でツモ・ロン
・鳴きあり／鳴きなし／鳴き：Mortal：鳴ける牌が出たときに聞くかどうか（Mortal は Mortal が鳴くと判断したときだけ聞く）
・ツモ切り：引いた牌をそのまま切り続ける

[b][color=#e3b23c]ルール[/color][/b]
東風戦・半荘戦（30,000点返し。予定の局が終わって誰も30,000点に届いていなければ南入・西入のサドンデス。オーラスで親がトップなら終了）／鳴き・カンあり（喰いタンあり）／赤ドラあり（各色の5に1枚。設定でなしにもできる）／持ち点25,000。誰かの点数がマイナスになったら終了。"""

## 相手の打ち筋（CharData の play。プレイ中は出さず、ここでだけ見られる）
func _chara_text() -> String:
	var t := "[font_size=26][b]キャラ紹介[/b][/font_size]
相手として卓に座ったときの打ち方です。自分で選んだキャラは見た目と声だけで、アドバイスは変わりません。
"
	for c in CharData.CHARS:
		t += "
[img=44]res://assets/chars/%s_icon.png[/img] [b]%s[/b]　[color=#e3b23c]%s[/color]
%s
" % [c.key, c.name, c.play[0], c.play[1]]
	t += "
[color=#c4b08f]相手のAIが Miai の席には、ここに書いた癖は付きません。トップ狙いのキャラは1位を重く、ラス回避のキャラはラスを避けて打ち、ほかは Miai そのままの打ち方です。[/color]
"
	return t

func _credit_text() -> String:
	return """[font_size=26][b]クレジット[/b][/font_size]

[b]麻雀AI[/b]
Mortal・libriichi（Equim-chan/Mortal、AGPL-3.0）。この端末の中で計算しています。
モデルの重み：Mortal-S42（Apache-2.0）
Miai Mahjong by nanomena（https://riichi.miai.moe/）。モデルの重み：Miai Model License 1.0
Mikiri by nanomena（MIT License）

[b]このアプリのソースコード[/b]
AGPL-3.0 で公開しています（絵・声・音楽などの素材は含みません）。
https://github.com/bamboo-b/mahjong-ai-training
ライセンス本文：https://www.gnu.org/licenses/agpl-3.0.html
絵・声・音楽はそれぞれの素材の規約に従います（このアプリから取り出しての再配布・商用利用はできません）。麻雀AIのモデルの重みは、上に書いたそれぞれのライセンスに従います。

[b]声[/b]
VOICEVOX:ずんだもん・VOICEVOX:春日部つむぎ・VOICEVOX:東北きりたん・VOICEVOX:四国めたん・VOICEVOX:東北ずん子・VOICEVOX:東北イタコ・VOICEVOX:WhiteCUL・VOICEVOX:あんこもん・VOICEVOX:冥鳴ひまり

[b]キャラクターのイラスト[/b]
ジム@Who inside さんのアニメーション素材を改変して使用
ZAN-SHIN:WhiteCUL

[b]音楽[/b]
Suno で作成

[b]フォント[/b]
Zen Kaku Gothic New（SIL Open Font License）
牌の字・見出し：Shippori Mincho B1（SIL Open Font License）

[b]ゲームエンジン[/b]
Godot Engine（MIT License）

個人制作の非公式ファン作品です。VOICEVOX・各キャラクターの公式・権利者とは関係ありません。

[url=license][color=#e3b23c][u]▶ ライセンス全文を見る[/u][/color][/url]"""

## ライセンス全文（クレジットのリンクから開く）。素材は res://assets/licenses と fonts の .txt（export の include_filter で同梱）
const LICENSES := [
	["Mortal・libriichi・このアプリのソースコード（AGPL-3.0）", "assets/licenses/AGPL-3.0.txt"],
	["Mortal-S42（NOTICE）", "assets/licenses/Mortal-S42-NOTICE.txt"],
	["Mortal-S42 の重み・Rust の部品（Apache License 2.0）", "assets/licenses/Apache-2.0.txt"],
	["Miai の重み（Miai Model License 1.0）", "assets/licenses/MIAI-MODEL-LICENSE.txt"],
	["Mikiri（MIT License）", "assets/licenses/Mikiri-MIT.txt"],
	["Rust の部品（libmortal_gd に組み込み）", "assets/licenses/rust-crates.txt"],
	["Zen Kaku Gothic New（SIL OFL 1.1）", "assets/fonts/OFL-ZenKakuGothicNew.txt"],
	["Shippori Mincho B1（SIL OFL 1.1）", "assets/fonts/OFL-ShipporiMinchoB1.txt"],
]

func _license_text() -> String:
	var t := "[font_size=26][b]ライセンス全文[/b][/font_size]
"
	for it in LICENSES:
		t += "
[b][color=#e3b23c]%s[/color][/b]
%s
" % [it[0], _esc(FileAccess.get_file_as_string("res://" + it[1]))]
	t += "
[b][color=#e3b23c]Godot Engine（MIT License）[/color][/b]
" + _esc(Engine.get_license_text()) + "
"
	for c in Engine.get_copyright_info():
		for part in c.parts:
			t += "
%s — %s — %s" % [_esc(c.name), _esc(", ".join(part.copyright)), part.license]
	var li := Engine.get_license_info()
	for k in li:
		t += "

[b]%s[/b]
%s" % [k, _esc(li[k])]
	return t

func _esc(s: String) -> String:
	return s.replace("[", "[lb]")
