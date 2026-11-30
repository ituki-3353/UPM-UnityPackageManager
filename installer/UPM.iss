; UPM - Unity Package Manager インストーラ（Inno Setup 6）
; 直接ではなく installer\build.rb から作成する（配布ファイルを dist\stage に集め、AppVer / Stage を渡してコンパイル）
;   - 既定はユーザー単位のインストール（管理者権限不要）: %LOCALAPPDATA%\Programs\UPM
;   - データ（設定・操作履歴など）は %APPDATA%\UPM\data。アンインストール時に消すかを選べる（既定は残す）
;   - ライブラリのフォルダー / ドライブ直下の .upm.db はアンインストールしても残る
#ifndef AppVer
  #define AppVer "0.0.0"
#endif
#ifndef AppNum
  ; ファイルのバージョン情報は数字だけ（0.2.0-beta → 0.2.0）
  #define AppNum "0.0.0"
#endif
#ifndef Stage
  #define Stage "..\dist\stage"
#endif

[Setup]
AppId={{C4185A52-FCA6-4E24-B357-1417B1BF8747}
AppName=UPM - Unity Package Manager
AppVersion={#AppVer}
AppVerName=UPM - Unity Package Manager {#AppVer}
AppPublisher=UPM
VersionInfoVersion={#AppNum}
DefaultDirName={autopf}\UPM
DefaultGroupName=UPM
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputBaseFilename=UPM-Setup-{#AppVer}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\UPM.exe
UninstallDisplayName=UPM - Unity Package Manager
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"

[Tasks]
Name: "desktopicon"; Description: "デスクトップにショートカットを作成する"; GroupDescription: "追加のタスク:"

[InstallDelete]
; 上書きインストール時、前のバージョンのアプリと Ruby を消してから入れ直す（データは %APPDATA% なので消えない）
Type: filesandordirs; Name: "{app}\resources\app"
Type: filesandordirs; Name: "{app}\ruby"
Type: filesandordirs; Name: "{app}\7zip"

[Files]
Source: "{#Stage}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\UPM - Unity Package Manager"; Filename: "{app}\UPM.exe"
Name: "{group}\UPM のアンインストール"; Filename: "{uninstallexe}"
Name: "{autodesktop}\UPM - Unity Package Manager"; Filename: "{app}\UPM.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\UPM.exe"; Description: "UPM を起動する"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Ruby が実行中に作るファイル（gem の書き込み確認など）も含めて消す
Type: filesandordirs; Name: "{app}\ruby"
Type: filesandordirs; Name: "{app}\resources"
Type: filesandordirs; Name: "{app}\7zip"

[Code]
// アンインストールの最後に、データ（%APPDATA%\UPM）を消すか確認する。既定は「いいえ」（残す）
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var D: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    D := ExpandConstant('{userappdata}\UPM');
    if DirExists(D) and not UninstallSilent then
      if MsgBox('UPM のデータ（設定・登録したライブラリの一覧・操作履歴など）も削除しますか？' + #13#10 + #13#10 + D + #13#10 + #13#10 +
                '※ ライブラリのフォルダー / ドライブにある .upm.db（タグ・メモなど）は削除されません。' + #13#10 +
                '再インストールして使い続ける場合は「いいえ」を選んでください。',
                mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(D, True, True, True);
  end;
end;
