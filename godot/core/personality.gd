class_name Personality
## キャラごとの打ち筋。Mortal に渡す style（頭の番号と、行動の Q に足す補正）を作る。
## 頭の番号は、モデルと一緒に書き出す頭の名前の一覧（models/*.heads.txt）から引く。モデルに無い頭は S42 で代わりに打つ。
## 補正の単位は Q 値。強さは実測で決めた（training/calib_bias.sh、S42×3 と 4,000 半荘。平均順位の差は S42 との差）:
##   鳴き +1.0: 副露 29.5→38.5%（順位 ±0）  +2.0: 46.7%（+0.03）  +3.0: 54.2%（+0.06）
##   立直 +1.0: 立直 19.9→23.5%（±0）  +2.0: 25.9%（±0）  +3.0: 27.1%（+0.01）
##   鳴き −2・立直 +1（門前）: 副露 13.4%・立直 27.2%（+0.04）   立直 −1.5（ダマ）: 立直 13.4%（+0.04）
## 押し引き・局面の規則（safe / w / rules / no_ron_from）は training/style.py と同じ（ネイティブの core.rs が読む）。
## 強さは training/calib_style.py で実測（S42×3 と 4,000 半荘、平均順位の差と 95% 区間。押し率 = 他家立直中に現物以外を切った率）:
##   ウロボロス 立直 26.3%・1 位と 4 位が増える（+0.022 [−0.000, +0.044]）
##   アナンタ 押し率 60.7→52.9%・放銃 13.4→12.8%（+0.020 [−0.004, +0.043]）
##   ライバル 対面の立直には押し他家には守る・副露 31%（+0.003 [−0.019, +0.026]）
##   接待 立直 14.9%・客の 1 位 +1.4pt、自分の 4 位 −1pt（+0.030 [+0.007, +0.052]）。客からのロン見逃しはゲームだけ（測定では未確認）
## 学習した性格の頭はまだ順位に差が出ないので入れていない（training/PLAN.md）。brain は頭が入ったとき用と、ライバル・接待の見分け用。

const NAKI_UP := {"chi": 2.0, "pon": 2.0}
const OURO := {"bias": {"reach": 2.0}, "rules": [
	{"when": {"oorasu": true, "rank_in": [1, 2, 3], "gap_top_le": 2000}, "bias": NAKI_UP},   # 何でも和了れば逆転: 速く
	{"when": {"oorasu": true, "rank_in": [1, 2, 3], "gap_top_gt": 2000}, "bias": {"chi": -2.0, "pon": -2.0, "reach": 2.0}}]}  # 打点が要る: 門前
const ANAN := {"rules": [
	{"when": {"rank_in": [0, 1, 2]}, "safe": 2.0},          # ラス目でなければ現物を優先
	{"when": {"rank_in": [3]}, "bias": {"chi": 1.0, "pon": 1.0}},
	{"when": {"oorasu": true, "rank_in": [2]}, "bias": NAKI_UP}]}
## ライバル・接待は相手（自分から見た相対席 r = 1 下家・2 対面・3 上家）で規則が変わる。r は対局の初めに決める（target_seats）
static func rival(r: int) -> Dictionary:   # 相手の立直には降りない。相手より点数が下なら前に出る
	var w := [1, 1, 1]
	w[r - 1] = 0
	return {"safe": 1.5, "w": w, "rules": [{"when": {"below": r}, "bias": {"reach": 1.0, "chi": 0.5, "pon": 0.5}}]}

static func settai(r: int) -> Dictionary:  # 客の立直には守らない・客からはロンしない・客がトップのオーラスは早く流す
	var w := [1, 1, 1]
	w[r - 1] = 0
	return {"safe": 2.0, "w": w, "bias": {"reach": -1.0}, "no_ron_from": r, "rules": [
		{"when": {"oorasu": true, "top_is": r}, "bias": NAKI_UP}]}

## brain: 頭の名前。style: core.rs の Style（bias / safe / keep / w / rules / no_ron_from）
const STYLES := {
	"zundamon": {"brain": "ouroboros", "style": OURO},                                    # 最強なのだ：トップ取り・リーチ好き
	"metan": {"brain": "ouroboros", "style": OURO},                                       # トップしか見ない
	"tsumugi": {"brain": "s42", "style": {"bias": {"chi": 1.5, "pon": 1.5}}},              # ノリで鳴く（副露 +13pt 見込み）
	"kiritan": {"brain": "rival", "style": {}},                                        # 負けず嫌い：対面のあなたには引かない
	"zunko": {"brain": "settai", "style": {}},                                        # 優しいお姉さん：上家から接待
	"itako": {"brain": "s42", "style": {"bias": {"reach": 1.0, "chi": -2.0, "pon": -2.0}}},  # 門前リーチ派（副露 −16pt・立直 +7pt）
	"whitecul": {"brain": "ananta", "style": ANAN},                                       # 臆病：ラスだけは避けたい
	"ankomon": {"brain": "s42", "style": {"bias": {"chi": 2.5, "pon": 2.5}}},              # ずんだもんに張り合って鳴きまくる
	"himari": {"brain": "s42", "style": {}},                                              # 素の Mortal
}

## Miai（Mikiri）が打つときの bot（mikiri.json の順位点の重み。A = 1 位重視、B = 素、C = ラス回避）。
## Miai には Mortal 用の補正（bias・safe・ライバル・接待）は効かないので、キャラの癖はこれだけ
const MIAI_BOT := {"ouroboros": "A", "ananta": "C"}

static func miai_bot(key: String) -> String:
	return MIAI_BOT.get(brain_of(key), "B")

## 対局ごとの相手: 席 → 相手の席（ライバル・接待のキャラだけ）
static var targets := {}

## 対局の初めに相手を決める。mode は "you"（いつもあなた = 席 human）か "random"（自分以外の 3 人から）
static func pick_targets(seats: Array, human: int, modes: Dictionary) -> void:
	targets = {}
	for p in 4:
		var brain := brain_of(CharData.CHARS[seats[p]].key)
		if p == human or not modes.has(brain):
			continue
		var cand := []
		for q in 4:
			if q != p:
				cand.append(q)
		targets[p] = human if modes[brain] == "you" else cand.pick_random()

static func brain_of(key: String) -> String:
	return STYLES.get(key, {}).get("brain", "s42")

## Mortal の act に渡す style。head_names はモデルに足した頭の名前（並び順 = 頭の番号 1, 2, ...）。無い頭は S42（0）
## seat: そのキャラの席（ライバル・接待は targets から相手を引く。相手がいなければ素）
static func style_of(key: String, head_names: Array, seat := -1) -> Dictionary:
	var s: Dictionary = STYLES.get(key, {})
	var brain: String = s.get("brain", "s42")
	var i := head_names.find(brain)
	var st: Dictionary = s.get("style", {}).duplicate(true)
	if targets.has(seat):
		var r: int = (targets[seat] - seat + 4) % 4
		st = rival(r) if brain == "rival" else settai(r)
	st["head"] = i + 1 if i >= 0 else 0
	return st
