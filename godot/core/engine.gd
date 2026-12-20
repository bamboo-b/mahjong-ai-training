# ===== 麻雀エンジン（東風戦・鳴きあり・赤ドラあり／なし）。web/engine.js の Game を移したもの =====
# メソッド名・フィールド名・イベントの形は engine.js と同じ。UI は web/ui.js をそのまま追える。
#
# 使い方:
#   var G := MjGame.new({ humanSeat = 0, names = [...], hooks = {
#       render = func(): ...,                       # 盤面が変わるたびに呼ばれる
#       sleep  = func(): await ...,                 # AI の手番の「間」。コルーチンでよい
#       human  = func(kind, data): return act,      # 人の判断。コルーチンでよい
#       ai     = func(p, kind, data): return act }, # 外部AI（任意）。null を返すと内蔵AIが打つ
#     rng = func(): return randf(),                 # 任意
#     walls = [[136枚], ...], startDealer = 0 })    # 任意（検証用の決め打ち）
#   while not G.over:
#       var res = await G.playHand()
#       G.advance(res)
class_name MjGame
extends RefCounted

const Mj = preload("res://core/mj.gd")

## 赤ドラ：各色の5に1枚ずつ。牌番号 k は普通の5と同じにして、赤かどうかは別に持つ
##   P.red[色]   手の中（ツモ牌を除く）の赤5の枚数
##   P.drawnRed  ツモ牌が赤5か
##   捨て牌 d.red / 副露 m.reds（枚数）・m.kRed（鳴いた牌が赤）・m.addRed（加槓の牌が赤）
## 山（wall / dead）の中だけは、赤5を k+100 で表す
const RED_FIVES := {4: 0, 13: 1, 22: 2}
var aka := true
var doraRed: Array = []

static func redSuit(k) -> int:
	return RED_FIVES.get(k, -1) if k != null else -1

## 手の中の牌（昇順）のそれぞれが赤か（同じ5が何枚あっても、先頭から赤の枚数ぶん）
static func handRedFlags(P: Dictionary) -> Array:
	var left: Array = P.get("red", [0, 0, 0]).duplicate()
	var out := []
	for k in P.hand:
		var s := redSuit(k)
		if s >= 0 and left[s] > 0:
			left[s] -= 1
			out.append(true)
		else:
			out.append(false)
	return out

## 手の中（ツモ牌も）と副露にある赤5の枚数
static func redCount(P: Dictionary, withDrawn: bool) -> int:
	var n := 0
	for x in P.get("red", [0, 0, 0]): n += x
	if withDrawn and P.get("drawnRed", false): n += 1
	for m in P.get("melds", []): n += int(m.get("reds", 0))
	return n

var humanSeat: int
var hooks: Dictionary
var names: Array
var rng: Callable
var walls = null
var wallsUsed := 0
var fixedStartDealer = null

var players: Array = []
var kyoku := 0
var honba := 0
var sticks := 0
var startDealer := 0
var over := false

var dead: Array = []
var wall: Array = []
var doraInds: Array = []
var uraInds: Array = []
var uraRed: Array = []        ## 裏ドラ表示牌が赤5か
var kans := 0
var doraAtDiscard := false
var doraAtTsumo := false
var seq := 0
var log: Array = []
var turn := 0
var lastDiscard = null
var events: Array = []

var dealer: int:
	get: return (startDealer + kyoku) % 4
## 場風（東=27・南=28）。kyoku は東1局=0 から通しで数える（南1局=4）
var roundWind: int:
	get: return 27 + kyoku / 4
var length := 1  ## 1=東風戦、2=半荘戦（東南戦）
## 雀魂式の終わり方：予定の局が終わって誰も 30,000 点に届いていなければ次の場へ（東風→南入、半荘→西入）。
## 延長の場はサドンデス（誰かが 30,000 点以上になった局で終わり、延長は1場まで）。
## オーラス（延長中も）で親が連荘になったとき、親がトップで 30,000 点以上なら終わり（和了止め・聴牌止め）。
## false なら予定の局で必ず終わる（JS 版と同じ。突き合わせテストはこちら）
var extend := false
const RETURN_PTS := 30000
var doraInd: int:
	get: return doraInds[0]

func _init(opts: Dictionary = {}) -> void:
	humanSeat = opts.get("humanSeat", -1)
	var h = opts.get("hooks", {})
	hooks = h if h != null else {}
	names = opts.get("names", ["A", "B", "C", "D"])
	var r = opts.get("rng", null)
	rng = r if r is Callable else func() -> float: return randf()
	# 検証用：決め打ちの山（シャッフル後の136枚の配列を局ごとに1つ）と起家。無ければ rng で決める
	walls = opts.get("walls", null)
	fixedStartDealer = opts.get("startDealer", null)
	aka = opts.get("aka", true)
	length = opts.get("length", 1)
	extend = opts.get("extend", false)
	reset()

func reset() -> void:
	players = []
	for i in 4:
		players.append({"name": names[i], "score": 25000})
	kyoku = 0; honba = 0; sticks = 0
	startDealer = int(fixedStartDealer) if fixedStartDealer != null else floori(rng.call() * 4)
	over = false

func seatWind(p: int) -> int:
	return 27 + ((p - dealer + 4) % 4)

func _hook(name: String):
	var f = hooks.get(name)
	return f if f is Callable and f.is_valid() else null

func _render() -> void:
	var f = _hook("render")
	if f != null: f.call()

func setupHand() -> void:
	var w := []
	if walls != null:
		if wallsUsed >= walls.size(): push_error("opts.walls ran out"); assert(false, "opts.walls ran out")
		for k in walls[wallsUsed]:
			w.append(int(k))
		wallsUsed += 1
	else:
		for k in 34:
			for n in 4:
				w.append(k + 100 if aka and n == 0 and RED_FIVES.has(k) else k)
		for i in range(w.size() - 1, 0, -1):
			var j := floori(rng.call() * (i + 1))
			var t = w[i]; w[i] = w[j]; w[j] = t
	# 王牌14枚：0〜3 が嶺上牌、4,6,8… がドラ表示牌、5,7,9… が裏ドラ表示牌
	dead = w.slice(0, 14); wall = w.slice(14)
	doraInds = [dead[4] % 100]; uraInds = [dead[5] % 100]; doraRed = [dead[4] >= 100]; uraRed = [dead[5] >= 100]
	kans = 0; doraAtDiscard = false; doraAtTsumo = false
	seq = 0; log = []; turn = dealer; lastDiscard = null
	for P in players:
		var hand := []
		P.red = [0, 0, 0]
		for v in wall.slice(0, 13):
			if v >= 100: P.red[redSuit(v - 100)] += 1
			hand.append(v % 100)
		wall = wall.slice(13)
		hand.sort()
		P.hand = hand; P.drawnRed = false
		P.drawn = null; P.discards = []; P.melds = []; P.kuikae = null
		P.riichi = false; P.ippatsu = false
		P.riichiFuriten = false; P.tempFuriten = false; P.riichiSeq = -1
	# 局内のイベント記録（エンジンの席番号・牌番号のまま。mjai への変換は mjai.gd）
	var scores := []
	var hands := []
	var reds := []
	for P in players:
		scores.append(P.score); hands.append(P.hand.duplicate()); reds.append(handRedFlags(P))
	events = [{"type": "start_kyoku", "kyoku": kyoku, "honba": honba, "sticks": sticks,
		"dealer": dealer, "doraInd": doraInds[0], "doraRed": doraRed[0], "scores": scores, "hands": hands, "reds": reds}]

func revealDora() -> void:
	var n := doraInds.size()
	doraInds.append(dead[4 + 2 * n] % 100); uraInds.append(dead[5 + 2 * n] % 100); doraRed.append(dead[4 + 2 * n] >= 100); uraRed.append(dead[5 + 2 * n] >= 100)
	events.append({"type": "dora", "k": dead[4 + 2 * n] % 100, "red": dead[4 + 2 * n] >= 100})

func visibleCounts(pi: int) -> Array:
	var v := []
	v.resize(34); v.fill(0)
	var P = players[pi]
	for k in P.hand: v[k] += 1
	if P.drawn != null: v[P.drawn] += 1
	for Q in players:
		for d in Q.discards:
			if not d.get("called", false): v[d.k] += 1
		for m in Q.melds:
			for k in m.tiles: v[k] += 1
	for k in doraInds: v[k] += 1
	return v

func danger(k: int, r: int, viewer: int) -> int:
	var R = players[r]
	var safe := {}
	for d in R.discards: safe[d.k] = true
	for e in log:
		if e.seq > R.riichiSeq and e.p != r: safe[e.k] = true
	if safe.has(k): return 0
	if k >= 27:
		var v: int = visibleCounts(viewer)[k]
		return 1 if v >= 3 else (3 if v == 2 else 5)
	var n := k % 9
	var b := k - n
	if n == 0: return 1 if safe.has(b + 3) else 6
	if n == 8: return 1 if safe.has(b + 5) else 6
	if n == 1 or n == 7: return 2 if safe.has(b + 4) else 7
	if n == 2: return 2 if safe.has(b + 5) else 8
	if n == 6: return 2 if safe.has(b + 3) else 8
	var a := safe.has(b + n - 3)
	var bb := safe.has(b + n + 3)
	return 3 if (a and bb) else (6 if (a or bb) else 9)

func keepValue(k: int, pi: int, c: Array) -> float:
	if k >= 27:
		var yak := k >= 31 or k == roundWind or k == seatWind(pi)
		if yak: return 4.0 if c[k] >= 2 else 1.5
		return 2.0 if c[k] >= 2 else 0.0
	var n := k % 9
	return 1.0 if (n == 0 or n == 8) else (2.0 if (n == 1 or n == 7) else 3.0)

func tilesOf(P: Dictionary) -> Array:
	var t: Array = P.hand.duplicate()
	if P.drawn != null: t.append(P.drawn)
	return t

func canDiscard(P: Dictionary, k: int) -> bool:
	return not (P.kuikae != null and P.kuikae.has(k))

func canRiichiNow(P: Dictionary) -> bool:
	return not P.riichi and P.drawn != null and Mj.isMenzen(P.melds) and P.score >= 1000 and wall.size() >= 4

# JS の安定ソート＋比較関数と同じ順になるよう、同点は牌番号の小さい順（opts は牌番号順に作るため）
static func _attackCmp(a: Dictionary, b: Dictionary) -> float:
	if a.esh != b.esh: return a.esh - b.esh
	if a.uk != b.uk: return b.uk - a.uk
	if a.keep != b.keep: return a.keep - b.keep
	if a.danger != b.danger: return a.danger - b.danger
	return a.k - b.k

static func _defenseCmp(a: Dictionary, b: Dictionary) -> float:
	if a.danger != b.danger: return a.danger - b.danger
	if a.esh != b.esh: return a.esh - b.esh
	if a.uk != b.uk: return b.uk - a.uk
	if a.keep != b.keep: return a.keep - b.keep
	return a.k - b.k

func analyze(pi: int) -> Dictionary:
	var P = players[pi]
	var c := Mj.counts(tilesOf(P))
	var vis := visibleCounts(pi)
	var riichiOpps := []
	for i in 4:
		if i != pi and players[i].riichi: riichiOpps.append(i)
	var opts := []
	for k in 34:
		if c[k] == 0 or not canDiscard(P, k): continue
		c[k] -= 1
		var sh := Mj.shanten(c)
		var uk := 0
		var ukTiles := []
		for t in 34:
			var left: int = 4 - vis[t]
			if left <= 0 or c[t] >= 4: continue
			c[t] += 1
			var s2 := Mj.shanten(c)
			c[t] -= 1
			if s2 < sh:
				uk += left; ukTiles.append(t)
		var isolated := false
		if c[k] == 0:
			isolated = true
			if k < 27:
				for d in [-2, -1, 1, 2]:
					var t: int = k + d
					if t >= 0 and t < 27 and t / 9 == k / 9 and c[t] > 0:
						isolated = false; break
		c[k] += 1
		var dg := 0
		for r in riichiOpps:
			dg = maxi(dg, danger(k, r, pi))
		var esh := 1 if (sh == 0 and uk == 0) else sh
		opts.append({"k": k, "sh": sh, "esh": esh, "uk": uk, "ukTiles": ukTiles, "danger": dg, "isolated": isolated, "keep": keepValue(k, pi, c)})
	var sorted := opts.duplicate()
	sorted.sort_custom(func(a, b): return _attackCmp(a, b) < 0)
	var attack = sorted[0]
	var defense := false
	if riichiOpps.size() and not P.riichi:
		if attack.esh >= 2: defense = true
		elif attack.esh == 1 and attack.danger >= 6: defense = true
		elif attack.esh == 0 and attack.danger >= 8 and attack.uk <= 2: defense = true
	if defense: opts.sort_custom(func(a, b): return _defenseCmp(a, b) < 0)
	else: opts = sorted
	var curSh := Mj.shanten(c)
	var canRiichi := false
	if canRiichiNow(P):
		for o in opts:
			if o.sh == 0: canRiichi = true; break
	return {"opts": opts, "defense": defense, "curSh": curSh, "riichiOpps": riichiOpps, "canRiichi": canRiichi}

func aiDiscard(p: int) -> Dictionary:
	var P = players[p]
	if P.riichi: return {"type": "discard", "k": P.drawn, "red": P.drawnRed}
	var A := analyze(p)
	var best = A.opts[0]
	var riichi: bool = best.esh == 0 and canRiichiNow(P)
	return {"type": "discard", "k": best.k, "riichi": riichi}

# 内蔵AIの鳴き：役牌のポンだけする（サーバーが使えないときの代役）
func aiCall(q: int, k: int, o: Dictionary):
	var yakuhai := k >= 31 or k == roundWind or k == seatWind(q)
	return {"type": "pon", "consumed": [k, k]} if (o.pon and yakuhai) else null

# 自分の手番にできるカン（ツモ牌が海底のときや、カンが4回出たあとはできない）
func kanOptions(p: int) -> Array:
	var P = players[p]
	if P.drawn == null or wall.size() == 0 or kans >= 4: return []
	var c := Mj.counts(tilesOf(P))
	var out := []
	if P.riichi:
		if c[P.drawn] == 4 and riichiAnkanOK(P.hand, P.drawn): out.append({"type": "ankan", "k": P.drawn})
		return out
	for k in 34:
		if c[k] == 4: out.append({"type": "ankan", "k": k})
	for m in P.melds:
		if m.type == "pon" and c[m.k] != 0: out.append({"type": "kakan", "k": m.k})
	return out

# リーチ後の暗槓：待ちが変わらず、どの和了形でも k が刻子のときだけ
func riichiAnkanOK(hand13: Array, k: int) -> bool:
	var c := Mj.counts(hand13)
	var w := Mj.waitsOf(c.duplicate())
	if not w.size(): return false
	var c2 := c.duplicate()
	c2[k] -= 3
	var w2 := Mj.waitsOf(c2.duplicate())
	if w != w2: return false
	for x in w:
		var c3 := c.duplicate()
		c3[x] += 1
		for d in Mj.allDecomps(c3):
			var has := false
			for m in d.ms:
				if m.t == "tri" and m.k == k: has = true; break
			if not has: return false
	return true

# 他家の打牌 k に対して q ができる鳴き。できなければ null。{pon, kan, chi:[[2枚], ...]}
func callOptions(q: int, d: int, k: int):
	var Q = players[q]
	if q == d or Q.riichi or wall.size() == 0: return null
	var c := Mj.counts(Q.hand)
	var o := {"pon": false, "kan": false, "chi": []}
	if c[k] >= 2 and _hasDiscard(c, k, "pon", [k, k]): o.pon = true
	if c[k] >= 3 and kans < 4: o.kan = true
	if q == (d + 1) % 4 and k < 27:
		for v in ["low", "mid", "high"]:
			var cs := Mj.chiConsumed(k, v)
			var bad := false
			for t in cs:
				if t < 0 or t >= 27 or t / 9 != k / 9 or c[t] == 0: bad = true; break
			if bad: continue
			if _hasDiscard(c, k, "chi", cs): o.chi.append(cs)
	return o if (o.pon or o.kan or o.chi.size()) else null

# 鳴いたあと、喰い替えにならない牌が1枚は残ること
func _hasDiscard(c: Array, k: int, type: String, consumed: Array) -> bool:
	var c2 := c.duplicate()
	for t in consumed: c2[t] -= 1
	var ng := Mj.kuikaeOf(type, k, consumed)
	for t in 34:
		if c2[t] > 0 and not ng.has(t): return true
	return false

# 外部AIや人の行動を検証する。不正なら null（内蔵AIで代わりに打つ）
func checkAiAct(p: int, a):
	if a == null or not (a is Dictionary): return null
	var P = players[p]
	var ak = a.get("k")
	if a.type == "kan":
		var ks := kanOptions(p)
		for x in ks:
			if ak != null and x.k == ak: return x
		return ks[0] if ks.size() else null
	if a.type == "ankan" or a.type == "kakan":
		for x in kanOptions(p):
			if x.type == a.type and ak != null and x.k == ak: return x
		return null
	if a.type != "discard": return null
	var tiles := tilesOf(P)
	if ak == null or not tiles.has(ak) or not canDiscard(P, ak): return null
	if P.riichi and ak != P.drawn: return null
	var riichi := bool(a.get("riichi", false))
	if riichi:
		var c := Mj.counts(tiles)
		c[ak] -= 1
		if not canRiichiNow(P) or Mj.shanten(c) != 0: riichi = false
	return {"type": "discard", "k": ak, "riichi": riichi, "red": a.get("red")}

func checkCall(o: Dictionary, a):
	if a == null or not (a is Dictionary): return null
	if a.type == "pon" and o.pon: return {"type": "pon"}
	if a.type == "daiminkan" and o.kan: return {"type": "daiminkan"}
	if a.type == "chi" and a.get("consumed") != null:
		var want: Array = a.consumed.duplicate()
		want.sort()
		for x in o.chi:
			if x == want: return {"type": "chi", "consumed": x}
	return null

func ctxFor(p: int, isTsumo: bool, extra: Dictionary = {}) -> Dictionary:
	var P = players[p]
	var rinshan := bool(extra.get("rinshan", false))
	return {"isTsumo": isTsumo, "riichi": P.riichi, "ippatsu": P.riichi and P.ippatsu,
		"haitei": isTsumo and not rinshan and wall.size() == 0, "houtei": not isTsumo and wall.size() == 0,
		"rinshan": rinshan, "chankan": bool(extra.get("chankan", false)), "melds": P.melds,
		"seatWind": seatWind(p), "roundWind": roundWind, "dora": doraInds, "ura": uraInds if P.riichi else [],
		"aka": redCount(P, isTsumo) + (1 if extra.get("winRed", false) else 0)}

func tsumoEval(p: int, rinshan: bool = false):
	var P = players[p]
	if P.drawn == null: return null
	var c := Mj.counts(tilesOf(P))
	if not Mj.isAgari(c): return null
	return Mj.evalWin(c, P.drawn, ctxFor(p, true, {"rinshan": rinshan}))

func ronEval(q: int, k: int, chankan: bool = false, red: bool = false):
	var Q = players[q]
	var c := Mj.counts(Q.hand)
	var w := Mj.waitsOf(c)
	if not w.has(k): return null
	if Q.riichiFuriten or Q.tempFuriten: return null
	for x in w:
		for d in Q.discards:
			if d.k == x: return null
	c[k] += 1
	return Mj.evalWin(c, k, ctxFor(q, false, {"chankan": chankan, "winRed": red}))

## red: 赤5を切るか（null なら、普通の5があればそちらを切る）
func discard(p: int, k: int, riichi: bool = false, red = null) -> bool:
	var P = players[p]
	var s := redSuit(k)
	var handN: int = P.hand.count(k)
	var handRed: int = P.red[s] if s >= 0 else 0
	var drawnIs: bool = P.drawn != null and P.drawn == k
	var wantRed: bool
	if red != null: wantRed = bool(red)
	else: wantRed = not ((drawnIs and not P.drawnRed) or handN > handRed)
	if P.riichi and drawnIs: wantRed = P.drawnRed  # リーチ後はツモ切りだけ
	var fromHandOK: bool = handN > 0 and (handRed > 0 if wantRed else handN > handRed)
	var tsumogiri: bool
	if drawnIs and P.drawnRed == wantRed: tsumogiri = true
	elif fromHandOK: tsumogiri = false
	elif drawnIs:
		tsumogiri = true; wantRed = P.drawnRed
	else:
		tsumogiri = false; wantRed = not wantRed
	var isRed: bool = wantRed and s >= 0
	if not tsumogiri:
		P.hand.remove_at(P.hand.find(k))
		if isRed: P.red[s] -= 1
		if P.drawn != null:
			P.hand.append(P.drawn)
			if P.drawnRed: P.red[redSuit(P.drawn)] += 1
		P.hand.sort()
	P.drawn = null; P.drawnRed = false; P.kuikae = null
	var declared: bool = riichi and not P.riichi
	if declared:
		P.riichi = true; P.ippatsu = true; P.riichiSeq = seq; events.append({"type": "reach", "p": p})
	elif P.riichi: P.ippatsu = false
	# 大明槓・加槓の新ドラは、嶺上牌を切るときにめくる
	if doraAtDiscard:
		doraAtDiscard = false; revealDora()
	events.append({"type": "dahai", "p": p, "k": k, "tsumogiri": tsumogiri, "red": isRed})
	P.tempFuriten = false
	P.discards.append({"k": k, "riichi": declared, "tsumogiri": tsumogiri, "red": isRed})
	log.append({"p": p, "k": k, "seq": seq}); seq += 1
	lastDiscard = {"p": p, "idx": P.discards.size() - 1}
	return declared

func breakIppatsu() -> void:
	for P in players: P.ippatsu = false

# 他家の打牌を鳴く（チー・ポン・大明槓）
func doCall(q: int, d: int, k: int, type: String, consumed: Array) -> void:
	var Q = players[q]
	var D = players[d]
	# 赤5を持っていれば、鳴きに使う（翻が増えるので）
	var cred := []
	for t in consumed:
		Q.hand.remove_at(Q.hand.find(t))
		var s := redSuit(t)
		var r: bool = s >= 0 and Q.red[s] > 0
		if r: Q.red[s] -= 1
		cred.append(r)
	var dd = D.discards[D.discards.size() - 1]
	dd.called = true
	var kRed: bool = dd.get("red", false)
	var mt := consumed.duplicate()
	mt.append(k); mt.sort()
	Q.melds.append({"type": type, "tiles": mt, "k": k, "from": d, "reds": cred.count(true) + (1 if kRed else 0), "kRed": kRed})
	Q.kuikae = null if type == "daiminkan" else Mj.kuikaeOf(type, k, consumed)
	lastDiscard = null
	breakIppatsu()
	events.append({"type": type, "p": q, "from": d, "k": k, "consumed": consumed.duplicate(), "consumedRed": cred, "red": kRed})
	if type == "daiminkan":
		kans += 1
		if doraAtDiscard: doraAtTsumo = true
		doraAtDiscard = true

# 自分の手番のカン（暗槓・加槓）
func doSelfKan(p: int, type: String, k: int) -> void:
	var P = players[p]
	var h := tilesOf(P)
	h.sort()
	if P.drawnRed: P.red[redSuit(P.drawn)] += 1
	P.hand = h; P.drawn = null; P.drawnRed = false
	breakIppatsu(); kans += 1
	var s := redSuit(k)
	if type == "ankan":
		for n in 4: P.hand.remove_at(P.hand.find(k))
		var reds: int = P.red[s] if s >= 0 else 0
		if s >= 0: P.red[s] = 0
		P.melds.append({"type": type, "tiles": [k, k, k, k], "k": k, "from": p, "reds": reds})
		if doraAtDiscard:
			doraAtDiscard = false; revealDora()
		var cr := []
		for n in 4: cr.append(n < reds)
		events.append({"type": type, "p": p, "consumed": [k, k, k, k], "consumedRed": cr})
		revealDora() # 暗槓の新ドラはすぐめくる
	else:
		P.hand.remove_at(P.hand.find(k))
		var addRed: bool = s >= 0 and P.red[s] > 0
		if addRed: P.red[s] -= 1
		var before := 0
		for m in P.melds:
			if m.type == "pon" and m.k == k:
				before = int(m.get("reds", 0))
				m.type = "kakan"; m.tiles.append(k); m.added = k
				m.addRed = addRed; m.reds = before + (1 if addRed else 0)
				break
		var cr := []
		for n in 3: cr.append(n < before)
		events.append({"type": type, "p": p, "k": k, "consumed": [k, k, k], "consumedRed": cr, "red": addRed})
		if doraAtDiscard: doraAtTsumo = true
		doraAtDiscard = true

# ---- 並行して待つ（JS の Promise.all 相当）。各 Callable はコルーチンでもよい ----
class _Join extends RefCounted:
	signal done
	var results := []
	var left := 0
	func run(i: int, f: Callable) -> void:
		results[i] = await f.call()
		left -= 1
		if left == 0: done.emit()

static func _all(fs: Array) -> Array:
	if fs.is_empty(): return []
	var j := _Join.new()
	j.results.resize(fs.size()); j.left = fs.size()
	for i in fs.size(): j.run(i, fs[i])
	if j.left > 0: await j.done
	return j.results

# 1局を打つ。戻り値は winRon / winTsumo / ryuukyoku の結果
func playHand() -> Dictionary:
	setupHand(); _render()
	if _hook("dealt") != null:   # 配牌の演出を待つ
		await _hook("dealt").call()
	var p := dealer
	var mode := "draw" # draw：山からツモ / rinshan：嶺上牌をツモ / call：鳴いたあと（ツモなしで切る）
	while true:
		var P = players[p]
		turn = p
		if mode == "draw":
			if wall.size() == 0: return ryuukyoku()
			var v = wall.pop_front()
			P.drawn = v % 100; P.drawnRed = v >= 100
		elif mode == "rinshan":
			P.drawn = dead[kans - 1] % 100; P.drawnRed = dead[kans - 1] >= 100
			dead[kans - 1] = -1  # 引いた嶺上牌（赤5の数え直しで二重に数えないように）
			dead.append(wall.pop_back()) # 王牌を14枚に保つため、山の最後の1枚を王牌へ回す
			if doraAtTsumo:
				doraAtTsumo = false; doraAtDiscard = false; revealDora(); doraAtDiscard = true
		if mode != "call": events.append({"type": "tsumo", "p": p, "k": P.drawn, "red": P.drawnRed})
		_render()
		var te = tsumoEval(p, mode == "rinshan")
		var kans_ := kanOptions(p)
		var act
		if p == humanSeat:
			act = await hooks.human.call("turn", {"tsumoEval": te, "kans": kans_, "afterCall": mode == "call"})
		elif te != null:
			var sl = _hook("sleep")
			if sl != null: await sl.call()
			act = {"type": "tsumo"}
		else:
			# hooks.ai があれば外部AI（Mortal）に聞く。待ち時間の演出と並行して問い合わせる
			var ai = _hook("ai")
			var sl = _hook("sleep")
			# JS と同じく、先に AI へ問い合わせを投げてから sleep を始める
			var fs := []
			var pp := p
			if (not P.riichi or kans_.size()) and ai != null:
				fs.append(func(): return await ai.call(pp, "turn", null))
			else:
				fs.append(func(): return null)
			fs.append(sl if sl != null else func(): return null)
			var got := await _all(fs)
			var ext = got[0]
			act = checkAiAct(p, ext)
			if act == null: act = aiDiscard(p)
		if act.type == "tsumo": return winTsumo(p, te)
		if act.type == "ankan" or act.type == "kakan":
			doSelfKan(p, act.type, act.k); _render()
			if act.type == "kakan":
				var r = await checkRon(p, act.k, true, bool(events[events.size() - 1].get("red", false))) # 槍槓
				if r != null: return r
			mode = "rinshan"; continue
		var declared := discard(p, act.k, bool(act.get("riichi", false)), act.get("red"))
		_render()
		if declared and _hook("riichi") != null:   # リーチの演出（カットイン）を待つ
			await _hook("riichi").call(p)
		var ron = await checkRon(p, act.k, false, bool(P.discards[P.discards.size() - 1].red))
		if ron != null: return ron
		if declared:
			P.score -= 1000; sticks += 1; events.append({"type": "reach_accepted", "p": p}); _render()
		var call = await checkCalls(p, act.k)
		if call != null:
			doCall(call.q, p, act.k, call.type, call.consumed)
			_render()
			p = call.q; mode = "rinshan" if call.type == "daiminkan" else "call"
			continue
		p = (p + 1) % 4; mode = "draw"
	return {}

func checkRon(d: int, k: int, chankan: bool = false, red: bool = false):
	for i in range(1, 4):
		var q := (d + i) % 4
		var ev = ronEval(q, k, chankan, red)
		if ev == null: continue
		if q == humanSeat:
			var a = await hooks.human.call("ron", {"ev": ev, "k": k, "from": d, "chankan": chankan})
			if a != null and a.type == "ron": return winRon(q, d, k, ev, red)
			var Q = players[q]
			if Q.riichi: Q.riichiFuriten = true
			else: Q.tempFuriten = true
		else: return winRon(q, d, k, ev, red)
	return null

# 打牌 k を鳴く人を決める。ポン・カンがチーより優先。{q, type, consumed} か null
func checkCalls(d: int, k: int):
	var fs := []
	for i in [1, 2, 3]:
		var q: int = (d + i) % 4
		var o = callOptions(q, d, k)
		if o == null: continue
		fs.append(func(): return await _decideCall(q, d, k, o))
	if fs.is_empty(): return null
	var decided := await _all(fs)
	var got := []
	for x in decided:
		if x != null: got.append(x)
	for x in got:
		if x.type != "chi": return x
	return got[0] if got.size() else null

func _decideCall(q: int, d: int, k: int, o: Dictionary):
	var a
	if q == humanSeat:
		a = checkCall(o, await hooks.human.call("call", {"k": k, "from": d, "opts": o}))
	else:
		var ai = _hook("ai")
		var ext = (await ai.call(q, "call", {"k": k, "from": d, "opts": o})) if ai != null else null
		# 外部AIが「鳴かない」と答えたらそれに従う。答えられなかったときだけ内蔵AIが決める
		a = checkCall(o, ext) if ext != null else checkCall(o, aiCall(q, k, o))
	if a == null: return null
	var consumed: Array
	if a.type == "chi": consumed = a.consumed
	elif a.type == "pon": consumed = [k, k]
	else: consumed = [k, k, k]
	return {"q": q, "type": a.type, "consumed": consumed}

func _meldsCopy(P: Dictionary) -> Array:
	var out := []
	for m in P.melds: out.append(m.duplicate())
	return out

func winRon(q: int, d: int, k: int, ev: Dictionary, red: bool = false) -> Dictionary:
	var dealerWin := q == dealer
	var pay := Mj.ceil100(ev.base * (6 if dealerWin else 4)) + 300 * honba
	var ch := [0, 0, 0, 0]
	ch[d] -= pay; ch[q] += pay + sticks * 1000
	var Q = players[q]
	var res := {"type": "ron", "winner": q, "from": d, "win": k, "winRed": red, "ev": ev, "hand": Q.hand.duplicate(),
		"handRed": handRedFlags(Q), "melds": _meldsCopy(Q),
		"changes": ch, "sticks": sticks, "points": pay - 300 * honba}
	events.append({"type": "hora", "p": q, "from": d, "deltas": ch.duplicate()})
	apply(ch); sticks = 0
	return res

func winTsumo(p: int, ev: Dictionary) -> Dictionary:
	var P = players[p]
	var dealerWin := p == dealer
	var h := honba
	var ch := [0, 0, 0, 0]
	var total := 0
	for i in 4:
		if i == p: continue
		var pay := (Mj.ceil100(ev.base * 2) if (dealerWin or i == dealer) else Mj.ceil100(ev.base)) + 100 * h
		ch[i] -= pay; total += pay
	ch[p] += total + sticks * 1000
	var res := {"type": "tsumo", "winner": p, "win": P.drawn, "winRed": P.drawnRed, "ev": ev, "hand": P.hand.duplicate(),
		"handRed": handRedFlags(P), "melds": _meldsCopy(P),
		"changes": ch, "sticks": sticks, "points": total - 300 * h}
	events.append({"type": "hora", "p": p, "from": p, "deltas": ch.duplicate()})
	apply(ch); sticks = 0
	return res

func ryuukyoku() -> Dictionary:
	var tenpai := []
	var n := 0
	for P in players:
		var t: bool = Mj.shanten(Mj.counts(P.hand)) == 0 and Mj.waitsOf(Mj.counts(P.hand)).size() > 0
		tenpai.append(t)
		if t: n += 1
	var ch := [0, 0, 0, 0]
	if n > 0 and n < 4:
		for i in 4:
			ch[i] = 3000 / n if tenpai[i] else -3000 / (4 - n)
	events.append({"type": "ryukyoku", "deltas": ch.duplicate()})
	apply(ch)
	var hands := []
	var melds := []
	var hreds := []
	for P in players:
		hands.append(P.hand.duplicate()); melds.append(_meldsCopy(P)); hreds.append(handRedFlags(P))
	return {"type": "draw", "tenpai": tenpai, "changes": ch, "hands": hands, "handReds": hreds, "melds": melds}

func apply(ch: Array) -> void:
	for i in 4: players[i].score += ch[i]

func advance(res: Dictionary) -> bool:
	var dl := dealer
	var renchan: bool
	if res.type == "draw":
		honba += 1; renchan = res.tenpai[dl]
	elif res.winner == dl:
		renchan = true; honba += 1
	else:
		renchan = false; honba = 0
	var before := kyoku
	if not renchan: kyoku += 1
	var last := 4 * length            # 予定の局数（東風 4・半荘 8）
	if not extend:
		if kyoku >= last: over = true
	elif before >= last - 1 and maxScore() >= RETURN_PTS:
		# 予定の局を打ち終えた（延長中も）／オーラスで親がトップのまま連荘
		if kyoku >= last or (renchan and rankOf(dl) == 0): over = true
	elif kyoku >= last + 4:
		over = true                   # 延長の場も打ち終えた
	for P in players:
		if P.score < 0: over = true
	return over

func maxScore() -> int:
	var m: int = players[0].score
	for P in players: m = maxi(m, P.score)
	return m

## 順位（0 が 1 位）。同点は起家に近い席が上
func rankOf(p: int) -> int:
	var r := 0
	for q in 4:
		if q == p: continue
		var sq: int = players[q].score
		var sp: int = players[p].score
		if sq > sp or (sq == sp and (q - startDealer + 4) % 4 < (p - startDealer + 4) % 4): r += 1
	return r

## 検証用：各色の赤5がちょうど1枚ずつ、山・王牌・手・河・副露のどこかにあるか（--auto で毎打牌たしかめる）
func checkReds() -> String:
	if not aka: return ""
	var n := [0, 0, 0]
	for v in wall + dead:
		if v >= 100: n[redSuit(v - 100)] += 1
	for P in players:
		for i in 3: n[i] += P.red[i]
		if P.drawnRed: n[redSuit(P.drawn)] += 1
		for d in P.discards:
			if d.get("red", false) and not d.get("called", false): n[redSuit(d.k)] += 1
		for m in P.melds:
			if int(m.get("reds", 0)) > 0: n[int(m.k) / 9] += int(m.reds)  # 鳴いた牌が 5 でないチー（赤5を使った 3-4-5 など）もあるので、牌の色で数える
	if n != [1, 1, 1]: return "赤5の数が合わない: %s" % str(n)
	return ""
