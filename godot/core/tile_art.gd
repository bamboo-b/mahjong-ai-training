class_name TileArt
extends RefCounted
## 牌を描く。絵柄は assets/tiles/fNN.png（web/tiles.js の絵をブラウザで書き出したもの）、
## 牌の地（クリーム色の面・下の縁・影）はここで描く。w は牌の幅、高さは w*1.36。

const RATIO := 1.36
const FACE_COLOR := Color("f6f0e1")
const FACE_TOP := Color("fffdf6")
const EDGE := Color("cdbf9d")
const BACK := Color("c88a2e")
const BACK_TOP := Color("d99c3f")
const BACK_EDGE := Color("94641d")
const OUTLINE := Color(0.18, 0.14, 0.08, 0.55)

static var _faces: Array[Texture2D] = []

static func face(k: int) -> Texture2D:
	if _faces.is_empty():
		for i in 34:
			_faces.append(load("res://assets/tiles/f%02d.png" % i))
	return _faces[k]

static var _reds := {}

## 赤5の絵柄：絵柄のインクを赤に塗り替える（白い所・透けている所はそのまま）
static func face_red(k: int) -> Texture2D:
	if _reds.has(k):
		return _reds[k]
	var img := face(k).get_image()
	if img.is_compressed():
		img.decompress()
	img = img.duplicate()
	img.convert(Image.FORMAT_RGBA8)
	var red := Color("d42a1e")
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.0 and c.get_luminance() < 0.8:
				# インクの部分だけ赤に（白い所は残して模様を見せる。濃さは元の明るさで少し変える）
				var f := 0.8 + 0.3 * c.get_luminance()
				img.set_pixel(x, y, Color(red.r * f, red.g * f, red.b * f, c.a))
	var tex := ImageTexture.create_from_image(img)
	_reds[k] = tex
	return tex

static var _icons := {}

## 文中に置く小さな牌の絵（RichTextLabel.add_image 用）。地と絵柄を1枚の画像に焼いて使い回す。k=-1 で裏、k+100 で赤5
static func icon(k: int) -> Texture2D:
	if _icons.has(k):
		return _icons[k]
	var W := 110
	var H := 150
	var E := 10
	var img := Image.create_empty(W, H + E, false, Image.FORMAT_RGBA8)
	var r := 14
	for y in H + E:
		for x in W:
			# 角を丸める
			var dx := maxi(0, maxi(r - x, x - (W - 1 - r)))
			var dy := maxi(0, maxi(r - y, y - (H + E - 1 - r)))
			if dx * dx + dy * dy > r * r:
				continue
			var col: Color
			if k < 0:
				col = BACK if y < H else BACK_EDGE
			else:
				col = (FACE_TOP if y < H * 0.5 else FACE_COLOR) if y < H else EDGE
			img.set_pixel(x, y, col)
	if k >= 0:
		var f := (face_red(k - 100) if k >= 100 else face(k)).get_image()
		if f.is_compressed():
			f.decompress()
		f = f.duplicate()
		f.convert(Image.FORMAT_RGBA8)
		f.resize(W, H, Image.INTERPOLATE_LANCZOS)
		img.blend_rect(f, Rect2i(0, 0, W, H), Vector2i.ZERO)
	img.resize(W / 2, (H + E) / 2, Image.INTERPOLATE_LANCZOS)
	var tex := ImageTexture.create_from_image(img)
	_icons[k] = tex
	return tex

static func size_of(w: float) -> Vector2:
	return Vector2(w, w * RATIO)

## 牌を1枚描く（ci の今の変換の中で、pos を左上にして）。
## opts: back=true で裏、dim=0〜1 で暗く（同じ牌のハイライト）、gold=true で金の縁、grey=true でツモ切り表示、red=true で赤5
static func draw(ci: CanvasItem, pos: Vector2, w: float, k: int, opts := {}) -> void:
	var h := w * RATIO
	var r := w * 0.14
	var edge := w * 0.08
	var back: bool = opts.get("back", false)
	# 影
	_rrect(ci, Rect2(pos + Vector2(0, edge * 1.4), Vector2(w, h)), r, Color(0, 0, 0, 0.28))
	# 下の縁（牌の厚み）
	_rrect(ci, Rect2(pos + Vector2(0, edge), Vector2(w, h)), r, BACK_EDGE if back else EDGE)
	# 面：上を少し明るく
	_rrect(ci, Rect2(pos, Vector2(w, h)), r, BACK if back else FACE_COLOR)
	_rrect(ci, Rect2(pos, Vector2(w, h * 0.5)), r, (BACK_TOP if back else FACE_TOP) * Color(1, 1, 1, 0.7))
	if back:
		# 裏面の内側に細い線（のっぺりしないように）
		var ins := w * 0.13
		_rrect_outline(ci, Rect2(pos + Vector2(ins, ins), Vector2(w - ins * 2, h - ins * 2)), r * 0.6, Color(1, 0.93, 0.75, 0.32), maxf(1.0, w * 0.045))
	if not back:
		ci.draw_texture_rect(face_red(k) if opts.get("red", false) else face(k), Rect2(pos, Vector2(w, h)), false)
	# 輪郭（隣の牌と面がつながって見えないように）
	_rrect_outline(ci, Rect2(pos, Vector2(w, h + edge)), r, OUTLINE, maxf(1.0, w * 0.025))
	var dim: float = opts.get("dim", 0.0)
	if opts.get("grey", false):
		dim = maxf(dim, 0.3)
	if dim > 0.0:
		_rrect(ci, Rect2(pos, Vector2(w, h + edge)), r, Color(0.05, 0.08, 0.06, dim))
	if opts.get("gold", false):
		_rrect_outline(ci, Rect2(pos - Vector2(2, 2), Vector2(w + 4, h + edge + 4)), r + 2, Color("e07a52"), 3.0)
	var shine: float = opts.get("shine", -1.0)
	if shine >= 0.0 and not back:
		_shine(ci, pos, w, h, shine)

## ドラのきらめき：t=0〜1 で光の帯が左上から右下へ
static func _shine(ci: CanvasItem, pos: Vector2, w: float, h: float, t: float) -> void:
	var x := lerpf(-w * 0.6, w * 1.2, t)
	var band := w * 0.28
	var pts := PackedVector2Array()
	var a := clampf(x, 0, w); var b := clampf(x + band, 0, w)
	var c := clampf(x + band - w * 0.5, 0, w); var d := clampf(x - w * 0.5, 0, w)
	if b <= 0.0 or d >= w:
		return
	pts.append(pos + Vector2(a, 0)); pts.append(pos + Vector2(b, 0))
	pts.append(pos + Vector2(c, h)); pts.append(pos + Vector2(d, h))
	var col := Color(1, 1, 0.92, 0.55)
	ci.draw_colored_polygon(pts, col)

static var _sb := {}

## 角丸の四角（StyleBoxFlat は色と角の大きさごとに使い回す。毎フレーム作ると重い）
static func _rrect(ci: CanvasItem, rect: Rect2, r: float, col: Color) -> void:
	var key := Vector3i(col.to_rgba32(), int(r), 0)
	var sb: StyleBoxFlat = _sb.get(key)
	if sb == null:
		sb = StyleBoxFlat.new()
		sb.bg_color = col
		sb.set_corner_radius_all(int(r))
		sb.anti_aliasing = true
		_sb[key] = sb
	sb.draw(ci.get_canvas_item(), rect)

static func _rrect_outline(ci: CanvasItem, rect: Rect2, r: float, col: Color, width: float) -> void:
	var key := Vector3i(col.to_rgba32(), int(r), int(width))
	var sb: StyleBoxFlat = _sb.get(key)
	if sb == null:
		sb = StyleBoxFlat.new()
		sb.draw_center = false
		sb.border_color = col
		sb.set_border_width_all(int(width))
		sb.set_corner_radius_all(int(r))
		sb.anti_aliasing = true
		_sb[key] = sb
	sb.draw(ci.get_canvas_item(), rect)
