# ===== 麻雀の純粋関数（web/engine.js の前半を移したもの） =====
# 牌は 0〜33 の整数（0-8 萬子, 9-17 筒子, 18-26 索子, 27-33 東南西北白發中）。
# c（counts）は長さ34の Array[int]。関数名・戻り値の形は engine.js と同じにしてある。
class_name Mj
extends RefCounted

const HONOR := ["東", "南", "西", "北", "白", "發", "中"]
const SUIT := ["萬", "筒", "索"]
const YAOCHU := [0, 8, 9, 17, 18, 26, 27, 28, 29, 30, 31, 32, 33]
const GREEN := [19, 20, 21, 23, 25, 32]
# Mortal の chi_low/mid/high（鳴く牌が一番下・真ん中・一番上）と、手から出す2枚の対応
const CHI_VARIANTS := {"low": [1, 2], "mid": [-1, 1], "high": [-2, -1]}

static func isHonor(k: int) -> bool: return k >= 27
static func isTerm(k: int) -> bool: return k < 27 and (k % 9 == 0 or k % 9 == 8)
static func isYao(k: int) -> bool: return k >= 27 or k % 9 == 0 or k % 9 == 8

static func tileName(k: int) -> String:
	return HONOR[k - 27] if k >= 27 else str(k % 9 + 1) + SUIT[k / 9]

static func doraOf(ind: int) -> int:
	if ind < 27:
		return (ind / 9) * 9 + (ind % 9 + 1) % 9
	if ind < 31:
		return 27 + (ind - 27 + 1) % 4
	return 31 + (ind - 31 + 1) % 3

static func counts(arr: Array) -> Array:
	var c := []
	c.resize(34)
	c.fill(0)
	for k in arr:
		c[k] += 1
	return c

# Math.ceil(x/100)*100 を整数で
static func ceil100(x: int) -> int:
	return int(ceil(x / 100.0)) * 100

static func sumOf(c: Array) -> int:
	var s := 0
	for n in c:
		s += n
	return s

# 手の中の枚数から、鳴いた面子の数を逆算する（13・14枚→0、10・11枚→1 …）
static func fixedMelds(n: int) -> int:
	return maxi(0, floori((14 - n) / 3.0))

# ---- 向聴数 ----
static var _sh_c: Array
static var _sh_best: int
static var _sh_fx: int

static func shantenNormal(c: Array) -> int:
	_sh_best = 8
	var r0 := sumOf(c)
	_sh_fx = fixedMelds(r0)
	_sh_c = c
	_sh_dfs(0, 0, 0, 0, r0)
	return _sh_best

static func _sh_dfs(i: int, m: int, t: int, p: int, r: int) -> void:
	if _sh_best == -1:
		return
	var c := _sh_c
	while i < 34 and c[i] == 0:
		i += 1
	var fx := _sh_fx
	var cur := 8 - 2 * (m + fx) - mini(t, 4 - m - fx) - p
	if cur < _sh_best:
		_sh_best = cur
	if i >= 34:
		return
	if cur - (2 * r) / 3 >= _sh_best:
		return
	var ci: int = c[i]
	var num := i < 27
	var n9 := i % 9
	if ci >= 3:
		c[i] -= 3; _sh_dfs(i, m + 1, t, p, r - 3); c[i] += 3
	if num and n9 <= 6 and c[i + 1] != 0 and c[i + 2] != 0:
		c[i] -= 1; c[i + 1] -= 1; c[i + 2] -= 1
		_sh_dfs(i, m + 1, t, p, r - 3)
		c[i] += 1; c[i + 1] += 1; c[i + 2] += 1
	if p == 0 and ci >= 2:
		c[i] -= 2; _sh_dfs(i, m, t, 1, r - 2); c[i] += 2
	if ci >= 2:
		c[i] -= 2; _sh_dfs(i, m, t + 1, p, r - 2); c[i] += 2
	if num and n9 <= 7 and c[i + 1] != 0:
		c[i] -= 1; c[i + 1] -= 1
		_sh_dfs(i, m, t + 1, p, r - 2)
		c[i] += 1; c[i + 1] += 1
	if num and n9 <= 6 and c[i + 2] != 0:
		c[i] -= 1; c[i + 2] -= 1
		_sh_dfs(i, m, t + 1, p, r - 2)
		c[i] += 1; c[i + 2] += 1
	c[i] -= 1; _sh_dfs(i, m, t, p, r - 1); c[i] += 1

static func shantenChiitoi(c: Array) -> int:
	if sumOf(c) < 13:
		return 99
	var pairs := 0
	var kinds := 0
	for i in 34:
		if c[i] >= 1: kinds += 1
		if c[i] >= 2: pairs += 1
	return 6 - pairs + maxi(0, 7 - kinds)

static func shantenKokushi(c: Array) -> int:
	if sumOf(c) < 13:
		return 99
	var kinds := 0
	var pair := false
	for y in YAOCHU:
		if c[y] != 0: kinds += 1
		if c[y] >= 2: pair = true
	return 13 - kinds - (1 if pair else 0)

# 結果は手の形だけで決まるので覚えておく（AI が同じ形を何度も数えるため）
static var _sh_cache := {}

static func _key(c: Array) -> String:
	var b := PackedByteArray()
	b.resize(34)
	for i in 34:
		b[i] = c[i]
	return b.hex_encode()

static func shanten(c: Array) -> int:
	var key := _key(c)
	var v = _sh_cache.get(key)
	if v != null:
		return v
	var s := mini(shantenNormal(c), mini(shantenChiitoi(c), shantenKokushi(c)))
	if _sh_cache.size() > 200000:
		_sh_cache.clear()
	_sh_cache[key] = s
	return s

# ---- 和了判定（c は手の中の牌だけ。鳴いた面子は含めない） ----
static func canMentsu(c: Array) -> bool:
	var i := 0
	while i < 34 and c[i] == 0:
		i += 1
	if i >= 34:
		return true
	if c[i] >= 3:
		c[i] -= 3
		var ok := canMentsu(c)
		c[i] += 3
		if ok: return true
	if i < 27 and i % 9 <= 6 and c[i + 1] != 0 and c[i + 2] != 0:
		c[i] -= 1; c[i + 1] -= 1; c[i + 2] -= 1
		var ok := canMentsu(c)
		c[i] += 1; c[i + 1] += 1; c[i + 2] += 1
		if ok: return true
	return false

static func isAgariNormal(c: Array) -> bool:
	for p in 34:
		if c[p] >= 2:
			c[p] -= 2
			var ok := canMentsu(c)
			c[p] += 2
			if ok: return true
	return false

static func isChiitoi(c: Array) -> bool:
	var pr := 0
	for i in 34:
		if c[i] == 2: pr += 1
		elif c[i] != 0: return false
	return pr == 7

static func isKokushi(c: Array) -> bool:
	var pair := false
	var s := 0
	for y in YAOCHU:
		if c[y] == 0: return false
		if c[y] == 2: pair = true
		s += c[y]
	return pair and s == 14

static func isAgari(c: Array) -> bool:
	return isAgariNormal(c) or isChiitoi(c) or isKokushi(c)

static func waitsOf(c13: Array) -> Array:
	var w := []
	for t in 34:
		if c13[t] >= 4: continue
		c13[t] += 1
		if isAgari(c13): w.append(t)
		c13[t] -= 1
	return w

# ---- 面子分解 ---- 戻り値は [{pair, ms:[{t:'tri'|'seq', k}]}]（engine.js と同じ順）
static func allDecomps(c: Array) -> Array:
	var out := []
	var ms := []
	for p in 34:
		if c[p] >= 2:
			c[p] -= 2
			_decomp_rec(c, p, ms, out)
			c[p] += 2
	return out

static func _decomp_rec(c: Array, pair: int, ms: Array, out: Array) -> void:
	var i := 0
	while i < 34 and c[i] == 0:
		i += 1
	if i >= 34:
		out.append({"pair": pair, "ms": ms.duplicate()})
		return
	if c[i] >= 3:
		c[i] -= 3; ms.append({"t": "tri", "k": i})
		_decomp_rec(c, pair, ms, out)
		ms.pop_back(); c[i] += 3
	if i < 27 and i % 9 <= 6 and c[i + 1] != 0 and c[i + 2] != 0:
		c[i] -= 1; c[i + 1] -= 1; c[i + 2] -= 1; ms.append({"t": "seq", "k": i})
		_decomp_rec(c, pair, ms, out)
		ms.pop_back(); c[i] += 1; c[i + 1] += 1; c[i + 2] += 1

# ---- 鳴き ----
# meld: {type:'chi'|'pon'|'daiminkan'|'ankan'|'kakan', tiles:[昇順], k: 鳴いた牌, from: 鳴かれた席}
static func isKanMeld(m: Dictionary) -> bool:
	return m.type == "daiminkan" or m.type == "ankan" or m.type == "kakan"

static func isMenzen(melds: Array) -> bool:
	for m in melds:
		if m.type != "ankan": return false
	return true

# チー・ポンのあとに切れない牌（喰い替え）。JS の Set の代わりに {牌: true} の Dictionary
static func kuikaeOf(type: String, k: int, consumed: Array) -> Dictionary:
	var ng := {k: true}
	if type == "chi":
		var lo: int = consumed.min()
		if lo == k + 1 and k % 9 <= 5: ng[k + 3] = true   # 34 に 2 を鳴いたら 5 も切れない
		if lo == k - 2 and k % 9 >= 3: ng[k - 3] = true   # 23 に 4 を鳴いたら 1 も切れない
	return ng

static func chiConsumed(k: int, variant: String) -> Array:
	var out := []
	for d in CHI_VARIANTS[variant]:
		out.append(k + d)
	return out

static func chiVariantOf(k: int, consumed: Array) -> String:
	var lo: int = consumed.min()
	return "low" if lo == k + 1 else ("mid" if lo == k - 1 else "high")

# ---- 点数計算 ----
static func baseFrom(han: int, fu: int, yakuman: int) -> int:
	if yakuman: return 8000 * yakuman
	if han >= 13: return 8000
	if han >= 11: return 6000
	if han >= 8: return 4000
	if han >= 6: return 3000
	if han >= 5: return 2000
	return mini(2000, fu * (1 << (han + 2)))

static func limitName(base: int, yakuman: int, _han: int) -> String:
	if yakuman: return ("%d倍役満" % yakuman) if yakuman > 1 else "役満"
	if base >= 8000: return "数え役満"
	if base >= 6000: return "三倍満"
	if base >= 4000: return "倍満"
	if base >= 3000: return "跳満"
	if base >= 2000: return "満貫"
	return ""

static func _yakuhaiOf(k: int, ctx: Dictionary) -> int:
	return (1 if k >= 31 else 0) + (1 if k == ctx.roundWind else 0) + (1 if k == ctx.seatWind else 0)

## parts：符の内訳 [[名前, 符], ...]（足して切り上げる前のもの。点数表・和了画面で使う）
static func _finalize(st: Dictionary, yaku: Array, fu: int, ymList: Array, parts: Array = []) -> void:
	var r: Dictionary
	if ymList.size():
		var ys := []
		for n in ymList:
			ys.append([n, "役満"])
		r = {"yaku": ys, "han": 13 * ymList.size(), "fu": 0, "yakuman": ymList.size(), "yakuHan": 13}
	else:
		var yakuHan := 0
		for y in yaku:
			yakuHan += y[1]
		if yakuHan == 0:
			return
		var ys := yaku.duplicate()
		if st.doraN: ys.append(["ドラ", st.doraN])
		if st.akaN: ys.append(["赤ドラ", st.akaN])
		if st.riichi and st.uraN: ys.append(["裏ドラ", st.uraN])
		r = {"yaku": ys, "han": yakuHan + st.doraN + st.akaN + (st.uraN if st.riichi else 0), "fu": fu, "yakuman": 0, "yakuHan": yakuHan, "fuParts": parts}
	r.base = baseFrom(r.han, r.fu, r.yakuman)
	r.limit = limitName(r.base, r.yakuman, r.han)
	var best = st.best
	if best == null or r.base > best.base or (r.base == best.base and r.han > best.han):
		st.best = r

# c14: 手の中の牌（和了牌を含む）。鳴いた面子は ctx.melds
# ctx: {isTsumo, riichi, ippatsu, haitei, houtei, rinshan, chankan, seatWind, roundWind, dora:[], ura:[], melds:[], aka: 赤5の枚数}
# 役が無ければ null。戻り値 {yaku:[[名前, 翻 or '役満']], han, fu, yakuman, yakuHan, base, limit}
static func evalWin(c14: Array, win: int, ctx: Dictionary):
	var melds: Array = ctx.get("melds", [])
	if melds == null: melds = []
	var menzen := isMenzen(melds)
	var isTsumo: bool = ctx.get("isTsumo", false)
	var tiles := []
	for k in 34:
		for n in c14[k]:
			tiles.append(k)
	for m in melds:
		tiles.append_array(m.tiles)
	var allHonor := true
	var allTerm := true
	var allYao := true
	var allGreen := true
	var anyYao := false
	var hasHonor := false
	var suits := {}
	for t in tiles:
		if not isHonor(t): allHonor = false
		if not isTerm(t): allTerm = false
		if isYao(t): anyYao = true
		else: allYao = false
		if not GREEN.has(t): allGreen = false
		if isHonor(t): hasHonor = true
		else: suits[t / 9] = true
	var all := counts(tiles)
	var doraN := 0
	for d in ctx.get("dora", []):
		doraN += all[doraOf(d)]
	var uraN := 0
	var ura = ctx.get("ura", [])
	if ura == null: ura = []
	for d in ura:
		uraN += all[doraOf(d)]
	var kanN := 0
	for m in melds:
		if isKanMeld(m): kanN += 1

	var common := []
	if ctx.get("riichi", false): common.append(["立直", 1])
	if ctx.get("ippatsu", false): common.append(["一発", 1])
	if isTsumo and menzen: common.append(["門前清自摸和", 1])
	if ctx.get("rinshan", false): common.append(["嶺上開花", 1])
	if ctx.get("chankan", false): common.append(["槍槓", 1])
	if ctx.get("haitei", false): common.append(["海底摸月", 1])
	if ctx.get("houtei", false): common.append(["河底撈魚", 1])
	if not anyYao: common.append(["断么九", 1])
	if suits.size() == 1 and not hasHonor: common.append(["清一色", 6 if menzen else 5])
	elif suits.size() == 1 and hasHonor: common.append(["混一色", 3 if menzen else 2])
	if allYao and not allHonor and not allTerm: common.append(["混老頭", 2])
	if kanN == 3: common.append(["三槓子", 2])
	var commonYM := []
	if allHonor: commonYM.append("字一色")
	if allGreen: commonYM.append("緑一色")
	if allTerm: commonYM.append("清老頭")
	if kanN == 4: commonYM.append("四槓子")

	var st := {"best": null, "doraN": doraN, "akaN": int(ctx.get("aka", 0)), "uraN": uraN, "riichi": bool(ctx.get("riichi", false))}

	if not melds.size() and isKokushi(c14): _finalize(st, [], 0, ["国士無双"])
	if not melds.size() and isChiitoi(c14):
		if allHonor: _finalize(st, [], 0, ["字一色"])
		else:
			var y7 := common.duplicate()
			y7.append(["七対子", 2])
			_finalize(st, y7, 25, [], [["七対子", 25]])
	# 鳴いた面子：open=明刻・明槓・チー、kan=槓子
	var fixed := []
	for m in melds:
		fixed.append({"t": "seq" if m.type == "chi" else "tri", "k": m.tiles[0], "open": m.type != "ankan", "kan": isKanMeld(m)})
	for d in allDecomps(c14.duplicate()):
		var opts := []
		if d.pair == win: opts.append({"idx": -1, "wait": "tanki"})
		for idx in d.ms.size():
			var m = d.ms[idx]
			if m.t == "tri" and m.k == win: opts.append({"idx": idx, "wait": "shanpon"})
			if m.t == "seq" and win >= m.k and win <= m.k + 2:
				var w: String
				if win == m.k + 1: w = "kanchan"
				elif win == m.k: w = "penchan" if m.k % 9 == 6 else "ryanmen"
				else: w = "penchan" if m.k % 9 == 0 else "ryanmen"
				opts.append({"idx": idx, "wait": w})
		for o in opts:
			# ロンで完成させた刻子は明刻あつかい
			var groups := []
			for idx in d.ms.size():
				var m = d.ms[idx]
				groups.append({"t": m.t, "k": m.k, "open": m.t == "tri" and not isTsumo and o.wait == "shanpon" and idx == o.idx, "kan": false})
			groups.append_array(fixed)
			var tris := []
			var seqs := []
			for g in groups:
				if g.t == "tri": tris.append(g)
				else: seqs.append(g)
			var anko := 0
			var triK := {}   # 挿入順を保つ集合
			for g in tris:
				if not g.open: anko += 1
				triK[g.k] = true
			var ym := commonYM.duplicate()
			if anko == 4: ym.append("四暗刻")
			if triK.has(31) and triK.has(32) and triK.has(33): ym.append("大三元")
			var windTri := 0
			for k in [27, 28, 29, 30]:
				if triK.has(k): windTri += 1
			if windTri == 4: ym.append("大四喜")
			elif windTri == 3 and d.pair >= 27 and d.pair <= 30: ym.append("小四喜")
			if ym.size():
				_finalize(st, [], 0, ym)
				continue

			var y := common.duplicate()
			var pairYakuhai := _yakuhaiOf(d.pair, ctx) > 0
			var pinfu: bool = menzen and seqs.size() == 4 and not pairYakuhai and o.wait == "ryanmen"
			if pinfu: y.append(["平和", 1])
			if menzen:
				var seqCount := {}
				for g in seqs:
					seqCount[g.k] = seqCount.get(g.k, 0) + 1
				var peiko := 0
				for n in seqCount.values():
					peiko += n / 2
				if peiko == 2: y.append(["二盃口", 3])
				elif peiko == 1: y.append(["一盃口", 1])
			for k in triK:
				if k == 31: y.append(["役牌 白", 1])
				if k == 32: y.append(["役牌 發", 1])
				if k == 33: y.append(["役牌 中", 1])
				if k == ctx.roundWind: y.append(["場風 " + HONOR[k - 27], 1])
				if k == ctx.seatWind: y.append(["自風 " + HONOR[k - 27], 1])
			var seqK := {}
			for g in seqs:
				seqK[g.k] = true
			for n in 7:
				if seqK.has(n) and seqK.has(9 + n) and seqK.has(18 + n):
					y.append(["三色同順", 2 if menzen else 1]); break
			for s in 3:
				if seqK.has(s * 9) and seqK.has(s * 9 + 3) and seqK.has(s * 9 + 6):
					y.append(["一気通貫", 2 if menzen else 1]); break
			if tris.size() == 4: y.append(["対々和", 2])
			if anko == 3: y.append(["三暗刻", 2])
			for n in 9:
				if triK.has(n) and triK.has(9 + n) and triK.has(18 + n):
					y.append(["三色同刻", 2]); break
			var dragonTri := 0
			for k in [31, 32, 33]:
				if triK.has(k): dragonTri += 1
			if dragonTri == 2 and d.pair >= 31: y.append(["小三元", 2])
			if not allYao and seqs.size() > 0:
				var groupHasYao := isYao(d.pair)
				for g in groups:
					var ok: bool = isYao(g.k) if g.t == "tri" else (g.k % 9 == 0 or g.k % 9 == 6)
					if not ok: groupHasYao = false
				if groupHasYao:
					if hasHonor: y.append(["混全帯么九", 2 if menzen else 1])
					else: y.append(["純全帯么九", 3 if menzen else 2])
			var fu: int
			var parts := [["副底", 20]]
			if pinfu:
				fu = 20 if isTsumo else 30
				if not isTsumo: parts.append(["門前ロン", 10])
				else: parts.append(["平和ツモ（ツモの2符なし）", 0])
			else:
				fu = 20 + (2 if isTsumo else (10 if menzen else 0))
				if isTsumo: parts.append(["ツモ", 2])
				elif menzen: parts.append(["門前ロン", 10])
				for g in tris:
					var f := 4 if isYao(g.k) else 2
					if not g.open: f *= 2
					if g.kan: f *= 4
					fu += f
					parts.append(["%sの%s%s" % [tileName(g.k), "明" if g.open else "暗", "槓" if g.kan else "刻"], f])
				var pf := 2 * _yakuhaiOf(d.pair, ctx)
				fu += pf
				if pf: parts.append(["雀頭 %s（役牌）" % tileName(d.pair), pf])
				if o.wait == "kanchan" or o.wait == "penchan" or o.wait == "tanki":
					fu += 2
					parts.append([{"kanchan": "嵌張待ち", "penchan": "辺張待ち", "tanki": "単騎待ち"}[o.wait], 2])
				if fu <= 20: parts.append(["鳴いた平和形は30符", 10])
				fu = maxi(30, int(ceil(fu / 10.0)) * 10)   # 鳴いた平和形（喰い平和）は30符
			_finalize(st, y, fu, [], parts)
	return st.best
