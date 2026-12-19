# Rust beta (branch: rust-beta)

main.gd の全コードを godot-rust (gdext) の GDExtension として Rust 側へ移行したベータ。
実行経路は Rust の `Main` クラス（`rust/src/main_class.rs` + `rust/src/methods_*.rs`）で、
`main.tscn` はスクリプトではなく `type="Main"` ノードを直接使う。main.gd は移行元として
参照用に残してあるだけで、実行経路には入っていない。

## 移行元について
- 最新 main の main.gd は 1,216,750 bytes で GitHub API 経由では取得できなかったため、
  ローカルに取得済みだった少し古い版（17,447行 / 522関数）を移行元とした。
  最新版との差分は未反映。再変換は `python3 tools/gd2rust.py main.gd rust/src`。

## 変換カバレッジ（機械変換）
- 関数: 593 / 593 を Rust メソッドとして生成（ユーザーが最新 main.gd から再生成した版が土台）
- `// GD:` 未変換コメント: 3,198 文 → 0 文（変換器 v2 + tools/fix_generated.py で解消）
  - 複数行文の結合、match アーム、三項演算子、Dictionary リテラル
    （crate::gd_dict）、ラムダ、and/or/not、is/as、await、$Node、
    range() ループ、Godot 値コンストラクタ、X.new() 等を変換
  - 15,861 文を変換、367 文は式文として出力（fallback。構文は Rust だが
    型付け・API 適合は未検証）

## 未変換・未検証事項
- コンパイル未検証（開発環境に cargo / rustc / Godot が無い）。
  型は多くが Variant になっており、Godot API 呼び出し・Dictionary/Array 操作等は
  手作業での型付けと書き換えが必要。そのままではビルドは通らない見込み。
- 複数行文字列（シェーダーソース）5 箇所は v1 変換時に本文が失われており、
  空の raw string プレースホルダになっている。再生成時は変換器 v2 が
  複数行文字列を保持する。
- 再変換: `python3 tools/gd2rust.py main.gd rust/src`（v2）。
  生成済みファイルへの再適用は `python3 tools/fix_generated.py rust/src`。
- デフォルト引数は落としている。呼び出し側の補完が必要な箇所がある。
- audit_overlap.gd / audit_path.gd は開発用ツールのため GDScript のまま。
- Android x86 / x86_64 はエミュレータ検証用に gdextension 側にも残してある。

## ビルド
```
cd rust && cargo build
```
生成されたライブラリを `coaster_rust.gdextension` のパスに合わせて配置する。
