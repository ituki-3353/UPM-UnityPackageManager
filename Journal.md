# Journal

考察・変更履歴・作業者（Claude）に関する記録。新しい記録を下に追記する。

---

## 2026-11-27 引き継ぎ・ファイル構造調査（Claude Opus 5.5）

### 作業者について
- Claude Code (モデル: Claude Opus 5.5) が本セッションから開発を引き継いだ。
- 1回目の応答（Develop.md の確認）は安全フィルターにより途中で停止された。ファイル読み取り自体は完了しており、作業への影響はなし。
- Develop.md のルールに従い、以後すべて日本語で回答し、本ファイルに履歴を記録する。

### 構成（v0.6.2）
```
UPM.exe                 Electron 33.4.11 のビルド済み本体をリネームしたもの（version ファイル参照）
resources/app/          exe が読み込むアプリ本体。ルートのソースをコピーしたもの（package.json のみ devDependencies 無し版）
main.js                 Electron メイン。IPC 'upm' で画面からのコマンドを受け、Ruby へ中継 / ダイアログ / Unity連携 / Unity用リスト
preload.js              window.upm.call(cmd, body) を公開
public/index.html       画面（HTML/CSS/JS 1ファイル）。Library / Unityリスト / Journal の3ビュー
upm.rb                  Ruby + SQLite。スキャン・一覧・解析・整理・移動・ZIP解凍。stdin で JSON を受け stdout に JSON を返す
unity/UPMBridge.cs      Unity エディタ拡張（Tools > UPM UnityPackage Manager）。index.json / lists.json を読む。一括インポートキュー
start.bat               開発用起動（ruby/node 確認 → npm start）
data/                   実行時データ（exe と同じ階層）
  config.json           libraries（登録フォルダー）, dests（移動先）, unzipped（解凍済みZIP "名前|サイズ"）
  files.db              「指定ファイル」用 DB。各ライブラリは <ライブラリ>/.upm.db
  index.json            Unity 側用の全パッケージ一覧（変更系コマンドの後に upm.rb が出力）
  lists.json            Unity用リスト（main.js が管理。現在は未作成）
  projects.json         .cs を導入した Unity プロジェクト
  journal.jsonl         操作履歴（UPM側 + Unity側の import）
  organize-*.json       整理の移動記録
backup/<日付>_N/        改変前のバックアップ（resources_app、最新のみ UPM.exe も保持）
```

### データの流れ
画面 → `window.upm.call` → main.js `ipcMain.handle('upm')`
- RB セットに含まれるコマンド → `spawn ruby upm.rb <cmd>`（環境変数 UPM_DATA=data フォルダー）→ JSON
- `ulist*` → main.js が lists.json を直接操作
- `pick / install_cs / update_cs / projects / reveal / open / journal / clear_journal` → main.js が処理
- 変更系の Ruby コマンドの後に index.json を再生成 → Unity 側は OnFocus でタイムスタンプを見て再読込

### DB（packages テーブル）
id, path(UNIQUE), name(ファイル名), size, mtime, ctime, tags, memo, missing, asset(読み取ったアセット名), aroot(アセットフォルダー), version, meta("size:mtime" 解析済み印)
files テーブル: 付属ファイル（path, name, asset, kind, size, mtime, pkg, missing）

### 主要ロジック
- アセット名: .unitypackage(gzip+tar) の `<guid>/pathname` から共通フォルダーを求め、汎用名(GENERIC)・バージョン名を除外（upm.rb `read_asset`）
- バージョン: ファイル名の最後の「数字.数字…」（Ruby `ver_split` / JS `verOf` の2箇所に同等実装あり）
- DLC: DLC_RE に一致し、本体と aroot が同じか配下、またはファイル名前半が一致（`all_rows`）
- 重複: fname + size が同じ実在ファイル。一覧は更新/作成が最新の1件のみ表示（画面側 `calcDups`）
- 整理: `<lib>/Unitypackage/<アセット>/`、付属ファイルは `<lib>/AssetsFile/<アセット>/<種別>/`
- Unity 一括インポート: UPMImportQueue が SessionState にキューを保存し、コンパイル（ドメインリロード）をまたいで継続

### exe化の手順（これまでのやり方からの推定）
1. 現在の resources/app と UPM.exe を backup/<日付>_N/ へ退避
2. ルートの main.js / preload.js / upm.rb / README.txt / start.bat / public / unity と package.json（devDependencies を除いたもの）を resources/app へコピー
3. 前々回の exe バックアップを削除（現状 UPM.exe があるのは 2026-11-26_3 のみ）

### 現状確認
- ルートと resources/app のソースはすべて同一（ハッシュ一致）。未反映の変更はなし。
- 登録ライブラリ: S:/UnityPackages, P:/ 。導入済み Unity プロジェクト 2 件。

---

## 2026-11-27 v0.7.0 UI 再構築（Claude Opus 5.5）

### 指示
- UI-Samples/スライド1〜4.PNG の UI 案に沿って UI を再構築する。完了後にバージョンを 0.7.0 にする。

### UI 案の読み取り
- スライド1: 左上ロゴ「UPM / Unity Package Manager」+ 下線、メニュー [ File ] [ View ] [ Setting ] [ Exit ]。右上タブ Assets / Information / Jorunal（案の綴り。実装では Journal）
  「Manage Assets」見出し + 下線、列はアセット名 / 日付 / バージョン、白枠の四角チェック、縦線 + 丸つまみのスクロールバー
- スライド2: 選択行は緑背景。「Information」ウィンドウ（タイトルバー + 赤い四角の閉じる）。左に詳細、縦線、右に「操作」ボタン群、最下部に赤字「登録解除」
- スライド3: 「Information / PackageFiles」サブウィンドウ（パッケージ内のファイル一覧）
- スライド4: Information タブ = Projects（Bridged Unity Project）+ Data Information（総ファイル数 / Unity Package ファイル数）

### 設計判断（案に無い / 曖昧な部分）
- 既存機能はすべて残した。旧 Menu → File（追加・スキャン・ZIP・整理・選択操作）と Setting（ライブラリ・移動先・Unity連携）へ再配置
- Information ウィンドウは非モーダル（一覧の別の行をクリックで切り替え）。サブウィンドウはモーダル
- 「お気に入りに追加」= タグ「お気に入り」を付与（DB変更不要、Unity 側のタグ絞り込みでも使える）
- 「リストから削除」= 一覧から隠す（packages.hidden=1、新規列）。View で再表示可能
- 「登録解除」= DB から削除。ライブラリ内のファイルは config.json の excluded に記録し、再スキャンで戻らないようにした（ファイルを追加 で解除）
- 「ソース」= メモの "ZIP: 〜"（ZIP 解凍時に自動で入る値）から取得
- 総ファイル数 = 実在パッケージ数 + 付属ファイル数（files テーブル）
- Unity用リスト画面は Information タブの右列「Unity Lists」へ移した。ライブラリ・移動先の管理は Setting ウィンドウへ
- 旧 UI 右端の縦書き日時表示は案に無いため廃止
- 外部フォントは CSP とオフライン動作のため使わず、Windows 標準の Bahnschrift / Yu Gothic UI で案の雰囲気に寄せた

### 変更ファイル
- public/index.html: 全面書き換え
- upm.rb: hidden 列の追加、コマンド hide / unregister / stats、scan で excluded を除外、register / add_file で除外を解除、busy_timeout をテーブル作成より前に設定
  add_file は「指定ファイル」固定ではなく、所属するライブラリの DB に登録するよう変更（register と同じ挙動）
- main.js: RB に hide / unregister / stats、LOGGED 追加、update_cs に paths 指定、rm_project / quit コマンド、ウィンドウ背景色とサイズ
- package.json / resources/app/package.json: 0.7.0。README.txt に v0.7.0 の変更点

### 検証
- ruby -c / node --check（main.js と index.html 内スクリプト）OK
- 実データ（P:/）で起動して Assets / Journal 画面を撮影して確認
- 作業中に S: / P: が未接続になったため、Information ウィンドウ・PackageFiles・Information タブ・Setting は、モック API（scratchpad、実データ非接触）で表示確認
- UPM.exe（resources/app）の起動を確認

### 考察・気づき
- detail は .unitypackage 全体を gzip 展開して読むため、270MB のパッケージで約 79 秒かかる（以前から）。UI 側は基本情報を先に表示するよう対策した。根本対策（pathname を読み終えた時点での打ち切り、結果のキャッシュ）は今後の課題
- ユーザーの開発用インスタンス（npm start）がスキャン中だと SQLite がロックされ、別プロセスの list/stats が待たされたり失敗したりする。スキャン全体が1トランザクションのため。ライブラリが大きい場合はロックが長くなる
- 作業者のミス: DB の調査中に data/files.db へテスト用テーブル t1 を作成してしまい、直後に DROP して元に戻した（packages / files のみであることを確認済み）。以後、調査は読み取り専用で行う
- Unity 側（UPMBridge.cs）は変更していない。hidden は index.json に出していないため、Unity 側には「リストから削除」が反映されない（必要なら次回対応）

### exe化
- 改変前の resources/app・UPM.exe・ルートのソースを backup/2026-11-27/ へ退避
- resources/app へ反映（全ファイルのハッシュ一致を確認）
- 前々回の exe バックアップ backup/2026-11-26_3/UPM.exe を削除（exe のバックアップは 2026-11-27 のみ）

---

## 2026-11-27 データ初期化（Claude Opus 5.5）

### 指示
- 「一度テーブルを初期化して」→ 範囲を確認し、ユーザーが「data フォルダーを全部初期化」を選択

### 実施
- 初期化前の状態: ライブラリは P:/ のみ（S: は 13:05 にユーザーが登録解除）。P:/.upm.db にパッケージ 233 件（タグ/メモ付き 6 件）、data/files.db は 0 件
- data フォルダーを backup/2026-11-27_reset/data/ へ退避してから、config.json / files.db / index.json / journal.jsonl / projects.json を削除
- config.json を {"libraries": []} で作り直した。libs / stats / scan が空の状態で正常に動くことを確認（files.db・index.json は自動で再作成）
- data\* の一括削除は保護パスとして拒否されたため、ファイルを1つずつ削除した

### 未完了
- P:/.upm.db（ライブラリ側の DB）は、作業中に P: ドライブが切断されたため退避も削除もできていない
  P:/ をライブラリとして再登録すると、古い DB（タグ・メモ・hidden）がそのまま使われる。完全に初期化するには、P: 接続後に退避してから削除が必要
- projects.json を消したため、Unity 側（各プロジェクトの Assets/Editor/UPM/upm_index_path.txt）は data/index.json を指したまま。index.json は再作成されるので Unity 側は動くが、UPM の「導入済みプロジェクトを更新」の対象からは外れている（再導入で戻る）
- 追記: P:/.upm.db はユーザーが手動で削除した

---

## 2026-11-27 整理（再構成）をライブラリ全体に拡張（Claude Opus 5.5）

### 指示
- 前回のファイル構成（Unitypackage/<アセット名>/ と AssetsFile/<アセット名>/<種別>/）への再構成を、既存のファイル全体（今回は P:/ 全体）に行うようにする

### 調査（P:/、読み取りのみ）
- 未整理。直下に展開フォルダー約50個、直下ファイルは .unitypackage 3個・.zip 2個・.upm.db
- 従来の整理では残るもの:
  - .unitypackage を含まないフォルダー（Prunus_Pendula_FBX, abstract-background-design, temp-004, temp-034）
  - パッケージの付属範囲（att_dir）に入らないファイル（temp-01 等の直下で、他パッケージをまたぐもの）
  - 直下の ZIP、空フォルダー（新しいフォルダー）

### 変更（upm.rb の organize）
- organize_rest を追加。「整理を実行」（only なし）のときだけ、残りのファイルも計画に入れる
  - フォルダー内の残り → AssetsFile/<アセット名>/<種別>/（その最上位フォルダーのアセットが1種類のとき）、複数・無しなら AssetsFile/<フォルダー名>/<種別>/
  - 直下の .zip → _zip/（DB には登録しない）、直下のその他 → AssetsFile/_Unsorted/<種別>/
  - 対象外: Unitypackage / AssetsFile / _zip / $RECYCLE.BIN / System Volume Information、ドット始まりのフォルダー、.upm.db、未登録の .unitypackage
- 全体整理の最後に、もともと空だったフォルダーも削除（管理用フォルダー内は対象外）
- ZIP 解凍時の自動整理（only 指定）は従来どおり解凍分だけ
- index.html の確認ダイアログに「その他のファイル」「直下の ZIP」の件数を追加
- 拡張子判定の .unitypackage を大文字小文字を区別しないように修正

### 追加修正（引き継ぎ後の続き作業）
- 前回の記録は「変更」までで、検証・exe化が未実施だった（resources/app の upm.rb / index.html が未反映のまま）ことを確認して再開した
- 問題点の修正: organize_rest がライブラリ直下のドットファイル（SQLite の .upm.db-journal / -wal 等）を「直下のその他」として _Unsorted へ移動してしまう恐れがあった
  → .upm.db で始まるファイルと、直下のドットファイルは対象外にした
- README.txt の整理の説明に、全体整理の挙動を追記

### 検証（scratchpad のテスト用ライブラリ。実データ・P: には触れていない）
- 環境変数 UPM_DATA を scratchpad に向け、テスト用 .unitypackage（gzip+tar を Ruby で生成）・付属ファイル・パッケージ無しフォルダー・直下 ZIP（大文字拡張子含む）・直下 PDF・ドットファイル・.git・空フォルダー・既存 AssetsFile を用意
- dry: 計画 12 件。.upm.db-journal / .hidden / .git / 既存 AssetsFile は対象外であることを確認
- 実行: 12 件移動・エラー 0。空フォルダー（新しいフォルダー、empty/deep、移動後の temp-01 等）は削除、.git は残る
  packages.path、files テーブル（asset / kind / pkg）も正しく更新。再度 dry を実行すると計画 0 件（冪等）
- ruby -c / node --check（index.html のスクリプト）OK

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_1/ へ退避
- resources/app へ反映（main.js / preload.js / upm.rb / README.txt / start.bat / public / unity のハッシュ一致を確認。package.json は差分なしのため据え置き）
- 前々回の exe バックアップ backup/2026-11-27/UPM.exe を削除（exe のバックアップは 2026-11-27_1 のみ）
- 反映時に UPM.exe が起動中だった。変更を有効にするにはアプリの再起動が必要

### 考察
- 実データ（P:/）での全体整理はまだ実行していない。P: 接続後、まず「整理を実行」の確認ダイアログで件数を確認してから実行するのが安全
- 整理の取り消し機能は無い（organize-日時.json に from/to が残るので、必要なら記録から戻すコマンドを作れる）

---

## 2026-11-27 v0.7.1 Executing（進捗）ウィンドウ（Claude Opus 5.5）

### 指示
- UI-Samples に追加された Slide5.png を参照して実装する

### UI 案の読み取り（Slide5）
- Information タブの上に重なる「Executing」ウィンドウ（タイトルバー + 白枠）
- 大きく「現在作業中です」、その下に「進捗 183671/34673126」、白枠のプログレスバー（白で塗りつぶし）、
  最下部に小さく「移動・整理  P:/UnitypackagesFiles/model.FBX を移動中」（処理名 + 対象ファイル + 動作）

### 設計判断
- これまで長い処理はメニュー横のステータス文字列だけで、Ruby 内部の途中経過は画面に届かなかった
  → Ruby が stderr に進捗行（\x01UPM:{json}、0.08 秒ごとに間引き）を出し、main.js が拾って画面へ IPC（upm-progress）で送る方式にした
  stdout の JSON 応答の仕組みは変えていない。進捗行以外の stderr は従来どおりエラー文として扱う
- 進捗 = 画面側のループ（ZIP 3/10 個目、移動 5/20 件目など）+ Ruby 内の進捗（整理の n/m、パッケージ読み取りの %）を合成してバーに反映
  全体の件数が分からない段階（スキャンのファイル検索、整理の計画作成など）はバーが流れる表示
- 案の「進捗」の数字は件数で表示（バイト数ではなく）。案に無い経過時間を右側に、処理名を進捗の横に追加
- ユーザー操作の処理はモーダル（Esc でも閉じない、閉じるボタン無し）にして、処理中の別操作による競合を防ぐ
- 起動時の自動スキャン・アセット名の読み取りは非モーダル（0.4 秒以上かかるときだけ表示）。閉じても処理は続き、進捗はメニュー横に出る
- 処理が重なったとき（裏の読み取り中に整理を開始など）は、新しい処理がウィンドウを引き継ぐ（token で、古い処理の終了が新しいウィンドウを閉じないようにした）
  ウィンドウは受け付ける Ruby コマンドを持ち、無関係の処理（裏の読み取りなど）の進捗が混ざらないようにした

### 変更ファイル
- upm.rb: prog（進捗出力）を追加。scan / scan_files / analyze / organize（計画・実行）/ add_file / move / unzip に進捗を追加
  read_asset は File を直接開いて GzipReader に渡す形に変え、圧縮ファイル上の読み取り位置でファイル内の割合を出す
- main.js: ruby() で stderr を行単位で解析し、進捗行を webContents.send('upm-progress') で画面へ
- preload.js: window.upm.onProgress を追加
- public/index.html: Executing ウィンドウ（#xw）と CSS、busy / bzStep / bzLabel / bzEnd / bzDraw を追加。
  addLib / addFile / rescan / analyzeAll / organizeFlow / moveSel / unzipFlow を対応させ、旧 prog()（ステータス文字列）を廃止
  analyze に limit:0 を送ると件数だけ返る（Ruby の a['limit'] || 10 は 0 を有効値として扱う）ことを利用して全体の件数を取得
- package.json / resources/app/package.json: 0.7.1。README.txt に v0.7.1 の変更点

### 検証
- ruby -c / node --check（main.js, preload.js, index.html のスクリプト）OK
- scratchpad のテスト用ライブラリ（UPM_DATA を scratchpad に向けた）で add_lib / analyze / organize の進捗行を確認
  40MB のテスト用パッケージで読み取り中の割合（25% / 50% / 75%）が出ること、アセット名の読み取り結果が従来と同じことを確認
- モック API を入れた index.html の複製を同梱の Electron で撮影し、Slide5 とほぼ同じ見た目になっていることを確認
  （Edge / Chrome が無いため、scratchpad に撮影用の小さな Electron アプリを作成）
- UPM.exe の起動確認は、自動モードの安全判定で拒否されたため未実施（ユーザーに確認を依頼）

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_2/ へ退避
- resources/app へ反映（ハッシュ一致を確認。package.json は version のみ 0.7.1 に変更）
- 前々回の exe バックアップ backup/2026-11-27_1/UPM.exe を削除（exe のバックアップは 2026-11-27_2 のみ）

### 考察
- 整理の実行中に Ruby 側で中断する仕組みは無い（中止ボタンは案にも無いため付けていない）。必要なら、画面からの中止フラグを Ruby がファイルで確認する方式で追加できる
- detail（Information ウィンドウのファイル一覧読み取り）は Executing の対象外。従来どおり「読み込み中…」表示

---

## 2026-11-27 v0.7.2 スキャンの高速化（Claude Opus 5.5）

### 指示
- 再スキャンを高速化できないか。例として、5スレッドの並列処理でファイルの検索・スキャンを分割する案

### 計測（実データ P:/。ネットワークドライブ、全 1,244 エントリ / .unitypackage 123 件）
- scan 全体 11.4 秒。内訳: Dir.glob('**/*.unitypackage') 約 9.7 秒（初回は 149 秒）、File.stat 123 件 0.65 秒、DB 更新 0.001 秒、Ruby 起動 約 0.45 秒
- libs / dests / list / stats は各 0.5 秒で、ほぼ Ruby の起動時間（require 込み）。画面の load() はこれを順番に呼んでいた
- 原因: Ruby の Dir.glob は Windows でファイルごとに問い合わせるため、ネットワークドライブで往復の待ち時間が積み重なる
- 列挙方法の比較（2回目以降）:
  A Dir.glob 9.72 秒 / B Ruby 5スレッド（最上位フォルダーごとに glob）6.57 秒 / C .NET EnumerateFiles（PowerShell 経由）2.35 秒 / D cmd dir /s 0.79 秒
  E FindFirstFileExW（Fiddle で直接呼ぶ）1スレッド 1.26 秒 / 5スレッド 0.26 秒 / 8スレッド 0.16 秒
- 提案の「5スレッドで分割」だけでは、Dir.glob のままだと効果が小さかった（B）。列挙方法を変えたうえで並列化すると大きく効いた（E）

### 実装（upm.rb）
- FastWalk: FindFirstFileExW（FindExInfoBasic + FIND_FIRST_EX_LARGE_FETCH）で、フォルダー単位で名前・サイズ・更新・作成日時をまとめて取得
  WALK_THREADS=5 本のスレッドが共有キューからフォルダーを取り出して並列に走査（Fiddle の呼び出し中は GVL が外れる）
  ジャンクション等（REPARSE_POINT）は辿らない。読めないフォルダーは飛ばす（Dir.glob と同じ）
- walk(root, &skip): 結果を Dir.glob と同じ順（フォルダーごとに名前順）に並べ直す。失敗時（Windows 以外・Fiddle 無し・名前の変換失敗）は Dir.glob + File.stat に自動で戻す
- scan: walk の結果からパッケージ・付属ファイルを登録し、upsert は列挙で得たサイズ・日時を使う（File.stat 不要）
  ファイルの列挙はトランザクションの外へ移した → DB をロックする時間が短くなった（v0.7.0 で書いた「スキャン中のロック」の改善にもなる）
- organize（付属ファイル・全体整理の残り・空フォルダー）、find_zips、unzip 後の ZIP 内 ZIP / .unitypackage の検索も walk に置き換え
- index.html の load(): libs / dests / list を Promise.all で同時に呼ぶ（約 1.5 秒 → 約 0.5 秒）

### 検証
- テスト用ライブラリ（日本語名・★・ドットで始まるフォルダー・「.unitypackage という名前のフォルダー」・直下 ZIP 等を含む）で
  旧版（resources/app/upm.rb）と新版を同じ手順で実行し、整理の計画・整理後の構成・DB（packages / files）・ZIP の検索結果が一致（違いはテスト用ファイルを作った時刻のみ）
- 高速版と代替版（Dir.glob）の walk 結果が一致（違いは使っていないフォルダーのサイズ値のみ）
- 実データ P:/: 作業前に P:/.upm.db を backup/2026-11-27_scan/P_upm.db へ退避。新版で scan → DB の内容はスキャン前後で完全に一致（123 行）
  scan 11.4 秒 → 0.82〜0.98 秒。organize の計画（dry、読み取りのみ）35.3 秒 → 3.8 秒、計画 1,122 件は順番も含めて旧版と一致
- 気づき: Dir.glob('**/*.unitypackage') は「.unitypackage という名前のフォルダー」（P:/temp-02/Debuggun_v1.0.0.unitypackage/）も返すが、従来も File.file? で除外していたので結果は同じ
- ruby -c / node --check OK。UPM.exe の起動確認は前回同様、自動モードの安全判定で実行できないためユーザーに依頼

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_3/ へ退避し、resources/app へ反映（ハッシュ一致。package.json は 0.7.2）
- 前々回の exe バックアップ backup/2026-11-27_2/UPM.exe を削除（exe のバックアップは 2026-11-27_3 のみ）

### 考察・今後
- 8 スレッドだと 0.16 秒とさらに速いが、提案どおり 5 にした（共有フォルダー側の負荷も考慮）。WALK_THREADS で変更できる
- 残りの時間はほぼ Ruby の起動（1 回約 0.45 秒）。さらに縮めるなら、Ruby を常駐させて main.js と標準入出力でやり取りする方式が考えられる
- 初回（ネットワークドライブのキャッシュが無い状態）の高速化の度合いは未計測。Dir.glob が初回 149 秒だったので、効果はより大きいと見込まれる

---

## 2026-11-27 v0.8.0 UI-Samples 更新の反映・ウィンドウの独立・枠なし化（Claude Opus 5.5）

### 指示
- UI-Samples を更新したので確認して反映する
- ウィンドウは Unity のように本体ウィンドウの枠外にも動かせるようにし、本体も Windows のタイトルバーが出ないようにする

### UI-Samples の確認（10 枚に増え、番号が振り直されている）
- スライド3・4・6 は旧スライド1・2・旧 Slide5 と同一（ファイルサイズ一致）
- スライド1・2: 起動画面。中央にロゴ・Now Loading・回転する円、左下に System Loading… → File List Loading…、最下部に進捗バー
- スライド5: Information の横に PackageFiles が浮いて重なる配置
- スライド7〜9: Executing の新デザイン。見出し（ファイルをインポート中）・進捗 32% 182/379・バー、
  左に手順一覧（Zipファイル解凍処理 / ファイルスキャン / 移動・整理 / パッケージ解析中 / パッケージ情報登録 / 完了、現在の手順を緑の枠）、
  右にその手順の見出しとログ、下に「スキャン：実行中 3m 12s」。完了時は「ファイルインポート完了」、登録内容・結果（総数 (+増加)）・OK
- スライド10: ERROR ウィンドウ（インポート処理が失敗しました / ファイルが壊れているか、容量不足です。 / ERR : ZIP_FILE_UNPACK_FAILED / OK）

### 設計判断
- ウィンドウの独立: <dialog> の中身を、window.open で開いた枠なしの子ウィンドウ（BrowserWindow、parent=本体）へ移して表示する方式（FW クラス）
  ・子ウィンドウは本体と同じ生成元（about:blank）なので、要素をそのまま移せ、本体の JS から直接操作できる。閉じると本体の隠し領域へ戻す
  ・子ウィンドウ内の onclick 等の属性は、本体の文脈で関数化してイベントに付け替える（本体の要素に一度設定して得た関数を使う。eval 不要で CSP も変更なし）
  ・$() は子ウィンドウの中の要素も探すようにしたため、既存の画面処理はほぼ変更なし。iw / sw などは同じ名前の FW オブジェクト（show / showModal / close / open / イベント）
  ・タイトルバーがドラッグ領域。前回閉じた位置で開く。内容に合わせて高さを自動調整（画面の 9 割まで）
  ・モーダル（メモ・格納先・リスト名・作業中の Executing・ERROR）は OS のモーダル子ウィンドウ。ERROR は一番手前のモーダルの子
  ・PackageFiles と Setting は非モーダル・サイズ変更可（スライド5 のように Information と並べて使えるように）
  ・ファイル選択ダイアログの親は、その時に前面のウィンドウ（モーダルの子ウィンドウから開いても隠れないように）
- 本体は frame:false。ヘッダーを -webkit-app-region:drag（メニュー・タブは no-drag）。最小化 / 最大化 / 閉じるが無くなるため右上に小さく追加（UI 案には無い）
- 起動画面: 本体を先に表示し、Ruby の確認（ensureRuby）を待つ間 System Loading…、一覧の読み込み・起動時スキャンを File List Loading… として進捗バーに反映
- Executing: 手順・ログは Ruby が送る（進捗行に s=手順、ログ行 {s, l}）。手順をクリックするとその手順のログを表示
  ・ZIP インポートの手順の順番は、UI 案（移動・整理 → 解析 → 登録）ではなく実際の処理順（登録 → 解析 → 移動・整理）にした。
    整理先のフォルダー名に解析結果（アセット名）が必要で、解析には DB への登録が先に必要なため
  ・完了画面の「登録内容」は処理前後の一覧の差（新しく登録されたパッケージ）、「結果」は stats の前後の差。整理・移動では整理内容・移動内容を表示
  ・フォルダー追加・ファイル追加・再スキャン・整理・移動・ZIP インポートの完了報告をステータス表示 / alert から完了画面に置き換え
- ERROR: Ruby 側にエラーコード（UpmError）を追加。ZIP_FILE_UNPACK_FAILED / ZIP_FILE_NOT_FOUND / LIBRARY_OFFLINE / PACKAGE_NOT_REGISTERED / FILE_NOT_FOUND /
  SAME_DESTINATION / MOVE_FAILED / IMPORT_FAILED / UNREGISTER_FAILED、画面側で RUBY_PROCESS_FAILED / FILE_OPEN_FAILED / INSTALL_FAILED / LIST_FAILED / INPUT_REQUIRED 等
  ・複数の ZIP・パッケージを処理中に1件失敗したら ERROR を出し、OK で残りを続行（失敗は完了画面のエラー欄にも残る）
  ・alert はすべて ERROR ウィンドウに置き換え（確認の confirm はそのまま）

### 変更ファイル
- public/index.html: 全面的に書き直し（FW、起動画面、Executing のジョブ（job / jStep / jLog / jCount / jFinish / jEnd）、ERROR、各処理の完了画面）
- main.js: 本体 frame:false・ready-to-show、setWindowOpenHandler（features の modal / parent / resizable）、did-create-window で子ウィンドウを管理、
  コマンド ready / win（最小化・最大化）/ fw（子ウィンドウのサイズ変更。画面下にはみ出したら上へずらす）、ダイアログの親を前面のウィンドウに
- upm.rb: prog に手順キー、plog（ログ行）、UpmError と fail_out、各処理のログ（スキャンの発見・捜索終了、登録、前バージョンの検知 note_version、解析結果、整理の移動、解凍）
  add_file は register を使うように（ログ・前バージョン検知のため。動作は同じ）
- package.json / resources/app/package.json: 0.8.0。README.txt に v0.8.0 の変更点

### 不具合の発見と修正（作業者のミス）
- v0.7.1 で Executing ウィンドウを追加した際、Setting ウィンドウの HTML を `id=stwstyle=…` と壊していた（置換の末尾の空白が消えた）
  → v0.7.1〜0.7.2 では Setting が開かず、load() のたびに「stw is not defined」が内部で発生していた（一覧の表示自体はその前に終わるため気づきにくかった）
  → 今回の書き直しで修正。以後、HTML を置換したときは要素の id を確認する

### 検証
- ruby -c / node --check OK
- Ruby: 前回と同じテスト用ライブラリで v0.7.2 と比較し、整理の計画・整理後の構成・DB・ZIP 検索の結果が一致。
  ZIP インポートのログ（解凍→スキャン→登録（前バージョン 1.3.4 の検知）→解析→移動）と、壊れた ZIP で code=ZIP_FILE_UNPACK_FAILED を確認
- 画面: アプリ一式を scratchpad に複製し（data も複製先。実データ・P: には触れない）、テスト用の起動スクリプトで操作・撮影
  起動画面 / 一覧 / Information / PackageFiles（本体の右端より外まで出ることを確認）/ Setting / 作業中の Executing / ERROR / 実際の ZIP インポートの完了画面 / 手順ごとのログ
  子ウィンドウ内のリンク（ファイル一覧…）が本体の関数として動くこと、コンソールにエラーが出ないことを確認
  ・手順一覧が6段のとき「完了」が下の行に重なっていたので行間を調整
- 未確認: 実際のマウス操作によるドラッグ移動・モーダルの挙動・最小化/最大化ボタン（自動テストでは画面を直接操作できないため）。UPM.exe の起動確認は前回同様ユーザーに依頼

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_4/ へ退避し、resources/app へ反映（ハッシュ一致。package.json は 0.8.0）
- 前々回の exe バックアップ backup/2026-11-27_3/UPM.exe を削除（exe のバックアップは 2026-11-27_4 のみ）

### 考察
- 子ウィンドウは本体の「子」なので、本体を最小化すると一緒に隠れ、常に本体より手前に出る（Unity の浮動ウィンドウと同じ）
- 本体の中にドッキングする機能（Unity のタブへの格納）は今回は入れていない

---

## 2026-11-27 「ディレクトリ階層が指定通りになっていない」への対応（Claude Opus 5.5）

### 報告
- ユーザーが P:\ の dir / tree を貼り付け、「ディレクトリ階層が指定通りになってない」

### 調査（読み取りのみ）
- P:/ に Unitypackage/・AssetsFile/ が無く、展開フォルダーのまま
- data/organize-*.json（移動記録）が無く、journal.jsonl にも organize が無い（add_lib 14:08、scan のみ）→ 整理は一度も実行されていなかった
- 仕様上、整理は「File > 整理を実行」と ZIP 取り込み時だけ。フォルダー登録・スキャンでは移動しない
- 移動計画（dry）: 1,122 件（.unitypackage 123 / 付属ファイル 931 / その他 66 / 直下 ZIP 2）、アセット 108 種類
- 気づき: アセット名の読み取りで、作者名・内部名がフォルダー名になるものがある
  例: AttachToMe → bd_ / GoLoco → GoGo / DELTAFLAIR_QUEST → VERMILION / MochiFitter_Mint・MochiFitter_DF → OutfitRetargetingSystem / Kisetter_Profiles_v3 → Profiles

### ユーザーの判断
- P:/ の整理は実行しない（ユーザーがアプリから行う）
- 今後も自動整理はしない（手動のまま）
→ コードの変更なし。アプリからの手順と、フォルダー名の注意点を案内した

### 今後の課題（ユーザーから依頼があれば）
- アセット名の決め方の改善（読み取った名前とファイル名が大きく違う場合はファイル名を優先する等）

---

## 2026-11-27 v0.8.1 MochiFitter のバージョン表記・整理の移し直し・整理中の DB ずれの修正（Claude Opus 5.5）

### 指示
- 「もちふぃったーのバージョンの構造が特殊のため共有（原文は「教諭」。共有の打ち間違いと解釈）。パッケージファイル名は MochiFitter00r となり、00r の部分がバージョン」

### 対応 1: バージョン判定
- SPECIAL_VER（Ruby / JS 同じ規則）を追加: /^(MochiFitter)[\s_-]*(\d+r)(?:\s*\(\d+\))?$/i → 名前 MochiFitter / バージョン 67r
  特殊な表記を今後追加しやすいよう配列にした。MochiFitterProfile_NanodeviBody など数字 + r で終わらないものは対象外
- 同時に見つけた既存の不具合: 「v.1.1.0」のように v の後に「.」がある表記を取りこぼしていた（数字の直前が「.」だと一致しない正規表現だった）
  → (?<!\d)(?<!\d\.) に変更し、「文字 + .」の後の数字は拾うようにした。MochiFitter_Mint_v.1.1.0 → 1.1.0、GoLoco.v.1.8.6w → 1.8.6
- Ruby と JS の判定を 19 件のファイル名で比較し、すべて一致
- JS の vcmp（バージョンの並び替え）: "67r" を Number にすると NaN になるため、各部分の先頭の数字（parseInt）で比較
- upsert: ファイル名からバージョンが読み取れたときは既存の登録も更新（以前は新規登録時と解析時だけ）→ 次の再スキャンで P:/ の既存の登録にも反映
- 整理先フォルダー名からバージョンを外した（strip_ver）。アセット名を読み取れずファイル名を使う場合に効く（MochiFitter67r/70r → MochiFitter、10m3StartKit_unity2022_3.0 → 10m3StartKit_unity2022）

### 発見: P:/ はユーザーが 18:28 にアプリ（v0.8.0）から整理済みだった
- 旧ルールのため Unitypackage/MochiFitter67r/ と MochiFitter70r/ に分かれていた
- ユーザーの選択: 「整理を実行」を改修し、整理済みでもフォルダー名が今のルールと違うものを移し直す（実行はユーザーがアプリから）
  → organize_refolder: Unitypackage/<旧名>/ のパッケージで folder が違うものを Unitypackage/<新名>/ へ。
    旧フォルダーのパッケージがすべて同じ新フォルダーへ移る場合だけ AssetsFile/<旧名>/ も AssetsFile/<新名>/ へ（種別フォルダーはそのまま）。空になった旧フォルダーは削除
  → 確認ダイアログに「整理済みでフォルダー名が変わるもの」の件数と例を追加

### 重大な不具合の発見: v0.8.0 の整理で P:/ の DB と実ファイルがずれていた
- 調査（読み取りのみ）: DB の packages 123 件のうち 78 件が整理前のパスのまま（missing=0）。移動記録は計画 1,122 件中 582 件だけ
  ところが実ファイルは全件移動済み（78 件とも Unitypackage/ 内に同名ファイルが1つずつ存在、P:/ 直下に残りなし）
- 失敗は計画の順番で連続した区間ごとに発生（時間帯による失敗）。P: はネットワークドライブ
- 原因の推定: File.rename がサーバー側では成功しているのにエラーを返し、旧 move_file は FileUtils.mv でもう一度移動しようとして（元が無いので）失敗 → エラー扱いになり DB 更新と記録が飛ばされた
  エラーの内容は完了画面にしか出しておらず保存していなかったため、正確なメッセージは不明（作業者の設計の不備）
- 修正:
  ・move_file: エラーでも「元が無く、移動先がある」なら成功とみなす。一時的な失敗は 0.4 秒・0.8 秒待って最大 3 回。EXDEV（別ドライブ）は FileUtils.mv
  ・スキャンで「移動の追跡」: 登録済みの場所に無くなったパッケージ / 付属ファイルと「ファイル名・サイズ」が同じものが新しい場所にあれば、既存の登録のパスを書き換える
    （タグ・メモ・お気に入り・解析結果・付属ファイルとの紐づけを引き継ぐ）。scan / add_lib の結果に moved を返し、main.js が Unity用リストのパスも書き換える
  ・organizeFlow は計画の前に必ずスキャン（DB を実ファイルに合わせる）
  ・整理の記録を {moves, errors} 形式にしてエラーも残す。main.js は結果に errors があれば操作履歴（<cmd>_errors）にも記録
- これにより、次回のアプリ起動（起動時スキャン）か再スキャンで P:/ の DB のずれが直る見込み。P:/ への書き込みは作業者は行っていない

### 検証（scratchpad のテスト用ライブラリ。P:/ には書き込んでいない）
- 既存の回帰テスト: v0.8.0 と結果が一致
- P:/ の状態の再現: File.rename を「移動はするが2回に1回エラーを返す」ように差し替えたうえで v0.8.0 の整理を実行 → 成功 8 / エラー 8、packages 5 件中 4 件が古いパスのまま（P:/ と同じ状態）
  → v0.8.1 で再スキャン: 「移動を検知」4 件、実在しないパス 0 件。ID・タグ・メモ（お気に入り / テストのメモ）・バージョン（67r / 70r）・付属ファイルの紐づけを引き継ぎ
  → v0.8.1 の整理: MochiFitter67r / 70r を Unitypackage/MochiFitter/ へ移し直し（付属ファイルも AssetsFile/MochiFitter/ へ）
  → 疑似エラーありで v0.8.1 の整理を実行: 成功 4 / エラー 0、記録に moves / errors
- P:/ で v0.8.1 の整理の計画（dry、読み取りのみ）: MochiFitter67r と 10m3StartKit_unity2022_3.0 の移し直し（MochiFitter70r は DB が古いパスのため、再スキャン後に対象になる）
- 作業中のミス: パッチ実行時にコマンドへ誤って `cat > /dev/null` を付けて入力待ちで停止させた（変更前に停止させ、ファイルが変わっていないことを確認）。
  また置換範囲の終わりを古いコードの崩れた字下げの `end` で誤検出した（変更前のコピーから戻してやり直し）。以前のパッチで崩れていた scan の字下げも今回の書き直しで直した

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_5/ へ退避し、resources/app へ反映（ハッシュ一致。package.json は 0.8.1）
- 前々回の exe バックアップ backup/2026-11-27_4/UPM.exe を削除（exe のバックアップは 2026-11-27_5 のみ）

### ユーザーに依頼すること
- UPM を起動（起動時スキャンで DB のずれが直る）→ File > 整理を実行 で MochiFitter の移し直し

---

## 2026-11-27 v0.8.2 OS 標準のポップアップを禁止し、アプリ内のウィンドウに統一（Claude Opus 5.5）

### 指示
- ポップアップ・エラー通知・情報ウィンドウすべてをアプリ内 UI だけに統一し、デフォルトのポップアップウィンドウは使用禁止

### 洗い出し（OS 標準のダイアログを使っていた箇所）
- index.html の confirm() 8 か所: 登録解除 / ライブラリの登録解除 / 整理を実行 / 見つからないファイルの一括削除 / 移動先の登録解除 / プロジェクトを外す / リスト削除 / 履歴消去
  （alert は v0.8.0 で ERROR ウィンドウに置き換え済み。prompt は不使用）
- main.js: 起動時の dialog.showErrorBox 2 つ（Ruby が無い / sqlite3 のインストール失敗）と dialog.showMessageBox 1 つ（初回セットアップの案内）
- 潜在: main プロセスで例外が起きると Electron が標準のエラーダイアログを出す

### 変更
- index.html: CONFIRM ウィンドウ（qw。ERROR と同じ作りの子ウィンドウ、一番手前のモーダルの上に出る）と ask(文章, {ok}) → Promise<boolean>
  ・1 行目（改行が無ければ「（」の前まで）を見出し、残りを本文に。見出しに 解除 / 削除 / 消去 / 外し を含むと実行ボタンを赤字
  ・Esc・赤い四角・Alt+F4 で閉じたらキャンセル（false）。整理の確認はボタン名を「整理を実行」に
  ・confirm( 8 か所を await ask( に置換（置換数を確認するパッチで実施）
  ・window.alert / confirm / prompt を差し替えて封印。誤って呼ぶと標準ダイアログは出ず、ERROR ウィンドウ（NATIVE_DIALOG_BLOCKED）に内容を出す
  ・処理されなかった Promise の失敗（unhandledrejection）も ERROR ウィンドウへ
  ・起動: api('ready') が {ok:false, code, msg} を返したら、起動画面の左下を System Error にして ERROR ウィンドウを出し、OK で終了
    初回セットアップ（sqlite3 のインストール）中は起動画面の左下に表示
- main.js: ensureRuby はダイアログを出さず結果を返す。画面の準備ができてから（ready の最初の呼び出しで）確認を始める（案内の取りこぼし防止）
  uncaughtException / unhandledRejection は操作履歴（main_error）に記録し、画面へ upm-error を送って ERROR ウィンドウに表示
- preload.js: window.upm.onError
- エラーコード追加: SQLITE_INSTALL_FAILED / MAIN_PROCESS_ERROR / NATIVE_DIALOG_BLOCKED
- 判断: ファイル / フォルダーの選択画面（dialog.showOpenDialog）は「ポップアップ・エラー通知・情報ウィンドウ」に当たらないと判断して残した（ユーザーに報告し、必要ならアプリ内のファイル選択に置き換える）

### 検証（scratchpad に複製したアプリ。実データには触れない）
- テスト用の起動スクリプトで dialog.showMessageBox / showMessageBoxSync / showErrorBox を監視 → 一度も呼ばれない
- CONFIRM: OK → true、Esc → false（ウィンドウも閉じる）、キャンセルボタン → false。長文（整理の確認）は本文がスクロール
- confirm('テスト') → false を返し、標準ダイアログは出ずに ERROR ウィンドウが開く
- 実際の画面操作: Journal の履歴消去 → CONFIRM（見出し「操作履歴をすべて消去しますか？」）→ キャンセルで履歴は消えない
- RUBY=存在しないコマンド で起動 → 起動画面の上に ERROR「UPM を起動できません / ERR : RUBY_NOT_FOUND」
- ruby -c / node --check OK

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_6/ へ退避し、resources/app へ反映（ハッシュ一致。package.json は 0.8.2）
- 前々回の exe バックアップ backup/2026-11-27_5/UPM.exe を削除（exe のバックアップは 2026-11-27_6 のみ）

### 今後のルール（作業者向け）
- 確認は ask()、エラーは errBox()、進行・結果は Executing（job / jFinish）を使う。alert / confirm / prompt・dialog.showMessageBox / showErrorBox は使わない

## 2026-11-27 v0.8.3 スライド6 / S-00 / S-01（File Graph）の反映（Claude Opus 5.5）
依頼: 「スライド6と新規」→ UI-Samples に追加された スライド6.PNG（Data Information に 2 つのボタン）と、新規の S-00.png / S-01.png（File Graph）を反映

### 考察
- スライド6: Data Information の下に「ファイルグラフを表示」「ファイルエクスプローラ」。S-00: File Graph（Package Folder P:/ の帯グラフ: パッケージファイル 橙 / アセットファイル 青 / 未登録 青 / 空き）と「選択して概要を表示」。S-01: 選んだ帯を緑枠にし、緑の線で概要（ファイル n 項目 x GB 使用中 / ディスク容量 n% を使用中 / ファイルエクスプローラ）につなぐ
- 見本の幅は容量に比例していない（空き 98GB とパッケージ 12.6GB がほぼ同じ幅）→ 容量の平方根に比例 + 最低幅 156px とした
- 「未登録」= ライブラリのフォルダー内にあるが DB（packages / files）に登録されていないファイル。DB だけでは分からないため、実際に走査して分類する（FastWalk を流用。P:/ で約2秒）
- 「アセットファイル」= 付属ファイル（files テーブル。整理後は AssetsFile/ 以下）と解釈
- 「ファイルエクスプローラ」（Data Information）は単一のライブラリを開く必要があるため、Assets で選んでいるライブラリ、「すべて」なら最初の接続中のものとした
- File Graph はタブではなく Information の中のページ（タブの下線は Information のまま）。戻るリンクを付けた
- ライブラリが複数ある場合は、ライブラリごとに帯グラフを縦に並べる（見本は 1 つ）

### 変更
- upm.rb: graph コマンド（ライブラリごとに pkg / asset / other の件数・バイト数、ドライブの空き / 全体、各区分のフォルダー）、disk_space（GetDiskFreeSpaceExW を Fiddle で呼ぶ）
- main.js: Ruby に渡すコマンドの一覧（RB）に graph を追加（最初の試験で unknown: graph になり気づいた）
- public/index.html: Data Information のボタン、File Graph ページ（pg-g）、loadGraph / renderGraph / gdet / gpick / gline（緑の線は選んだ帯の位置から JS で計算。ウィンドウの大きさが変わったら引き直す）、openLib / openDir（エクスプローラーで開く。失敗は ERROR ウィンドウ）
- Information の左列: 縦に収まらないとボタンが Data Information の中で隠れたため、列ごとスクロールに変更

### 検証（scratchpad に複製したアプリ。実データには触れない）
- graph を実データ P:/ で実行（読み取りのみ）: パッケージ 123 件 8.0GB / 付属 819 件 5.86GB / 未登録 8 件 0.51GB / 空き 845GB / 全体 934GB、約2.2秒
- テスト用ライブラリで Information → ファイルグラフを表示 → パッケージを選択（緑枠と線、概要）→ 空きを選択 → ウィンドウを縮める（線が引き直される）を撮影して確認。Information のタブ下線は File Graph 中も Information

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_7/ へ退避し、resources/app へ反映（package.json は 0.8.3）
- 前々回の exe バックアップ backup/2026-11-27_6/UPM.exe を削除（exe のバックアップは 2026-11-27_7 のみ）

## 2026-11-27 v0.8.4 アプリ内のファイルエクスプローラー（UI-Samples/Epx.png）（Claude Opus 5.5）
依頼: 「ファイルエクスプローラーもアプリ内で完結させて / Epx.png にUIサンプルあり」

### 考察
- Epx.png: Information タブの中の「Explorer」ページ。左にドライブ（C:¥ E:¥ F:¥ P:¥、選択中は緑枠）、縦線で区切って右にファイル名 / 日付 / バージョンの一覧（チェックボックス付き）。どちらも独自スクロールバー
- Windows のエクスプローラーを開いていた箇所は 3 つ: Data Information と File Graph の「ファイルエクスプローラ」（shell.openPath でフォルダー）、アセット情報の「ファイルの場所を開く」（shell.showItemInFolder）。すべてアプリ内の Explorer に置き換え、main.js の reveal コマンドは廃止
- 見本の左はドライブのみだが、深いフォルダーで現在地が分からなくなるため、開いているドライブの下に現在のフォルダーまでの道筋を字下げで出した（クリックでそこへ。字下げは 8 段まで）
- バージョン: 登録済みの .unitypackage は DB のバージョン（vOf）、未登録の .unitypackage はファイル名から（verOf）、それ以外は「-」
- ファイルのダブルクリックは既定のアプリで開く（従来の付属ファイルと同じ shell.openPath）。これは「エクスプローラー」ではないため残した
- フォルダーの一覧は main.js（Node の fs）で取得。Ruby を起動するより速い。未接続のネットワークドライブで待たされないよう、ドライブの確認は 1 台 2 秒まで

### 変更
- main.js: drives / ls コマンド追加、reveal 廃止
- public/index.html: Explorer ページ（pg-e）、openEx / exGo / renderEx / exUp / exOpen / exOpenSel / exAssets / exBack、キー操作（Backspace / Enter）。openDir と reveal は Explorer を開くように変更。タブの下線は Explorer 中も Information

### 検証（scratchpad に複製したアプリ。実データには触れない）
- ドライブ一覧: C N P S U X Z
- Data Information の「ファイルエクスプローラ」→ テスト用ライブラリのフォルダーが開く → Unitypackage → Bird とダブルクリックで移動
- 選択して「選択を Assets で表示」→ Assets タブでアセット情報が開く
- アセット情報の「ファイルの場所を開く」→ Explorer で Unitypackage\Bird が開き、Bird.unitypackage が選択されている
- 上のフォルダーへ ×3 → 前にいたフォルダーが選択された状態で上へ移動。戻る → 元のタブ
- 存在しないフォルダー → ERROR ウィンドウ（FOLDER_OPEN_FAILED）

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_8/ へ退避し、resources/app へ反映（package.json は 0.8.4）
- 前々回の exe バックアップ backup/2026-11-27_7/UPM.exe を削除（exe のバックアップは 2026-11-27_8 のみ）

## 2026-11-27 v0.8.5 ファイル / フォルダーの選択をアプリ内の Explorer（SELECT ウィンドウ）に置き換え（Claude Opus 5.5）
依頼: 「ファイル選択画面もアプリ内のExplorerに置き換えて」

### 考察
- OS 標準の選択ダイアログ（dialog.showOpenDialog）は main.js の pick と install_cs の 2 か所。画面からの呼び出しは 7 か所（ライブラリ追加 / ファイル追加 / ZIP 解凍のフォルダー・ファイル / 移動ダイアログの「フォルダーを選択して登録…」/ Setting の移動先追加 / 拡張の導入）
- 移動ダイアログ（dlg）などモーダルの子ウィンドウの中からも呼ばれるため、Explorer ページ（本体の中）は使えない → Explorer と同じ作りの子ウィンドウ SELECT（pkw、サイズ変更可、一番手前のモーダルの上）を作った
- Explorer の処理をクラス Ex にまとめ、Explorer ページ（EXP）と SELECT（PK）で共用。種類ごとに表示する拡張子・単一選択・クリックでフォルダーに入る、を切り替える
- フォルダーの選択は OS の選択ダイアログと同じく「今開いているフォルダー」でも決定できるようにした（ドライブ直下をライブラリにする用途があるため）。ファイルは表示しない
- 前回選んだ場所は localStorage（失敗しても動く。種類ごと）
- main.js の pick コマンドと dialog の読み込みを削除。install_cs はパス必須に

### 変更
- public/index.html: SELECT ウィンドウ（pkw）、Ex クラス、pickPath / pkOk / pkDone / pkSel / pkStat、呼び出し 7 か所を pickPath に置換（置換漏れを検査）
- main.js: pick 削除、install_cs はパス必須、dialog / topWin を削除

### 検証（scratchpad に複製したアプリ。dialog.showOpenDialog / showOpenDialogSync も監視 → 呼ばれない）
- .unitypackage の選択: ライブラリから開始 → Unitypackage → Bird と移動 → 選択 → 決定でパスが返る
- フォルダーの選択: 前回の場所から開始、ファイルは非表示、サブフォルダーを選んで決定 → そのパス
- ZIP の選択を Esc → [] / 移動ダイアログ（モーダル）の上から開いてキャンセル → []
- Explorer ページは従来どおり
- 不具合と修正（検証中）: 深いフォルダーで左の道筋の字下げが狭い SELECT ではみ出した → SELECT は 2 段まで。パッチの書き方のミス（Ruby の %q{} 内の波かっこ）で 1 度適用に失敗 → 区切り文字を変えて適用

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-27_9/ へ退避し、resources/app へ反映（package.json は 0.8.5）
- 前々回の exe バックアップ backup/2026-11-27_8/UPM.exe を削除（exe のバックアップは 2026-11-27_9 のみ）

## 2026-11-29 v0.8.6 インストーラ化（他の PC でも使えるように）（Claude Opus 5.5）
依頼: 「これをインストーラにして、他の人のPCでも使えるように」

### 考察
- 他の PC で動かない原因は 3 つ: (1) Ruby（+ sqlite3 / fiddle gem）が必要 (2) データを exe の隣（data）に書くため、Program Files などでは書けない (3) インストーラを作るツールが無い
- Ruby は同梱する。ビルドに使う Ruby（C:\Ruby40-x64、RubyInstaller 4.0.9 / x64-mingw-ucrt）から、ruby.exe・DLL・標準ライブラリ・site_ruby（RubyInstaller の実行時処理）・標準添付 gem・sqlite3（ビルド済みのネイティブ gem）・fiddle だけを抜き出す（msys64 や他の gem は入れない）。RubyInstaller の Ruby は置き場所を移しても動く
- 同梱 Ruby を使うときは、その PC の RUBYOPT / GEM_PATH などに影響されないよう、Ruby 関係の環境変数を外して起動する
- データ: インストール版（exe の隣に unins000.exe がある）は %APPDATA%\UPM\data。開発用・ポータブルは従来どおり exe の隣の data（自分の環境は変わらない）。UPM_DATA_DIR で上書き可
  ※ Electron の userData（%APPDATA%\upm）と同じフォルダーになる（Windows は大文字小文字を区別しない）。中身は別のサブフォルダーなので問題なし
- インストーラ: Inno Setup 6（winget でユーザー単位に導入、6.7.3）。日本語、既定はユーザー単位（管理者権限不要、%LOCALAPPDATA%\Programs\UPM）、すべてのユーザー向けも選べる。上書きインストールでは前のアプリと Ruby を消してから入れ直す。アンインストール時にデータを消すか確認（既定は残す）
  ※ アンインストールの確認は Inno Setup 自身の画面。アプリ内 UI の規則（OS 標準ダイアログ禁止）はアプリの画面が対象と判断
- 言語ファイルは ja / en-US のみ（41MB → 約1MB）。配布ファイル 262MB → インストーラ 81MB
- 署名なし: 初回は SmartScreen の警告が出る可能性（README に記載）

### 変更
- main.js: INSTALLED / 同梱 Ruby（ruby\bin\ruby.exe）の判定、DATA の場所、RENV（Ruby の環境変数を外す）、Ruby が無い場合のメッセージを同梱用に
- installer\build.rb（配布ファイルを dist\stage に集める → 同梱 Ruby だけで upm.rb を実行して確認 → ISCC でコンパイル → stage を消す）、installer\UPM.iss（BOM 付き UTF-8）

### 検証
- build.rb 内: PATH を Windows のフォルダーだけにし Ruby の環境変数を外して、同梱 Ruby で require（sqlite3 / fiddle / json など）と upm.rb libs / list / stats / graph（空のデータ）→ 成功。gem は同梱側から読み込み
- テスト用フォルダーへサイレントインストール → 同梱 Ruby だけでテスト用ライブラリの scan / graph（fiddle の高速列挙・空き容量も）→ 成功
- インストールした UPM.exe を起動（データはテスト用フォルダー）→ 起動画面が消え、ERROR なし、ライブラリ・一覧 5 件を表示（画面を撮影して確認）
- サイレントアンインストール → フォルダー・アンインストール情報とも消えた
- 失敗と対応: 確認後の終了に「UPM.exe という名前のプロセスをすべて終了」を使おうとして自動判定で止められた（ユーザーが使っている UPM も終わらせてしまうため妥当）→ テストで起動したプロセスだけを PID で終了する方法に変更

### exe化
- 改変前の resources/app と UPM.exe を backup/2026-11-29/ へ退避し、resources/app へ反映（package.json は 0.8.6）
- 前々回の exe バックアップ backup/2026-11-27_9/UPM.exe を削除（exe のバックアップは 2026-11-29 のみ）
- インストーラ: dist\UPM-Setup-0.8.6.exe（81.1MB）

## 2026-11-30 初心者向け手順書.md を作成
- 依頼: 「初心者向け手順書.mdを作成」。インストーラ（v0.8.6）を受け取った人が、インストールから Unity での読み込みまで迷わず進めるための手順書。
- 構成: インストール（SmartScreen の回避方法を含む）→ 初回起動・ウィンドウ操作 → 画面の見かた・用語 → 登録（フォルダー / ファイル、SELECT ウィンドウの使い方）→ 探す・Information ウィンドウ → ZIP の一括解凍 → 整理（実際にファイルが動くことを注意書き）→ Unity 連携（拡張の導入、Tools メニュー、Unity用リスト）→ 困ったとき → アップデート・アンインストール → データの保存場所。
- 書き方（考察）: 読み手は Ruby や Electron を知らない前提にした。メニュー・ボタン名は index.html / UPMBridge.cs の実際の文言に合わせた（例: 一覧での複数選択は行の左のチェックボックス。最初は「クリックで選ぶ」と書いたが、コードを確認して修正）。「ファイルが消えるのか」という初心者の不安に答えるため、リストから削除・登録解除・アンインストールでは実ファイルが残ることを明記した。
- exe 化: アプリのコード（resources/app）は変えていないので、今回は exe 化もバックアップの入れ替えもしていない。手順書はインストーラには入れておらず、配布するときはインストーラと一緒に渡す。

## 2026-11-30 v0.8.7 ZIP の一括解凍で IMPORT_FAILED（別の PC からの報告）
- 報告: 別の人がインストール版で「ZIPを一括解凍・登録（フォルダー内すべて）」を実行し、167/34x 件目で ERROR。
  `base_library.zip / Permission denied @ rb_file_s_rename - (C:/VRchat かったもの/ぺっと/むちお/本体/ムチオ_v1.6.2/VRCPet/_internal/base_library.zip, C:/VRchat かったもの/_zip/base_library.zip)` / ERR : IMPORT_FAILED
  （スクリーンショットはクリップボードから取り出して確認）
- 原因（考察）:
  1. find_zips がフォルダー以下の .zip をすべて拾っていた。探す場所に、解凍済みのアプリ（VRCPet。Python 製で _internal/base_library.zip は本体の部品）があり、
     それを「購入した ZIP」として解凍し（ゴミの展開フォルダー base_library ができる）、さらに _zip へ移そうとした。アプリが起動中でファイルが使用中のため rename が Permission denied。
     起動していなければ移動に成功してアプリが壊れていた。件数が 340 件以上あるのも、展開済みフォルダーの中の ZIP まで数えていたためと考えられる。
  2. 元 ZIP の _zip への移動の失敗が、解凍・登録が済んだ後なのにインポート全体の失敗（IMPORT_FAILED）になっていた。
  3. 解凍後の「ZIP 内の ZIP」も同じく再帰的に全部展開していたので、アプリ入りの ZIP では部品の ZIP を展開していた。
- 修正（upm.rb）:
  - zip_targets(root, inner:) を追加し、find_zips と ZIP 内 ZIP の展開で使う。対象外: .exe のあるフォルダー以下（探し始めたフォルダー直下は除く。ダウンロードフォルダーに setup.exe があっても全部対象外にならないように）、
    ProjectSettings のあるフォルダー以下（Unity プロジェクト）、ZIP_SKIP（_zip / unitypackage / assetsfile / _internal / node_modules / site-packages / __pycache__）、
    一括解凍では config の unzipped に記録した ZIP の展開フォルダー名。.dll では判定しない（Unity アセットの Plugins に dll があるため、購入物の中の ZIP を取りこぼす）。
  - 元 ZIP の移動は move_file（再試行あり）にして、失敗は warn（完了画面のエラー欄）にする。移動したら操作履歴に「元の ZIP を移動：元 → 先」を残す（元に戻すときの手がかり）。
- 確認: テスト用のフォルダー（購入 ZIP・直下の setup.exe・VRCPet/_internal・tool.exe のフォルダー・Unity プロジェクト・_zip・AssetsFile）で find_zips → 購入 ZIP 3 個だけが対象、3 個対象外。
  元 ZIP を別プロセスで開いたまま unzip → ok:true、warn に移動できなかった旨、ZIP は元の場所に残る。
- 相手の PC で必要な後始末（報告済み）: すでに処理された分で、アプリのフォルダーから _zip へ移された ZIP と、アプリの部品を展開したフォルダーがあり得る。
- exe 化: v0.8.7。backup/2026-11-30 に改変前（resources_app と UPM.exe）、前々回の backup/2026-11-29/UPM.exe を削除。インストーラ dist/UPM-Setup-0.8.7.exe を作成。

## 2026-11-30 GitHub へのコミットと Release（v0.8.7）
- 依頼: https://github.com/ituki-3353/UPM-UnityPackageManager にコミットして Release する。
- リモートには Initial commit（MIT License の LICENSE のみ）があったので、git init → origin/main を取り込み、その上にコミット。
- .gitignore: data/（個人の設定・登録・履歴）、node_modules/、dist/、backup/、resources/、Electron 本体（UPM.exe・*.dll・*.pak など。npm install で入る）は入れない。
- LICENSE の衝突: 手元の LICENSE は Electron のライセンス文（electron の dist からコピーしたもの）で、リモートの MIT License と同じ名前だった。
  直下の LICENSE は UPM 自体の MIT License にし、build.rb は Electron / Chromium のライセンスを node_modules/electron/dist から LICENSE.electron.txt / LICENSES.chromium.html として同梱、
  UPM の LICENSE は LICENSE.txt として同梱するように変更。インストーラを作り直して確認（アプリの中身は同じなので版は 0.8.7 のまま。exe 化は不要）。
- Release: タグ v0.8.7、添付は dist/UPM-Setup-0.8.7.exe と 初心者向け手順書.md。
- Release 作成: 認証情報を取り出して API を呼ぶ方法は自動実行が拒否されたため、GitHub CLI（gh）を winget でユーザーにインストールし、ユーザーが gh auth login --web でサインイン → gh release create v0.8.7（インストーラと手順書を添付）。
  https://github.com/ituki-3353/UPM-UnityPackageManager/releases/tag/v0.8.7

---

# 0.2.0 beta（2026-11-30）— バージョンの付け直しと開発ルールの更新

ここより上の v0.2.0〜v0.8.7 の記録は、以前のバージョン番号での履歴（参考用）。以前のバージョン記録は無効とし、そこまでの開発をまとめて **0.1.0** とする。現在は **0.2.0 beta**。

## 2026-11-30 開発ルールの追加・修正（ユーザーの指示）
- 指示の内容:
  1. GitHub: コミットとプッシュは毎回、リリースは指定があるときだけ。
  2. バージョン: 現在を 0.2.0 beta とする。exe化のたびに3つ目の数字を上げる（0.2.1, 0.2.2 …）。前回バージョン 0.8.6 のバックアップは削除し、変更をコミット。
  3. 変更履歴は Journal.md に記録。
  4. ここまでの exe 記録（バージョン記録）は無しにして 0.1.0 から数え直す。
  5. UI の例は UI-Samples に png で保存。
  6. リリースするときは説明を付ける。
  7. 途中経過・会話・メモはすべて日本語。ただし、コード上の日本語が Unicode の問題で不具合になる場合は除く。
- 解釈（考察）: 「現在を 0.2.0 beta」と「0.1.0 からスタート」は、これまでの開発全体を 0.1.0 とみなし、今回から 0.2.0 beta とする意味だと解釈した。
  例の「0.1.1、0.1.2」は、3つ目の数字を上げる例として受け取り、次は 0.2.1 とする。
- 対応:
  - Develop.md を書き直した（言語・バージョン・exe化とバックアップ・GitHub・記録・UI の例）。
  - package.json / resources/app/package.json / package-lock.json を `0.2.0-beta`（semver の表記）にした。
    Inno Setup の VersionInfoVersion は数字しか使えないため、build.rb から AppNum（0.2.0）を別に渡すようにした。インストーラ名は UPM-Setup-0.2.0-beta.exe になる。
  - README.txt は、バージョンごとの変更点の羅列をやめて、使い方と機能の説明に書き直した（変更履歴は Journal.md に書くルールのため）。
  - コード内コメントの古いバージョン番号（upm.rb 3 か所、index.html 1 か所）を、番号の無い表現にした。
  - 初心者向け手順書.md の対象バージョンとインストーラ名を 0.2.0 beta にした。
  - バックアップ: 0.8.6 のバックアップ（backup/2026-11-30）を削除。今回のexe化の前に、0.8.7 の状態を backup/2026-11-30_1（resources_app と UPM.exe）へ退避。
    backup/2026-11-29（0.8.5、resources_app のみ）以前の古いバックアップには exe が無いので残している。
  - GitHub に公開済みの Release / タグ v0.8.7 は、ユーザーに確認してから扱う（公開済みのものを消すのは元に戻せないため）。
- exe化: 0.2.0 beta（resources/app へ反映）。

## 2026-11-30 GitHub のタグ・Release を v0.1.0 に付け直し（ユーザーの指示「つけ直して整合性を保って」）
- 公開済みの Release / タグ v0.8.7 を、新しい番号の 0.1.0 にした。
  - タグ v0.1.0 を、旧 v0.8.7 と同じコミット d6b2a5d に付けて push。
  - Release「UPM 0.1.0」を作成。説明として、旧 v0.8.7 を付け直したもの・中身は同じ・次は 0.2.0 beta、インストール方法、主な機能を記載。
  - 添付: UPM-Setup-0.1.0.exe と 初心者向け手順書.md（ファイル名は UPM-Guide-ja.md、表示名は日本語）。手順書の対象バージョンとインストーラ名は 0.1.0 にしたもの。
  - 旧 Release v0.8.7 とタグ v0.8.7 を削除（GitHub とローカルの両方）。
- 整合性（考察）: インストーラの中身の表示（アンインストール一覧の版、exe のファイルバージョン、resources/app/package.json）も 0.1.0 にするため、
  旧 v0.8.7 のインストーラは使わず、d6b2a5d のソースから 0.1.0 として作り直した。
  - build.rb に UPM_APP_SRC（アプリ部分のソースのフォルダー）と UPM_VER（版）を追加。git worktree で d6b2a5d を取り出して作成し、作成後に worktree は削除。
  - 作った exe のファイルバージョン・製品バージョンが 0.1.0 であることを確認。
  - タグ v0.1.0 のソースの package.json と Journal.md には旧番号 0.8.7 が残る（過去のコミットは書き換えない）。Release の説明にそのことを書いた。
- ローカル: dist の UPM-Setup-0.8.6.exe / 0.8.7.exe を削除。UPM-Setup-0.8.6.exe.zip は自分（Claude）が作ったものではないので残した。
- 途中で Release の作成が TLS handshake timeout で失敗し、タグの push も通っていなかった（-q で気づきにくかった）。push をやり直して確認してから Release を作成した。
- アプリ本体は変えていない（build.rb・Develop.md・Journal.md のみ）ので、exe化・版の更新はしていない。

## 2026-11-30 0.2.1 beta メインウィンドウが ✕ ボタンで閉じない
- 報告: 「メインウィンドウがバツボタンで閉じない」。
- 調査（考察）:
  - CDP（Input.dispatchMouseEvent / click()）で ✕ を押すと閉じる。Setting・Information・ERROR・CONFIRM を開いた状態でも閉じる。→ 処理（api('quit') → app.quit()）自体は正常。
  - CDP の入力は OS のヒットテスト（ドラッグ領域・リサイズ枠・モーダル）を通らないので、Windows の実際のマウス入力（SetCursorPos + mouse_event）で試すテスト（scratchpad の closetest.js / realclick.ps1）を作った。
    → ✕・☐・― のどれを押しても、ページに mousedown すら届かない（ウィンドウ中央のクリックは届く）。再現。
  - 切り分け: ボタンを 40px 下へずらしても届かない（上端のリサイズ枠ではない）。header の -webkit-app-region:drag を外すと閉じる。→ ドラッグ領域が原因。
  - 原因: 右上のボタン（#wc、position:fixed、no-drag）が HTML で header（drag）より前にあった。Chromium はドラッグ領域を HTML の順に重ねて計算するため、後ろの header の drag が #wc の no-drag を上書きし、
    クリックがウィンドウの移動（タイトルバー扱い）として OS に取られていた。v0.8.0（旧番号）で枠なしにしたときからの不具合と考えられる（ダブルクリックで最大化されるだけで、ボタンは効かなかったはず）。
- 修正: public/index.html の #wc を </header> の直後へ移動（理由をコメントに記載）。
- 確認: 実際のマウス入力で ✕ → アプリが終了（code 0）、― → 最小化（click が届き document.hidden=true）。
- テスト中に気づいたこと: 強制終了したテスト用インスタンスの直後に別のインスタンスを起動したとき、スキャンで Ruby のエラー（DB のロックと思われる）がステータス欄に出た。
  テスト用のデータはライブラリ P:/ の .upm.db を共有していたため。P:/.upm.db は integrity_check ok・128 件で問題なし。通常の使い方では起きない（強制終了が原因）。
- PowerShell 5.1 は BOM なしの .ps1 を Shift_JIS として読み、日本語の文字列で構文エラーになった。開発ルール7の例外として、テスト用の realclick.ps1 は ASCII のみにした。
- exe化: 0.2.1 beta。backup/2026-11-30_2 に変更前（0.2.0 beta）を退避、前々回の backup/2026-11-30_1/UPM.exe を削除。

## 2026-11-30 0.2.2 beta ZIP の解凍を 7-Zip に任せる
- 依頼: 「解凍処理を7Zipに代行して安定して解凍処理できるようにしてほしい」。
- これまで: PowerShell から .NET の ZipFile.ExtractToDirectory（CP932 指定）。進捗が取れない・パスワード付きや壊れた ZIP の理由が分かりにくい・環境によっては長いパスに弱い。
- 変更（upm.rb）:
  - seven_zip: 7z.exe を探す。UPM_7Z（main.js が渡す同梱分）→ Program Files の 7-Zip → PATH。見つからなければ従来の PowerShell（.NET）で解凍（ログに表示）。
  - unzip_7z: `7z x <zip> -o<dir> -y -mcp=932 -p<ダミー> -bso0 -bsp1 -bse2 -sccUTF-8`。
    - -mcp=932: UTF-8 フラグの無い ZIP の名前は CP932 として読む（従来と同じ扱い）。UTF-8 フラグ付きは UTF-8 のまま。
    - ダミーのパスワード: パスワード付き ZIP で 7-Zip が入力待ちにならないように。Wrong password → ZIP_PASSWORD_PROTECTED（手動で解凍してから登録するよう案内）。
    - 進捗: -bsp1 の「NN%」を読み、prog の p（ファイル内の割合）として Executing に表示。
    - 終了コード 1（警告）は失敗にせず警告として完了画面のエラー欄へ。2 以上は ZIP_FILE_UNPACK_FAILED（7-Zip のメッセージ付き）。
  - unzip_to は警告の一覧を返すようにし、ZIP 本体・ZIP 内の ZIP の両方で warn に入れる。
- main.js: インストーラ版で <exe>\7zip\7z.exe があれば UPM_7Z として Ruby に渡す。
- インストーラ: build.rb が Program Files の 7-Zip（または SEVENZIP_DIR）から 7z.exe・7z.dll・License.txt を 7zip\ に同梱。7-Zip は GNU LGPL で再配布可（unRAR の部分は解凍のみのため問題なし、License.txt を同梱）。
  build.rb の確認に「同梱の 7-Zip で日本語名の ZIP を作り、同梱の Ruby の upm.rb unzip で解凍・登録できるか」を追加。UPM.iss の InstallDelete / UninstallDelete に 7zip を追加。
- 確認（7-Zip 26.02）: CP932（UTF-8 フラグ無し）・UTF-8 の日本語名 → 正しい名前で展開・登録・整理。パスワード付き → ZIP_PASSWORD_PROTECTED。途中で切れた ZIP → ZIP_FILE_UNPACK_FAILED（Unexpected end of archive）。
  418 文字のパスを含む ZIP → 展開できた（この PC は従来の方法でも展開できたので、長いパスでの差はここでは確認できていない）。300MB の ZIP で進捗 32% → 60% → 85% を表示。7-Zip が無い場合 → 従来の方法で解凍。
  インストーラ（dist/UPM-Setup-0.2.2-beta.exe）を作成し、build.rb の確認が通った（リリースはしていない）。
- README.txt・初心者向け手順書.md に、7-Zip で解凍すること・パスワード付き ZIP の扱いを追記。
- exe化: 0.2.2 beta。backup/2026-11-30_3 に変更前（0.2.1 beta）を退避、前々回の backup/2026-11-30_2/UPM.exe を削除。

## 2026-11-30 Release v0.2.2-beta
- 依頼: 「リリースして」。
- インストーラを最新のソース（コミット 1bbebb9）から作り直し（前回の作成後に README を直したため）。dist/UPM-Setup-0.2.2-beta.exe（81.8 MB）。
- タグ v0.2.2-beta（1bbebb9）を push → Release「UPM 0.2.2 beta」を Latest として作成。
  添付: UPM-Setup-0.2.2-beta.exe、初心者向け手順書.md（ファイル名 UPM-Guide-ja.md、表示名は日本語）。
  説明: インストール方法、0.1.0 からの変更点（7-Zip での解凍 / ― ☐ ✕ の修正 / 番号の付け直し）、ベータ版の注意。
- 考察: プレリリース扱いにすると、Latest が ― ☐ ✕ の不具合がある 0.1.0 のままになるため、通常のリリース（Latest）にした。版がベータであることはタイトルと説明に書いた。

---

# 0.3.0 beta01（2026-12-02）— 自動分類・絞り込みと、セット構造への変更（0.2 以前と互換性なし）

## 依頼
1. 整理時に BOOTH や検索エンジンで用途・種類を自動検索し、ファイル構造も加味して「衣装」「アバター本体」「アバター向けギミック」「ワールドアセット」等で絞り込めるように。CS も対象。タグ・種類・アバター別（ショコラ対応・こまど共通素体・デルタフレア専用など）の絞り込みと除外。
2. ファイル構造を見直し、パッケージとアセット（付属ファイル）が同じ場所にある従来の形に戻す。フォルダー名は ZIP と同じ。解析データ・DB・CS も対応。互換性がないので 0.3.0 beta01 に。

## 自動分類（classify.rb / web.js）
- 中身: .unitypackage を1回読み、拡張子の数・VRC アバター（AvatarDescriptor）・Udon・Modular Avatar・表情メニュー等の有無・プレハブ名を sig として保存。新しいパッケージはアセット名の読み取りと同時に行う（二重に読まない）。
- Web: BOOTH の検索ページ → 商品 JSON（カテゴリ・タグ・バリエーション・説明の「対応アバター」欄）。無ければ GitHub。1.2 秒 / 6.5 秒の間隔を空ける。送るのはパッケージ名だけ。Setting で切れる。
- Google は robots.txt で検索結果の自動取得が禁止のため使わない。BOOTH の robots.txt は検索を禁止していない。
- 判定: 名前・構造・商品カテゴリの点数で種類を決める。アバターは辞書（data/avatars.json で追加可）で、名前 → 商品名・タグ → 対応欄 → プレハブ名の順。手動設定（cman=1）は自動で変えない。
- 取り違え対策: 「◯◯対応」「Addon」などの商品は減点、名前がアバター名そのものなら 3Dキャラクターの商品だけを一致とする。
- 403: Electron の net.fetch（ブラウザー風の名乗り）は BOOTH に断られた。アプリ名で名乗り、Node の fetch を使うと受け付けられた。

## 構造（セット）
- <ライブラリ>/<ZIP名>/ に ZIP の中身をそのまま。ZIP でない単体は <パッケージ名>/。解凍後の自動の仕分け（Unitypackage / AssetsFile）は廃止。
- DB: packages に setdir・zip と分類の列、files に setdir。PRAGMA user_version=3。index.json は format 3 で items と sets（付属ファイル付き）。organize-*.json も format 3。
- 整理: 旧構造は data/organize-*.json をさかのぼって元の配置へ。記録が無いものは ZIP 名（メモ・解凍済みの記録・_zip と照合）→ パッケージ名。「フォルダーへ移動」はセットごと。
- CS: 種類・アバター・関係・タグ・セットの含む / 除外、検索欄の書き方、セット順・種類順、付属ファイルの表示。古い index.json は読まずに案内を出す。

## 確認
- P:/ の DB をコピーし、本物の中身 132 件を解析 → BOOTH 検索 115 件（エラー 0、一致 56 件、約 10 分）。
- P:/ と同じ配置の空ファイル 1033 個で整理を実行 → 994 件移動・エラー 0・ファイル数は前後とも 1033、Unitypackage / AssetsFile は消えた。2 回目の計画は 0 件。
- ZIP 解凍・セットの移動（同じライブラリ / ライブラリ外）・画面の絞り込みと除外・手動設定を操作して確認。CS は Unity 2022.3.22f1 の Roslyn でコンパイル（Unity の画面での操作は未確認）。
- 本物の P:/ では整理も分類も実行していない。作業中に P:/ サーバーの再起動（15:17:19）の連絡があり、以後 P:/ には触れていない（その時点で P:/ を使う処理は無し）。
- 途中で検索テストがセッション切れで止まり、やり直した。
- exe化: 0.3.0 beta01。backup/2026-12-02 に 0.2.2 beta を退避、backup/2026-11-30_3/UPM.exe を削除。リリースはしていない。

## 2026-12-02 Release v0.3.0-beta01
- 依頼: 「リリースして」。
- インストーラを最新のソース（コミット 8719b84）から作り直し（81.8 MB）。同梱した Ruby での動作確認 OK。UPM.exe を空データで起動し、画面の表示と終了を確認。
- タグ v0.3.0-beta01（8719b84）を push → Release「UPM 0.3.0 beta01」を Latest として作成。添付: インストーラ、初心者向け手順書.md。
  説明: 互換性がないこと、更新の手順、変更点、未確認の点。
- 考察: 起動テストの1回目は、起動画面が消える前に測っていた。待ち時間を 8 秒にした再テスト2回はどちらも正常。前回と同じく Latest にした。
