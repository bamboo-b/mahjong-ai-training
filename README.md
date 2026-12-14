# 麻雀AIトレーニング（ソースコード）

Android アプリ「麻雀AIトレーニング」のソースコードです。
麻雀 AI「Mortal」（AGPL-3.0-or-later）を組み込んでいるため、アプリのプログラム全体を AGPL-3.0-or-later で公開しています（LICENSE）。

## 含まれていないもの

次のものはこのリポジトリに含まれていません。そのため、このままではアプリとして動きません。

- キャラクターのイラスト・アニメーション（ジム@Who inside さんのアニメーション素材を改変したもの）
- 声（VOICEVOX）、BGM、効果音、牌の絵、フォント、アイコン
- 学習済みモデル（`godot/models/mortal-s42.onnx`）

これらはプログラムではなく素材で、それぞれの作者・配布元の規約に従って使っています。AGPL の対象ではなく、このリポジトリから再配布・流用することはできません。

## 構成

- `godot/` … Godot 4.7 のプロジェクト（GDScript・シーン・設定）
- `godot/native/mortal/` … Mortal を Godot の中で動かす GDExtension（Rust）。`build.sh` でビルド
- `mobile/riichi-wasm/` … Mortal の libriichi から推論に要る部分を写したクレート

## 使っているもの

- Mortal・libriichi（https://github.com/Equim-chan/Mortal 、AGPL-3.0-or-later）
- Mortal-S42 の重み（Apache-2.0）
- Godot Engine（MIT License）
- 推論: tract（MIT / Apache-2.0）
