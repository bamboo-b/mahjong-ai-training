class_name Cast
## 席 → キャラ（CharData.CHARS の番号）。自分は選んだキャラ、相手の3人は残りのキャラから（対局ごとにランダム）
## （声のファイル assets/voice/{キャラの番号}_*.mp3 と絵もこれで引く）

static var seats := [0, 1, 2, 3]

## shuffle：相手を残りのキャラからランダムに選ぶ（false なら番号の若い順）
static func pick(me_char: int, shuffle := false) -> void:
	var others := []
	for i in CharData.CHARS.size():
		if i != me_char:
			others.append(i)
	if shuffle:
		others.shuffle()
	seats = [me_char] + others.slice(0, 3)

## 対局の途中で自分のキャラを変える：そのキャラが相手に座っていれば入れ替える
static func set_me(c: int) -> void:
	var i := seats.find(c)
	if i > 0:
		seats[i] = seats[0]
	seats[0] = c

static func of(p: int) -> Dictionary:
	return CharData.CHARS[seats[p]]

## 卓の名前：自分は「あなた」、相手はキャラの名前
static func names() -> Array:
	return ["あなた", of(1).name, of(2).name, of(3).name]
