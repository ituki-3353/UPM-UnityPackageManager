// UPM - UnityPackage Manager : ローカルデスクトップアプリ本体 (Electron / Node.js)
// 画面(public/index.html) <-IPC-> main.js <-stdin/stdout-> upm.rb (Ruby + SQLite)。HTTPサーバーは使いません。
const { app, BrowserWindow, ipcMain, shell, Menu, screen } = require('electron');
const path = require('path'), fs = require('fs'), { spawn } = require('child_process');
// インストール版（インストーラで導入。exe の隣に unins000.exe がある）: データは %APPDATA%\UPM\data、Ruby は同梱の ruby\bin\ruby.exe
// それ以外（開発・ポータブル）: データは exe の隣の data、Ruby は PATH の ruby。環境変数 UPM_DATA_DIR / RUBY で上書き可
const EXE_DIR = path.dirname(process.execPath), INSTALLED = app.isPackaged && fs.existsSync(path.join(EXE_DIR, 'unins000.exe'));
const BUNDLED_RUBY = path.join(EXE_DIR, 'ruby', 'bin', 'ruby.exe'), HAS_BUNDLED = app.isPackaged && fs.existsSync(BUNDLED_RUBY);
// 同梱の 7-Zip（インストーラ版: <exe>\7zip\7z.exe）。ZIP の解凍に使う。無ければ upm.rb がインストール済みの 7-Zip を探す
const BUNDLED_7Z = path.join(EXE_DIR, '7zip', '7z.exe'), SZ_ENV = app.isPackaged && fs.existsSync(BUNDLED_7Z) ? { UPM_7Z: BUNDLED_7Z } : {};
const DIR = __dirname, DATA = process.env.UPM_DATA_DIR || (INSTALLED ? path.join(app.getPath('appData'), 'UPM', 'data') : app.isPackaged ? path.join(EXE_DIR, 'data') : path.join(DIR, 'data'));
const RUBY = process.env.RUBY || (HAS_BUNDLED ? BUNDLED_RUBY : 'ruby');
// 同梱の Ruby を使うときは、その PC に別の Ruby があっても影響を受けないよう、Ruby 関係の環境変数を外す
const RENV = (() => { const e = { ...process.env }; if (RUBY === BUNDLED_RUBY) for (const k of Object.keys(e)) if (/^(RUBYOPT|RUBYLIB|GEM_HOME|GEM_PATH|GEM_SPEC_CACHE|BUNDLE_.*|RUBY_ROOT|RUBY_ENGINE|RUBY_VERSION)$/i.test(k)) delete e[k]; return e; })();
fs.mkdirSync(DATA, { recursive: true });
const JL = path.join(DATA, 'journal.jsonl');
const log = (action, detail) => fs.appendFileSync(JL, JSON.stringify({ ts: new Date().toISOString(), action, detail }) + '\n');
const RB = new Set(['libs', 'add_lib', 'rm_lib', 'add_file', 'rm_file', 'scan', 'list', 'detail', 'update', 'purge', 'dests', 'add_dest', 'rm_dest', 'move', 'find_zips', 'unzip', 'analyze', 'organize', 'hide', 'unregister', 'stats', 'graph', 'classify', 'classify_pending', 'classify_web', 'classify_again', 'set_class']);
const LOGGED = { organize: b => b.dry ? null : 'セット（ZIP 名のフォルダー）へ整理', add_dest: b => b.path, rm_dest: b => b.path, move: b => `${b.lib}:${b.id} -> ${b.dest}`, unzip: b => `${b.zip} -> ${b.dest}`,add_lib: b => b.path, rm_lib: b => b.key, add_file: b => (b.paths || []).join(', '), scan: () => 'rescan', update: b => `${b.lib}:${b.id}`, rm_file: b => `${b.lib}:${b.id}`, purge: () => 'missing', hide: b => `${b.lib}:${b.id} ${b.on ? '一覧から削除' : '再表示'}`, unregister: b => `${b.lib}:${b.id}` };
let win;
// 起動画面（System Loading）は Ruby の確認が終わるまで待つ。確認は画面が準備できてから（ready の最初の呼び出しで）始める
let rubyReady = null;
// 画面のウィンドウ（Information / Executing など）は window.open で開く枠なしの子ウィンドウ。名前(frameName) → BrowserWindow
const kids = new Map();

// --- Unityプロジェクトへ UPMBridge.cs を自動導入 ---
const PJ = path.join(DATA, 'projects.json'), IDX = path.join(DATA, 'index.json');
const readPJ = () => fs.existsSync(PJ) ? JSON.parse(fs.readFileSync(PJ, 'utf8')) : [];
async function installCs(proj) {
  if (!fs.existsSync(path.join(proj, 'Assets')) || !fs.existsSync(path.join(proj, 'ProjectSettings')))
    throw new Error('Unityプロジェクトではありません（Assets と ProjectSettings が必要です）');
  if (!fs.existsSync(IDX)) await ruby('scan');
  const d = path.join(proj, 'Assets', 'Editor', 'UPM'); fs.mkdirSync(d, { recursive: true });
  fs.copyFileSync(path.join(DIR, 'unity', 'UPMBridge.cs'), path.join(d, 'UPMBridge.cs'));
  fs.writeFileSync(path.join(d, 'upm_index_path.txt'), IDX, 'utf8');
  const l = readPJ(); if (!l.includes(proj)) { l.push(proj); fs.writeFileSync(PJ, JSON.stringify(l, null, 1)); }
  log('install_cs', proj); return d;
}

// --- Unity用リスト（data/lists.json）。Unity側の UPMBridge が読み込んで一覧表示・一括インポートする ---
const LS = path.join(DATA, 'lists.json');
const readLS = () => { try { return JSON.parse(fs.readFileSync(LS, 'utf8')).lists || []; } catch { return []; } };
const writeLS = l => fs.writeFileSync(LS, JSON.stringify({ lists: l }, null, 1));
const samePath = (a, b) => a.replace(/\\/g, '/').toLowerCase() === b.replace(/\\/g, '/').toLowerCase();
function listCmd(cmd, b) {
  const l = readLS(), name = String(b.name || '').trim(), t = l.find(x => x.name === name);
  if (cmd === 'ulists') return { items: l };
  if (cmd === 'ulist_add') { // 既存リストに追加（無ければ作成）。重複は無視、順番は追加順
    if (!name) throw new Error('リスト名を入力してください');
    const x = t || (l.push({ name, paths: [] }), l[l.length - 1]); let n = 0;
    for (const p of b.paths || []) if (!x.paths.some(q => samePath(q, p))) { x.paths.push(p); n++; }
    writeLS(l); log('ulist_add', `${name} +${n}`); return { ok: 1, added: n };
  }
  if (!t) throw new Error('リストが見つかりません: ' + name);
  if (cmd === 'ulist_rm_item') t.paths = t.paths.filter(p => !samePath(p, b.path));
  if (cmd === 'ulist_move') { const i = t.paths.findIndex(p => samePath(p, b.path)), j = i + b.dir; if (i >= 0 && j >= 0 && j < t.paths.length) [t.paths[i], t.paths[j]] = [t.paths[j], t.paths[i]]; }
  if (cmd === 'ulist_rename') { const nn = String(b.to || '').trim(); if (!nn || l.some(x => x.name === nn)) throw new Error('その名前は使えません'); t.name = nn; }
  if (cmd === 'ulist_delete') { l.splice(l.indexOf(t), 1); log('ulist_delete', name); }
  writeLS(l); return { ok: 1 };
}
// パッケージ移動時はリスト内のパスも書き換える
function listRepath(from, to) { listRepathMany([{ from, to }]); }
function listRepathMany(mv) {
  if (!mv || !mv.length) return;
  const l = readLS(); let ch = false;
  for (const x of l) x.paths = x.paths.map(p => { const m = mv.find(m => samePath(p, m.from)); return m ? (ch = true, m.to) : p; });
  if (ch) writeLS(l);
}

function ruby(cmd, body) {
  return new Promise((ok, ng) => {
    // DATA を Ruby にも渡す（exe 版で Ruby が resources/app/data に書いてしまう不具合の修正）
    const p = spawn(RUBY, [path.join(DIR, 'upm.rb'), cmd], { windowsHide: true, env: { ...RENV, ...SZ_ENV, UPM_DATA: DATA } });
    let o = '', e = '', eb = ''; p.stdout.setEncoding('utf8'); p.stderr.setEncoding('utf8');
    // stderr の "\x01UPM:{json}" 行は進捗。画面（Executing ウィンドウ）へ送り、それ以外はエラー文として溜める
    const line = s => { if (s.startsWith('\x01UPM:')) { try { if (win && !win.isDestroyed()) win.webContents.send('upm-progress', { cmd, ...JSON.parse(s.slice(5)) }); } catch {} } else e += s + '\n'; };
    p.stdout.on('data', d => o += d);
    p.stderr.on('data', d => { eb += d; const ls = eb.split('\n'); eb = ls.pop(); ls.forEach(s => line(s.replace(/\r$/, ''))); });
    p.stderr.on('end', () => { if (eb) line(eb); eb = ''; });
    p.on('error', () => ng(new Error('Ruby が見つかりません（PATHを確認）')));
    p.on('close', () => { try { ok(JSON.parse(o)); } catch { ng(new Error(e || o || 'ruby error')); } });
    p.stdin.end(JSON.stringify(body || {}));
  });
}

ipcMain.handle('upm', async (_e, cmd, b = {}) => {
  if (RB.has(cmd)) {
    const r = await ruby(cmd, b); const ld = LOGGED[cmd] && LOGGED[cmd](b); if (ld) log(cmd, ld);
    // 整理などで一部が失敗したときは、エラーも操作履歴に残す（完了画面を閉じると消えてしまうため）
    if (r && Array.isArray(r.errors) && r.errors.length) log(cmd + '_errors', `${r.errors.length} 件: ` + r.errors.slice(0, 30).join(' / '));
    if (cmd === 'move' && r.ok && r.from) listRepath(r.from, r.to);
    if (r && r.moved) listRepathMany(r.moved); // 自動整理で移動したパッケージはリスト内のパスも更新
    return r;
  }
  if (cmd.startsWith('ulist')) return listCmd(cmd, b);
  // ファイル / フォルダーの選択（pick）は廃止。画面側のアプリ内 Explorer（SELECT ウィンドウ / pickPath）で選び、パスを渡す
  if (cmd === 'install_cs') {
    if (!b.path) throw new Error('Unity プロジェクトのフォルダーが指定されていません');
    return { dest: await installCs(b.path) };
  }
  if (cmd === 'update_cs') {
    let done = 0; const skipped = [];
    for (const pr of (b.paths && b.paths.length ? b.paths : readPJ())) { try { await installCs(pr); done++; } catch { skipped.push(pr); } }
    return { done, skipped };
  }
  // 自動分類の Web 検索（BOOTH / GitHub）。Electron の net.fetch は BOOTH に 403 で断られるため、Node の fetch を使う
  if (cmd === 'web_lookup') return { cands: await require('./web').lookup(fetch, (b.queries || []).map(String)) };
  if (cmd === 'open_web') { // 商品ページなどを既定のブラウザーで開く（BOOTH / GitHub のみ）
    const u = new URL(String(b.url)); if (u.protocol !== 'https:' || !/(^|\.)(booth\.pm|github\.com)$/.test(u.hostname)) throw new Error('開けない URL です'); await shell.openExternal(u.href); return { ok: 1 };
  }
  if (cmd === 'projects') return { items: readPJ() };
  if (cmd === 'rm_project') { // 連携プロジェクトの一覧から外す（プロジェクト内の .cs は残る）
    const rm = b.paths || []; fs.writeFileSync(PJ, JSON.stringify(readPJ().filter(p => !rm.some(r => samePath(r, p))), null, 1));
    log('rm_project', rm.join(', ')); return { ok: 1 };
  }
  if (cmd === 'quit') { setTimeout(() => app.quit(), 50); return { ok: 1 }; }
  if (cmd === 'ready') return await (rubyReady ||= ensureRuby());
  if (cmd === 'win') { // 枠なしの本体の 最小化 / 最大化
    if (b.do === 'min') win.minimize(); else if (b.do === 'max') win.isMaximized() ? win.unmaximize() : win.maximize();
    return { ok: 1 };
  }
  if (cmd === 'fw') { // 子ウィンドウのサイズ変更（内容の高さに合わせる）。画面の下にはみ出す場合は上へずらす
    const c = kids.get(b.name); if (!c || c.isDestroyed()) return { ok: 0 };
    const r = c.getBounds(), wa = screen.getDisplayMatching(r).workArea, w = Math.round(b.w) || r.width, h = Math.round(b.h) || r.height;
    const y = r.y + h > wa.y + wa.height ? Math.max(wa.y, wa.y + wa.height - h) : r.y;
    c.setBounds({ x: r.x, y, width: w, height: h }); return { ok: 1 };
  }
  // reveal（Windows のエクスプローラーで場所を開く）は廃止。ファイルの場所はアプリ内の Explorer で表示する
  if (cmd === 'open') { const e = await shell.openPath(b.path); if (e) throw new Error(e); return { ok: 1 }; } // 付属ファイルを既定のアプリで開く
  if (cmd === 'journal') {
    const t = fs.existsSync(JL) ? fs.readFileSync(JL, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)).reverse().slice(0, 300) : [];
    return { items: t };
  }
  if (cmd === 'clear_journal') { fs.writeFileSync(JL, ''); return { ok: 1 }; }
  // アプリ内のファイルエクスプローラー（Explorer）用。Windows のエクスプローラーは開かない
  if (cmd === 'drives') { // 使えるドライブ。未接続のネットワークドライブで待たされないよう 1 台 2 秒まで
    const t = d => Promise.race([fs.promises.access(d).then(() => d, () => null), new Promise(r => setTimeout(() => r(null), 2000))]);
    return { items: (await Promise.all([...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map(c => t(c + ':\\')))).filter(Boolean) };
  }
  if (cmd === 'ls') { // フォルダーの中身（フォルダーが先、名前順）。ドット始まり・ごみ箱・システムフォルダーは出さない
    const p = path.resolve(String(b.path || '').replace(/^([A-Za-z]:)$/, '$1\\'));
    const ds = (await fs.promises.readdir(p, { withFileTypes: true })).filter(d => !/^(\.|\$recycle\.bin$|system volume information$)/i.test(d.name));
    const items = (await Promise.all(ds.map(async d => {
      try { const s = await fs.promises.stat(path.join(p, d.name)); return { name: d.name, dir: s.isDirectory(), size: s.size, mtime: Math.floor(s.mtimeMs / 1000) }; } catch { return null; }
    }))).filter(Boolean).sort((x, y) => (y.dir - x.dir) || x.name.localeCompare(y.name, 'ja', { numeric: true, sensitivity: 'base' }));
    return { path: p, items };
  }
  throw new Error('unknown: ' + cmd);
});


// 起動時チェック: Ruby と sqlite3 gem（無ければ自動インストール）
function run(cmd, args) {
  return new Promise(r => { const p = spawn(cmd, args, { windowsHide: true, env: RENV }); p.on('error', () => r({ missing: true })); p.on('close', code => r({ code })); });
}
// OS 標準のダイアログは使わない: 結果を画面に返し、起動画面の表示とアプリ内の ERROR ウィンドウで知らせる
const toWin = (ch, v) => { if (win && !win.isDestroyed()) win.webContents.send(ch, v); };
async function ensureRuby() {
  let r = await run(RUBY, ['-e', "require 'sqlite3'"]);
  if (r.missing) return { ok: false, code: 'RUBY_NOT_FOUND', msg: HAS_BUNDLED || INSTALLED ? '同梱の Ruby（ruby フォルダー）が見つからないか起動できません。UPM を再インストールしてください。' : 'Ruby (RubyInstaller 3.x) をインストールし、PATH を通してから再起動してください。' };
  if (r.code !== 0) {
    toWin('upm-progress', { cmd: 'boot', t: '初回セットアップ: sqlite3 gem をインストール中…（数十秒かかります）' });
    r = await run(RUBY, ['-S', 'gem', 'install', 'sqlite3', '--no-document']);
    if (r.code !== 0) return { ok: false, code: 'SQLITE_INSTALL_FAILED', msg: 'コマンドプロンプトで gem install sqlite3 を実行してから、UPM を起動し直してください。' };
  }
  return { ok: true };
}
// main.js 内の想定外のエラー: Electron 標準のエラーダイアログを出さず、操作履歴に残してアプリ内の ERROR ウィンドウへ
const mainError = e => { try { log('main_error', String(e?.stack || e)); } catch {} toWin('upm-error', { code: 'MAIN_PROCESS_ERROR', msg: String(e?.message || e) }); };
process.on('uncaughtException', mainError);
process.on('unhandledRejection', mainError);

if (!app.requestSingleInstanceLock()) app.quit();
app.whenReady().then(async () => {
  Menu.setApplicationMenu(null);
  // 本体は枠なし（Windows のタイトルバーを出さない）。移動・最大化は画面のヘッダー部分で行う
  win = new BrowserWindow({ width: 1280, height: 780, minWidth: 900, minHeight: 560, backgroundColor: '#262626', title: 'UPM - Unity Package Manager',
    frame: false, show: false, webPreferences: { preload: path.join(DIR, 'preload.js'), contextIsolation: true, nodeIntegration: false } });
  win.once('ready-to-show', () => win.show());
  // 子ウィンドウ: 枠なし・本体の手前に表示（本体の外へも移動可）。features の modal=1 でモーダル、parent=名前 で親を指定
  win.webContents.setWindowOpenHandler(({ frameName, features }) => {
    if (!frameName.startsWith('upm_')) return { action: 'deny' };
    const f = Object.fromEntries(features.split(',').map(x => x.split('=').map(y => y.trim())));
    const par = (f.parent && kids.get(f.parent)) || win, n = k => (Number.isFinite(+f[k]) ? Math.round(+f[k]) : undefined);
    return { action: 'allow', overrideBrowserWindowOptions: {
      width: n('width') || 560, height: n('height') || 300, x: n('left'), y: n('top'), frame: false, parent: par, modal: f.modal === '1',
      resizable: f.resizable === '1', minimizable: false, maximizable: false, fullscreenable: false, skipTaskbar: true,
      backgroundColor: '#262626', title: 'UPM', show: true, webPreferences: { contextIsolation: true, nodeIntegration: false } } };
  });
  win.webContents.on('did-create-window', (c, { frameName }) => {
    kids.set(frameName, c); c.removeMenu();
    c.on('closed', () => { if (kids.get(frameName) === c) kids.delete(frameName); });
  });
  win.loadFile(path.join(DIR, 'public', 'index.html'));
});
app.on('window-all-closed', () => app.quit());
