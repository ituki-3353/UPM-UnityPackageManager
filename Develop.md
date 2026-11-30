# Develop

## 開発ルール

### 言語
- 回答・質問・考察・途中経過・会話・メモ・履歴は、すべて日本語で書く。
- 例外: Unicode の問題で、コード上の日本語が原因で不具合が起きる場合は、その部分だけ日本語を使わない。

### バージョン
- バージョンは `0.<マイナー>.<パッチ>` で表す。現在は **0.2.0 beta**（package.json では `0.2.0-beta`）。
- 以前のバージョン記録（v0.2.0〜v0.8.7）は無効とし、そこまでの開発をまとめて **0.1.0** とする（GitHub のタグ・Release は v0.1.0。旧 v0.8.7 のコミット d6b2a5d を指す）。
- タグと Release の名前は `v<バージョン>`（例: v0.1.0、v0.2.0-beta）。
- 変更してexe化するたびに、3つ目の数字（パッチ）を上げる。例: 0.2.0 → 0.2.1 → 0.2.2 …

### exe化とバックアップ
- 変更するたびにexe化する（resources/app へ反映し、package.json と resources/app/package.json のバージョンを上げる）。
- exe化の前に、変更前の状態（resources/app と UPM.exe）を backup/<日付> に退避する。
- 前々回のexeファイルのバックアップは削除する。

### GitHub（https://github.com/ituki-3353/UPM-UnityPackageManager）
- コミットとプッシュは、変更するたびに毎回行う。
- リリースは、指定があったときだけ行う。
  - リリースするときは、必ず説明（何が変わったか・インストール方法・注意点）を付ける。
  - インストーラは `ruby installer\build.rb` で作り、`dist\UPM-Setup-<バージョン>.exe` を添付する。

### 記録
- 変更の履歴と考察は、すべて Journal.md に記録する。Claude（AI アシスタント）に関することも含める。
- README.txt には使い方と機能の説明を書く。変更履歴は書かない（Journal.md に書く）。

### UI の例
- UI の例（デザイン案）は、UI-Samples フォルダーに png で保存する。
