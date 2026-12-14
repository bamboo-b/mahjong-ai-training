class_name UI
## 画面の見た目をそろえるための色・字・枠・ボタン。タイトル・卓・設定・結果・アドバイザー欄はここを使う。
## 方針：雀荘の木と牌。緑のラシャの卓に、濃いクルミ材の板（窓）と明るい木札（ボタン）。
## 文字は生成り色（暗い地）と墨色（木札の上）、差し色は朱。金・黄色の文字は使わない（「紺に金」は AI っぽい、とユーザー談）。
## 定数の名前（GOLD など）は昔のままで、中身は朱に替えてある。
## 大きさはスマホ横持ち（高さ 720 の論理座標で 1px ≒ 0.1mm）を基準に、文字は 16 以上、押すところは高さ 52 以上。

# ---- 色 ----
const BG_DEEP := Color("1b110a")      ## いちばん暗い地（帯・パネルの奥）
const PANEL := Color(0.165, 0.102, 0.055, 0.97)   ## 板の色（画像が使えないところ）
const PANEL_HI := Color("3d2817")     ## パネルの上の段・押せるところの地
const LINE := Color("7a5534")         ## 細い枠（明るい木）
const INK := Color("f2e8d2")          ## 本文（生成り）
const SUB := Color("c4b08f")          ## 補足
const GOLD := Color("e07a52")         ## 差し色・選択中（朱）
const GOLD_HI := Color("f39a72")
const GOLD_DK := Color("8c3a22")
const SUMI := Color("2a1c10")         ## 木札の上の字（墨）
const RED := Color("a92e1d")          ## 一番大事な操作（朱漆）
const RED_HI := Color("c13b27")
const RED_DK := Color("5e160c")
const GREEN_OK := Color("8fe0a8")
const DANGER := Color("ff7b6b")
const SHADOW := Color(0, 0, 0, 0.45)

# ---- 字 ----
const FONT_BOLD := preload("res://assets/fonts/ZenKakuGothicNew-Bold.ttf")
const FONT_MED := preload("res://assets/fonts/ZenKakuGothicNew-Medium.ttf")
const FONT_TITLE := preload("res://assets/fonts/ShipporiMinchoB1-ExtraBold.ttf")   ## 見出し・大きな文字（明朝）
const WOOD := preload("res://assets/ui/panel_wood.png")   ## 窓の板（tools/render_ui_textures.gd）
const PLAQUE := preload("res://assets/ui/plaque.png")     ## ボタンの木札
const FS_SMALL := 16   ## これより小さい字は使わない
const FS_BODY := 18
const FS_BUTTON := 20
const FS_TITLE := 26

## 角丸の箱。shadow を付けると下に柔らかい影が落ちる
static func box(bg: Color, border := Color(0, 0, 0, 0), radius := 12, bw := 0, shadow := 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.anti_aliasing = true
	if shadow > 0:
		sb.shadow_color = SHADOW
		sb.shadow_size = shadow
		sb.shadow_offset = Vector2(0, shadow * 0.4)
	return sb

## 浮いたパネル（設定・結果・トースト）：クルミ材の板。accent を渡すとその色の縁の板（席の札など）
static func panel(accent := Color(0, 0, 0, 0)) -> StyleBox:
	if accent.a > 0.0:
		var f := box(PANEL, accent, 6, 2, 12)
		f.content_margin_left = 24
		f.content_margin_right = 24
		f.content_margin_top = 18
		f.content_margin_bottom = 18
		return f
	return wood(WOOD, 14, 24, 18)

## 木の画像の板（9分割：縁 m ピクセルはそのまま、中は敷き詰め）
static func wood(tex: Texture2D, m: int, pad_x: int, pad_y: int) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.texture_margin_left = m
	sb.texture_margin_right = m
	sb.texture_margin_top = m
	sb.texture_margin_bottom = m
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb

## ボタンの見た目。kind: "primary"（朱漆）/ "gold"（柿渋：リーチ）/ "call"（青竹：鳴き）/ ""（ふつう：明るい木札に墨の字）
## 漆のボタンは下側を厚くして押せる板に見せ、押すと沈む（字も少し下がる）
static func button_styles(kind := "") -> Dictionary:
	var out := {}
	for st in ["normal", "hover", "pressed", "disabled"]:
		var sb: StyleBox
		if kind == "":
			var t := wood(PLAQUE, 8, 16, 8)
			t.modulate_color = {"normal": Color(1, 1, 1), "hover": Color(1.08, 1.06, 1.02), "pressed": Color(0.85, 0.82, 0.78), "disabled": Color(0.55, 0.52, 0.5)}[st]
			t.content_margin_top = 8 + (3 if st == "pressed" else 0)
			out[st] = t
			continue
		if kind == "primary" or kind == "gold" or kind == "call":
			var face: Color = {"primary": RED, "gold": Color("b5532a"), "call": Color("2f6b52")}[kind]
			var edge: Color = {"primary": RED_DK, "gold": Color("5e2610"), "call": Color("143528")}[kind]
			var c := face
			if st == "hover": c = face.lightened(0.08)
			if st == "pressed": c = face.darkened(0.1)
			if st == "disabled": c = face.darkened(0.4)
			var fb := box(c, edge, 6, 0)
			fb.border_width_bottom = 2 if st == "pressed" else 6
			sb = fb
		sb.content_margin_top = 8 + (4 if st == "pressed" else 0)
		sb.content_margin_bottom = 8
		if st != "pressed":
			(sb as StyleBoxFlat).shadow_color = Color(0, 0, 0, 0.35)
			(sb as StyleBoxFlat).shadow_size = 4
			(sb as StyleBoxFlat).shadow_offset = Vector2(0, 3)
		out[st] = sb
	return out

## ボタンに見た目を付ける（字の色・大きさ・押せる大きさも）
static func style_button(b: Button, kind := "", fs := FS_BUTTON, min_h := 52.0) -> Button:
	var st := button_styles(kind)
	for k in st:
		b.add_theme_stylebox_override(k, st[k])
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_font_size_override("font_size", fs)
	b.add_theme_font_override("font", FONT_BOLD)
	var fc := SUMI if kind == "" else INK
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, fc)
	b.add_theme_color_override("font_disabled_color", fc.darkened(0.4))
	b.custom_minimum_size.y = maxf(b.custom_minimum_size.y, min_h)
	return b

static func make_button(text: String, f: Callable, kind := "", fs := FS_BUTTON, min_h := 52.0) -> Button:
	var b := Button.new()
	b.text = text
	style_button(b, kind, fs, min_h)
	b.pressed.connect(f)
	return b

## RichTextLabel の字：本文は Medium、[b] は Bold（同じ Bold を太らせてにじむのを防ぐ）
static func style_rich(rt: RichTextLabel, fs := FS_BODY) -> RichTextLabel:
	rt.add_theme_font_override("normal_font", FONT_MED)
	rt.add_theme_font_override("bold_font", FONT_BOLD)
	rt.add_theme_font_size_override("normal_font_size", fs)
	rt.add_theme_font_size_override("bold_font_size", fs)
	rt.add_theme_color_override("default_color", INK)
	return rt

static func label(text: String, fs := FS_BODY, col := INK, bold := true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", FONT_BOLD if bold else FONT_MED)
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", col)
	return l

## スマホの切り欠き・角丸を避ける余白（論理座標）。PC では 0
static func safe_margins(ctrl: Control) -> Dictionary:
	var out := {"left": 0.0, "right": 0.0, "top": 0.0, "bottom": 0.0}
	if not OS.has_feature("mobile"):
		return out
	var win := Vector2(DisplayServer.window_get_size())
	var safe := Rect2(DisplayServer.get_display_safe_area())
	if win.x <= 0 or win.y <= 0:
		return out
	var vs := ctrl.get_viewport_rect().size
	var sx := vs.x / win.x
	var sy := vs.y / win.y
	out.left = maxf(0.0, safe.position.x) * sx
	out.top = maxf(0.0, safe.position.y) * sy
	out.right = maxf(0.0, win.x - safe.end.x) * sx
	out.bottom = maxf(0.0, win.y - safe.end.y) * sy
	return out

## 手応え：短く震わせる（スマホだけ）
static func buzz(ms := 25) -> void:
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(ms)
