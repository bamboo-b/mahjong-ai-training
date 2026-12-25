class_name Board
extends Control
## 卓を全部ここで描く（場・河・相手の手・副露・ドラ・自分の手牌）。
## 席は「自分から見た位置」rel で扱う：0 自分(下) / 1 下家(右) / 2 対面(上) / 3 上家(左)。
## 各席の物は、その席を下に見た「ローカル座標」で描いて、卓の中心を軸に回す。
## こうすると対面・下家の並びは自動で画面上逆順になる（Web 版で起きた鳴きの向きのバグが起きない）。

signal tile_pressed(k: int, index: int)

const ROT := [0.0, -PI / 2, PI, PI / 2]
const WIND := ["東", "南", "西", "北"]

var game = null          ## MjGame（または同じ形の Dictionary）
var me := 0              ## 人間の席
var show_all := false    ## 局の終わりに相手の手を開く
var safe := {"left": 0.0, "right": 0.0, "top": 0.0, "bottom": 0.0}  ## 切り欠き・角丸を避ける余白
var reserve_top_right := 0.0  ## 右上のボタンが使う幅（名札を重ねない）
var show_ura := false    ## リーチで和了ったとき、ドラ表示の下に裏ドラ表示を開く
var ron_glow := false    ## ロンで和了ったとき、河のロン牌（最後に切られた牌）を光らせて大きく見せる
var drawn_at := {}       ## 席 → {pos, w}：ツモ牌の左上（その席の向きのローカル座標）と幅。ツモ和了の演出で使う
var top_right_x := INF   ## 右上のボタン列の左端（卓の座標）。上の相手の手がその下に入らないようにする（table.gd が入れる）
var reveal := [false, false, false, false]  ## 流局：テンパイの人の手だけ表にする
var deal_t0 := -100.0    ## 配牌の演出を始めた時刻（_t）。4枚ずつ配って、最後に自分の手を表に返す
const DEAL_STEP := 0.07  ## 1回配る（4枚・最後は1枚）間隔
var _busy_until := 0.0   ## この時刻までは毎フレーム描き直す（ドラのめくり・鳴きの動きなど）
var _meld_n := [0, 0, 0, 0]
var _meld_anim := {}     ## {p, i: 副露の番号, t0, from: 河の牌の中心（卓の座標）, rot: 河の牌の向き}
const MELD_ANIM := 0.32
var _dora_n := 0
var _dora_t0 := {}       ## ドラ表示の番号 → めくりはじめた時刻
var _ura_t0 := -100.0
var _ura_was := false
var hide_drawn := -1     ## この席のツモ牌は描かない（和了の演出で手が持ち上げている間）
var last_disc_at := Vector2(-1, -1)  ## 河の最後に切られた牌の中心（卓の座標。和了の演出でロン牌を前に出す）
var can_discard := false ## いま打牌できるか
var discardable: Callable = Callable()  ## func(k) -> bool（喰い替えなど）。未指定なら全部切れる
var tg_mode := false     ## 相手のツモ切りを灰色で見せる
var open_hands := false  ## 相手の手を表で見せる（練習用）
var hand_left := 12.0    ## 自分の手牌の左の余白（左下の切り替えボタンのぶん）
var show_hands := true   ## 打牌のとき、その席のキャラの手が卓へ伸びる（assets/chars/{key}_hand.png）
var _disc_hand = null    ## いま描く打牌の手 {r, pos: 牌の中心（その席のローカル座標）, back: 引く割合, a: 濃さ}
const HAND_PINCH := Vector2(0.27, 0.17)  ## 手の絵の中で、牌をつまむ指先の位置（幅・高さに対する割合）
const HAND_BACK := 0.2   ## 牌を置いたあと手を引く時間

# 寸法（1280x720 基準。画面が広いと expand で横に伸びる）
var hand_w := 64.0
var pond_w := 33.0
var opp_w := 28.0
var meld_w := 44.0
var box := 106.0          ## 中央の箱の半分の大きさ（河6枚ぶんの幅の半分より少し大きく）

var rec_k := -1          ## Mortal の推奨牌（手牌に金の縁）
var rec_giri := false    ## 推奨がツモ切りなら、同じ牌でもツモ牌のほうに縁を付ける
var rec_red := false     ## 推奨が赤5なら、赤のほうに縁を付ける
var _hand_reds: Array[bool] = []
var rec_pcts := {}       ## 牌 k → Mortal の推奨度（%）。手牌の上に棒グラフで出す
var rec_pcts2 := {}      ## 先生「両方」のとき、Miai の推奨度（2本目の棒。色は固定：Mortal 橙・Miai 青）
const BAR_H := 34.0      ## 棒の最大の高さ
const MORTAL_COL := Color("e07a52")
const MIAI_COL := Color("4f8fe6")
const HAND_GAP := 0.05   ## 手牌どうしのすき間（牌の幅に対する割合）
var _anim_key := ""      ## 打牌の動き：いま動かしている河の牌（"席:番号"）
var _anim_t0 := -10.0
const ANIM := 0.28
const ANIM_OPP := 0.42   ## 相手の打牌は少しゆっくり（手出し・ツモ切りを目で追えるように）
const INS_T0 := 0.36     ## 手出しのあと、ツモ牌を手の中へ入れはじめる時刻
const PICK := 0.14       ## 相手の打牌：先に手が伸びて、切る牌（手出しなら列の途中、ツモ切りなら右端）の上で止まってつまむ時間
const INS := 0.34        ## ツモ牌を手へ入れる動きの長さ
var _had_drawn := [false, false, false, false]  ## 各席が直前にツモ牌を持っていたか
var _ins := {}           ## 席 → {t0, hole, ins, drawn}：相手の手出しのあとの手の動き
var _callouts: Array = []  ## [{p, word, t}]：鳴き・リーチの文字の演出
var hover_k := -1        ## マウスを乗せている手牌の牌（同じ牌を場で暗くする）
var hover_i := -1
var _tap_cut := false  ## 押した牌を、動かさずに離したら切るか
var sel_i := -1          ## タッチ：1回目で選んで持ち上げ、2回目で切る
var touch := false
var waits_hold := false   ## 「待ち」ボタンを押しているあいだだけ、今の待ちを出す（切る牌を選んだときの待ちはいつでも出す）
var waits_ready := false  ## 今の手がテンパイで、押せば待ちが出せる（ボタンを出すかどうか）
var waits_bottom := -1.0 ## 待ちの表示の下端の上限（ボタンの段の上端。-1 で制限なし）
var show_diff := false   ## 中央の点数を「自分との点差」で見せる（中央の箱をタップで切り替え。PC はマウスを乗せている間も）
var _hover_center := false
var _drag_i := -1        ## スワイプ：押した手牌の番号
var _drag_from := Vector2.ZERO
var _drag_off := Vector2.ZERO
var _dragging := false
const SWIPE := 50.0      ## この距離より上へはらって離すと切る
var _hand_rects: Array[Rect2] = []
var _hand_ks: Array[int] = []
var _t := 0.0
var font: Font

func _ready() -> void:
	font = get_theme_default_font()
	touch = OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
	mouse_filter = Control.MOUSE_FILTER_STOP

var dirty := true
var _last_draw := 0.0

## 描き直しは必要なときだけ（状態が変わった・演出中・ドラが光っている間）。スマホの電池と発熱のため
func _process(delta: float) -> void:
	_t += delta
	if game != null and game.lastDiscard != null:
		var key := "%d:%d" % [game.lastDiscard.p, game.lastDiscard.idx]
		if key != _anim_key:
			_anim_key = key
			_anim_t0 = _t
			_start_hand_anim(game.lastDiscard.p, game.lastDiscard.idx)
	if game != null:
		for p in 4:
			_had_drawn[p] = game.players[p].drawn != null
	if game != null:
		for p in 4:
			var n: int = game.players[p].melds.size()
			if n > _meld_n[p]:
				var m = game.players[p].melds[n - 1]
				if m.type in ["chi", "pon", "daiminkan"] and last_disc_at.x >= 0.0:
					_meld_anim = {"p": p, "i": n - 1, "t0": _t, "from": last_disc_at, "rot": ROT[rel(int(m.from))]}
					_busy_until = maxf(_busy_until, _t + MELD_ANIM + 0.05)
			_meld_n[p] = n
		var dn: int = game.doraInds.size()
		if dn < _dora_n:
			_dora_t0 = {}
		for i in range(_dora_n, dn):
			_dora_t0[i] = _t + 0.25
			_busy_until = maxf(_busy_until, _t + 0.8)
		_dora_n = dn
		if show_ura and not _ura_was:
			_ura_t0 = _t + 0.2
			_busy_until = maxf(_busy_until, _t + 1.6)
		_ura_was = show_ura
	var animating := _t - _anim_t0 < PICK + INS_T0 + INS + 0.05 or _t < _busy_until
	if dirty or animating or ron_glow or not _callouts.is_empty() or _shine_phase() >= 0.0 or _t - _last_draw > 0.1:
		dirty = false
		_last_draw = _t
		queue_redraw()

func rel(p: int) -> int:
	return (p - me + 4) % 4

func seat_of(r: int) -> int:
	return (r + me) % 4

# ---------- 描画 ----------
func _draw() -> void:
	var sz := size
	_draw_felt(sz)
	if game == null:
		return
	_disc_hand = null
	var c := sz / 2.0
	c.y -= 40.0  # 自分の手牌の分だけ卓の中心を上へ
	for r in 4:
		_draw_seat_area(r, c, sz)
	_draw_center(c)
	_draw_plates(c, sz)
	_draw_dora()
	_draw_my_hand(sz)
	_draw_hands()
	_draw_callouts()

var _felt: ImageTexture = null
var _felt_size := Vector2.ZERO

## 卓の布：中心が明るく端が沈む光と、細かい織り目。画面の大きさが変わったときに一度だけ作る
func _draw_felt(sz: Vector2) -> void:
	var vs := get_viewport_rect().size
	if _felt == null or _felt_size != vs:
		_felt_size = vs
		_felt = make_felt(vs)
	draw_texture_rect(_felt, Rect2(Vector2.ZERO, sz), false)
	# 卓の縁：内側に細い線（敷物の縫い目のつもり）
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Color(1, 1, 1, 0.05)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(28)
	sb.draw(get_canvas_item(), Rect2(Vector2(10, 10), sz - Vector2(20, 20)))

static func make_felt(sz: Vector2) -> ImageTexture:
	var W := 480
	var H := maxi(120, int(W * sz.y / maxf(1.0, sz.x)))
	var img := Image.create_empty(W, H, false, Image.FORMAT_RGB8)
	var inner := Color("2a6a50")   # ラシャの緑（木の色に替えない）
	var outer := Color("10301f")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in H:
		for x in W:
			var dx := (x - W * 0.5) / (W * 0.5)
			var dy := (y - H * 0.44) / (H * 0.5)
			var d := sqrt(dx * dx * 0.8 + dy * dy * 1.1)
			var col := inner.lerp(outer, clampf(pow(d, 1.6) * 0.75, 0.0, 1.0))
			# 織り目：斜めの細い筋と粒
			var weave := 0.008 * sin((x + y) * 1.7) + 0.006 * sin((x - y) * 1.3)
			var n := rng.randf_range(-0.014, 0.014) + weave
			img.set_pixel(x, y, Color(col.r + n, col.g + n * 1.2, col.b + n))
	var tex := ImageTexture.create_from_image(img)
	return tex

func _same(k: int) -> float:
	return 0.55 if hover_k >= 0 and k == hover_k else 0.0

func _is_dora(k: int) -> bool:
	for d in game.doraInds:
		if dora_of(d) == k:
			return true
	return false

static func dora_of(ind: int) -> int:
	if ind < 27:
		return ind - ind % 9 + (ind % 9 + 1) % 9
	if ind < 31:
		return 27 + (ind - 27 + 1) % 4
	return 31 + (ind - 31 + 1) % 3

func _shine_phase() -> float:
	var ph := fmod(_t, 3.6) / 3.6
	return (ph - 0.62) / 0.26 if ph > 0.62 and ph < 0.88 else -1.0

func _opts(k: int, extra := {}) -> Dictionary:
	var o := {"dim": _same(k)}
	if _is_dora(k) or extra.get("red", false):   # 赤5もドラなので光らせる
		o["shine"] = _shine_phase()
	o.merge(extra, true)
	return o

## 席 r の河・手・副露（ローカル座標）
func _draw_seat_area(r: int, c: Vector2, sz: Vector2) -> void:
	var P = game.players[seat_of(r)]
	draw_set_transform(c, ROT[r], Vector2.ONE)
	_draw_pond(P, r)
	if r != 0:
		# 左右の相手の手は河の少し外側に置く（横長の画面で端まで離れないように）
		var d: float = c.y - 8.0 if r == 2 else minf(sz.x / 2.0 - 8.0, box + 3.0 * pond_w * TileArt.RATIO + 130.0)
		_draw_opp_hand(P, d, r)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_pond(P, r: int) -> void:
	var w := pond_w
	var h := w * TileArt.RATIO
	var y0 := box + 6.0
	var x0 := -3.0 * w
	var col := 0.0
	var row := 0
	var side_next := false
	var last = game.lastDiscard if "lastDiscard" in game else null
	for i in P.discards.size():
		var d = P.discards[i]
		var sideways: bool = d.get("riichi", false) or side_next
		side_next = false
		if d.get("called", false):
			if sideways:
				side_next = true  # 鳴かれたリーチ宣言牌：次の牌を横に
			continue
		if col >= 6 and row < 2:
			col = 0; row += 1
		var x := x0 + col * w
		var y := y0 + row * (h + 1.0)
		var is_last: bool = last != null and last.p == seat_of(r) and last.idx == i
		var o := _opts(d.k, {"gold": is_last, "grey": tg_mode and r != 0 and d.get("tsumogiri", false), "red": d.get("red", false)})
		if sideways:
			# 横向き：牌の中心を軸に 90 度
			var cx := x + h / 2.0
			var cy := y + h - w / 2.0
			draw_set_transform(_local_to_global(r, Vector2(cx, cy)), ROT[r] + PI / 2, Vector2.ONE)
			TileArt.draw(self, Vector2(-w / 2.0, -h / 2.0), w, d.k, o)
			draw_set_transform(_center(), ROT[r], Vector2.ONE)
			col += h / w
		else:
			var pos := Vector2(x, y)
			var pick := PICK if r != 0 else 0.0
			var age := _t - _anim_t0 - pick   # 相手は pick 秒つまんでから飛ぶ（age が負のあいだ）
			var dur := ANIM if r == 0 else ANIM_OPP
			if is_last and age < 0.0:
				# つまむ前：牌は手牌の元の場所で少し浮いて待ち、そこへ手が伸びてくる（手出し・ツモ切りが見える）
				var k := (age + pick) / pick
				pos = Vector2(_from_x(r, P, i, d.get("tsumogiri", false)), _hand_dist(r) - h - h * 0.2 * k)
				TileArt.draw(self, pos, w, d.k, o)
			elif is_last and age < dur:
				# 手元から河へすべらせる（少し大きい状態から縮む）
				var e := 1.0 - pow(1.0 - age / dur, 3.0)
				var from := Vector2(_from_x(r, P, i, d.get("tsumogiri", false)), _hand_dist(r) - h)
				pos = from.lerp(pos, e)
				var s := lerpf(1.35, 1.0, e)
				draw_set_transform(_local_to_global(r, pos + Vector2(w, h) / 2.0), ROT[r], Vector2(s, s))
				TileArt.draw(self, -Vector2(w, h) / 2.0, w, d.k, o)
				draw_set_transform(_center(), ROT[r], Vector2.ONE)
			elif is_last and ron_glow:
				# ロン牌：脈打つ朱の光の輪をまとって、少し大きく
				var pulse := 0.5 + 0.5 * sin(_t * 6.0)
				var cpos := pos + Vector2(w, h) / 2.0
				for gi in 4:
					var gr := Rect2(cpos - Vector2(w, h) * 0.65 - Vector2.ONE * (gi * 3.0 + pulse * 3.0), Vector2(w, h) * 1.3 + Vector2.ONE * (gi * 6.0 + pulse * 6.0))
					draw_rect(gr, Color(1.0, 0.45, 0.2, 0.28 - gi * 0.06), false, 3.0)
				draw_set_transform(_local_to_global(r, cpos), ROT[r], Vector2(1.3, 1.3))
				TileArt.draw(self, -Vector2(w, h) / 2.0, w, d.k, o)
				draw_set_transform(_center(), ROT[r], Vector2.ONE)
			else:
				TileArt.draw(self, pos, w, d.k, o)
			if is_last:
				last_disc_at = _local_to_global(r, pos + Vector2(w, h) / 2.0)
			if is_last and age < dur + HAND_BACK:
				var reach := clampf(-age / pick, 0.0, 1.0) if pick > 0.0 else 0.0   # 手が外から伸びてくる残り
				_disc_hand = {"r": r, "pos": pos + Vector2(w, h) / 2.0 + Vector2(0, reach * w * 4.0), "back": clampf((age - dur) / HAND_BACK, 0.0, 1.0),
					"a": 1.0 if pick > 0.0 else minf(1.0, age / 0.06), "w": w}
			col += 1
	# col が小数になる（横向きの牌のぶん）ので、上の比較は「幅が 6 枚ぶんを超えたか」になる

## 打牌の動きの出発点の x（ローカル座標）。ツモ切りは右端のツモ牌の位置から、手出しは手の中から出てくる。
## これで相手の手出し・ツモ切りが見分けられる
func _from_x(r: int, P, idx: int, tsumogiri: bool) -> float:
	if r != 0 and _ins.has(seat_of(r)):
		var L := _opp_pre_layout(P, seat_of(r))
		if tsumogiri:
			return L.drawn_x
		return L.x0 + _ins[seat_of(r)].hole * opp_w
	var left: float
	var right: float
	if r == 0 and _hand_rects.size():
		left = _hand_rects[0].position.x - _center().x
		right = _hand_rects[_hand_rects.size() - 1].end.x - _center().x
	else:
		var half: float = (P.hand.size() + 1) * opp_w / 2.0
		left = -half
		right = half + opp_w * 0.3
	var w := (right - left) / float(P.hand.size() + 1)
	if tsumogiri:
		return right - w
	var frac := float((idx * 7 + 3) % 11) / 11.0
	return lerpf(left, right - 2.5 * w, frac)

## 中心からその席の手牌までの距離（打牌の動きの出発点）
func _hand_dist(r: int) -> float:
	var c := _center()
	if r == 0:
		return size.y - c.y - 20.0
	if r == 2:
		return c.y - 8.0
	return minf(size.x / 2.0 - 8.0, box + 3.0 * pond_w * TileArt.RATIO + 130.0)

func _center() -> Vector2:
	var c := size / 2.0
	c.y -= 40.0
	return c

func _local_to_global(r: int, p: Vector2) -> Vector2:
	return _center() + p.rotated(ROT[r])

## 相手の手（裏向き。show_all のときは表）と副露。d は中心から手牌の外側までの距離
func _draw_opp_hand(P, d: float, r: int) -> void:
	var w := opp_w
	var h := w * TileArt.RATIO
	var p := seat_of(r)
	if _ins.has(p) and not _ins[p].tg and not (show_all or open_hands) and P.drawn == null and _t - _ins[p].t0 < INS_T0 + INS:
		_draw_opp_hand_moving(P, d, r, p)
		return
	var tiles: Array = P.hand.duplicate()
	var n := tiles.size()
	var dl := dealt(p)
	if dl >= 0:
		n = mini(n, dl)
	var melds_w := _melds_width(P, w)
	var total := n * w + (w * 0.3 + w if P.drawn != null else 0.0) + (melds_w + w * 0.6 if melds_w > 0 else 0.0)
	var x := -total / 2.0
	x += _top_shift(r, total)
	var y := d - h - w * 0.1
	var flags := MjGame.handRedFlags(P)
	for i in n:
		TileArt.draw(self, Vector2(x, y), w, tiles[i], {"back": not (show_all or open_hands or reveal[p]), "red": flags[i]})
		x += w
	if P.drawn != null:
		x += w * 0.3
		drawn_at[p] = {"pos": Vector2(x, y), "w": w}
		if hide_drawn != p:
			TileArt.draw(self, Vector2(x, y), w, P.drawn, {"back": not (show_all or open_hands), "red": P.get("drawnRed", false)})
		x += w
	if melds_w > 0:
		x = maxf(x + w * 0.6, _meld_end(r) - melds_w)
		_draw_melds(P, Vector2(x, y + h), w, seat_of(r), r)

## 上の相手は 180° 回っているので、画面の右端は中心 + total/2。右上のボタン列にかかる分だけ左（ローカルでは +x）へ寄せる
func _top_shift(r: int, total: float) -> float:
	return maxf(0.0, size.x / 2.0 + total / 2.0 - (top_right_x - 8.0)) if r == 2 else 0.0

## 相手が牌を切ったとき：手出しなら、抜けた場所（hole）と、ツモ牌を入れる場所（ins）を決めておく
func _start_hand_anim(p: int, idx: int) -> void:
	if rel(p) == 0:
		return
	var P = game.players[p]
	var d = P.discards[idx]
	var had: bool = _had_drawn[p]
	if d.get("tsumogiri", false):
		_ins[p] = {"t0": _t + PICK, "hole": -1, "ins": -1, "drawn": true, "tg": true}
		return
	var slots: int = P.hand.size() + (0 if had else 1)  # 切る前の手の枚数（ツモ牌は別）
	_ins[p] = {"t0": _t + PICK, "hole": randi() % slots, "ins": randi() % P.hand.size(), "drawn": had, "tg": false}

## 切る前の相手の手の並び（左端の x と、ツモ牌の x）
func _opp_pre_layout(P, p: int) -> Dictionary:
	var w := opp_w
	var a = _ins[p]
	var slots: int = P.hand.size() + (0 if a.drawn or a.tg else 1)
	if a.tg:
		slots = P.hand.size()
	var melds_w := _melds_width(P, w)
	var total := slots * w + (w * 1.3 if a.drawn else 0.0) + (melds_w + w * 0.6 if melds_w > 0 else 0.0)
	var x0 := -total / 2.0 + _top_shift(rel(p), total)
	return {"x0": x0, "slots": slots, "drawn_x": x0 + slots * w + w * 0.3, "end": x0 + slots * w + (w * 1.3 if a.drawn else 0.0)}

## 相手の手出しのあと：抜けた穴が残ったまま牌が河へ飛び、少し置いてツモ牌が手の中へ入り、穴が詰まる
func _draw_opp_hand_moving(P, d: float, r: int, p: int) -> void:
	var w := opp_w
	var h := w * TileArt.RATIO
	var a = _ins[p]
	var y := d - h - w * 0.1
	var age: float = _t - a.t0
	var e := clampf((age - INS_T0) / INS, 0.0, 1.0)
	e = e * e * (3.0 - 2.0 * e)
	var L := _opp_pre_layout(P, p)
	var n: int = P.hand.size()
	var melds_w := _melds_width(P, w)
	var total_f := n * w + (melds_w + w * 0.6 if melds_w > 0 else 0.0)
	var fx0 := -total_f / 2.0
	var back := {"back": true}
	# 切る前の位置（穴を飛ばす）→ 切ったあとの位置（ツモ牌の入る場所を空ける）
	var froms: Array[float] = []
	for i in L.slots:
		if i != a.hole:
			froms.append(L.x0 + i * w)
	var j := 0
	for f in froms:
		if a.drawn and j == a.ins:
			j += 1
		TileArt.draw(self, Vector2(lerpf(f, fx0 + j * w, e), y), w, 0, back)
		j += 1
	if a.drawn:
		# ツモ牌：少し持ち上げてから手の中へ
		var x: float = lerpf(L.drawn_x, fx0 + a.ins * w, e)
		var lift := sin(e * PI) * h * 0.45
		TileArt.draw(self, Vector2(x, y - lift), w, 0, back)
	if melds_w > 0:
		var mx: float = maxf(lerpf(L.end + w * 0.6, fx0 + n * w + w * 0.6, e), _meld_end(r) - melds_w)
		_draw_melds(P, Vector2(mx, y + h), w, p, r)

## 副露は実際の卓のように、その人から見て右の端へ寄せる。r の席で副露の右端を置ける x（席の向きのローカル座標）。
## 左右の席は画面の上下の端（上は右上のボタン、下は自分の手牌）の手前まで。対面は名札があって余裕がないので寄せない
func _meld_end(r: int) -> float:
	var c := _center()
	if r == 1:
		return c.y - 70.0
	if r == 3:
		return hand_top(size) - 8.0 - c.y
	return -INF

func _melds_width(P, w: float) -> float:
	var t := 0.0
	for m in P.melds:
		t += _meld_width(m, w) + w * 0.25
	return t

func _meld_width(m, w: float) -> float:
	var h := w * TileArt.RATIO
	if m.type == "ankan":
		return 4 * w
	if m.type == "daiminkan":
		return 3 * w + h
	return 2 * w + h

## 副露を左から並べる。base は左下の点。横向きの牌の位置は鳴いた相手で決める
## （上家から→左端、対面から→真ん中、下家から→右端）
func _draw_melds(P, base: Vector2, w: float, p: int, r: int) -> void:
	var h := w * TileArt.RATIO
	var x := base.x
	for mi in P.melds.size():
		var m = P.melds[mi]
		var order := _meld_order(m, p)
		# 鳴いた直後：河の牌が副露の場所へ飛び、手からの牌は手牌の側から滑り込む
		var ae := 1.0
		if not _meld_anim.is_empty() and _meld_anim.p == p and _meld_anim.i == mi:
			ae = clampf((_t - _meld_anim.t0) / MELD_ANIM, 0.0, 1.0)
			ae = 1.0 - pow(1.0 - ae, 3.0)
		# 赤5：鳴いた牌・加槓の牌が赤ならそれ、残りは5の牌に先頭から
		var left: int = int(m.get("reds", 0)) - (1 if m.get("kRed", false) else 0) - (1 if m.get("addRed", false) else 0)
		for e in order:
			var k: int = e.k
			var red: bool = false
			if e.side:
				red = m.get("kRed", false)
			elif left > 0 and MjGame.redSuit(k) >= 0:
				red = true; left -= 1
			if e.side:
				# 横向き：下に揃える
				var cx := x + h / 2.0
				var cy := base.y - w / 2.0
				var gp: Vector2 = _local_to_global(r, Vector2(cx, cy)) if r >= 0 else Vector2(cx, cy)
				var gr: float = (ROT[r] if r >= 0 else 0.0) + PI / 2
				if ae < 1.0:
					gp = (_meld_anim.from as Vector2).lerp(gp, ae)
					gr = lerp_angle(_meld_anim.rot, gr, ae)
					var ps := pond_w / w
					draw_set_transform(gp, gr, Vector2.ONE * lerpf(ps * 1.3, 1.0, ae))
				else:
					draw_set_transform(gp, gr, Vector2.ONE)
				TileArt.draw(self, Vector2(-w / 2.0, -h / 2.0), w, k, _opts(k, {"red": red}))
				if e.get("stack", -1) >= 0:
					TileArt.draw(self, Vector2(-w / 2.0 + w, -h / 2.0), w, e.stack, _opts(e.stack, {"red": m.get("addRed", false)}))
				_restore(r)
				x += h
			else:
				TileArt.draw(self, Vector2(x - (1.0 - ae) * w * 3.0, base.y - h), w, k, _opts(k, {"back": e.get("back", false), "red": red}))
				x += w
		x += w * 0.25

func _restore(r: int) -> void:
	if r >= 0:
		draw_set_transform(_center(), ROT[r], Vector2.ONE)
	else:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## 副露の牌の並び [{k, side, back?, stack?}]
## 手牌の i 枚目が赤5か（タップされた牌を切るときに使う）
func red_at(i: int) -> bool:
	return i >= 0 and i < _hand_reds.size() and _hand_reds[i]

func _meld_order(m, p: int) -> Array:
	var tiles: Array = m.tiles.duplicate()
	if m.type == "ankan":
		return [{"k": tiles[0], "side": false, "back": true}, {"k": tiles[1], "side": false},
			{"k": tiles[2], "side": false}, {"k": tiles[3], "side": false, "back": true}]
	var from_rel: int = (int(m.from) - p + 4) % 4  # 1 下家 / 2 対面 / 3 上家
	var rest := tiles.duplicate()
	rest.erase(m.k)
	var called := {"k": m.k, "side": true}
	if m.type == "kakan":
		rest.erase(m.k)
		called["stack"] = m.k
		if rest.size() > 2:
			rest.resize(2)
	var out := []
	for t in rest:
		out.append({"k": t, "side": false})
	match from_rel:
		3: out.insert(0, called)
		2: out.insert(1, called)
		_: out.append(called)
	return out

## 中央：局・本場・残り枚数と、各席の風と点数（その席の向きで）
func _draw_center(c: Vector2) -> void:
	var rect := Rect2(c - Vector2(box, box), Vector2(box * 2, box * 2))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("1f140b")
	sb.set_corner_radius_all(18)
	sb.border_color = Color("150d07")
	sb.set_border_width_all(3)
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 14
	sb.shadow_offset = Vector2(0, 6)
	sb.draw(get_canvas_item(), rect)
	var inner := StyleBoxFlat.new()
	inner.bg_color = Color(0, 0, 0, 0)
	inner.border_color = Color(0.878, 0.478, 0.322, 0.35)
	inner.set_border_width_all(1)
	inner.set_corner_radius_all(13)
	inner.draw(get_canvas_item(), rect.grow(-6))
	var round_txt := "%s%d局" % [WIND[game.kyoku / 4 % 4], game.kyoku % 4 + 1]
	draw_string(UI.FONT_BOLD, c + Vector2(-box, -6), round_txt, HORIZONTAL_ALIGNMENT_CENTER, box * 2, 30, UI.INK)
	var sub := "%d本場・供託%d" % [game.honba, game.sticks]
	draw_string(UI.FONT_MED, c + Vector2(-box, 18), sub, HORIZONTAL_ALIGNMENT_CENTER, box * 2, 15, UI.SUB)
	var left: int = game.wall.size() if "wall" in game else 0
	draw_string(UI.FONT_BOLD, c + Vector2(-box, 40), "残り %d" % left, HORIZONTAL_ALIGNMENT_CENTER, box * 2, 16, UI.GOLD if left <= 10 else UI.SUB)
	for r in 4:
		var p := seat_of(r)
		var P = game.players[p]
		draw_set_transform(c, ROT[r], Vector2.ONE)
		var wind: String = WIND[(p - game.dealer + 4) % 4]
		# いま手番の席：その辺を光らせる（相手の番は「考え中」のつもりでゆっくり明滅）
		if p == game.turn and not show_all:
			var a := 0.55 + 0.35 * sin(_t * 4.0) if p != me else 0.85
			var glow := StyleBoxFlat.new()
			glow.bg_color = Color(0.878, 0.478, 0.322, 0.22 * a)
			glow.border_color = Color(0.878, 0.478, 0.322, a)
			glow.border_width_bottom = 3
			glow.set_corner_radius_all(8)
			glow.draw(get_canvas_item(), Rect2(Vector2(-box + 10, box - 32), Vector2(box * 2 - 20, 28)))
		var col := UI.GOLD if p == game.dealer else UI.INK
		var txt := "%s  %s" % [wind, _fmt(P.score)]
		if (show_diff or _hover_center) and p != me:
			var df: int = P.score - game.players[me].score
			txt = "%s  %s" % [wind, ("+" if df > 0 else ("±" if df == 0 else "-")) + _fmt(absi(df))]
			col = Color("7fc8a9") if df < 0 else (Color("e88a7a") if df > 0 else UI.INK)
		draw_string(UI.FONT_BOLD, Vector2(-box, box - 11), txt, HORIZONTAL_ALIGNMENT_CENTER, box * 2, 17, col)
		if P.riichi:
			var bar := Rect2(Vector2(-34, box - 40), Vector2(68, 7))
			draw_rect(bar, Color("f5ecd8"))
			draw_circle(bar.get_center(), 2.5, Color("c43a2a"))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## 相手の名札（まっすぐ読める向き）：風・名前・点数・リーチ棒・手番の光。手牌の列の端に置く
const PLATE := Vector2(184, 54)
func _draw_plates(c: Vector2, sz: Vector2) -> void:
	var th := opp_w * TileArt.RATIO
	for r in [1, 2, 3]:
		var p := seat_of(r)
		var P = game.players[p]
		var total := _opp_total(P)
		var pos: Vector2
		if r == 2:
			# 対面：手の右。右上のボタンにかかるなら左
			pos = Vector2(c.x + total / 2.0 + 14.0, 4.0 + safe.top)
			if pos.x + PLATE.x > sz.x - reserve_top_right:
				pos.x = maxf(236.0, c.x - total / 2.0 - PLATE.x - 14.0)
		elif r == 3:
			# 上家：列の左に縦の真ん中。入らなければ列の上
			var col_x := c.x - _hand_dist(3)
			pos = Vector2(col_x - PLATE.x - 14.0, c.y - PLATE.y / 2.0)
			if pos.x < 8.0:
				pos = Vector2(maxf(8.0, col_x + th / 2.0 - PLATE.x / 2.0), maxf(80.0, c.y - total / 2.0 - PLATE.y - 12.0))
		else:
			# 下家：列の右に縦の真ん中。入らなければ列の下
			var col_x := c.x + _hand_dist(1)
			pos = Vector2(col_x + 14.0, c.y - PLATE.y / 2.0)
			if pos.x + PLATE.x > sz.x - 8.0:
				pos = Vector2(minf(sz.x - PLATE.x - 8.0, col_x - th / 2.0 - PLATE.x / 2.0), c.y + total / 2.0 + 12.0)
		_draw_plate(Rect2(pos, PLATE), p, P)

func _opp_total(P) -> float:
	var w := opp_w
	var melds_w := _melds_width(P, w)
	return P.hand.size() * w + w * 1.3 + (melds_w + w * 0.6 if melds_w > 0 else 0.0)

static var _icons := {}
## 席 p のキャラの顔（assets/chars/{key}_icon.png。tools/make_char_assets.py）
static func _icon(p: int) -> Texture2D:
	var key: String = Cast.of(p).key
	if not _icons.has(key):
		_icons[key] = load("res://assets/chars/%s_icon.png" % key)
	return _icons[key]

func _draw_plate(rect: Rect2, p: int, P) -> void:
	var turn: bool = p == game.turn and not show_all
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.07, 0.04, 0.86)
	sb.set_corner_radius_all(12)
	sb.border_color = Color(0.878, 0.478, 0.322, 0.6 + 0.35 * sin(_t * 4.0)) if turn else Color(1, 1, 1, 0.08)
	sb.set_border_width_all(2 if turn else 1)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	sb.draw(get_canvas_item(), rect)
	# キャラの顔と、その右下に小さな風の札（親は朱）
	var wind: String = WIND[(p - game.dealer + 4) % 4]
	var dealer: bool = p == game.dealer
	var bc := rect.position + Vector2(27, rect.size.y / 2.0)
	draw_circle(bc, 21, Color("3d2817"))
	draw_texture_rect(_icon(p), Rect2(bc - Vector2(21, 21), Vector2(42, 42)), false)
	var wc := bc + Vector2(15, 13)
	draw_circle(wc, 10, UI.RED if dealer else Color("2a1a0e"))
	draw_arc(wc, 10, 0, TAU, 28, UI.GOLD if dealer else Color(1, 1, 1, 0.35), 1.2, true)
	draw_string(UI.FONT_BOLD, wc + Vector2(-10, 5), wind, HORIZONTAL_ALIGNMENT_CENTER, 20, 13, UI.INK)
	var nm: String = P.get("name", "")
	# 長い名前は枠に収まるまで字を小さく
	var nfs := 18
	while nfs > 11 and UI.FONT_BOLD.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs).x > rect.size.x - 60:
		nfs -= 1
	draw_string(UI.FONT_BOLD, rect.position + Vector2(54, 24), nm, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 60, nfs, UI.INK)
	draw_string(UI.FONT_BOLD, rect.position + Vector2(54, 45), _fmt(P.score), HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 60, 17, UI.GOLD)
	if P.riichi:
		var bar := Rect2(rect.position + Vector2(rect.size.x - 54, 10), Vector2(44, 7))
		draw_rect(bar, Color("f5ecd8"))
		draw_circle(bar.get_center(), 2.4, Color("c43a2a"))
	if turn:
		# 考え中の点（ゆっくり3つ）
		for i in 3:
			var a := 0.3 + 0.7 * maxf(0.0, sin(_t * 5.0 - i * 0.7))
			draw_circle(rect.position + Vector2(rect.size.x - 40 + i * 12, rect.size.y - 14), 3, Color(0.878, 0.478, 0.322, a))

func _fmt(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out

func _draw_dora() -> void:
	var w := 30.0
	var pos := Vector2(14 + safe.left, 14 + safe.top)
	var th := w * TileArt.RATIO
	var rows := 2 if show_ura else 1
	var panel := Rect2(pos - Vector2(8, 8), Vector2(5 * w + 16 + 44, th * rows + 6.0 * (rows - 1) + 16 + 3))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.07, 0.04, 0.86)
	sb.set_corner_radius_all(12)
	sb.border_color = Color(1, 1, 1, 0.08)
	sb.set_border_width_all(1)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	sb.draw(get_canvas_item(), panel)
	draw_string(UI.FONT_BOLD, pos + Vector2(0, w * 0.85), "ドラ", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, UI.GOLD)
	for i in 5:
		var x := pos.x + 40 + i * w
		if i < game.doraInds.size():
			var k: int = game.doraInds[i]
			var dr: bool = i < game.doraRed.size() and game.doraRed[i]
			var f: float = (_t - _dora_t0.get(i, -100.0)) / 0.35
			if f < 1.6:
				_draw_flip(Vector2(x, pos.y), w, k, {"red": dr}, maxf(f, 0.0))
			else:
				TileArt.draw(self, Vector2(x, pos.y), w, k, {"dim": _same(k), "red": dr})
		else:
			TileArt.draw(self, Vector2(x, pos.y), w, 0, {"back": true})
	if not show_ura:
		return
	var y := pos.y + th + 6.0
	draw_string(font, Vector2(pos.x, y + w * 0.85), "裏", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("e07a52"))
	for i in 5:
		var x := pos.x + 40 + i * w
		if i < game.uraInds.size():
			var dr: bool = i < game.uraRed.size() and game.uraRed[i]
			_draw_flip(Vector2(x, y), w, game.uraInds[i], {"red": dr}, clampf((_t - _ura_t0 - i * 0.18) / 0.35, 0.0, 1.6))   # 1枚ずつめくる
		else:
			TileArt.draw(self, Vector2(x, y), w, 0, {"back": true})

## 自分の手牌（画面の下）。当たり判定もここで作る
## 自分の手牌の牌の幅（画面に収まるように縮める）
func _my_w(sz: Vector2) -> float:
	if game == null:
		return hand_w
	var P = game.players[me]
	var n: int = P.hand.size() + 1
	var avail := sz.x - hand_left - 16.0
	var units := n * (1.0 + HAND_GAP) + 0.35 + _melds_width(P, meld_w / hand_w) + (24.0 / hand_w if P.melds.size() else 0.0)
	return minf(hand_w, avail / units)

## 手牌の上端の y（ボタンや推奨の行をその上に置く）
func hand_top(sz: Vector2) -> float:
	return sz.y - _my_w(sz) * TileArt.RATIO - 14.0 - 16.0

func _draw_my_hand(sz: Vector2) -> void:
	var P = game.players[me]
	var w := _my_w(sz)
	var mwid := meld_w * w / hand_w
	var h := w * TileArt.RATIO
	_hand_rects.clear()
	_hand_ks.clear()
	_hand_reds.clear()
	var tiles: Array = P.hand.duplicate()
	var reds: Array = MjGame.handRedFlags(P)
	if P.drawn != null:
		tiles.append(P.drawn)
		reds.append(P.get("drawnRed", false))
	var mw := _melds_width(P, mwid)
	var total := tiles.size() * w * (1.0 + HAND_GAP) + (w * 0.35 if P.drawn != null else 0.0) + (mw + 24 if mw > 0 else 0.0)
	var x := maxf(hand_left, hand_left + (sz.x - hand_left - 16.0 - total) / 2.0)
	var y := sz.y - h - 14.0
	# 金の縁を付ける1枚（同じ牌が手牌とツモ牌にあるときは、手出しかツモ切りかで選ぶ）
	var rec_i := -1
	if can_discard and rec_k >= 0:
		if rec_giri and P.drawn != null and P.drawn == rec_k:
			rec_i = tiles.size() - 1
		else:
			rec_i = tiles.find(rec_k)
			for j in tiles.size():
				if tiles[j] == rec_k and reds[j] == rec_red and not (P.drawn != null and j == tiles.size() - 1 and P.hand.has(rec_k)):
					rec_i = j
					break
	var dl := dealt(me)
	var flip := -1.0   # 配り終わったら、裏で並んだ手をいっせいに表へ返す
	if dl >= 0:
		flip = clampf((_t - deal_t0 - deal_total()) / 0.25, 0.0, 1.0)
	for i in tiles.size():
		if dl >= 0 and i >= dl:
			break
		if flip >= 0.0 and flip < 1.0:
			_draw_flip(Vector2(x, y), w, tiles[i], {"red": reds[i]}, flip)
			x += w * (1.0 + HAND_GAP)
			continue
		if P.drawn != null and i == tiles.size() - 1:
			x += w * 0.35
			drawn_at[me] = {"pos": Vector2(x, y) - _center(), "w": w}
			if hide_drawn == me:   # 位置だけ進める（副露の位置を変えない）
				x += w * (1.0 + HAND_GAP)
				continue
		var k: int = tiles[i]
		var ok: bool = can_discard and (not discardable.is_valid() or discardable.call(k))
		var lift := 0.0
		# 自分の番以外も持ち上がる（見るだけ。切れない）
		if (ok or not can_discard) and (i == sel_i or (not touch and i == hover_i)):
			lift = 14.0
		var o := {"dim": 0.0 if ok or not can_discard else 0.35, "gold": i == rec_i, "red": reds[i]}
		if _is_dora(k) or reds[i]:   # 赤5もドラなので光らせる
			o["shine"] = _shine_phase()
		var dpos := Vector2(x, y - lift)
		if _dragging and i == _drag_i:
			dpos += Vector2(_drag_off.x, minf(0.0, _drag_off.y))
		TileArt.draw(self, dpos, w, k, o)
		# 推奨度の棒（同じ牌が何枚あっても1本だけ。おすすめの牌は金の縁の1枚の上に）
		# 赤5は普通の5と別の推奨度（キーは k+100）
		var key: int = k + (100 if reds[i] else 0)
		if can_discard and (rec_pcts.has(key) or rec_pcts2.has(key)):
			var bi := -1
			if rec_i >= 0 and tiles[rec_i] == k and reds[rec_i] == reds[i]:
				bi = rec_i
			else:
				for j in tiles.size():
					if tiles[j] == k and reds[j] == reds[i]:
						bi = j
						break
			if bi == i:
				if rec_pcts2.is_empty():
					_draw_bar(Vector2(x, y), w, float(rec_pcts[key]), i == rec_i)
				else:   # 両方：左が Mortal（橙）、右が Miai（青）。色は固定で、1位は数字を大きく
					_draw_bar(Vector2(x - w * 0.2, y), w, float(rec_pcts.get(key, 0.0)), i == rec_i, 0.26)
					_draw_bar(Vector2(x + w * 0.2, y), w, float(rec_pcts2.get(key, 0.0)), float(rec_pcts2.get(key, 0.0)) >= rec_pcts2.values().max(), 0.26, true)
		_hand_rects.append(Rect2(x, y - 16, w, h + 30))
		_hand_ks.append(k)
		_hand_reds.append(reds[i])
		x += w * (1.0 + HAND_GAP)
	if mw > 0:
		_draw_melds(P, Vector2(maxf(x + 24, sz.x - 16.0 - safe.right - mw), sz.y - 14.0), mwid, me, -1)   # 右端へ寄せる
	_draw_waits(P, tiles, y)

## 待ちの表示：選んでいる（マウスを乗せた）牌を切るとテンパイなら、その待ちと残り枚数を牌の上に出す。
## 何も選んでいなくてもテンパイしていれば、今の待ちを手牌の左上に出す
func _draw_waits(P, tiles: Array, hand_y: float) -> void:
	waits_ready = false
	if not game.has_method("visibleCounts"):
		return
	var c := Mj.counts(tiles)
	var pick := sel_i if touch else hover_i
	var anchor_x := -1.0
	if can_discard and pick >= 0 and pick < tiles.size():
		c[tiles[pick]] -= 1
		anchor_x = _hand_rects[pick].get_center().x
	elif P.drawn != null:
		return
	if Mj.shanten(c) != 0:
		return
	var vis: Array = game.visibleCounts(me)
	var waits := Mj.waitsOf(c)
	if waits.is_empty():
		return
	if anchor_x < 0.0:
		waits_ready = true
		if not waits_hold:
			return
	# フリテン（待ちの牌を自分で切っている）と、鳴いていて役が無い待ち（ロンできない）
	var furiten := anchor_x >= 0.0 and waits.has(tiles[pick])  # 待ちの牌そのものを切る
	for d in P.discards:
		if waits.has(d.k): furiten = true
	# 待ちごとのロンの点数（ダマで役が無ければリーチしたときの点数）。入っていない待ちは役なし
	var no_yaku := {}
	var vals := {}
	var need_riichi := false
	if game.has_method("ctxFor"):
		vals = Advice.wait_values(game, me, c)
		for t in waits:
			if not vals.has(t): no_yaku[t] = true
			elif vals[t].riichi: need_riichi = true
	var tw := 30.0
	var col := tw + (92.0 if not no_yaku.is_empty() else 34.0)
	var note := "フリテン" if furiten else ""
	var rnote := "点数はリーチしたとき" if need_riichi else ""
	var pw := 56.0 + waits.size() * col + 74.0 + (84.0 if furiten else 0.0) + (170.0 if need_riichi else 0.0)
	var ph0 := tw * TileArt.RATIO + 20.0
	var ph := ph0 + (18.0 if not vals.is_empty() else 0.0)   # 下の段にロンの点数
	if anchor_x < 0.0:
		anchor_x = _hand_rects[0].position.x + pw / 2.0
	var px := clampf(anchor_x - pw / 2.0, 4.0, size.x - pw - 4.0)
	var py := hand_y - BAR_H - 34.0 - ph
	if waits_bottom > 0.0:
		py = minf(py, waits_bottom - ph)
	var total := 0
	draw_rect(Rect2(px, py, pw, ph), Color(0.11, 0.07, 0.04, 0.92))
	draw_rect(Rect2(px, py, pw, ph), Color("e07a52"), false, 2.0)
	var ty := py + ph0 / 2.0 + 8.0
	draw_string(font, Vector2(px + 10, ty), "待ち", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color("fff0d0"))
	var x := px + 56.0
	for t in waits:
		var left := maxi(0, 4 - int(vis[t]))
		total += left
		TileArt.draw(self, Vector2(x, py + 8.0), tw, t, {"dim": 0.5 if left == 0 or no_yaku.has(t) else 0.0})
		draw_string(font, Vector2(x + tw + 4, ty), "%d" % left, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color("f2e8d2") if left > 0 else Color("e05a4a"))
		if no_yaku.has(t):
			draw_string(font, Vector2(x + tw + 22, ty - 2), "役なし", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("e05a4a"))
		elif vals.has(t):
			draw_string(font, Vector2(x - 4, py + ph0 + 8.0), Advice.fmt(vals[t].pts), HORIZONTAL_ALIGNMENT_CENTER, col - 6.0, 14, Color("fff0d0"))
		x += col
	draw_string(font, Vector2(x + 2, ty), "計%d枚" % total, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color("fff0d0") if total > 0 else Color("e05a4a"))
	if note != "":
		draw_string(font, Vector2(x + 74, ty), note, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color("e05a4a"))
	if rnote != "":
		draw_string(font, Vector2(x + 74 + (84.0 if furiten else 0.0), ty), rnote, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("c4b08f"))

## 牌の上（pos は牌の左上）に縦の棒と % を描く
func _draw_bar(pos: Vector2, w: float, pct: float, top: bool, bwr := 0.42, miai := false) -> void:
	if pct < 0.5:
		return
	var two := bwr < 0.42   # 2本並べるとき：色は AI ごとに固定、「%」は省く
	var bw := w * bwr
	var bh := maxf(3.0, BAR_H * pct / 100.0)
	var base := pos.y - 6.0
	var col := (MIAI_COL if miai else MORTAL_COL) if two else (Color("e07a52") if top else Color("7fc8a9"))
	draw_rect(Rect2(pos.x + (w - bw) / 2.0, base - BAR_H, bw, BAR_H), Color(0, 0, 0, 0.28))
	draw_rect(Rect2(pos.x + (w - bw) / 2.0, base - bh, bw, bh), col)
	var txt := ("%d" if two else "%d%%") % roundi(pct) if pct >= 1.0 else ("<1" if two else "<1%")
	var fs := (17 if top else 13) if two else (18 if top else 15)
	var ty := base - BAR_H - (20.0 if miai else 5.0)
	for o in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]:
		draw_string(font, Vector2(pos.x - 6, ty) + o, txt, HORIZONTAL_ALIGNMENT_CENTER, w + 12, fs, Color(0.05, 0.08, 0.06))
	var tc := (Color("c9ddff") if miai else Color("ffd2b8")) if two else (Color("fff0d0") if top else Color("f2e8d2"))
	draw_string(font, Vector2(pos.x - 6, ty), txt, HORIZONTAL_ALIGNMENT_CENTER, w + 12, fs, tc)

# ---------- 入力 ----------
func _hand_index_at(pos: Vector2) -> int:
	for i in _hand_rects.size():
		if _hand_rects[i].has_point(pos):
			return i
	return -1

func _center_rect() -> Rect2:
	return Rect2(_center() - Vector2(box, box), Vector2(box * 2, box * 2))

func _gui_input(ev: InputEvent) -> void:
	if game == null:
		return
	if ev is InputEventMouseMotion:
		var hc := not touch and _center_rect().has_point(ev.position)
		if hc != _hover_center:
			_hover_center = hc
			dirty = true
		# スワイプ：押したまま動かすと牌がついてくる
		if _drag_i >= 0 and ev.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_drag_off = ev.position - _drag_from
			if not _dragging and _drag_off.length() > 12.0:
				_dragging = true
			dirty = true
			return
		var i := _hand_index_at(ev.position)
		if i != hover_i:
			dirty = true
			hover_i = i
			hover_k = _hand_ks[i] if i >= 0 else -1
	elif ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and not ev.pressed:
		# 離したとき：上へはらっていたら切る
		# 動かさずに離したら（PC のクリック・スマホの2回目のタップ）切る。動かしたときは上へはらったときだけ切る
		var di := _drag_i
		var cut := (-_drag_off.y > SWIPE) if _dragging else _tap_cut
		_drag_i = -1
		_dragging = false
		_tap_cut = false
		dirty = true
		if cut and di >= 0 and di < _hand_ks.size() and _can_cut(_hand_ks[di]):
			sel_i = -1
			tile_pressed.emit(_hand_ks[di], di)
	elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		dirty = true
		if _center_rect().has_point(ev.position):
			show_diff = not show_diff
			return
		var i := _hand_index_at(ev.position)
		if i < 0:
			sel_i = -1
			return
		var k := _hand_ks[i]
		hover_k = k
		if not _can_cut(k):
			if not can_discard:
				# 自分の番以外：持ち上げ・引っぱりだけできる（離しても _can_cut が false なので切れない）
				if touch: sel_i = -1 if sel_i == i else i
				_drag_i = i
				_drag_from = ev.position
				_drag_off = Vector2.ZERO
			return
		_drag_i = i
		_drag_from = ev.position
		_drag_off = Vector2.ZERO
		# スマホの1回目は持ち上げるだけ（そのまま上へはらえば切れる）。切るかどうかは離したときに決める
		_tap_cut = not (touch and sel_i != i)
		if touch: sel_i = i

func _can_cut(k: int) -> bool:
	return can_discard and (not discardable.is_valid() or discardable.call(k))

# ---------- 演出：鳴き・リーチ・和了の文字を、その席の側に大きく出す ----------
## 配牌の演出：席 p に今まで配った枚数（4枚ずつ3回、最後に1枚。親から順に）。演出中でなければ -1
func dealt(p: int) -> int:
	var e := _t - deal_t0
	if e > deal_total() + 0.3:
		return -1
	var j: int = (p - int(game.dealer) + 4) % 4
	var n := 0
	for c in 16:
		if c % 4 == j and e >= c * DEAL_STEP:
			n += 4 if c < 12 else 1
	return n

func deal_total() -> float:
	return 16 * DEAL_STEP + 0.25

## 牌を横にひっくり返して見せる（f: 0 → 1。半分までは裏、そこから表）。pos は牌の左上
func _draw_flip(pos: Vector2, w: float, k: int, o: Dictionary, f: float) -> void:
	var h := w * TileArt.RATIO
	var c := pos + Vector2(w, h) / 2.0
	var fc := minf(f, 1.0)
	var sx := absf(1.0 - 2.0 * fc)
	draw_set_transform(c, 0.0, Vector2(maxf(sx, 0.02), 1.0 + 0.15 * sin(fc * PI)))
	if f < 0.5:
		TileArt.draw(self, -Vector2(w, h) / 2.0, w, 0, {"back": true})
	else:
		TileArt.draw(self, -Vector2(w, h) / 2.0, w, k, o)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if f > 0.5 and f < 1.6:   # めくれたあと少し光る
		var a := 1.0 - (f - 0.5) / 1.1
		draw_rect(Rect2(pos - Vector2(3, 3), Vector2(w, h) + Vector2(6, 6)), Color(1.0, 0.85, 0.4, a), false, 3.0)

## 最後に切られた牌が河に着いて、手も引いたか
func discard_settled() -> bool:
	return _t - _anim_t0 > PICK + ANIM_OPP + HAND_BACK

func callout(p: int, word: String) -> void:
	_callouts.append({"p": p, "word": word, "t": _t})
	dirty = true

# ---------- キャラの手：打牌は牌をつまんで河へ運び、置いたら引く ----------
static var _hand_texs := {}
func _hand_tex(p: int) -> Texture2D:
	var key: String = Cast.of(p).key
	if not _hand_texs.has(key):
		var path := "res://assets/chars/%s_hand.png" % key
		_hand_texs[key] = load(path) if ResourceLoader.exists(path) else null
	return _hand_texs[key]

func _draw_hands() -> void:
	if not show_hands:
		return
	if _disc_hand != null:
		var dh: Dictionary = _disc_hand
		_draw_hand_at(dh.r, dh.pos + Vector2(0, dh.back * 150.0), dh.w, dh.a * (1.0 - dh.back))

## 手を描く：指先（HAND_PINCH）が pos に来るように。腕はその席の側（ローカルの下）へ伸びる
## ci：描く先（和了の演出では卓の上の別の層に描く。その層は卓と同じ位置・大きさ）
func _draw_hand_at(r: int, pos: Vector2, tile_w: float, alpha: float, ci: CanvasItem = self) -> void:
	var tex := _hand_tex(seat_of(r))
	if tex == null or alpha <= 0.0:
		return
	var hw := tile_w * 3.0
	var hs := Vector2(hw, hw * tex.get_height() / tex.get_width())
	ci.draw_set_transform(_center(), ROT[r], Vector2.ONE)
	var rect := Rect2(pos - HAND_PINCH * hs, hs)
	# 腕の長さ：自分は画面の下まで。相手はその人の手牌の列のすぐ外で、袖を薄くして消す（左右の人の腕が長く見えないように）
	var end_y := 2000.0 if r == 0 else maxf(_hand_dist(r) + 10.0, rect.position.y + hs.y * 0.45)
	_draw_arm(tex, rect, rect.position.y, end_y, alpha, ci)
	const FADE := 44.0
	for i in 6:
		_draw_arm(tex, rect, end_y + FADE * i / 6.0, end_y + FADE * (i + 1) / 6.0, alpha * (1.0 - (i + 1) / 7.0), ci)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## 腕の絵の y0〜y1 の部分（ローカル座標）を描く。絵の下端より先は、下端の袖の帯を引き伸ばして続ける
func _draw_arm(tex: Texture2D, rect: Rect2, y0: float, y1: float, alpha: float, ci: CanvasItem = self) -> void:
	var col := Color(1, 1, 1, alpha)
	var tsz := tex.get_size()
	var k := tsz.y / rect.size.y
	var a := maxf(y0, rect.position.y)
	var b := minf(y1, rect.end.y)
	if b > a:
		ci.draw_texture_rect_region(tex, Rect2(rect.position.x, a, rect.size.x, b - a), Rect2(0, (a - rect.position.y) * k, tsz.x, (b - a) * k), col)
	a = maxf(y0, rect.end.y - 1.0)
	if y1 > a:
		ci.draw_texture_rect_region(tex, Rect2(rect.position.x, a, rect.size.x, y1 - a), Rect2(0, tsz.y - 6.0, tsz.x, 5.0), col)

## 席 p の文字を出す場所（卓の中心からその席の側へ）
func seat_point(p: int) -> Vector2:
	var r := rel(p)
	var dir := Vector2(0, 1).rotated(ROT[r])
	return _center() + dir * Vector2(size.x * 0.28, 150.0 if r == 0 else 175.0)

func _draw_callouts() -> void:
	var keep := []
	for co in _callouts:
		var age: float = _t - co.t
		if age > 1.3:
			continue
		keep.append(co)
		var pos := seat_point(co.p)
		var pop := minf(1.0, age / 0.12)
		var fs := int(lerpf(30, 64, pop))
		var alpha := 1.0 if age < 0.9 else 1.0 - (age - 0.9) / 0.4
		var col := Color("fff0d0") if co.word in ["ロン", "ツモ"] else Color("ffffff")
		var w := 260.0
		var base := pos + Vector2(-w / 2.0, fs * 0.35)
		for o in [Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3), Vector2(0, 3)]:
			draw_string(font, base + o, co.word, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(0.08, 0.1, 0.09, alpha))
		draw_string(font, base, co.word, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(col, alpha))
	_callouts = keep
