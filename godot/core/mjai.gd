# ===== エンジンの局内イベント → mjai イベント列（web/mjai.js を移したもの） =====
# mjai の席番号は「東1局の親 = 0」。エンジンの席 p は (p - startDealer) で変換する。
class_name Mjai
extends RefCounted

const MJAI_TILES := ["1m", "2m", "3m", "4m", "5m", "6m", "7m", "8m", "9m",
	"1p", "2p", "3p", "4p", "5p", "6p", "7p", "8p", "9p",
	"1s", "2s", "3s", "4s", "5s", "6s", "7s", "8s", "9s",
	"E", "S", "W", "N", "P", "F", "C"]
const CHI_OFFSETS := {"low": [1, 2], "mid": [-1, 1], "high": [-2, -1]}

static func mjaiTile(k: int, red := false) -> String:
	return MJAI_TILES[k] + ("r" if red else "")

## "5mr" のような赤5か
static func isRedMjai(s) -> bool:
	return str(s).ends_with("r")

# 見つからなければ null
static func tileFromMjai(s: String):
	if s.ends_with("r"): s = s.substr(0, s.length() - 1)
	var i := MJAI_TILES.find(s)
	return null if i < 0 else i

static func mjaiSeat(G, p: int) -> int:
	return (p - G.startDealer + 4) % 4

static func engineSeat(G, id: int) -> int:
	return (id + G.startDealer) % 4

static func toMjaiOrder(G, arr: Array) -> Array:
	var out := []
	for id in 4: out.append(arr[engineSeat(G, id)])
	return out

static func _tiles(arr: Array, reds = null) -> Array:
	var out := []
	for i in arr.size(): out.append(mjaiTile(arr[i], reds != null and i < reds.size() and reds[i]))
	return out

# viewer から見た現在の局のイベント列（他家の手牌とツモは '?' で隠す）
static func toMjai(G, viewer: int) -> Array:
	var names := []
	for P in G.players: names.append(P.name)
	var out := [{"type": "start_game", "names": toMjaiOrder(G, names)}]
	for e in G.events:
		match e.type:
			"start_kyoku":
				var tehais := []
				for p in e.hands.size():
					if p == viewer: tehais.append(_tiles(e.hands[p], e.get("reds", [null, null, null, null])[p]))
					else:
						var q := []
						q.resize(13); q.fill("?")
						tehais.append(q)
				out.append({"type": "start_kyoku", "bakaze": ["E", "S", "W", "N"][e.kyoku / 4], "dora_marker": mjaiTile(e.doraInd, e.get("doraRed", false)),
					"kyoku": e.kyoku % 4 + 1, "honba": e.honba, "kyotaku": e.sticks, "oya": mjaiSeat(G, e.dealer),
					"scores": toMjaiOrder(G, e.scores), "tehais": toMjaiOrder(G, tehais)})
			"tsumo":
				out.append({"type": "tsumo", "actor": mjaiSeat(G, e.p), "pai": mjaiTile(e.k, e.get("red", false)) if e.p == viewer else "?"})
			"dahai":
				out.append({"type": "dahai", "actor": mjaiSeat(G, e.p), "pai": mjaiTile(e.k, e.get("red", false)), "tsumogiri": e.tsumogiri})
			"chi", "pon", "daiminkan":
				out.append({"type": e.type, "actor": mjaiSeat(G, e.p), "target": mjaiSeat(G, e.from), "pai": mjaiTile(e.k, e.get("red", false)), "consumed": _tiles(e.consumed, e.get("consumedRed"))})
			"ankan":
				out.append({"type": "ankan", "actor": mjaiSeat(G, e.p), "consumed": _tiles(e.consumed, e.get("consumedRed"))})
			"kakan":
				out.append({"type": "kakan", "actor": mjaiSeat(G, e.p), "pai": mjaiTile(e.k, e.get("red", false)), "consumed": _tiles(e.consumed, e.get("consumedRed"))})
			"dora":
				out.append({"type": "dora", "dora_marker": mjaiTile(e.k, e.get("red", false))})
			"reach", "reach_accepted":
				out.append({"type": e.type, "actor": mjaiSeat(G, e.p)})
			"hora":
				out.append({"type": "hora", "actor": mjaiSeat(G, e.p), "target": mjaiSeat(G, e.from), "deltas": toMjaiOrder(G, e.deltas)})
				out.append({"type": "end_kyoku"})
			"ryukyoku":
				out.append({"type": "ryukyoku", "deltas": toMjaiOrder(G, e.deltas)})
				out.append({"type": "end_kyoku"})
	# リーチ宣言牌への反応（ロン・鳴き）を聞くときは、宣言牌が最後のイベントでないと反応できない。
	# mjai では reach_accepted は次のツモか鳴きの直前に来るので、末尾にあるうちは送らない
	if out.size() and out[out.size() - 1].type == "reach_accepted": out.pop_back()
	return out

## Miai（Mikiri）の答え {reply, top_k: [{mjai}]} を、エンジンの行動に直す。
## reply は素の mjai（リーチは {"type":"reach"} だけ）なので、Mortal の形（reach に pai・chi に variant・kan）に直して fromMortalAct に渡す。
## 使えない答え（九種九牌の流局など）なら、top_k の次の候補を使う
static func fromMikiri(r: Dictionary, kind: String, data = null):
	var cands := [r.get("reply")]
	for c in r.get("top_k", []):
		cands.append(c.get("mjai"))
	for a in cands:
		if not (a is Dictionary):
			continue
		var m = a.duplicate()
		match a.type:
			"reach":   # 宣言と一緒に選んだ打牌は top_k の reach_dahai にある
				m = null
				for c in r.get("top_k", []):
					if c.get("mjai") is Dictionary and c.mjai.type == "reach_dahai":
						m = {"type": "reach", "pai": c.mjai.pai}
						break
			"reach_dahai":
				m = {"type": "reach", "pai": a.pai}
			"ankan":
				m = {"type": "kan", "pai": a.consumed[0]}
			"kakan":
				m = {"type": "kan", "pai": a.pai}
			"chi":
				m.variant = chiVariant(a)
		var out = fromMortalAct(m, kind, data)
		if out != null:
			return out
	return null

## mjai の chi {pai, consumed} → low / mid / high
static func chiVariant(a: Dictionary) -> String:
	return Mj.chiVariantOf(tileFromMjai(a.pai), [tileFromMjai(a.consumed[0]), tileFromMjai(a.consumed[1])])

# サーバーの /act の答え（mjai 風）を、エンジンの行動に直す。kind は 'turn'（自分の手番）か 'call'（他家の打牌 data.k への反応）
static func fromMortalAct(a, kind: String, data = null):
	if a == null or not (a is Dictionary): return null
	var t = a.get("type")
	if kind == "call":
		if t == "pon" or t == "daiminkan": return {"type": t}
		if t == "chi" and CHI_OFFSETS.has(a.get("variant")):
			var cs := []
			for d in CHI_OFFSETS[a.variant]: cs.append(int(data.k) + d)
			return {"type": "chi", "consumed": cs}
		if t == "none": return {"type": "pass"}
		return null
	if t == "dahai" or t == "reach":
		var pai := str(a.get("pai", ""))
		return {"type": "discard", "k": tileFromMjai(pai), "riichi": t == "reach", "red": isRedMjai(pai)}
	if t == "kan":
		return {"type": "kan", "k": tileFromMjai(a.pai) if a.get("pai") else null}
	return null
