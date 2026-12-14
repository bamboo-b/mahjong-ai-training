class_name Sound
extends Node
## 音（BGM・効果音・掛け声）。
## - 効果音は assets/sfx/*.wav（tools/render_audio.gd で合成して書き出したもの。実行時に合成した音は Web で鳴らないため）。
## - BGM は assets/bgm/normal_{1,2}.ogg（ふだん）と riichi_{1,2}.ogg（誰かがリーチ中）。Suno で作った曲を
##   つなぎ目で重ねて切ったもの。ループの頭は .import の loop_offset（秒）。
## - ふだんの曲は局ごとに 1 と 2 を交互に。リーチの曲もリーチが入るたびに交互に。
##   設定（opt.normal / opt.riichi_bgm：0=交互、1・2=その曲だけ）で決めた曲にもできる。
## - リーチが入ると、ふだんの曲を止めてリーチの曲を頭から流す。リーチが無くなったら、ふだんの曲を続きから。
## - 掛け声は VOICEVOX で作った mp3（assets/voice/{席}_{言葉}.mp3）。
## - 音量はバス（SoundBGM / SoundSFX / SoundVoice → Master。default_bus_layout.tres）で調整する。Master には触らない。
## 設定は user://sound.cfg に保存する。

const CFG_PATH := "user://sound.cfg"
const BUS_BGM := "SoundBGM"
const BUS_SFX := "SoundSFX"
const BUS_VOICE := "SoundVoice"
const SFX_POOL := 8
const FADE := 0.5                 # BGM の切り替えのフェード（秒）

var opt := {"bgm": true, "sfx": true, "voice": true, "volume": 0.7, "normal": 0, "riichi_bgm": 0}

var _sfx := {}
var _sfx_players: Array[AudioStreamPlayer] = []
var _voice_players: Array[AudioStreamPlayer] = []   # 席ごとに1つ（同じ席の声は言い直す）
var _sfx_next := 0
var _discard_i := 0
var _voice_cache := {}
var _bgm_normal: AudioStreamPlayer
var _bgm_riichi: AudioStreamPlayer
var _bgm_on := false
var _tense := false
var _normals: Array[AudioStream] = []
var _riichis: Array[AudioStream] = []
var _normal_i := 0
var _riichi_i := 0
var _rounds := 0
var _hush := false   ## 和了・流局で BGM を消している（次の局で戻す）
var _tw: Tween


func _ready() -> void:
	_load_opt()
	for name in ["call", "riichi", "win", "draw", "cutin"]:
		_sfx[name] = load("res://assets/sfx/%s.wav" % name)
	for kind in ["strong", "weak"]:
		var arr := []
		for v in 3: arr.append(load("res://assets/sfx/discard_%s_%d.wav" % [kind, v]))
		_sfx["discard_" + kind] = arr
	for i in SFX_POOL: _sfx_players.append(_make_player(BUS_SFX))
	for i in 4: _voice_players.append(_make_player(BUS_VOICE))
	_bgm_normal = _make_player(BUS_BGM)
	for i in [1, 2]:
		_normals.append(load("res://assets/bgm/normal_%d.ogg" % i))
		_riichis.append(load("res://assets/bgm/riichi_%d.ogg" % i))
	_normal_i = maxi(0, opt.normal - 1)
	_bgm_normal.stream = _normals[_normal_i]
	_bgm_riichi = _make_player(BUS_BGM)
	_bgm_riichi.stream = _riichis[0]
	_apply_volumes()
	if opt.bgm: bgm_start()


func _exit_tree() -> void:
	_bgm_on = false
	for p in _sfx_players + _voice_players + [_bgm_normal, _bgm_riichi]: p.stop()


func _make_player(bus: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = bus
	add_child(p)
	return p


## 読み込みが済んだか（以前は合成を待っていた。今はファイルなので常に済んでいる）
func is_ready() -> bool:
	return not _sfx.is_empty()


# ===== 設定 =====

func set_opt(key: String, value) -> void:
	if not opt.has(key): return
	opt[key] = type_convert(value, typeof(opt[key]))
	_save_opt()
	_apply_volumes()
	if key == "bgm":
		if value: bgm_start()
		else: bgm_stop()
	elif key == "normal" and opt.normal > 0:
		_change_normal(opt.normal - 1)


func _load_opt() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) != OK: return
	for k in opt.keys():
		if cf.has_section_key("sound", k):
			var v = cf.get_value("sound", k)
			opt[k] = type_convert(v, typeof(opt[k]))


func _save_opt() -> void:
	var cf := ConfigFile.new()
	for k in opt.keys(): cf.set_value("sound", k, opt[k])
	cf.save(CFG_PATH)


func _apply_volumes() -> void:
	var v: float = clampf(opt.volume, 0.0, 1.0)
	_set_bus(BUS_BGM, v * 0.5, opt.bgm)
	_set_bus(BUS_SFX, v, opt.sfx)
	_set_bus(BUS_VOICE, minf(1.0, v * 1.2), opt.voice)


func _set_bus(name: String, lin: float, on: bool) -> void:
	var i := AudioServer.get_bus_index(name)
	if i < 0: return
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(lin, 0.00001)))
	AudioServer.set_bus_mute(i, not on or lin <= 0.0)


# ===== 効果音 =====

func discard(strong: bool) -> void:
	var arr: Array = _sfx["discard_strong" if strong else "discard_weak"]
	_discard_i = (_discard_i + 1) % arr.size()
	_play_sfx(arr[_discard_i])

func call_sfx() -> void:
	_play_sfx(_sfx["call"])

func riichi() -> void:
	_play_sfx(_sfx["riichi"])

func win() -> void:
	_play_sfx(_sfx["win"])

## 満貫以上のカットインの「ズバシャー」（tools/make_cutin_sfx.py）
func cutin_sfx() -> void:
	_play_sfx(_sfx["cutin"])

func draw_sfx() -> void:
	_play_sfx(_sfx["draw"])


func _play_sfx(s: AudioStream) -> void:
	if not opt.sfx: return
	var p := _sfx_players[_sfx_next]
	_sfx_next = (_sfx_next + 1) % _sfx_players.size()
	p.stream = s
	p.play()


# ===== 掛け声（席ごとに声が違う）。word は chi / kan / pon / riichi / ron / tsumo =====

func voice(seat: int, word: String) -> void:
	if not opt.voice or seat < 0 or seat > 3: return
	var key := "%d_%s" % [Cast.seats[seat], word]   # 声はキャラごと
	var s: AudioStream = _voice_cache.get(key)
	if s == null:
		var path := "res://assets/voice/%s.mp3" % key
		if not ResourceLoader.exists(path): return
		s = load(path)
		_voice_cache[key] = s
	var p := _voice_players[seat]
	p.stream = s
	p.play()


## 役名 → 読み上げのファイル名（assets/voice/{席}_y_{名前}.mp3、tools/make_yaku_voices.ps1 で作る）
const YAKU_VOICE := {
	"立直": "riichi", "一発": "ippatsu", "門前清自摸和": "tsumo", "嶺上開花": "rinshan", "槍槓": "chankan",
	"海底摸月": "haitei", "河底撈魚": "houtei", "断么九": "tanyao", "清一色": "chinitsu", "混一色": "honitsu",
	"混老頭": "honroutou", "三槓子": "sankantsu", "七対子": "chiitoitsu", "平和": "pinfu",
	"二盃口": "ryanpeikou", "一盃口": "iipeikou", "役牌 白": "haku", "役牌 發": "hatsu", "役牌 中": "chun",
	"三色同順": "sanshoku", "一気通貫": "ittsu", "対々和": "toitoi", "三暗刻": "sanankou",
	"三色同刻": "sanshokudoukou", "小三元": "shousangen", "混全帯么九": "chanta", "純全帯么九": "junchan",
	"国士無双": "kokushi", "四暗刻": "suuankou", "大三元": "daisangen", "字一色": "tsuuiisou",
	"緑一色": "ryuuiisou", "清老頭": "chinroutou", "四槓子": "suukantsu", "大四喜": "daisuushii", "小四喜": "shousuushii",
	"満貫": "mangan", "跳満": "haneman", "倍満": "baiman", "三倍満": "sanbaiman", "数え役満": "kazoe", "役満": "yakuman",
}
const WIND_VOICE := {"東": "ton", "南": "nan", "西": "sha", "北": "pei"}

## 役（[名前, 翻]）や「満貫」などの読み上げのファイル名。無ければ ""
static func yaku_voice_key(yaku_name: String, n = null) -> String:
	if yaku_name in ["ドラ", "裏ドラ", "赤ドラ"]:
		var c := clampi(int(n), 1, 8 if yaku_name != "赤ドラ" else 4)
		return {"ドラ": "dora", "裏ドラ": "ura", "赤ドラ": "aka"}[yaku_name] + str(c)
	if yaku_name.begins_with("場風 ") or yaku_name.begins_with("自風 "):
		return WIND_VOICE.get(yaku_name.substr(3), "")
	if yaku_name.ends_with("倍役満"):
		return "wyakuman"
	return YAKU_VOICE.get(yaku_name, "")

## 和了の役を読み上げる（席ごとの声）。鳴らせたら true
func yaku_voice(seat: int, yaku_name: String, n = null) -> bool:
	var key := yaku_voice_key(yaku_name, n)
	if key == "": return false
	voice(seat, "y_" + key)
	return opt.voice and _voice_cache.has("%d_y_%s" % [Cast.seats[seat], key])


# ===== BGM =====

func bgm_start() -> void:
	if _bgm_on: return
	_bgm_on = true
	_switch(true)


func bgm_stop() -> void:
	_bgm_on = false
	if _tw: _tw.kill()
	_bgm_normal.stop()
	_bgm_normal.stream_paused = false
	_bgm_riichi.stop()


## 誰かがリーチしているか。変わったときだけ曲を切り替える（リーチの曲は入るたびに 1 と 2 を交互に）
func set_tense(v: bool) -> void:
	if v == _tense: return
	_tense = v
	if v and not _bgm_riichi.playing:
		if opt.riichi_bgm > 0: _riichi_i = opt.riichi_bgm - 1
		_bgm_riichi.stream = _riichis[_riichi_i]
		_riichi_i = (_riichi_i + 1) % _riichis.size()
	if _bgm_on and not _hush: _switch(false)


## 2人目以降のリーチ：前のリーチ者の曲を上書きする（もう一方のリーチ曲を頭から。フェードでつなぐ）。
## 曲を1つに決めているときは、頭から掛け直さずそのまま
func riichi_overwrite() -> void:
	if not _tense or _hush or not _bgm_on or opt.riichi_bgm > 0: return
	var next := _riichis[_riichi_i]
	_riichi_i = (_riichi_i + 1) % _riichis.size()
	if _tw: _tw.kill()
	_tw = create_tween()
	_tw.tween_property(_bgm_riichi, "volume_db", -40.0, 0.35)
	_tw.tween_callback(func():
		_bgm_riichi.stream = next
		_bgm_riichi.play())
	_tw.tween_property(_bgm_riichi, "volume_db", 0.0, 0.35)


## 和了・流局：BGM をすっと消す（リーチの曲も止まる）。次の局の頭で new_round が戻す
func hush() -> void:
	_hush = true
	if _tw: _tw.kill()
	_tw = create_tween().set_parallel()
	for p in [_bgm_normal, _bgm_riichi]:
		if p.playing and not p.stream_paused:
			_tw.tween_property(p, "volume_db", -40.0, 0.25)
	_tw.chain().tween_callback(func():
		_bgm_riichi.stop()
		if _bgm_normal.playing: _bgm_normal.stream_paused = true)


## 局が始まった：2局目からは、ふだんの曲をもう一方に替えて頭から（フェードで）。
## 消していた BGM・鳴りっぱなしのリーチの曲（局の途中で新しい対局にしたとき）もここで戻す
func new_round() -> void:
	_rounds += 1
	var back := _hush or _tense
	_hush = false
	_tense = false
	if _rounds > 1 and opt.normal == 0:
		_change_normal((_normal_i + 1) % _normals.size())
	if back and _bgm_on: _switch(false)


## ふだんの曲を i 番に替えて頭から（鳴っていればフェードで）
func _change_normal(i: int) -> void:
	if _normals[i] == _bgm_normal.stream: return
	_normal_i = i
	var next := _normals[i]
	if not _bgm_on or _tense or not _bgm_normal.playing or _bgm_normal.stream_paused:
		# 今は鳴っていない：替えておくだけ（リーチが明けたら新しい曲を頭から）
		_bgm_normal.stop()
		_bgm_normal.stream_paused = false
		_bgm_normal.stream = next
		return
	if _tw: _tw.kill()
	_tw = create_tween()
	_tw.tween_property(_bgm_normal, "volume_db", -40.0, FADE)
	_tw.tween_callback(func():
		_bgm_normal.stream = next
		_bgm_normal.play())
	_tw.tween_property(_bgm_normal, "volume_db", 0.0, FADE)


func is_tense_playing() -> bool:
	return _bgm_riichi.playing and not _bgm_riichi.stream_paused


## いまの状態の曲へ切り替える。前の曲はフェードアウト（ふだんの曲は一時停止して、あとで続きから）
func _switch(first: bool) -> void:
	var on := _bgm_riichi if _tense else _bgm_normal
	var off := _bgm_normal if _tense else _bgm_riichi
	if _tw: _tw.kill()
	if on.stream_paused:
		on.stream_paused = false   # ふだんの曲は続きから
	if not on.playing:
		on.play()                  # リーチの曲は毎回頭から
	on.volume_db = 0.0 if first else -40.0
	_tw = create_tween().set_parallel()
	_tw.tween_property(on, "volume_db", 0.0, FADE)
	if off.playing and not off.stream_paused:
		_tw.tween_property(off, "volume_db", -40.0, FADE)
		_tw.chain().tween_callback(func():
			if off == _bgm_normal: off.stream_paused = true
			else: off.stop())
