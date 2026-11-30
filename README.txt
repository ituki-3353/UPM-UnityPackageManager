UPM - Unity Package Manager（Windows x64）  バージョン 0.2.0 beta

.unitypackage（Unity のアセット）を一覧にして、探す・整理する・Unity に読み込むためのアプリです。
初めて使う人は「初心者向け手順書.md」を読んでください。変更の履歴は Journal.md にあります。

■ インストール
- インストーラ版（おすすめ）: UPM-Setup-<バージョン>.exe を実行します。管理者権限は不要で、Ruby も同梱しています。
    アプリ: %LOCALAPPDATA%\Programs\UPM　／　データ: %APPDATA%\UPM\data
    電子署名をしていないため、SmartScreen の警告が出たら「詳細情報」→「実行」で進めます。
    アンインストール時にデータを消すかを選べます（既定は残す）。
- 開発用（このフォルダー）: UPM.exe をダブルクリック。Ruby（RubyInstaller）が PATH に必要です。sqlite3 gem は初回起動時に自動で入ります。
    データは UPM.exe と同じ場所の data フォルダー。ソースから動かす場合は start.bat（Node.js も必要）。
- インストーラの作成: ruby installer\build.rb → dist\UPM-Setup-<バージョン>.exe（Inno Setup 6 と 7-Zip が必要。7-Zip はインストーラに同梱される）

■ 画面
- 左上にメニュー [ File ] [ View ] [ Setting ] [ Exit ]、右上にタブ Assets / Information / Journal
- 本体は枠なし。上のほうの空いている所をドラッグで移動、ダブルクリックで最大化。右上の ― ☐ ✕ で最小化 / 最大化 / 閉じる
- Information・PackageFiles・Setting・Executing・ERROR などは独立したウィンドウで、本体の外へも動かせます
- 確認は CONFIRM、エラーは ERROR（エラーコード付き）、時間のかかる処理は Executing ウィンドウで表示します
  （Windows 標準のポップアップ・ファイル選択・エクスプローラーは使いません）

■ 登録とスキャン
- File > フォルダー / ドライブを追加 … そのフォルダー（ライブラリ）の中の .unitypackage を登録
- File > ファイルを追加 … 1つずつ登録（ライブラリ外のものは「指定ファイル」）
- File > 再スキャン … 起動時にも自動。ファイルが移動していれば、タグ・メモなどを引き継いで場所を更新します
- ファイル / フォルダーの選択はアプリ内の SELECT ウィンドウで行います（Backspace = 上へ、Enter = 決定、Esc = キャンセル）
- アセット名は .unitypackage の中のフォルダー構成から読み取り（例 Assets/作者/アセット名/…）、ファイル名からバージョンを判定します
  （MochiFitter67r のような「数字 + r」表記、v.1.1.0 表記にも対応）

■ 一覧（Assets）
- 行をクリックで Information ウィンドウ: アセット名・ファイル名・サイズ・バージョン・ファイル数・付属ファイル・タグ・メモ
  他のバージョン… / ファイル一覧… / DLC一覧… / ファイルの場所を開く / お気に入り / メモ / フォルダーへ移動… / Unity用リストに追加… / リストから削除 / 登録解除
- 重複（同じ名前・サイズ）は最新の1件だけ表示（「重複×N」）。View で 重複のみ / すべて表示 を切り替え
- 「リストから削除」は一覧から隠すだけ、「登録解除」は登録を外すだけです。実ファイルは消えません
- File > 見つからないファイルを一覧から一括削除 … 実ファイルが無くなった登録を外します（未接続ドライブは対象外）

■ ZIP の一括解凍・登録
- File > ZIPを一括解凍・登録（ファイル選択 / フォルダー内すべて）
  格納先/<ZIP名>/ に展開（日本語ファイル名対応。ZIP 内の ZIP も1段展開）→ 中の .unitypackage を登録 → アセット名を読み取り → 整理
- 解凍済みの ZIP はスキップ。オプションで元の ZIP を 格納先/_zip/ へ移動（移動できなくても失敗にはせず警告）
- 解凍は 7-Zip で行います（インストーラ版は同梱。開発用はインストール済みの 7-Zip を使い、無ければ Windows 標準の機能）
  長いパス・大きい ZIP にも対応し、解凍の進み具合（%）を Executing に表示。パスワード付きの ZIP は解凍せず ERROR（ZIP_PASSWORD_PROTECTED）
- 展開済みのアプリ（.exe のあるフォルダー）・Unity プロジェクト・_zip / Unitypackage / AssetsFile / _internal などの中の ZIP は対象にしません

■ 整理
- File > 整理を実行 … 移動予定を確認してから一括移動します（実際にファイルが動きます。記録は data/organize-日時.json）
    <ライブラリ>/Unitypackage/<アセット名>/<ファイル>.unitypackage
    <ライブラリ>/AssetsFile/<アセット名>/<種別>/<ファイル>   種別 = Document / Image / Model / Audio / Video / Archive / Other
- DLC は本体と同じフォルダーにまとめます。フォルダー名にバージョンは含めません

■ Information タブ
- Projects（連携中の Unity プロジェクト）、Data Information（集計）、Unity Lists
- File Graph … ライブラリごとに パッケージ / 付属ファイル / 未登録 / 空き容量 を帯グラフで表示
- Explorer … アプリ内のファイルエクスプローラー。登録済みの .unitypackage は水色で表示

■ Unity 連携
- Setting > Unityプロジェクトに拡張(.cs)を導入 … プロジェクトに UPMBridge.cs を入れます
- Unity の Tools > UPM UnityPackage Manager で、登録したパッケージを一覧・中身の確認・まとめてインポート
- Unity用リスト: 一覧でチェック → File > 選択をUnity用リストに追加。Unity 側でリストごとに表示できます
- UPM を更新したら Setting > 導入済みプロジェクトをすべて更新 で Unity 側の .cs も更新してください
