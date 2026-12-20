# ぼいぼまーじゃん（ソースコード）

Android アプリ「ぼいぼまーじゃん」（個人制作の非公式ファン作品）のソースコードです。
麻雀 AI「Mortal」（AGPL-3.0-or-later）を組み込んでいるため、アプリのプログラム全体を AGPL-3.0-or-later で公開しています（LICENSE）。

## 含まれていないもの

次のものはこのリポジトリに含まれていません。そのため、このままではアプリとして動きません。

- キャラクターのイラスト・アニメーション（ジム@Who inside さんのアニメーション素材を改変したもの）
- 声（VOICEVOX）、BGM、効果音、牌の絵、フォント、アイコン
- 学習済みモデル（`godot/models/` の Mortal-S42・Miai の重み。それぞれ配布元から入手）

これらはプログラムではなく素材で、それぞれの作者・配布元の規約に従って使っています。AGPL の対象ではなく、このリポジトリから再配布・流用することはできません。

## 構成

- `godot/` … Godot 4.7 のプロジェクト（GDScript・シーン・設定）
- `godot/native/mortal/` … Mortal と Miai を Godot の中で動かす GDExtension（Rust）。`build.sh` でビルド
- `godot/native/mikiri/` … Miai の推論エンジン Mikiri（C++、MIT License）。`build.rs` が一緒にビルドする
- `godot/assets/licenses/` … アプリ内で表示するライセンス全文
- `mobile/riichi-wasm/` … Mortal の libriichi から推論に要る部分を写したクレート

## 使っているもの

- Mortal・libriichi（https://github.com/Equim-chan/Mortal 、AGPL-3.0-or-later）
- Mortal-S42 の重み（Apache-2.0）
- Miai Mahjong by nanomena（https://riichi.miai.moe/ ）：Mikiri（MIT License）、重み（Miai Model License 1.0）
- Godot Engine（MIT License）
- 推論: tract（MIT / Apache-2.0）
