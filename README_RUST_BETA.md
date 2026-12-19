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
- 関数: 522 / 522 を Rust メソッドとして生成
- トップレベル変数: 408 フィールド、定数: 60（コメントとして保持）
- 文: 12,163 文を変換、2,149 文は変換できず `// GD:` コメントとして保持（TODO）

## 未変換・未検証事項
- コンパイル未検証（開発環境に cargo / rustc / Godot が無い）。
  型は多くが Variant になっており、Godot API 呼び出し・Dictionary/Array 操作・
  ラムダ・match・await 等は手作業での型付けと書き換えが必要。
- デフォルト引数は落としている。呼び出し側の補完が必要な箇所がある。
- audit_overlap.gd / audit_path.gd は開発用ツールのため GDScript のまま。
- Android x86 / x86_64 はエミュレータ検証用に gdextension 側にも残してある。

## ビルド
```
cd rust && cargo build
```
生成されたライブラリを `coaster_rust.gdextension` のパスに合わせて配置する。
