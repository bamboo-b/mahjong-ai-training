class_name Advice
extends RefCounted
## アドバイスの中身を作る（画面の形には依らない）。web/ui.js の mortalPlan / callPlan / riichiTable などを移したもの。

## 推奨度：Q値を softmax で合計100%の割合にしたもの（候補どうしを比べる目安で、勝率ではない）
## cands: [{action, q}] → {action: pct}
static func percents(cands: Array) -> Dictionary:
	var out := {}
	if cands.is_empty():
		return out
	var m := -INF
	for c in cands:
		m = maxf(m, float(c.q))
	var sum := 0.0
	var ws := []
	for c in cands:
		var w := exp(float(c.q) - m)
		ws.append(w)
		sum += w
	for i in cands.size():
		out[cands[i].action] = ws[i] / sum * 100.0
	return out

static func pct_text(p: float) -> String:
	if p >= 99.5:
		return "99%以上"
	if p < 1.0:
		return "1%未満"
	return "%d%%" % roundi(p)

static func sh_label(s: int) -> String:
	if s < 0:
		return "和了"
	return "テンパイ" if s == 0 else "%d向聴" % s

static func danger_word(d: int) -> String:
	if d == 0:
		return "現物"
	if d <= 2:
		return "比較的安全"
	if d <= 5:
		return "やや危険"
	return "危険"

static func _tile_of(a) -> Variant:
	return Mjai.tileFromMjai(str(a))

## 自分の手番の Mortal の推奨を、この卓で実行できる形にする（web の mortalPlan）
## 返り値: {tiles:[{action,q}], k, riichi, reachPct, kan:{type,k}?, kanPct}
static func mortal_plan(res) -> Variant:
	if res == null:
		return null
	var a: Dictionary = res.reaction
	var tiles := []
	for c in res.candidates:
		if _tile_of(c.action) != null:
			tiles.append(c)
	var plan := {"tiles": tiles, "hora": a.type == "hora", "riichi": false, "k": null, "reachPct": null, "kan": null, "kanPct": null}
	var has := func(name: String) -> bool:
		for c in res.candidates:
			if c.action == name:
				return true
		return false
	if has.call("kan"):
		var sub := []
		for c in res.candidates:
			if c.action == "kan" or c.action == "reach" or _tile_of(c.action) != null:
				sub.append(c)
		plan.kanPct = percents(sub).get("kan")
		if a.type == "ankan":
			plan.kan = {"type": "ankan", "k": _tile_of(a.consumed[0])}
		elif a.type == "kakan":
			plan.kan = {"type": "kakan", "k": _tile_of(a.pai)}
	if has.call("reach"):
		var sub := []
		for c in res.candidates:
			if c.action == "reach" or _tile_of(c.action) != null:
				sub.append(c)
		plan.reachPct = percents(sub).get("reach")
	if a.type == "reach" and res.get("riichi_discard") != null:
		plan.riichi = true
		plan.k = _tile_of(res.riichi_discard.pai)
		plan.red = Mjai.isRedMjai(res.riichi_discard.pai)
		var after := []
		for c in res.get("riichi_candidates", []):
			if _tile_of(c.action) != null:
				after.append(c)
		if after.size():
			plan.tiles = after
	elif a.type == "dahai":
		plan.k = _tile_of(a.pai)
		plan.red = Mjai.isRedMjai(a.pai)
	elif tiles.size():
		plan.k = _tile_of(tiles[0].action)
		plan.red = Mjai.isRedMjai(tiles[0].action)
	return plan

## 鳴きの選択肢 [{act, name, label, tiles?}]（「鳴かない」は最後）
static func call_choices(data: Dictionary) -> Array:
	var o: Dictionary = data.opts
	var out := []
	if o.get("pon", false):
		out.append({"act": {"type": "pon"}, "name": "pon", "label": "ポン"})
	if o.get("kan", false):
		out.append({"act": {"type": "daiminkan"}, "name": "kan", "label": "カン"})
	for cs in o.get("chi", []):
		out.append({"act": {"type": "chi", "consumed": cs}, "name": "chi_" + Mj.chiVariantOf(data.k, cs), "label": "チー", "tiles": cs})
	out.append({"act": {"type": "pass"}, "name": "none", "label": "鳴かない"})
	return out

## 鳴きの推奨度を付けて並べ替えたもの。Mortal の答えが無ければ null
static func call_plan(res, data: Dictionary) -> Variant:
	if res == null:
		return null
	var ch := call_choices(data)
	var names := {}
	for c in ch:
		names[c.name] = true
	var sub := []
	for c in res.candidates:
		if names.has(c.action):
			sub.append(c)
	var pct := percents(sub)
	if pct.is_empty():
		return null
	var rows := []
	for c in ch:
		var r: Dictionary = c.duplicate()
		r.pct = pct.get(c.name, 0.0)
		rows.append(r)
	rows.sort_custom(func(a, b): return a.pct > b.pct)
	return {"rows": rows, "best": rows[0]}

## Mortal がないときの鳴きの目安：役牌はポン
static func rule_call(G, me: int, data: Dictionary) -> String:
	var k: int = data.k
	var yakuhai: bool = k >= 31 or k == G.roundWind or k == G.seatWind(me)
	return "pon" if data.opts.get("pon", false) and yakuhai else "none"

## 鳴いたあとの向聴数
static func shanten_after_call(G, me: int, consumed: Array) -> int:
	var c := Mj.counts(G.players[me].hand)
	for t in consumed:
		c[t] -= 1
	if consumed.size() == 3:
		return Mj.shanten(c)
	var best := 9
	for t in 34:
		if c[t] > 0:
			c[t] -= 1
			best = mini(best, Mj.shanten(c))
			c[t] += 1
	return best

## テンパイを取る打牌 k のあと、リーチ/ダマでロンしたときの点数（待ちごと）。役がなければ pts=null
static func ron_points_after(G, me: int, k: int, riichi: bool) -> Array:
	var c := Mj.counts(G.tilesOf(G.players[me]))
	c[k] -= 1
	var dealer: bool = me == G.dealer
	var out := []
	for w in Mj.waitsOf(c.duplicate()):
		var c2 := c.duplicate()
		c2[w] += 1
		var ctx: Dictionary = G.ctxFor(me, false)
		ctx.riichi = riichi
		ctx.ippatsu = false
		ctx.houtei = false
		ctx.ura = []
		var ev = Mj.evalWin(c2, w, ctx)
		out.append({"w": w, "pts": Mj.ceil100(ev.base * (6 if dealer else 4)) if ev != null else null})
	return out

## リーチ判断表の行 [{k, riichi, pct, pts:[...]}]（推奨度の高い順）。出せないときは空
static func riichi_rows(G, me: int, res, A: Dictionary) -> Array:
	if res == null or not A.canRiichi or res.get("riichi_candidates", []).is_empty():
		return []
	var q_now := {}
	for c in res.candidates:
		q_now[c.action] = c.q
	var q_r := {}
	for c in res.riichi_candidates:
		q_r[c.action] = c.q
	var rows := []
	for o in A.opts:
		if o.sh != 0:
			continue
		# 赤5しか無いときは "5mr" の名前で候補に出る
		var name := Mjai.mjaiTile(o.k)
		var rname := Mjai.mjaiTile(o.k, true)
		var qr = q_r.get(name, q_r.get(rname))
		var qn = q_now.get(name, q_now.get(rname))
		if qr != null:
			rows.append({"k": o.k, "riichi": true, "q": qr})
		if qn != null:
			rows.append({"k": o.k, "riichi": false, "q": qn})
	if rows.is_empty():
		return []
	var cs := []
	for i in rows.size():
		cs.append({"action": i, "q": rows[i].q})
	var pct := percents(cs)
	for i in rows.size():
		rows[i].pct = pct[i]
		rows[i].pts = ron_points_after(G, me, rows[i].k, rows[i].riichi)
	rows.sort_custom(func(a, b): return a.pct > b.pct)
	return rows

## 点数の範囲の文字（"ロン 3,900〜5,200点" / "役なし"）
static func points_text(list: Array) -> String:
	var ok := []
	for x in list:
		if x.pts != null:
			ok.append(x.pts)
	if ok.is_empty():
		return "役なし（ツモのみ）"
	var lo: int = ok.min()
	var hi: int = ok.max()
	return "ロン %s%s点" % [fmt(lo), ("〜" + fmt(hi)) if hi > lo else ""]

## 打牌の理由（牌効率・守備）。web の reasonFor
static func reason_for(o: Dictionary, A: Dictionary, defense: bool) -> String:
	var ps := []
	if defense:
		if o.danger == 0:
			ps.append("リーチ者がすでに通している牌（現物）なので、ロンされません。")
		elif o.danger <= 2:
			ps.append("スジや字牌の見え方から、比較的通りやすい牌です。")
		else:
			ps.append("完全な安全牌がないため、その中でいちばん危なくなさそうな牌です。")
		ps.append("手がまだ遠いので、振り込まないことを優先する場面です。")
	else:
		if o.esh == 0:
			ps.append("切るとテンパイ。待ちは%sで、残り%d枚あります。" % [names_of(o.ukTiles), o.uk])
		else:
			var mx := 0
			for x in A.opts:
				if x.esh == o.esh:
					mx = maxi(mx, x.uk)
			ps.append("手が進む牌が%d種%d枚あり、%s" % [o.ukTiles.size(), o.uk, "候補の中でいちばん広い形です。" if o.uk == mx else "広さはまずまずです。"])
		if o.isolated:
			ps.append("ほかの牌とつながらない字牌です。" if o.k >= 27 else "ほかの牌とつながっていない浮き牌です。")
		if A.riichiOpps.size() and o.danger >= 6:
			ps.append("ただしリーチ者には危険な牌です。")
	return "".join(ps)

static func names_of(ks: Array) -> String:
	var n := []
	for i in mini(9, ks.size()):
		n.append(Mj.tileName(ks[i]))
	return "・".join(n) + ("ほか" if ks.size() > 9 else "")

static func fmt(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out

## 点数の文字（翻・符 or 満貫など）
static func score_text(ev: Dictionary, points: int) -> String:
	if ev.get("yakuman", 0) or str(ev.get("limit", "")) != "":
		return "%s　%s点" % [ev.limit, fmt(points)]
	return "%d翻%d符　%s点" % [ev.han, ev.fu, fmt(points)]

## 符の内訳の1行：「副底 20 ＋ 門前ロン 10 ＋ 中の暗刻 8 ＝ 38 → 40符」。役満・内訳なしは ""
static func fu_text(ev: Dictionary) -> String:
	var parts: Array = ev.get("fuParts", [])
	if ev.get("yakuman", 0) or parts.is_empty():
		return ""
	var sum := 0
	var xs := []
	for pr in parts:
		sum += int(pr[1])
		xs.append("%s %d" % [pr[0], pr[1]])
	var s := " ＋ ".join(xs) + " ＝ %d" % sum
	if sum != int(ev.fu):
		s += " → %d符（10符単位に切り上げ）" % ev.fu
	else:
		s += "符"
	return s

## 点数の出し方の1行。dealer：和了ったのが親か。tsumo：ツモか
static func calc_text(ev: Dictionary, dealer: bool, tsumo: bool) -> String:
	var b: int = ev.base
	if ev.get("yakuman", 0) or str(ev.get("limit", "")) != "":
		var why := "役満" if ev.get("yakuman", 0) else ("%d翻" % ev.han if ev.han >= 5 else "%d翻%d符（基本点が2000を超える）" % [ev.han, ev.fu])
		return "%s → %s（%s）" % [why, ev.limit, _pay_text(b, dealer, tsumo)]
	var raw: int = ev.fu * (1 << (ev.han + 2))
	return "基本点 ＝ %d符 × 2^(%d翻+2) ＝ %d → %s" % [ev.fu, ev.han, raw, _pay_text(b, dealer, tsumo)]

static func _pay_text(b: int, dealer: bool, tsumo: bool) -> String:
	if not tsumo:
		var m := 6 if dealer else 4
		var x := b * m
		return "ロンは ×%d ＝ %s → %s点" % [m, fmt(x), fmt(Mj.ceil100(x))] if x != Mj.ceil100(x) else "ロンは ×%d ＝ %s点" % [m, fmt(x)]
	if dealer:
		return "ツモは子 3人が ×2 ずつ ＝ %s点オール" % fmt(Mj.ceil100(b * 2))
	return "ツモは子が ×1 ＝ %s点、親が ×2 ＝ %s点" % [fmt(Mj.ceil100(b)), fmt(Mj.ceil100(b * 2))]

## テンパイの手 c13 の待ちごとの値打ち：{待ち牌: {ev, pts（ロンの点数）, riichi（ダマは役なしで、リーチしたときの値か）}}。
## 役が無くロンできない待ちは入らない
static func wait_values(G, p: int, c13: Array) -> Dictionary:
	var out := {}
	var P: Dictionary = G.players[p]
	var ctx: Dictionary = G.ctxFor(p, false)
	for t in Mj.waitsOf(c13):
		var c := c13.duplicate()
		c[t] += 1
		var ev = Mj.evalWin(c, t, ctx)
		var need := false
		if ev == null and Mj.isMenzen(P.melds) and not P.riichi:
			var c2 := ctx.duplicate()
			c2.riichi = true
			ev = Mj.evalWin(c, t, c2)
			need = ev != null
		if ev != null:
			out[t] = {"ev": ev, "pts": preview_points(G, ev, p, false), "riichi": need}
	return out

static func preview_points(G, ev: Dictionary, p: int, tsumo: bool) -> int:
	var dealer: bool = p == G.dealer
	if not tsumo:
		return Mj.ceil100(ev.base * (6 if dealer else 4))
	return Mj.ceil100(ev.base * 2) * 3 if dealer else Mj.ceil100(ev.base * 2) + Mj.ceil100(ev.base) * 2
