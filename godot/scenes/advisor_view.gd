class_name AdvisorView
extends RefCounted
## アドバイザー欄・手牌の上の1行・結果画面の中身を RichTextLabel に書く（牌は絵で文中に置く）。
## 中身の考え方は web/ui.js の renderAdvisor / renderMiniAdv / resultHTML と同じ。

const GOLD := "#e07a52"
const SUB := "#c4b08f"
const RED := "#ff7b6b"
const GREEN := "#8fe0a8"
const INK := "#f2e8d2"
const HIDE := "#00000000"  ## 結果を順に見せるとき、まだ出していないところの色

static func tile(rt: RichTextLabel, k: int, h := 30) -> void:
	var tex := TileArt.icon(k)
	var w := int(round(h * float(tex.get_width()) / tex.get_height()))
	rt.add_image(tex, w, h, Color.WHITE, INLINE_ALIGNMENT_CENTER)

static func tiles(rt: RichTextLabel, ks: Array, h := 30, reds = null) -> void:
	for i in ks.size():
		var red: bool = reds != null and i < reds.size() and reds[i]
		tile(rt, ks[i] + (100 if red else 0), h)

## 推奨度の棒（10目盛り）と数字
static func bar(rt: RichTextLabel, p: float, col := GOLD) -> void:
	var n := clampi(roundi(p / 100.0 * 6.0), 0, 6)
	if p > 0.0 and n == 0:
		n = 1
	rt.append_text(" [font_size=12][color=%s]%s[/color][color=#3a5a4c]%s[/color][/font_size] [b]%s[/b]" % [col, "■".repeat(n), "■".repeat(6 - n), Advice.pct_text(p)])

## 先生「両方」：Mortal と Miai のゲージを1行ずつ
static func pair(rt: RichTextLabel, p: float, p2: float) -> void:
	rt.append_text("\n[font_size=14]　Mortal[/font_size]")
	bar(rt, maxf(p, 0.0), "#e07a52")
	rt.append_text("\n[font_size=14]　Miai　[/font_size]")
	bar(rt, maxf(p2, 0.0), "#4f8fe6")

## 先生「両方」のときの Miai の答え（無ければ null）
static func miai_res(T):
	return T.miai_res if T.settings.teacher == "both" else null

static func banner(rt: RichTextLabel, text: String, col := "#44301e") -> void:
	rt.append_text("\n[bgcolor=%s] %s [/bgcolor]\n" % [col, text])

## 右の欄（詳しいアドバイス）
static func write_panel(rt: RichTextLabel, T) -> void:
	rt.clear()
	var G = T.G
	if G == null:
		return
	rt.append_text("[font_size=22][b]アドバイザー[/b][/font_size]\n")
	rt.append_text("[color=%s][font_size=14]%s[/font_size][/color]\n" % [SUB, T.source_text()])
	if not T.settings.advice:
		rt.append_text("\nアドバイスはオフです。\n")
		_stats(rt, T)
		return
	var p = T.pending
	if p == null:
		rt.append_text("\n相手の手番です。\n")
		_stats(rt, T)
		return
	match p.kind:
		"call":
			_call(rt, T)
		"ron":
			var ev: Dictionary = p.data.ev
			var ys := []
			for y in ev.yaku:
				ys.append(y[0])
			banner(rt, "[b]ロンできます。[/b]%sの%sで和了り。" % [G.players[p.data.from].name, Mj.tileName(p.data.k)], "#5a2a18")
			rt.append_text("%s\n%s\n" % ["・".join(ys), Advice.score_text(ev, Advice.preview_points(G, ev, T.HUMAN, false))])
			if T.settings.tips: rt.append_text("[color=%s]基本的には和了りましょう。見送ると、次の自分の番まで（リーチ中はこの局の終わりまで）ロンできなくなります。[/color]\n" % SUB)
		"turn":
			_turn(rt, T)
	_stats(rt, T)

static func _stats(rt: RichTextLabel, T) -> void:
	var s: Dictionary = T.stats
	rt.append_text("\n[color=%s][font_size=14]" % SUB)
	if s.n:
		rt.append_text("この対局のAIとの一致率　[b]%d/%d[/b]（%d%%）" % [s.match, s.n, roundi(s.match * 100.0 / s.n)])
	rt.append_text("[/font_size][/color]\n")

static func _turn(rt: RichTextLabel, T) -> void:
	var G = T.G
	var P: Dictionary = G.players[T.HUMAN]
	var d: Dictionary = T.pending.data
	if d.tsumoEval != null:
		var ev: Dictionary = d.tsumoEval
		var ys := []
		for y in ev.yaku:
			ys.append(y[0])
		banner(rt, "[b]ツモ和了できます。[/b]%s／%s" % ["・".join(ys), Advice.score_text(ev, Advice.preview_points(G, ev, T.HUMAN, true))], "#5a2a18")
	var m = T.plan()
	if P.riichi:
		if d.kans.size():
			if m != null and m.kanPct != null:
				banner(rt, "%s（カンの推奨度 %s）" % ["暗槓がおすすめ" if m.kan != null else "カンせずツモ切りがおすすめ", Advice.pct_text(m.kanPct)])
			else:
				rt.append_text("リーチ中でも、待ちが変わらない暗槓はできます。\n")
		rt.append_text("\nリーチ中です。%s\n" % ("選んだら「ツモ切り」か、ほかのボタンを押してください。" if d.tsumoEval != null or d.kans.size() else "和了り牌以外は自動でツモ切りします。"))
		return
	var A = T.analysis
	if A == null:
		return
	var best_sh := 9
	for o in A.opts:
		best_sh = mini(best_sh, o.sh)
	rt.append_text("\nいまの手：[b]%s[/b]\n" % ("テンパイが取れます" if best_sh == 0 else "%d向聴" % best_sh))
	if A.riichiOpps.size():
		var names := []
		for i in A.riichiOpps:
			names.append(G.players[i].name)
		banner(rt, "%sがリーチしています。" % "と".join(names), "#5a2420")
	if m != null and m.k != null:
		_mortal_turn(rt, T, m, A)
		return
	if T.settings.mortal and T.mortal_loading:
		rt.append_text(("[color=%s]" + T.teacher() + " が考えています…[/color]\n") % SUB)
	for i in mini(3, A.opts.size()):
		var o: Dictionary = A.opts[i]
		_opt_row(rt, T, o.k, o, A, i == 0, -1.0, Advice.reason_for(o, A, A.defense) if i == 0 else ("浮き牌。" if o.isolated else ""))
	var top: Dictionary = A.opts[0]
	if A.canRiichi and not A.defense and top.esh == 0:
		banner(rt, ("[b]リーチがおすすめ。[/b]" + ("「リーチ」を押してから%sを切りましょう。" % Mj.tileName(top.k) if T.settings.tips else "")), "#5a2a18")

## 打牌候補を1行（牌・名前・推奨度・事実・理由）
static func _opt_row(rt: RichTextLabel, T, k: int, o, A: Dictionary, first: bool, pct: float, why: String, pct2 := -1.0) -> void:
	rt.append_text("\n")
	tile(rt, k, 40 if first else 32)
	rt.append_text(" [font_size=%d][b]打%s[/b][/font_size]" % [20 if first else 17, Mj.tileName(k)])
	var g: String = T.giri_tag(k, first)
	if g != "":
		rt.append_text(" [color=%s][font_size=13]%s[/font_size][/color]" % [SUB, g])
	if first:
		rt.append_text(" [color=%s][font_size=13]おすすめ[/font_size][/color]" % GOLD)
	if pct2 >= 0.0:
		pair(rt, pct, pct2)
	elif pct >= 0.0:
		bar(rt, pct)
	if o != null:
		var facts := [Advice.sh_label(o.esh), "受け入れ %d枚" % o.uk]
		if A.riichiOpps.size():
			facts.append(Advice.danger_word(o.danger))
		var col := RED if A.riichiOpps.size() and o.danger >= 6 else SUB
		rt.append_text("\n[color=%s][font_size=14]　%s[/font_size][/color]" % [col, "／".join(facts)])
	if why != "":
		rt.append_text("\n[font_size=14]　%s[/font_size]" % why)
	rt.append_text("\n")

static func _mortal_turn(rt: RichTextLabel, T, m: Dictionary, A: Dictionary) -> void:
	var G = T.G
	var pct := Advice.percents(m.tiles)
	var order := [m.k]
	for c in m.tiles:
		var k = Mjai.tileFromMjai(str(c.action))
		if k != null and not order.has(k):
			order.append(k)
	order = order.slice(0, 3)
	var opt_of := func(k: int):
		for o in A.opts:
			if o.k == k:
				return o
		return null
	var safest := 99
	var min_esh := 9
	for x in A.opts:
		safest = mini(safest, x.danger)
		min_esh = mini(min_esh, x.esh)
	rt.append_text(("[color=%s][font_size=13]推奨度：" + T.teacher() + " の評価を、候補全体で合計100%%になる割合にしたもの[/font_size][/color]\n") % SUB)
	if not T.board.rec_pcts2.is_empty():
		rt.append_text("[color=%s][font_size=13]手牌の上の棒は、左（橙）が Mortal・右（青）が Miai[/font_size][/color]\n" % SUB)
	for i in order.size():
		var k: int = order[i]
		var o = opt_of.call(k)
		var p: float = pct.get(Mjai.mjaiTile(k), -1.0)
		var why := ""
		if i == 0 and o != null:
			var def: bool = A.riichiOpps.size() > 0 and o.danger == safest and o.esh >= min_esh + 1
			why = Advice.reason_for(o, A, def)
		elif o != null and o.isolated:
			why = "浮き牌。"
		_opt_row(rt, T, k, o, A, i == 0, p, why, T.board.rec_pcts2.get(k, 0.0) if not T.board.rec_pcts2.is_empty() else -1.0)
	var p2: Dictionary = T.board.rec_pcts2
	if not p2.is_empty():   # Miai の1位が上の3つに無いときだけ、別に1行
		var mk: int = p2.keys().reduce(func(a, b): return a if p2[a] >= p2[b] else b)
		if not order.has(mk % 100):
			rt.append_text("[color=#9cc2f0][font_size=14]Miai のおすすめ：打%s %s[/font_size][/color]\n" % [Mj.tileName(mk % 100), Advice.pct_text(p2[mk])])
	var rest := []
	for c in m.tiles:
		var k = Mjai.tileFromMjai(str(c.action))
		if k != null and not order.has(k) and pct.get(c.action, 0.0) >= 1.0:
			rest.append("%s %s" % [Mj.tileName(k), Advice.pct_text(pct[c.action])])
	if rest.size():
		rt.append_text("[color=%s][font_size=14]ほかの候補：%s[/font_size][/color]\n" % [SUB, "・".join(rest)])
	# 牌効率（ルールベース）と食い違うとき
	var eff: Dictionary = A.opts[0]
	var a0 = opt_of.call(m.k)
	if a0 != null and eff.k != m.k:
		var differs: bool = (a0.danger != eff.danger) if A.defense else (a0.esh != eff.esh or a0.uk != eff.uk)
		if differs:
			var mk := Mj.tileName(m.k)
			var ek := Mj.tileName(eff.k)
			var s2: String
			if A.defense:
				s2 = ("[b]守備の基本とは違う選択です。[/b]安全な牌を優先するなら%s切り（%s）ですが、" + T.teacher() + " は%s切り（%s）を選びました。") % [ek, Advice.danger_word(eff.danger), mk, Advice.danger_word(a0.danger)]
				if a0.esh < eff.esh:
					s2 += "手を進めて勝負する判断です。"
			else:
				s2 = ("[b]牌効率とは違う選択です。[/b]受け入れ枚数で選ぶなら%s切りですが、" + T.teacher() + " は%s切りを選びました。") % [ek, mk]
				if a0.esh > eff.esh:
					s2 += "%sを切ると手は一歩遅くなります。" % mk
				elif a0.uk < eff.uk:
					s2 += "受け入れは%d枚少なくなります。" % (eff.uk - a0.uk)
				if A.riichiOpps.size() and a0.danger < eff.danger:
					s2 += "そのぶんリーチ者に対してより安全な牌です。"
				else:
					s2 += "打点や先の形、場の状況まで含めて考えた選択です。"
			banner(rt, s2, "#3d2a1a")
	if m.kan != null:
		var kn := "暗槓" if m.kan.type == "ankan" else "加槓"
		banner(rt, "[b]%s（%s）がおすすめ（カンの推奨度 %s）。[/b]%s" % [kn, Mj.tileName(m.kan.k), Advice.pct_text(m.kanPct), "「カン」を押しましょう。" if T.settings.tips else ""], "#5a2a18")
	elif m.kanPct != null:
		banner(rt, "カンはしないほうがよさそうです（カンの推奨度 %s）。" % Advice.pct_text(m.kanPct))
	# リーチ判断表
	var rows: Array = Advice.riichi_rows(G, T.HUMAN, T.mortal_res, A)
	var rows2: Array = Advice.riichi_rows(G, T.HUMAN, miai_res(T), A)
	if rows.size():
		rt.append_text("\n[b]リーチ判断[/b][color=%s][font_size=13]（テンパイを取る打牌ごと）[/font_size][/color]\n" % SUB)
		for x in rows:
			tile(rt, x.k, 28)
			rt.append_text(" 打%s [b][color=%s]%s[/color][/b]" % [Mj.tileName(x.k), "#ff8f6b" if x.riichi else "#9ad1ff", "リーチ" if x.riichi else "ダマ"])
			if rows2.is_empty():
				bar(rt, x.pct)
			else:
				var q2 := 0.0
				for y in rows2:
					if y.k == x.k and y.riichi == x.riichi:
						q2 = y.pct
				pair(rt, x.pct, q2)
			rt.append_text("\n[color=%s][font_size=14]　%s[/font_size][/color]\n" % [SUB, Advice.points_text(x.pts)])
		rt.append_text(("[color=%s][font_size=12]点数は裏ドラ・一発なしのロン。推奨度は " + T.teacher() + " の評価の割合。[/font_size][/color]\n") % SUB)
	var rp := "（リーチの推奨度 %s）" % Advice.pct_text(m.reachPct) if m.reachPct != null else ""
	if m.riichi:
		banner(rt, "[b]リーチがおすすめ%s。[/b]%s" % [rp, "「リーチ」を押してから%sを切りましょう。" % Mj.tileName(m.k) if T.settings.tips else ""], "#5a2a18")
	elif A.canRiichi:
		var o = opt_of.call(m.k)
		if o != null and o.sh == 0:
			banner(rt, ("[b]" + T.teacher() + " はリーチしない（ダマ）を選びました%s。[/b]リーチせずに%sを切ってテンパイを取ります。") % [rp, Mj.tileName(m.k)])

static func _call(rt: RichTextLabel, T) -> void:
	var G = T.G
	var d: Dictionary = T.pending.data
	var cur := Mj.shanten(Mj.counts(G.players[T.HUMAN].hand))
	rt.append_text("\n%sの" % G.players[d.from].name)
	tile(rt, d.k, 30)
	rt.append_text("を鳴けます（いまの手：%s）\n" % Advice.sh_label(cur))
	var m = Advice.call_plan(T.mortal_res, d)
	var m2 = Advice.call_plan(miai_res(T), d)
	if m != null:
		rt.append_text(("[color=%s][font_size=13]推奨度：" + T.teacher() + " の評価を、選べる行動の中で合計100%%になる割合にしたもの[/font_size][/color]\n") % SUB)
		for i in m.rows.size():
			var c: Dictionary = m.rows[i]
			rt.append_text("\n")
			if c.name == "none":
				tile(rt, -1, 32)
			else:
				tile(rt, d.k, 32)
			rt.append_text(" [b]%s[/b]" % c.label)
			if c.has("tiles"):
				rt.append_text(" ")
				tiles(rt, c.tiles, 24)
			if i == 0:
				rt.append_text((" [color=%s][font_size=13]" + T.teacher() + " のおすすめ[/font_size][/color]") % GOLD)
			if m2 == null:
				bar(rt, c.pct)
			else:
				var p2 := 0.0
				for y in m2.rows:
					if y.name == c.name and y.get("tiles") == c.get("tiles"):
						p2 = y.pct
				pair(rt, c.pct, p2)
			var cs: Array = [d.k, d.k] if c.name == "pon" else ([d.k, d.k, d.k] if c.name == "kan" else c.get("tiles", []))
			var fact: String = "%sのまま" % Advice.sh_label(cur) if c.name == "none" else "鳴くと %s" % Advice.sh_label(Advice.shanten_after_call(G, T.HUMAN, cs))
			rt.append_text("\n[color=%s][font_size=14]　%s[/font_size][/color]\n" % [SUB, fact])
	else:
		if T.settings.mortal and T.mortal_loading:
			rt.append_text(("[color=%s]" + T.teacher() + " が考えています…[/color]\n") % SUB)
		var r := Advice.rule_call(G, T.HUMAN, d)
		rt.append_text("\n[b]%s[/b] [color=%s]おすすめ[/color]\n" % ["ポン" if r == "pon" else "鳴かない", GOLD])
		rt.append_text("[font_size=14]%s[/font_size]\n" % ("役牌なので、ポンすれば役が確定します。" if r == "pon" else "役がないまま鳴くと和了れなくなることがあります。門前のままならリーチもできます。"))
	if T.settings.tips and Mj.isMenzen(G.players[T.HUMAN].melds):
		rt.append_text("\n[color=%s][font_size=13]鳴くと門前でなくなり、リーチや門前限定の役（平和・一盃口など）がなくなります。[/font_size][/color]\n" % SUB)

## 手牌の上の1行（Mortal の上位3つと推奨度）。空なら false
static func write_mini(rt: RichTextLabel, T) -> bool:
	rt.clear()
	var p = T.pending
	if not T.settings.advice or p == null or p.kind == "ron":
		return false
	var G = T.G
	var item := func(label: String, pct) -> void:
		rt.append_text("[bgcolor=#0d1f18cc] %s%s [/bgcolor]  " % [label, (" [b][color=%s]%s[/color][/b]" % [GOLD, Advice.pct_text(pct)]) if pct != null else ""])
	if p.kind == "call":
		if Advice.call_plan(T.mortal_res, p.data) != null:
			return false  # 推奨度は鳴きのボタンに出ている
		if T.mortal_loading:
			item.call(T.teacher() + " が考えています…", null)
		else:
			item.call("ポン（役牌）" if Advice.rule_call(G, T.HUMAN, p.data) == "pon" else "鳴かない", null)
		return true
	if G.players[T.HUMAN].riichi or not T.board.rec_pcts.is_empty():
		return false  # 手牌の上に棒グラフが出ているときは要らない
	var m = T.plan()
	if m != null and m.k != null:
		if m.kan != null:
			rt.append_text("[bgcolor=#7a2a1c] [b]%s[/b] [/bgcolor]  " % ("暗槓" if m.kan.type == "ankan" else "加槓"))
		if m.riichi:
			rt.append_text("[bgcolor=#7a2a1c] [b]リーチ[/b] [/bgcolor]  ")
		var pct := Advice.percents(m.tiles)
		var ks := [m.k]
		for c in m.tiles:
			var k = Mjai.tileFromMjai(str(c.action))
			if k != null and not ks.has(k):
				ks.append(k)
		for k in ks.slice(0, 3):
			item.call("打" + Mj.tileName(k), pct.get(Mjai.mjaiTile(k)))
		return true
	if T.mortal_loading:
		item.call(T.teacher() + " が考えています…", null)
	if T.analysis != null:
		item.call("打%s（牌効率）" % Mj.tileName(T.analysis.opts[0].k), null)
	return true

# ---------- 点数表 ----------
const LIMITS := [["満貫", "5翻", 2000], ["跳満", "6・7翻", 3000], ["倍満", "8〜10翻", 4000], ["三倍満", "11・12翻", 6000], ["役満", "13翻〜", 8000]]

## 点数の早見表。テンパイしていれば、待ちごとの今の手のマスを光らせる
static func write_score_table(rt: RichTextLabel, T) -> void:
	rt.clear()
	if T.score_fu:
		write_fu_table(rt, T)
		return
	var G = T.G
	var dealer: bool = (G.dealer == T.HUMAN) != T.score_flip
	var HIT := "#8c3a22"
	# 今の手（テンパイなら待ちごと）
	var hits := {}
	var now := []
	var P: Dictionary = G.players[T.HUMAN]
	var c := Mj.counts(P.hand)
	if Mj.sumOf(c) % 3 == 1 and Mj.shanten(c) == 0:
		var wv := Advice.wait_values(G, T.HUMAN, c)
		for t in wv:
			var e: Dictionary = wv[t]
			var lim := str(e.ev.limit)
			hits[("役満" if lim.contains("役満") else lim) if lim != "" else "%d,%d" % [e.ev.han, e.ev.fu]] = true
			now.append("%s待ち %s%s" % [Mj.tileName(t), Advice.score_text(e.ev, e.pts).replace("　", " "), "（リーチ時）" if e.riichi else ""])
	var tsumo := func(base: int) -> String:
		var ts := ("%sオール" % Advice.fmt(Mj.ceil100(base * 2))) if dealer else ("%s-%s" % [Advice.fmt(Mj.ceil100(base)), Advice.fmt(Mj.ceil100(base * 2))])
		return "[font_size=12][color=%s]%s[/color][/font_size]" % [SUB, ts]
	var pay := func(base: int) -> String:
		return "[b]%s[/b]
%s" % [Advice.fmt(Mj.ceil100(base * (6 if dealer else 4))), tsumo.call(base)]
	rt.append_text("[b]点数表[/b]　[color=%s]%s[/color]（上：ロン／下：ツモ）　[url=flip][color=%s]%sの表にする[/color][/url]　[url=fu][color=%s]符の表[/color][/url]
" % [GOLD, "親" if dealer else "子", GOLD, "子" if dealer else "親", GOLD])
	rt.append_text("[table=5][cell] [/cell]")
	for han in [1, 2, 3, 4]:
		rt.append_text("[cell][center][color=%s]%d翻[/color][/center][/cell]" % [GOLD, han])
	for fu in [20, 25, 30, 40, 50, 60]:
		var note: String = {20: "平和ツモ", 25: "七対子"}.get(fu, "")
		rt.append_text("[cell][color=%s]%d符[/color]%s[/cell]" % [GOLD, fu, ("
[font_size=11][color=%s]%s[/color][/font_size]" % [SUB, note]) if note != "" else ""])
		for han in [1, 2, 3, 4]:
			var base := Mj.baseFrom(han, fu, 0)
			var bg := " bg=%s" % HIT if hits.has("%d,%d" % [han, fu]) else ""
			var txt: String
			if han == 1 and fu <= 25: txt = "—"
			elif base >= 2000: txt = "満貫"
			elif fu == 20:   # 平和ツモ（ロンは無い）
				txt = tsumo.call(base)
			else: txt = pay.call(base)
			rt.append_text("[cell%s][center]%s[/center][/cell]" % [bg, txt])
	rt.append_text("[/table]
[font_size=14]")
	for i in LIMITS.size():
		var l: Array = LIMITS[i]
		var item := "[color=%s]%s[/color][font_size=11]（%s）[/font_size] [b]%s[/b]" % [GOLD, l[0], l[1], Advice.fmt(Mj.ceil100(l[2] * (6 if dealer else 4)))]
		rt.append_text(("[bgcolor=%s]%s[/bgcolor]" % [HIT, item] if hits.has(l[0]) else item) + ("
" if i == 2 else "　"))
	rt.append_text("[/font_size]
[font_size=12][color=%s]符：副底20　門前ロン+10　ツモ+2（平和は0）　雀頭が役牌+2　嵌張・辺張・単騎+2
刻子：中張 明2・暗4／么九 明4・暗8（槓子は4倍）　→ 10符単位に切り上げ[/color][/font_size]
" % SUB)
	if now.size():
		rt.append_text("[font_size=14][color=%s][b]いまの手[/b][/color]（光るマス・右へ1マスで1翻アップ）
%s[/font_size]" % [GOLD, "／".join(now)])

## 符の表：基本の符・刻子と槓子・雀頭・待ち。テンパイしていれば今の手の符の内訳も
static func write_fu_table(rt: RichTextLabel, T) -> void:
	rt.append_text("[b]符の表[/b]　[url=fu][color=%s]点数表にもどる[/color][/url]
" % GOLD)
	rt.append_text("[font_size=15][color=%s]基本[/color]　副底 [b]20[/b]　＋門前でロン [b]10[/b]　＋ツモ [b]2[/b]（平和ツモは 20符ちょうど）[/font_size]
" % GOLD)
	rt.append_text("[font_size=15][table=3][cell][color=%s]刻子・槓子[/color]　[/cell][cell][center]中張牌（2〜8）[/center][/cell][cell][center]　么九牌（1・9・字牌）[/center][/cell]" % GOLD)
	for r in [["明刻（ポン）", 2, 4], ["暗刻", 4, 8], ["明槓", 8, 16], ["暗槓", 16, 32]]:
		rt.append_text("[cell]%s[/cell][cell][center][b]%d[/b][/center][/cell][cell][center][b]%d[/b][/center][/cell]" % r)
	rt.append_text("[/table][/font_size]
")
	rt.append_text("[font_size=15][color=%s]雀頭[/color]　三元牌・場風・自風 [b]2[/b]（場風かつ自風なら [b]4[/b]）　数牌・客風 0[/font_size]
" % GOLD)
	rt.append_text("[font_size=15][color=%s]待ち[/color]　嵌張・辺張・単騎 [b]2[/b]　両面・シャンポン 0[/font_size]
" % GOLD)
	rt.append_text("[font_size=15][color=%s]最後に[/color]　合計を 10符単位に切り上げ（七対子は 25符、鳴いた平和形は 30符）[/font_size]
" % GOLD)
	rt.append_text("[font_size=13][color=%s]ロンで刻子ができたとき（シャンポン待ち）は明刻あつかい[/color][/font_size]
" % SUB)
	# 今の手（テンパイなら最初の待ち）の内訳
	var G = T.G
	var P: Dictionary = G.players[T.HUMAN]
	var c := Mj.counts(P.hand)
	if Mj.sumOf(c) % 3 == 1 and Mj.shanten(c) == 0:
		var wv := Advice.wait_values(G, T.HUMAN, c)
		for t in wv:
			var ft := Advice.fu_text(wv[t].ev)
			if ft != "":
				rt.append_text("
[color=%s][b]いまの手[/b][/color]（%sでロン）
[font_size=14]%s[/font_size]" % [GOLD, Mj.tileName(t), ft])
			break

# ---------- 結果 ----------
## upto：見せる役の数（-1 なら全部）。show_score：点数と点棒の動きを見せるか。
## まだ見せないものは透明の色で書き、順に出しても枠の大きさが変わらないようにする。
## t：点数の動きの進み具合（0→1 で数字が増えていく）
static func write_result(rt: RichTextLabel, T, res: Dictionary, upto := -1, show_score := true) -> void:
	rt.clear()
	var G = T.G
	var name := func(i: int) -> String: return G.players[i].name
	if res.type == "draw":
		rt.append_text("[font_size=32][b]流局[/b][/font_size]\n")
		if T.settings.tips:
			rt.append_text("[color=%s]山がなくなりました。テンパイしていない人が罰符を払います。[/color]\n" % SUB)
		for i in 4:
			if res.tenpai[i]:
				rt.append_text("\n[b]%s[/b]　テンパイ（待ち：%s）\n" % [name.call(i), Advice.names_of(Mj.waitsOf(Mj.counts(res.hands[i])))])
				tiles(rt, res.hands[i], 34, res.get("handReds", [null, null, null, null])[i])
				_melds(rt, res.melds[i])
				rt.append_text("\n")
	else:
		tiles(rt, res.hand, 38, res.get("handRed"))
		# 和了牌は離して大きく、「ロン」「ツモ」の札を付けて
		rt.append_text("   [font_size=17][b][color=%s]%s[/color][/b][/font_size] " % [GOLD, "ロン" if res.type == "ron" else "ツモ"])
		tile(rt, res.win + (100 if res.get("winRed", false) else 0), 50)
		_melds(rt, res.melds)
		rt.append_text("\n[font_size=16][color=%s]ドラ表示[/color][/font_size] " % SUB)
		tiles(rt, G.doraInds, 30, G.doraRed)
		if G.players[res.winner].riichi:
			rt.append_text("　[font_size=16][color=%s]裏ドラ表示[/color][/font_size] " % SUB)
			tiles(rt, G.uraInds, 30, G.uraRed)
		rt.append_text("\n\n")
		var yk: Array = res.ev.yaku
		rt.append_text("[table=4]")
		for i in yk.size():
			var y = yk[i]
			var seen: bool = upto < 0 or i < upto
			var han: String = (str(y[1]) + "翻") if (y[1] is int or y[1] is float) else str(y[1])
			rt.append_text("[cell][font_size=22][b][color=%s]%s[/color][/b][/font_size][/cell][cell][font_size=17][color=%s]  %s[/color]　　　[/font_size][/cell]" % [
				INK if seen else HIDE, y[0], SUB if seen else HIDE, han])
		if yk.size() % 2 == 1:
			rt.append_text("[cell] [/cell][cell] [/cell]")
		rt.append_text("[/table]\n")
		rt.append_text("[font_size=26][b][color=%s]%s[/color][/b][/font_size]\n" % [GOLD if show_score else HIDE, Advice.score_text(res.ev, res.points)])
		# 点数の出し方（符の内訳と計算）
		var ft := Advice.fu_text(res.ev)
		var calc := Advice.calc_text(res.ev, res.winner == G.dealer, res.type != "ron")
		rt.append_text("[font_size=15][color=%s]%s%s[/color][/font_size]\n" % [SUB if show_score else HIDE, (ft + "\n") if ft != "" else "", calc])

static func _melds(rt: RichTextLabel, ms: Array) -> void:
	for m in ms:
		rt.append_text("  ")
		var n: int = int(m.get("reds", 0))
		var reds := []
		for t in m.tiles:
			var r: bool = n > 0 and MjGame.redSuit(t) >= 0
			if r: n -= 1
			reds.append(r)
		if m.type == "ankan":
			tiles(rt, [-1, m.k, m.k, -1], 30, [false, int(m.get("reds", 0)) > 0, false, false])
		else:
			tiles(rt, m.tiles, 30, reds)

static func write_final(rt: RichTextLabel, T) -> void:
	rt.clear()
	var G = T.G
	var order := [0, 1, 2, 3]
	order.sort_custom(func(a, b): return G.players[a].score > G.players[b].score)
	var me: int = order.find(T.HUMAN) + 1
	var msg: String = ["見事なトップです。", "2位、よく粘りました。", "3位でした。次はトップを狙いましょう。", "4位でした。アドバイスを見ながらもう一局どうぞ。"][me - 1]
	rt.append_text("[center][font_size=20][color=%s]対局終了[/color][/font_size]\n[font_size=56][b][color=%s]%d位[/color][/b][/font_size]\n%s[/center]\n" % [SUB, GOLD if me == 1 else INK, me, msg])
	rt.append_text("[table=4]")
	var medal := ["#e07a52", "#d8ccb4", "#c98a4b", "#8f7b5e"]
	for j in 4:
		var q: int = order[j]
		var mine: bool = q == T.HUMAN
		var fs := 26 if j == 0 else 21
		rt.append_text("[cell][font_size=%d][b][color=%s]%d位[/color][/b][/font_size]　[/cell][cell][font_size=%d][b]%s[/b][/font_size]%s　[/cell][cell][right][font_size=%d][b]%s[/b][/font_size][/right][/cell][cell][right]　[color=%s]%s[/color][/right][/cell]" % [
			fs, medal[j], j + 1, fs, G.players[q].name, "（あなた）" if mine and G.players[q].name != "あなた" else "", fs, Advice.fmt(G.players[q].score),
			GREEN if G.players[q].score > 25000 else (RED if G.players[q].score < 25000 else SUB), ("+" if G.players[q].score > 25000 else "") + (Advice.fmt(G.players[q].score - 25000) if G.players[q].score != 25000 else "±0")])
	rt.append_text("[/table]\n")
	var s: Dictionary = T.stats
	if s.n:
		rt.append_text("\n[color=%s]アドバイスとの一致率は%d%%（%d/%d）でした。[/color]" % [SUB, roundi(s.match * 100.0 / s.n), s.match, s.n])
