# encoding: utf-8
# UPM - UnityPackage Manager : SQLite / スキャン担当 (Ruby)
require 'sqlite3'; require 'json'; require 'zlib'; require 'rubygems/package'; require 'digest'; require 'fileutils'; require 'open3'
Encoding.default_external = Encoding::UTF_8; Encoding.default_internal = Encoding::UTF_8
DIR = __dir__; DATA = ENV['UPM_DATA'].to_s.empty? ? File.join(DIR, 'data') : ENV['UPM_DATA']; CFG = File.join(DATA, 'config.json')
Dir.mkdir(DATA) unless Dir.exist?(DATA)

def cfg = File.exist?(CFG) ? JSON.parse(File.read(CFG, encoding: 'UTF-8')) : { 'libraries' => [] }
def save_cfg(c) = File.write(CFG, JSON.pretty_generate(c))
def out(x) = $stdout.write(JSON.generate(x))
# 進捗を stderr に1行で出す。main.js が拾って画面の Executing ウィンドウへ送る（0.08 秒ごとに間引き）
#   t=処理名 n/m=件数 f=対象ファイル v=動作（「移動」→「〜を移動中」） p=ファイル内の割合(0〜1)
$pt = -1.0
#   s=手順（画面の Executing の手順一覧: unzip / scan / register / analyze / plan / move / search）。省略時は処理名から決める
STEP = { 'スキャン' => 'scan', '付属ファイルの確認' => 'scan', 'ZIP の検索' => 'search', 'パッケージ情報登録' => 'register', 'ファイルの追加' => 'register',
         'アセット名の読み取り' => 'analyze', '整理の計画' => 'plan', '移動・整理' => 'move', '移動' => 'move', 'ファイル構造の解析' => 'classify', 'Web検索' => 'classify', '解凍' => 'unzip', '解凍（ZIP 内の ZIP）' => 'unzip' }.freeze
def prog(t, n = nil, m = nil, f = nil, v = nil, p: nil, force: false, s: nil)
  now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  return unless force || now - $pt >= 0.08
  $pt = now; $stderr.write("\u0001UPM:#{JSON.generate({ t: t, s: s || STEP[t], n: n, m: m, f: f, v: v, p: p }.compact)}\n")
rescue StandardError
  nil
end

FORMAT = 3 # データの形式（DB の user_version / index.json / organize-*.json）。0.3.0 のセット構造
SET_COLS = { 'setdir' => "TEXT DEFAULT ''", 'zip' => "TEXT DEFAULT ''" }.freeze
# 指定ファイル用DB(files) + 登録したフォルダー/ドライブごとの DB(<root>/.upm.db)
def libs
  l = [{ 'key' => 'files', 'name' => '指定ファイル', 'path' => nil, 'db' => File.join(DATA, 'files.db') }]
  cfg['libraries'].each do |p|
    n = File.basename(p); n = p if n.empty? || n == '/'
    l << { 'key' => Digest::SHA1.hexdigest(p)[0, 8], 'name' => n, 'path' => p, 'db' => File.join(p, '.upm.db') }
  end
  l
end

def open_db(l)
  return nil if l['path'] && !Dir.exist?(l['path'])
  db = SQLite3::Database.new(l['db']); db.results_as_hash = true
  db.busy_timeout = 10_000 # 他のプロセス（スキャン中など）がロックしていても待つ。テーブル作成より前に設定
  db.execute_batch <<~SQL
    CREATE TABLE IF NOT EXISTS packages(id INTEGER PRIMARY KEY, path TEXT UNIQUE, name TEXT,
      size INTEGER, mtime INTEGER, tags TEXT DEFAULT '', memo TEXT DEFAULT '', missing INTEGER DEFAULT 0);
    CREATE TABLE IF NOT EXISTS files(id INTEGER PRIMARY KEY, path TEXT UNIQUE, name TEXT, asset TEXT, kind TEXT,
      size INTEGER, mtime INTEGER, pkg TEXT DEFAULT '', missing INTEGER DEFAULT 0);
  SQL
  db.busy_timeout = 10_000
  # 列を後から追加（既存DBの移行）。ctime=作成日時 / asset=Unitypackageから読み取ったアセット名 / aroot=そのフォルダー
  # version=バージョン / meta=解析済みの "size:mtime"
  have = db.execute('PRAGMA table_info(packages)').map { _1['name'] }
  # hidden=1: 画面の「リストから削除」で一覧から隠したもの
  { 'ctime' => 'INTEGER DEFAULT 0', 'asset' => "TEXT DEFAULT ''", 'aroot' => "TEXT DEFAULT ''", 'version' => "TEXT DEFAULT ''", 'meta' => "TEXT DEFAULT ''", 'hidden' => 'INTEGER DEFAULT 0', **CLS_COLS, **SET_COLS }
    .each { |c, t| db.execute("ALTER TABLE packages ADD COLUMN #{c} #{t}") unless have.include?(c) }
  db.execute("ALTER TABLE files ADD COLUMN setdir TEXT DEFAULT ''") unless db.execute('PRAGMA table_info(files)').any? { _1['name'] == 'setdir' }
  db.execute('PRAGMA user_version=3') if db.get_first_value('PRAGMA user_version').to_i < 3 # DB の形式（3 = 0.3.0 のセット構造）
  db
rescue SQLite3::Exception
  nil
end

# info = [サイズ, 更新, 作成]（walk で取得済みなら渡す。無ければ File.stat）
def upsert(db, f, info = nil)
  info ||= File.stat(f).then { |st| [st.size, st.mtime.to_i, (st.birthtime rescue st.ctime).to_i] }; n = File.basename(f, '.*')
  # version: ファイル名から読み取れたときは毎回更新（判定ルールを変えたとき、既存の登録も再スキャンで直るように）。読み取れなければ解析結果を残す
  db.execute("INSERT INTO packages(path,name,size,mtime,ctime,version) VALUES(?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET name=excluded.name, size=excluded.size, mtime=excluded.mtime, ctime=excluded.ctime, missing=0, version=CASE WHEN excluded.version != '' THEN excluded.version ELSE packages.version END",
             [f, n, info[0], info[1], info[2], ver_of(n).to_s])
end

# Executing の手順ごとのログに1行出す（間引かない）。c='er' はエラー行
def plog(s, l, c = nil) = ($stderr.write("\u0001UPM:#{JSON.generate({ s: s, l: l, c: c }.compact)}\n") rescue nil)
# 画面の ERROR ウィンドウに出すエラーコード付きの例外
class UpmError < StandardError
  attr_reader :code
  def initialize(code, msg) = (super(msg); @code = code)
end
def fail_out(e, code) = out(ok: false, error: e.message, code: e.respond_to?(:code) ? e.code : code)

# ---------- バージョン / アセット名 ----------
# 特殊なバージョン表記（「数字.数字」ではないもの）。$1=名前 / $2=バージョン。末尾の " (1)" などのコピー番号は無視
#   MochiFitter: MochiFitter67r / MochiFitter_70r → MochiFitter / 67r（数字 + r がバージョン）
SPECIAL_VER = [/\A(MochiFitter)[\s_\-]*(\d+r)(?:\s*\(\d+\))?\z/i].freeze
# 上の特殊表記以外は、ファイル名の最後に現れる「数字.数字(.数字…)」をバージョンとみなす
#   （Package1.12.1 / Pkg_v2.0 / Pkg_v.1.1.0 / Tool-ver1.3 URP）
def ver_split(n) # => [バージョンより前の名前, バージョン] / 無ければ nil
  SPECIAL_VER.each { |re| return [$1, $2] if n.to_s =~ re }
  # 数字の途中から始まらないこと（"v.1.1.0" のように「文字 + .」の後は可）
  m = nil; n.to_s.scan(/(?<!\d)(?<!\d\.)(\d+(?:\.\d+)+)(?!\d)/) { m = Regexp.last_match }
  return nil unless m
  base = n[0...m.begin(0)].sub(/([\s_\-.(\[]|\A)(?:ver|v)\.?\z/i, '\1').sub(/[\s_\-.(\[]+\z/, '').strip
  base.empty? ? nil : [base, m[1]]
end
def ver_of(n) = ver_split(n)&.last
def strip_ver(n) = ver_split(n)&.first || n.to_s
def norm(x) = x.to_s.downcase.gsub(/[^\p{Alnum}]/, '')

# アセット名の候補から外す汎用フォルダー名
GENERIC = %w[assets packages scripts script editor runtime prefabs prefab materials material mat textures texture tex models model meshes mesh
             fbx animations animation anim animator animators controller controllers shaders shader resources plugins scenes scene sounds sound audio
             fonts font icons icon sprites sprite images image ui data docs doc documentation samples sample demo demos examples example].freeze
# .unitypackage（gzip + tar）内の <guid>/pathname を読み、全アセットに共通するフォルダーをアセット名とする
#   Assets/Author/AssetName/... → AssetName。末尾が Scripts/Materials 等の汎用名なら1つ上。Assets 直下しか共通でなければ nil
def read_asset(path, fname = File.basename(path, '.*'), &pr)
  pn, files, sig = read_pkg(path, &pr)
  [*asset_from(pn, files, fname), sig]
end
def asset_from(pn, files, fname)
  dirs = pn.map { |g, p| (files[g] ? File.dirname(p) : p).tr('\\', '/').split('/').reject(&:empty?) }.reject(&:empty?)
  a = dirs.select { _1[0].casecmp?('Assets') }; dirs = a unless a.empty?
  return [nil, nil] if dirs.empty?
  pre = dirs.reduce { |x, y| x.take_while.with_index { |c, i| y[i]&.casecmp?(c) } }
  pre.pop while pre.size > 1 && (GENERIC.include?(pre.last.downcase) || pre.last =~ /\A(ver\.?|v)?\d+([._]\d+)*\z/i)
  # 共通フォルダーが作者フォルダー等で、直下にファイル名と一致するフォルダーがあればそちらをアセットとする
  kids = dirs.select { _1.size > pre.size }.map { _1[pre.size] }.uniq(&:downcase)
  fb = norm(strip_ver(fname))
  if kids.size > 1 && fb.size >= 3 && (k = kids.find { |c| (n = norm(strip_ver(c))).size >= 3 && (n.include?(fb) || (fb.include?(n) && n.size >= fb.size * 0.6)) })
    pre += [k]
  end
  pre.size < 2 ? [nil, nil] : [strip_ver(pre.last), pre.join('/')]
end

# 未解析（または更新された）パッケージを解析して asset / aroot / version を保存。limit 件ずつ
def analyze(l, db, limit, only = nil)
  rows = db.execute("SELECT id,path,name,size,mtime FROM packages WHERE missing=0 AND meta != (size || ':' || mtime)")
  rows = rows.select { |r| only.include?(r['path']) } if only
  n = [rows.size, limit].min
  rows.first(limit).each_with_index do |r, i|
    prog('アセット名の読み取り', i + 1, n, r['path'], '解析', force: true)
    asset, root, sig = (read_asset(r['path'], r['name']) { |p| prog('アセット名の読み取り', i + 1, n, r['path'], '解析', p: p) } rescue [nil, nil, nil])
    v = ver_of(r['name']) || ver_of(asset)
    plog('analyze', "解析：#{r['name']} → アセット名 #{asset || '(読み取れず。ファイル名を使用)'}#{v ? " / バージョン #{v}" : ''}")
    db.execute('UPDATE packages SET asset=?, aroot=?, version=?, meta=? WHERE id=?', [asset.to_s, root.to_s, v.to_s, "#{r['size']}:#{r['mtime']}", r['id']])
    if sig
      db.execute('UPDATE packages SET sig=?, sigm=? WHERE id=?', [JSON.generate(sig), sig_key(r), r['id']])
      save_class(db, clean(db.get_first_row('SELECT * FROM packages WHERE id=?', [r['id']])))
    end
  end
  [rows.size - [rows.size, limit].min, [rows.size, limit].min]
end

# ---------- 全ライブラリの一覧（表示名・DLC・整理用フォルダー名を付与） ----------
DLC_RE = /dlc|追加|アドオン|add[-_ ]?on|expansion/i
def safe(n) = n.to_s.gsub(/[<>:"\/\\|?*\x00-\x1f]/, '_').strip.sub(/[. ]+\z/, '').then { _1.empty? ? '_' : _1 }
def all_rows
  rows = libs.flat_map do |l|
    db = open_db(l) or next []
    db.execute('SELECT * FROM packages').map { clean(_1).merge('lib' => l['key'], 'libname' => l['name']) }
  end
  rows.each { |r| r['fname'] = r['name']; r['name'] = r['asset'].to_s.empty? ? r['fname'] : r['asset'] }
  # DLC 判定: ファイル名かアセットフォルダーに DLC・追加 等を含み、
  #   本体のアセットフォルダーと同じかその下に入るもの / または DLC 部分より前のファイル名が本体のファイル名と一致するもの
  live = rows.select { _1['missing'].to_i.zero? && _1['fname'] !~ DLC_RE && _1['aroot'].to_s !~ DLC_RE }
  rows.each do |r|
    next unless r['fname'] =~ DLC_RE || r['aroot'].to_s =~ DLC_RE
    ra = r['aroot'].to_s.downcase; pre = norm(r['fname'].split(DLC_RE)[0])
    pa = live.select do |b|
      ba = b['aroot'].to_s.downcase
      !b.equal?(r) && ((!ra.empty? && !ba.empty? && (ra == ba || ra.start_with?(ba + '/'))) || (pre.size >= 3 && norm(b['fname']).start_with?(pre)))
    end.max_by { [_1['aroot'].to_s.size, _1['mtime'].to_i] }
    (r['parent'] = pa; r['dlc_of'] = "#{pa['lib']}:#{pa['id']}"; r['parent_name'] = pa['name']) if pa
  end
  rows.each do |r| # 整理先フォルダー名: DLC は本体のアセット名にまとめる。バージョンは含めない（MochiFitter67r / 70r → MochiFitter）
    t = r; 5.times { t = t['parent'] || break }
    r['folder'] = safe(strip_ver(t['name']))
  end
  rows.each { |r| r.delete('parent'); r['set'] = r['setdir'].to_s.split('/').last.to_s; r['zip'] = zip_of(r) }
end

require_relative 'classify'

# root 以下の拡張子 ext のファイルの絶対パス（ドットで始まるもの・ごみ箱は対象外。大文字小文字は区別しない）
def find_ext(root, ext, on_dir: nil) = walk(root, on_dir: on_dir, &SCAN_SKIP).filter_map { |r, dir| File.join(root, r) if !dir && !r.split('/').last.start_with?('.') && r.downcase.end_with?(ext) }

# ZIP の一括解凍・ZIP 内 ZIP の展開で対象にする .zip を集める → [対象, 対象外にした数]
#   以前は展開済みのアプリの部品まで解凍・移動していた（例: VRCPet/_internal/base_library.zip。Python 製アプリの本体の一部で、
#   動かすとアプリが壊れる。使用中なら Permission denied で IMPORT_FAILED）。次の場所の .zip は対象にしない
#   - .exe があるフォルダー以下（アプリ）。ただし探し始めたフォルダーの直下（ダウンロードフォルダーなど）は除く
#   - Unity プロジェクト（ProjectSettings があるフォルダー）以下
#   - ZIP_SKIP のフォルダー（整理先・アプリの部品・開発用）
#   - 一括解凍では、解凍済みの ZIP の展開フォルダー（中の ZIP は解凍時に「ZIP 内の ZIP」として展開済み）
ZIP_SKIP = %w[_zip unitypackage assetsfile _internal node_modules site-packages __pycache__].freeze
def zip_targets(root, inner: false, on_dir: nil)
  done = inner ? [] : (cfg['unzipped'] || []).map { File.basename(_1.split('|').first.to_s, '.*').downcase }
  ent = walk(root, on_dir: on_dir) { |r, n| SCAN_SKIP.(r, n) || ZIP_SKIP.include?(n.downcase) || done.include?(n.downcase) }
  app = ent.filter_map { |r, dir| File.dirname(r) if !dir && r.downcase.end_with?('.exe') }
  app += ent.filter_map { |r, dir| File.dirname(r) if dir && File.basename(r).casecmp?('ProjectSettings') }
  app = app.uniq - ['.']
  zs = ent.filter_map { |r, dir| r if !dir && r.downcase.end_with?('.zip') && !File.basename(r).start_with?('.') }
  ok = zs.reject { |r| d = File.dirname(r); app.any? { |a| d == a || d.start_with?(a + '/') } }
  [ok.map { File.join(root, _1) }, zs.size - ok.size]
end

# ドライブの [空き, 全体] バイト（取れなければ nil）。ネットワークドライブも可
def disk_space(path)
  require 'fiddle'
  f = Fiddle::Function.new(Fiddle.dlopen('kernel32')['GetDiskFreeSpaceExW'], [Fiddle::TYPE_VOIDP] * 4, Fiddle::TYPE_INT)
  a = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE); t = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE)
  return [nil, nil] if f.call((path.tr('/', 92.chr) + "\0").encode('UTF-16LE'), a, t, nil).zero?
  [a[0, 8].unpack1('Q<'), t[0, 8].unpack1('Q<')]
rescue StandardError, LoadError
  [nil, nil]
end

# ---------- 自動整理 ----------
KINDS = { 'Document' => %w[txt pdf md html htm doc docx rtf url xlsx csv json], 'Image' => %w[png jpg jpeg gif bmp psd tga tif tiff webp clip svg exr hdr ico],
          'Model' => %w[fbx blend blend1 obj dae 3ds max ma mb vrm glb gltf stl], 'Audio' => %w[wav mp3 ogg flac m4a aac],
          'Video' => %w[mp4 mov avi webm mkv], 'Archive' => %w[zip 7z rar gz tar lzh] }.freeze
def kind_of(f) = KINDS.find { |_, e| e.include?(File.extname(f).delete('.').downcase) }&.first || 'Other'
def under?(p, d) = (x = p.downcase.chomp('/')) != (y = d.downcase.chomp('/')) && x.start_with?(y + '/')

# ---------- 高速なファイル列挙 ----------
# Ruby の Dir.glob は Windows でファイルごとに問い合わせるため、ネットワークドライブでは非常に遅い（P:/ 1,244 件で約10秒、初回は約150秒）
# FindFirstFileExW（フォルダー単位で名前・サイズ・日時をまとめて取得）を WALK_THREADS 本のスレッドで、フォルダーを分担して並列に呼ぶ
# （Fiddle の呼び出し中は GVL が外れるため、Ruby のスレッドでも並列に動く）。P:/ で約0.26秒。使えない環境では Dir.glob に戻す
WALK_THREADS = 5
module FastWalk
  BS = 92.chr; INVALID = -1; DIR = 0x10; REPARSE = 0x400; EPOCH = 116_444_736_000_000_000
  def self.fn
    @fn ||= begin
      require 'fiddle'; k = Fiddle.dlopen('kernel32'); v = Fiddle::TYPE_VOIDP; i = Fiddle::TYPE_INT; h = Fiddle::TYPE_INTPTR_T
      { first: Fiddle::Function.new(k['FindFirstFileExW'], [v, i, v, i, v, i], h), next: Fiddle::Function.new(k['FindNextFileW'], [h, v], i),
        close: Fiddle::Function.new(k['FindClose'], [h], i) }
    end
  end
  def self.ft(lo, hi) = (((hi << 32) | lo) - EPOCH) / 10_000_000 # FILETIME → UNIX 秒
  # 1フォルダー分: [[名前, ディレクトリ?, サイズ, 更新, 作成, 属性], ...]
  def self.list(dir)
    buf = Fiddle::Pointer.malloc(592, Fiddle::RUBY_FREE) # WIN32_FIND_DATAW
    pat = (dir.tr('/', BS).chomp(BS) + BS + '*' + "\0").encode('UTF-16LE')
    h = fn[:first].call(pat, 1, buf, 0, nil, 2) # FindExInfoBasic / FIND_FIRST_EX_LARGE_FETCH
    return [] if h == INVALID # 読めないフォルダーは飛ばす（Dir.glob と同じ）
    out = []
    begin
      loop do
        a, clo, chi, _, _, wlo, whi, sh, sl = buf[0, 36].unpack('V9')
        raw = buf[44, 520]; n = raw.force_encoding('UTF-16LE')[0, raw.unpack('v*').index(0) || 260].encode('UTF-8')
        out << [n, a & DIR != 0, (sh << 32) | sl, ft(wlo, whi), ft(clo, chi), a] unless n == '.' || n == '..'
        break if fn[:next].call(h, buf).zero?
      end
    ensure
      fn[:close].call(h)
    end
    out
  end
  # root 以下を並列に走査。skip.(相対パス, 名前) が真のフォルダーには潜らない（フォルダー自体は返す）。on_dir に走査中のフォルダーを渡す
  def self.walk(root, threads, skip, on_dir)
    fn; q = Queue.new; q << ''; res = Queue.new; busy = 0; m = Mutex.new; cv = ConditionVariable.new
    ths = threads.times.map do
      t = Thread.new do
        loop do
          rel = m.synchronize { cv.wait(m) while q.empty? && busy.positive?; next nil if q.empty?; busy += 1; q.pop }
          break unless rel
          begin
            d = rel.empty? ? root : File.join(root, rel); on_dir&.call(d)
            list(d).each do |n, dir, s, mt, ct, a|
              r = rel.empty? ? n : "#{rel}/#{n}"; res << [r, dir, s, mt, ct]
              q << r if dir && a & REPARSE == 0 && !skip&.call(r, n) # ジャンクション等は辿らない
            end
          ensure
            m.synchronize { busy -= 1; cv.broadcast }
          end
        end
      end
      t.report_on_exception = false; t
    end
    ths.each(&:join); Array.new(res.size) { res.pop }
  end
end
# root 以下の全エントリ [[相対パス, ディレクトリ?, サイズ, 更新, 作成], ...]
# 並列に集めると順番がばらばらになるため、Dir.glob と同じ順（フォルダーごとに名前順）に並べ直す
#   （整理で同名のファイルがぶつかったとき、どちらが "(2)" になるかを従来と同じにするため）
def walk(root, on_dir: nil, &skip)
  return [] unless Dir.exist?(root)
  FastWalk.walk(root, WALK_THREADS, skip, on_dir).sort_by { _1[0].split('/') }
rescue StandardError, LoadError # Windows 以外・Fiddle が無い・名前の変換失敗など → 従来の Dir.glob
  Dir.glob('**/*', File::FNM_DOTMATCH, base: root).filter_map do |r|
    ps = r.split('/'); next if ps.last == '.' || ps.last == '..' || (1...ps.size).any? { |k| skip&.call(ps[0, k].join('/'), ps[k - 1]) }
    st = File.stat(File.join(root, r)) rescue next
    [r, st.directory?, st.size, st.mtime.to_i, (st.birthtime rescue st.ctime).to_i]
  end
end

# 付属ファイルを集めるフォルダー: .unitypackage の親から、他のアセットの .unitypackage を含まない範囲で上へたどる（ライブラリ直下は対象外）
def att_dir(p, root, others)
  rd = root.downcase.chomp('/'); d = File.dirname(p)
  return nil if d.downcase.chomp('/') == rd
  loop do
    par = File.dirname(d); break if par == d || par.downcase.chomp('/') == rd
    break if others.any? { |o| under?(o, par) && !under?(o, d) }
    d = par
  end
  d
end

# ファイルを移動して、実際の移動先を返す
#   ネットワークドライブでは、サーバー側で移動が済んでいるのにエラーが返ることがある（P:/ の整理中に多発）。
#   エラーでも「元が無く、移動先がある」なら成功とみなす。一時的な失敗は少し待って最大 3 回試す。別ドライブ間はコピー + 削除
def move_file(from, to)
  FileUtils.mkdir_p(File.dirname(to)); to = uniq_path(to)
  3.times do |k|
    begin
      File.rename(from, to); return to
    rescue Errno::EXDEV
      FileUtils.mv(from, to); return to
    rescue SystemCallError
      return to if !File.exist?(from) && File.exist?(to)
      raise if k == 2
      sleep 0.4 * (k + 1)
    end
  end
end

# ---------- セット（0.3.0〜）: パッケージと付属ファイルを同じフォルダーに置く ----------
#   <ライブラリ>/<ZIP名>/…   ZIP の中身をそのまま（フォルダー名は ZIP と同じ）
#   <ライブラリ>/<パッケージ名>/…   ZIP ではない単体のパッケージ
#   packages.setdir / files.setdir = セットのフォルダー（ライブラリからの相対パス。'' はセットなし）、packages.zip = 元の ZIP 名
#   0.2 までの Unitypackage/<名>/ と AssetsFile/<名>/<種別>/ は「旧構造」として読み、「整理を実行」で新しい構造へ移す
LEGACY = %w[unitypackage assetsfile].freeze
def legacy?(rel) = LEGACY.include?(rel.split('/')[0].to_s.downcase)
def rel_of(p, root) = (b = root.chomp('/') + '/').then { p.downcase.start_with?(b.downcase) ? p[b.size..] : nil }
def zip_of(r) = r['zip'].to_s.empty? ? r['memo'].to_s[/ZIP:\s*([^\n]+?)\s*(?:\n|\z)/, 1].to_s : r['zip']
def stem(n) = n.to_s.sub(/\.(zip|unitypackage)\z/i, '')
# 分かっている ZIP の名前（拡張子なし）。キー=記号を除いた小文字
def zip_stems(root, rows = [])
  z = (cfg['unzipped'] || []).map { _1.split('|').first } + rows.map { zip_of(_1) }
  d = File.join(root, '_zip'); z += Dir.children(d).grep(/\.zip\z/i) if Dir.exist?(d)
  z.reject { _1.to_s.empty? }.to_h { [norm(stem(_1)), stem(_1)] }
end
# パッケージのセットのフォルダー（相対パス）。決め方: 登録済みの値 → ZIP と同じ名前の親フォルダー → 他のパッケージを含まない範囲で最も上の親
def set_of(r, root, paths, zs)
  rel = rel_of(r['path'], root) or return ''
  ps = rel.split('/'); return '' if ps.size < 2
  return "Unitypackage/#{ps[1]}" if legacy?(rel) && ps.size > 2
  old = r['setdir'].to_s
  return old if !old.empty? && !legacy?(old) && rel.downcase.start_with?(old.downcase + '/')
  i = (0...ps.size - 1).find { |k| !%w[_zip].include?(ps[k].downcase) && zs.key?(norm(ps[k])) }
  return ps[0..i].join('/') if i
  d = att_dir(r['path'], root, paths)
  d && rel_of(d, root).to_s
end
# パッケージの setdir / zip と、付属ファイル（files）を実際の配置に合わせる。all = [[ルートからの相対パス, フォルダー?, サイズ, 更新], …]
#   full=true: ライブラリ全体の一覧（見つからないものを missing にする）
def sync_sets(l, db, all, full: true)
  root = l['path']; rows = db.execute('SELECT * FROM packages WHERE missing=0').map { clean(_1) }
  paths = rows.map { _1['path'] }; zs = zip_stems(root, rows); sets = Hash.new { |h, k| h[k] = [] }
  rows.each do |r|
    sd = set_of(r, root, paths, zs).to_s; z = zip_of(r); z = zs[norm(sd.split('/').last)].to_s.then { _1.empty? ? '' : "#{_1}.zip" } if z.empty? && !sd.empty? && !legacy?(sd)
    db.execute('UPDATE packages SET setdir=?, zip=? WHERE id=?', [sd, z, r['id']]) if r['setdir'] != sd || r['zip'].to_s != z
    sets[sd.downcase] << [sd, r['path']] unless sd.empty?
  end
  fs = all.filter_map do |rel, dir, sz, mt|
    ps = rel.split('/')
    next if dir || ps.size < 2 || ps.any? { _1.start_with?('.') } || ps[0].casecmp?('_zip') || rel.downcase.end_with?('.unitypackage')
    if ps[0].casecmp?('AssetsFile') then (sd = "Unitypackage/#{ps[1]}") if ps.size > 2
    else k = (1...ps.size).map { ps[0, _1].join('/') }.reverse.find { sets.key?(_1.downcase) }; sd = k && sets[k.downcase][0][0] end
    sd && [File.join(root, rel), sd, sz, mt]
  end
  here = fs.to_h { [_1[0], true] }; old = db.execute('SELECT id, path, name, size FROM files'); known = old.to_h { [_1['path'], true] }
  lost = old.reject { here[_1['path']] }.group_by { [_1['name'].to_s.downcase, _1['size']] }; mv = 0
  db.execute('UPDATE files SET missing=1') if full
  fs.each_with_index do |(fp, sd, sz, mt), i|
    prog('付属ファイルの確認', i + 1, fs.size, fp, '確認'); g = sets[sd.downcase]; pkg = g.size == 1 ? g[0][1] : ''
    a = [sd.split('/').last, kind_of(fp), sd, sz, mt]
    if full && !known[fp] && (o = lost[[File.basename(fp).downcase, sz]]&.shift)
      db.execute('UPDATE files SET path=?, asset=?, kind=?, setdir=?, size=?, mtime=?, pkg=?, missing=0 WHERE id=?', [fp, *a, pkg, o['id']]); mv += 1; next
    end
    db.execute('INSERT INTO files(path,name,asset,kind,setdir,size,mtime,pkg) VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET asset=excluded.asset, kind=excluded.kind, setdir=excluded.setdir, size=excluded.size, mtime=excluded.mtime, pkg=CASE WHEN excluded.pkg != \'\' THEN excluded.pkg ELSE files.pkg END, missing=0',
               [fp, File.basename(fp), *a, pkg])
  end
  plog('register', "付属ファイルの移動を検知：#{mv} 件（登録を新しい場所に更新）") if mv.positive?
end

# 過去の整理の記録（data/organize-*.json）: 移動後のパス → 移動前のパス
def move_log
  @move_log ||= Dir[File.join(DATA.tr('\\', '/'), 'organize-*.json')].sort.flat_map { |f| (JSON.parse(File.read(f, encoding: 'UTF-8'))['moves'] rescue []) || [] }.to_h { [_1['to'].downcase, _1['from']] }
end
def origin(p) = 10.times { p = move_log[p.downcase] || (break p) }.then { _1.is_a?(Integer) ? p : _1 }

# 整理の計画（dry）または実行
#   1) 旧構造（Unitypackage / AssetsFile）→ 記録をたどって元の配置へ。記録が無ければ <ZIP名>/ か <パッケージ名>/
#   2) ライブラリ直下の .unitypackage → <パッケージ名>/、直下の .zip → _zip/
#   セットのフォルダーにあるもの・その他のファイルは動かさない
def organize(l, db, root, rows, dry)
  live = rows.select { _1['missing'].to_i.zero? && under?(_1['path'], root) && File.file?(_1['path']) }
  zs = zip_stems(root, live); plan = []; home = {}; grp = Hash.new { |h, k| h[k] = [] }
  # 記録から分かる元の相対パス（旧構造のままなら nil）
  orig = lambda do |p|
    o = rel_of(origin(p), root) or next nil
    o = o.split('/', 2)[1] if o.downcase.start_with?('_zip/') && o.count('/') > 1
    legacy?(o) ? nil : o
  end
  live.each do |r|
    rel = rel_of(r['path'], root); base = File.basename(rel)
    unless legacy?(rel)
      next if rel.include?('/')
      to = "#{stem(base)}/#{base}"
      plan << { 'type' => 'pkg', 'lib' => l['key'], 'id' => r['id'], 'from' => r['path'], 'to' => File.join(root, to), 'set' => stem(base) }
      next
    end
    z = stem(zip_of(r)); o = orig.(r['path'])
    b0 = o ? File.basename(o) : base; z = zs[norm(stem(b0.sub(/ \(\d+\)(?=\.unitypackage\z)/i, '')))].to_s if z.empty? && (o.nil? || !o.include?('/'))
    to = if !z.empty? then o && o.include?('/') && o.split('/')[0].casecmp?(z) ? o : "#{safe(z)}/#{b0}"
         elsif o && o.include?('/') then o
         else "#{stem(b0)}/#{b0}" end
    top = to.split('/')[0]; home[r['path'].downcase] = top; grp[rel.split('/')[1].downcase] << top
    plan << { 'type' => 'pkg', 'lib' => l['key'], 'id' => r['id'], 'from' => r['path'], 'to' => File.join(root, to), 'set' => top }
  end
  reg = db.execute('SELECT path, pkg FROM files').to_h { [_1['path'].downcase, _1['pkg'].to_s] }
  walk(root, &SCAN_SKIP).each do |rel, dir|
    ps = rel.split('/'); fp = File.join(root, rel)
    next if dir || ps.last.start_with?('.')
    if ps.size == 1
      plan << { 'type' => 'zip', 'lib' => l['key'], 'from' => fp, 'to' => File.join(root, '_zip', rel), 'set' => '_zip' } if rel =~ /\.zip\z/i
      next
    end
    next unless ps[0].casecmp?('AssetsFile') || (ps[0].casecmp?('Unitypackage') && rel !~ /\.unitypackage\z/i)
    o = orig.(fp); hs = grp[ps[1].to_s.downcase].uniq; hs = hs.first(1) if hs.map { _1.sub(/ \(\d+\)\z/, '') }.uniq.size == 1 # 「(2)」違いは同じもの
    to = if o && (o.include?('/') || ps[1].casecmp?('_Unsorted')) then o # 元の場所へ（直下にあったものは直下へ）
         else "#{home[reg[fp.downcase].to_s.downcase] || (hs.size == 1 ? hs[0] : ps.size > 2 ? ps[1] : '_Unsorted')}/#{ps.last}" end
    # パッケージ側が ZIP 名のフォルダーに変わったときは、付属ファイルも同じフォルダーへ
    plan << { 'type' => 'file', 'lib' => l['key'], 'from' => fp, 'to' => File.join(root, to), 'set' => to.include?('/') ? to.split('/')[0] : '' }
  end
  # 元のフォルダー名 → ZIP 名に変わったもの（例: 単体の展開フォルダー）。同じ元フォルダーの付属ファイルをまとめて合わせる
  ren = plan.select { _1['type'] == 'pkg' }.filter_map { |m| o = orig.(m['from']); o && o.include?('/') && !o.split('/')[0].casecmp?(m['set']) ? [o.split('/')[0].downcase, m['set']] : nil }.group_by(&:first).transform_values { |v| v.map(&:last).uniq }
  plan.each { |m| n = m['type'] == 'file' && ren[m['set'].downcase]; next unless n && n.size == 1; t = rel_of(m['to'], root).split('/', 2)[1]; m['set'] = n[0]; m['to'] = File.join(root, n[0], t) }
  plog('plan', "整理の計画：#{plan.size} 件（.unitypackage #{plan.count { _1['type'] == 'pkg' }} 件 / セット #{plan.map { _1['set'] }.uniq.size} 個）")
  return plan if dry
  done = []; errs = []; plog('move', "整理を開始します：#{plan.size} 件")
  plan.each_with_index do |m, i|
    prog('移動・整理', i + 1, plan.size, m['from'], '移動', force: i.zero? || i + 1 == plan.size)
    to = move_file(m['from'], m['to'])
    if m['type'] == 'pkg'
      db.execute('UPDATE packages SET path=?, name=?, setdir=? WHERE id=?', [to, File.basename(to, '.*'), m['set'], m['id']]); db.execute('UPDATE files SET pkg=? WHERE pkg=?', [to, m['from']])
    elsif m['type'] == 'file'
      db.execute('DELETE FROM files WHERE path=?', [to]); db.execute('UPDATE files SET path=?, name=?, setdir=?, missing=0 WHERE path=?', [to, File.basename(to), m['set'], m['from']])
    end
    done << m.merge('to' => to); plog('move', "移動：#{File.basename(m['from'])} → #{rel_of(to, root)}")
  rescue => e
    errs << "#{File.basename(m['from'])}: #{e.message}"; plog('move', "失敗：#{File.basename(m['from'])}　#{e.message}", 'er')
  end
  # 空になったフォルダーを消す（旧構造の Unitypackage / AssetsFile だけ）
  %w[Unitypackage AssetsFile].map { File.join(root, _1) }.select { Dir.exist?(_1) }.each do |d|
    [*walk(d).select { _2 }.map { File.join(d, _1[0]) }.sort_by { -_1.size }, d].each { |x| (Dir.rmdir(x) if Dir.empty?(x)) rescue nil }
  end
  sync_sets(l, db, walk(root, &SCAN_SKIP))
  plog('move', "整理完了：#{done.size} 件#{errs.empty? ? '' : " / 失敗 #{errs.size} 件"}")
  { 'done' => done, 'errors' => errs }
end

# スキャンで潜らないフォルダー（Dir.glob('**/*.unitypackage') と同じく、ドットで始まるものも対象外）
SCAN_SKIP = ->(_r, n) { n.start_with?('.') || ['$recycle.bin', 'system volume information'].include?(n.downcase) }
$moved = [] # スキャンで検知した移動（main.js が Unity用リストのパスを書き換える）

def scan(l)
  db = open_db(l) or return
  if l['path'] # ファイルの列挙はトランザクションの外で（DB をロックする時間を短くする）
    plog('scan', "ファイルスキャン開始：#{l['path']}")
    prog('スキャン', nil, nil, l['path'], '検索', force: true)
    all = walk(l['path'], on_dir: ->(d) { prog('スキャン', nil, nil, d, '検索') }, &SCAN_SKIP)
  end
  db.transaction do
    db.execute('UPDATE packages SET missing=1')
    if l['path']
      ex = (cfg['excluded'] || []).map(&:downcase) # 登録解除したファイルは再スキャンで登録し直さない
      ps = all.select { |r, dir| !dir && !r.split('/').last.start_with?('.') && r.downcase.end_with?('.unitypackage') }
      af = all.count { |r, dir| !dir && r.include?('/') && !r.downcase.start_with?('_zip/') } - ps.size
      ps.each { |r, *| plog('scan', "発見：パッケージファイル #{File.basename(r)}") }
      plog('scan', 'ファイル捜索終了')
      plog('scan', "全 #{all.count { !_2 }} 件のファイルから パッケージファイル #{ps.size} 件 / その他のファイル #{af} 件を発見しました。")
      plog('scan', '操作を終了します。')
      plog('register', '解析データを登録します'); plog('register', "登録データベース名：#{l['db']}")
      # 移動の追跡: 登録済みの場所に無くなったパッケージと「ファイル名・サイズ」が同じものが新しい場所で見つかったら、
      # 新しく登録せずに既存の登録のパスを書き換える（タグ・メモ・解析結果・お気に入り等を引き継ぐ）
      here = ps.to_h { [File.join(l['path'], _1[0]), true] }
      rows = db.execute('SELECT id, path, size FROM packages'); known = rows.to_h { [_1['path'], true] }
      lost = rows.reject { here[_1['path']] }.group_by { [File.basename(_1['path']).downcase, _1['size']] }
      rel = ->(p) { p.delete_prefix(l['path'].chomp('/') + '/') }; nn = 0; nm = 0
      ps.each_with_index do |(r, _, *info), i|
        fp = File.join(l['path'], r); prog('パッケージ情報登録', i + 1, ps.size, fp, '登録')
        next if ex.include?(fp.downcase)
        if !known[fp] && (o = lost[[File.basename(fp).downcase, info[0]]]&.shift)
          db.execute('UPDATE packages SET path=? WHERE id=?', [fp, o['id']]); db.execute('UPDATE files SET pkg=? WHERE pkg=?', [fp, o['path']])
          known[fp] = true; nm += 1; $moved << { 'from' => o['path'], 'to' => fp }; plog('register', "移動を検知：#{rel.(o['path'])} → #{rel.(fp)}")
        end
        (note_version(db, fp); plog('register', "新規登録：#{File.basename(fp)}"); nn += 1) unless known[fp]
        upsert(db, fp, info)
      end
      sync_sets(l, db, all)
      plog('register', "登録完了：パッケージ #{ps.size} 件（新規 #{nn} 件#{nm.zero? ? '' : " / 移動を検知 #{nm} 件"}）")
    else
      rs = db.execute('SELECT path FROM packages')
      plog('scan', "個別に追加したファイルを確認します：#{rs.size} 件")
      rs.each_with_index { |r, i| prog('スキャン', i + 1, rs.size, r['path'], '確認'); upsert(db, r['path']) if File.exist?(r['path']) }
    end
  end
end
def find(k) = libs.find { |l| l['key'] == k }
def clean(r) = r.to_h.select { |k, _| k.is_a?(String) }

# パスを含む登録ライブラリ（最も深いもの）。どれにも含まれなければ「指定ファイル」
def lib_for(path)
  pl = File.expand_path(path).downcase
  libs.select { |l| l['path'] && Dir.exist?(l['path']) && pl.start_with?(File.expand_path(l['path']).downcase.chomp('/') + '/') }
      .max_by { |l| l['path'].size } || find('files')
end

# 同名があれば "name (2).ext" のように空き名を返す
def uniq_path(p)
  return p unless File.exist?(p)
  ext = File.extname(p); base = p.delete_suffix(ext)
  (2..).each { |i| c = "#{base} (#{i})#{ext}"; return c unless File.exist?(c) }
end

# 登録解除の除外リスト（config.json の excluded）から外す。明示的に登録し直したとき用
def unexclude(p)
  c = cfg; ex = c['excluded'] || []
  return unless ex.any? { _1.casecmp?(p) }
  c['excluded'] = ex.reject { _1.casecmp?(p) }; save_cfg(c)
end

# 実ファイルを登録（タグ・メモを引き継ぎ可）
# 同じパッケージの別バージョンが登録済みならログに出す（例: 前バージョン 1.3.4 の登録を検知。1.4 として登録します）
def note_version(db, path)
  n = File.basename(path, '.*'); v = ver_of(n) or return; b = norm(strip_ver(n))
  old = db.execute('SELECT name, version FROM packages WHERE path != ? AND missing = 0', [path])
          .select { _1['version'].to_s != '' && _1['version'] != v && norm(strip_ver(_1['name'])) == b }.map { _1['version'] }.uniq
  plog('register', "前バージョン #{old.join(' / ')} の登録を検知。#{v} として登録します") unless old.empty?
rescue StandardError
  nil
end

def register(path, tags = '', memo = '')
  unexclude(path); db = open_db(lib_for(path))
  new = db.get_first_value('SELECT count(*) FROM packages WHERE path=?', [path]).to_i.zero?
  note_version(db, path) if new; plog('register', "#{new ? '登録' : '更新'}：#{File.basename(path)}"); upsert(db, path)
  db.execute('UPDATE packages SET tags=?, memo=? WHERE path=? AND tags=\'\' AND memo=\'\'', [tags.to_s, memo.to_s, path])
end

# ZIP 展開（Windows 標準の .NET を使用。日本語ファイル名は UTF-8 フラグ無しなら CP932 として解釈）
PS_UNZIP = <<~PS
  $ErrorActionPreference='Stop'; [Console]::OutputEncoding=[Text.Encoding]::UTF8
  try { Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($env:UPM_SRC, $env:UPM_DST, [Text.Encoding]::GetEncoding(932)) }
  catch { [Console]::Error.Write($_.Exception.InnerException.Message + ' ' + $_.Exception.Message); exit 1 }
PS
# ZIP 展開は 7-Zip（7z.exe）に任せる。.NET の ExtractToDirectory より、長いパス（260 文字超）・壊れかけの ZIP・大きい ZIP に強く、進捗（%）も取れる
#   探す順: UPM_7Z（main.js が渡す。インストーラ版は同梱の 7zip\7z.exe）→ インストール済みの 7-Zip → PATH。無ければ従来の PowerShell（.NET）
def seven_zip
  return $seven_zip if defined?($seven_zip)
  pf = [ENV['ProgramFiles'], ENV['ProgramW6432'], ENV['ProgramFiles(x86)']].compact.map { File.join(_1, '7-Zip', '7z.exe') }
  pa = ENV['PATH'].to_s.split(';').map { File.join(_1, '7z.exe') }
  $seven_zip = [ENV['UPM_7Z'], *pf, *pa].compact.find { |f| File.file?(f) }&.tr('\\', '/')
end
SZ_PASS = 'upm-no-password' # パスワード付き ZIP で入力待ちにならないよう、ダミーのパスワードを渡す（違えば Wrong password で失敗する）
def unzip_7z(sz, zip, dir)
  # -mcp=932: UTF-8 フラグの無い ZIP の名前は CP932（日本語 Windows の ZIP）として読む。UTF-8 フラグ付きは UTF-8 のまま
  # -bso0: 通常の出力なし / -bsp1: 進捗を標準出力へ / -bse2: エラーを標準エラーへ / -sccUTF-8: 出力を UTF-8 に
  args = [sz, 'x', zip.tr('/', '\\'), "-o#{dir.tr('/', '\\')}", '-y', '-mcp=932', "-p#{SZ_PASS}", '-bso0', '-bsp1', '-bse2', '-sccUTF-8']
  err = +''; name = File.basename(zip); plog('unzip', "7-Zip で解凍：#{name}")
  st = Open3.popen3(*args) do |i, o, e, t|
    i.close; et = Thread.new { err << e.read.to_s }
    buf = +''
    while (c = o.readpartial(4096) rescue nil)
      buf << c; buf = buf[-200..] if buf.size > 200
      if (pc = buf.scan(/(\d+)%/).last) then prog('解凍', nil, nil, zip, '解凍', p: pc[0].to_i / 100.0) end # 最後に出た「NN%」
    end
    et.join; t.value
  end
  msg = err.force_encoding('UTF-8').scrub.gsub(/\r/, '').lines.map(&:strip).reject(&:empty?).uniq.join(' / ')
  return [] if st.exitstatus.zero?
  if msg =~ /Wrong password|Can not open encrypted archive/i
    raise UpmError.new('ZIP_PASSWORD_PROTECTED', "パスワード付きの ZIP のため解凍できません（#{name}）。7-Zip などで手動で解凍してから、フォルダーを登録してください")
  end
  return ["#{name}: 一部のファイルに警告があります（#{msg[0, 300]}）"] if st.exitstatus == 1 # 警告（展開はできている）
  raise UpmError.new('ZIP_FILE_UNPACK_FAILED', "7-Zip で解凍できませんでした（終了コード #{st.exitstatus}）: #{msg.empty? ? 'ZIP が壊れているか、対応していない形式です' : msg[0, 400]}")
end
# 展開して、警告の一覧を返す（失敗は UpmError）
def unzip_to(zip, dir)
  FileUtils.mkdir_p(dir)
  return unzip_7z(seven_zip, zip, dir) if seven_zip
  plog('unzip', '7-Zip が見つからないため、Windows 標準の機能で解凍します')
  _o, e, st = Open3.capture3({ 'UPM_SRC' => zip.tr('/', '\\'), 'UPM_DST' => dir.tr('/', '\\') },
                             'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', PS_UNZIP)
  raise UpmError.new('ZIP_FILE_UNPACK_FAILED', e.force_encoding('UTF-8').scrub.strip.then { _1.empty? ? 'ZIP の展開に失敗しました' : _1 }) unless st.success?
  []
end

cmd = ARGV[0]; $stdin.set_encoding('UTF-8'); s = $stdin.read.to_s
a = s.empty? ? {} : JSON.parse(s)

case cmd
when 'libs'
  out(items: libs.map { |l| db = open_db(l); { key: l['key'], name: l['name'], path: l['path'], count: db ? db.get_first_value('SELECT count(*) FROM packages') : 0, offline: db.nil? } })
when 'add_lib'
  c = cfg; p = File.expand_path(a['path']); c['libraries'] |= [p]; save_cfg(c)
  scan(find(Digest::SHA1.hexdigest(p)[0, 8])); out(ok: true, moved: $moved)
when 'rm_lib'
  c = cfg; l = find(a['key']); c['libraries'].delete(l['path']) if l && l['path']; save_cfg(c); out(ok: true)
when 'add_file'
  db = open_db(find('files'))
  (a['paths'] || []).each_with_index { |f, i| fp = File.expand_path(f); prog('ファイルの追加', i + 1, a['paths'].size, fp, '登録'); next unless File.file?(fp); register(fp) }
  out(ok: true)
when 'rm_file'
  open_db(find('files')).execute('DELETE FROM packages WHERE id=?', [a['id']]) if a['lib'] == 'files'; out(ok: true)
when 'scan'
  libs.each { |l| scan(l) }; out(ok: true, moved: $moved)
when 'list' # 全件（表示名=アセット名、fname=ファイル名、dlc_of=本体、folder=整理先フォルダー名）。q/lib 指定時は絞り込み
  q = a['q'].to_s.downcase
  out(items: all_rows.select { |r| (a['lib'].to_s.empty? || a['lib'] == r['lib']) && (q.empty? || [r['name'], r['fname'], r['tags'], r['memo']].join(' ').downcase.include?(q)) }
                     .sort_by { [_1['name'].downcase, _1['fname'].downcase] }
                     .map { |r| w = (JSON.parse(r['web'].to_s) rescue {}); r.reject { |k, _| %w[sig sigm webm web].include?(k) }.merge('web' => w.slice('src', 'name', 'url', 'shop')) })
when 'classify' # 中身の特徴を読んで判定（limit 件ずつ。0 なら残り件数だけ）
  out(ok: true, remaining: cls_scan(a['limit'] || 5))
when 'classify_pending' # Web で調べるもの
  out(items: cls_pending(a['force']))
when 'classify_web' # Web の候補を照合して判定
  h = cls_apply(a['ids'], a['cands']); out(ok: true, hit: h && h.slice('name', 'url'))
when 'classify_again' # 今のルールで全件を判定し直す（読み取り・検索はしない。手動のものは変えない）
  n = 0; libs.each { |l| db = open_db(l) or next; db.execute("SELECT * FROM packages WHERE sigm != ''").each { |r| save_class(db, clean(r)); n += 1 } }; out(ok: true, n: n)
when 'set_class' # 手動で種類・対応アバターを設定（auto=1 で自動判定に戻す）
  db = open_db(find(a['lib'])); av = a['avatars'].to_s.split(/[,、，]/).map(&:strip).reject(&:empty?).uniq
  if a['auto']
    db.execute('UPDATE packages SET cman=0 WHERE id=?', [a['id']]); r = clean(db.get_first_row('SELECT * FROM packages WHERE id=?', [a['id']])); save_class(db, r)
  else
    db.execute('UPDATE packages SET category=?, avatars=?, rel=?, cman=1 WHERE id=?', [a['category'].to_s, av.join(', '), a['rel'].to_s, a['id']])
  end
  out(ok: true)
when 'analyze' # Unitypackage 内のアセット名を読み取る（limit 件ずつ。remaining=残り）
  rem = 0; budget = a['limit'] || 10
  libs.each { |l| db = open_db(l) or next; r, n = analyze(l, db, budget); rem += r; budget -= n }
  out(ok: true, remaining: rem)
when 'organize' # dry=true で計画のみ、false で実行（接続中の全ライブラリ）
  rows = all_rows; res = { 'plan' => [], 'done' => [], 'errors' => [] }
  libs.each do |l|
    next unless l['path'] && (db = open_db(l))
    r = organize(l, db, l['path'].tr('\\', '/'), rows.select { _1['lib'] == l['key'] }, a['dry'])
    a['dry'] ? res['plan'].concat(r) : (res['done'].concat(r['done']); res['errors'].concat(r['errors']))
  end
  if !a['dry'] && !(res['done'].empty? && res['errors'].empty?) # 移動記録（エラーも残す）
    File.write(File.join(DATA, "organize-#{Time.now.strftime('%Y%m%d-%H%M%S')}.json"), JSON.pretty_generate({ 'format' => FORMAT, 'moves' => res['done'].map { _1.slice('type', 'set', 'from', 'to') }, 'errors' => res['errors'] }))
  end
  out(ok: true, **res.transform_keys(&:to_sym), moved: res['done'].select { _1['type'] == 'pkg' }.map { _1.slice('from', 'to') })
when 'detail'
  r = open_db(find(a['lib'])).get_first_row('SELECT path, setdir FROM packages WHERE id=?', [a['id']])
  names = []; err = nil
  begin
    Zlib::GzipReader.open(r['path']) do |gz|
      Gem::Package::TarReader.new(gz).each do |e|
        names << e.read.to_s.lines.first.to_s.strip.force_encoding('UTF-8') if e.full_name.end_with?('/pathname')
      end
    end
  rescue => e
    err = e.message
  end
  fl = [] # 付属ファイル（同じセットのフォルダーにあるもの）
  sd = r['setdir'].to_s
  open_db(find(a['lib'])).execute('SELECT path,name,kind,size FROM files WHERE missing=0 AND ((setdir != \'\' AND setdir=? COLLATE NOCASE) OR pkg=?) ORDER BY kind,name', [sd, r['path']]).each { fl << clean(_1) }
  out(assets: names.sort.first(500), total: names.size, error: err, files: fl.uniq { _1['path'] })
when 'purge' # 見つからないファイル(missing=1)を接続中の全ライブラリから一括削除
  n = 0
  libs.each { |l| db = open_db(l) or next; db.execute('DELETE FROM packages WHERE missing=1'); n += db.changes }
  out(ok: true, removed: n)
when 'dests' # 移動先・格納先として登録したフォルダー
  out(items: (cfg['dests'] || []).map { |p| { path: p, name: File.basename(p).then { _1.empty? ? p : _1 }, online: Dir.exist?(p) } })
when 'add_dest'
  c = cfg; c['dests'] = (c['dests'] || []) | [File.expand_path(a['path'])]; save_cfg(c); out(ok: true)
when 'rm_dest'
  c = cfg; (c['dests'] || []).delete(a['path']); save_cfg(c); out(ok: true)
when 'move' # 1件ずつ: 選択パッケージを dest フォルダーへ移動し、タグ・メモを引き継いで登録し直す
  begin
    l = find(a['lib']); db = open_db(l) or raise UpmError.new('LIBRARY_OFFLINE', 'ライブラリが未接続です')
    r = db.get_first_row('SELECT * FROM packages WHERE id=?', [a['id']]) or raise UpmError.new('PACKAGE_NOT_REGISTERED', '登録が見つかりません')
    raise UpmError.new('FILE_NOT_FOUND', "ファイルが見つかりません: #{r['path']}") unless File.file?(r['path'])
    dest = File.expand_path(a['dest']); FileUtils.mkdir_p(dest)
    sd = r['setdir'].to_s
    if l['path'] && !sd.empty? && !legacy?(sd) # セット（パッケージと付属ファイルのフォルダー）ごと移動
      src = File.join(l['path'], sd); raise UpmError.new('SAME_DESTINATION', '移動先が同じ場所です') if File.expand_path(File.dirname(src)).casecmp?(dest)
      raise UpmError.new('SAME_DESTINATION', '移動先が、移動するフォルダーの中です') if under?(dest + '/', src) || dest.casecmp?(File.expand_path(src))
      to = uniq_path(File.join(dest, File.basename(sd))); prog('移動', nil, nil, src, '移動', force: true)
      rs = db.execute('SELECT * FROM packages').select { under?(_1['path'], src) }.map { clean(_1) }
      FileUtils.mv(src, to); plog('move', "移動：#{File.basename(sd)}（パッケージ #{rs.size} 件と付属ファイル） → #{dest}")
      mv = rs.map do |x|
        t = File.join(to, x['path'][(src.chomp('/').size + 1)..]); db.execute('DELETE FROM packages WHERE id=?', [x['id']]); register(t, x['tags'], x['memo']); nl = lib_for(t)
        keep = { **x.slice(*CLS_COLS.keys, 'asset', 'aroot', 'version', 'meta', 'hidden'), 'zip' => x['zip'], 'setdir' => (nl['path'] && rel_of(to, nl['path'].tr('\\', '/'))).to_s }
        open_db(nl).execute("UPDATE packages SET #{keep.keys.map { "#{_1}=?" }.join(', ')} WHERE path=?", [*keep.values, t]); { 'from' => x['path'], 'to' => t }
      end
      db.execute('SELECT id, path FROM files').select { under?(_1['path'], src) }.each { db.execute('DELETE FROM files WHERE id=?', [_1['id']]) }
      nl = lib_for(File.join(to, 'x'))
      sync_sets(nl, open_db(nl), walk(to, &SCAN_SKIP).map { |q, *x| ["#{rel_of(to, nl['path'].tr('\\', '/'))}/#{q}", *x] }, full: false) if nl['path']
      out(ok: true, to: to, moved: mv); next_done = true
    end
    unless next_done
    to = File.join(dest, File.basename(r['path']))
    raise UpmError.new('SAME_DESTINATION', '移動先が同じ場所です') if File.expand_path(r['path']).casecmp?(to)
    to = uniq_path(to); prog('移動', nil, nil, r['path'], '移動', force: true); FileUtils.mv(r['path'], to)
    plog('move', "移動：#{File.basename(r['path'])} → #{dest}")
    db.execute('DELETE FROM packages WHERE id=?', [a['id']])
    register(to, r['tags'], r['memo'])
    # 分類も引き継ぐ（登録し直しで消えないように）
    open_db(lib_for(to)).execute("UPDATE packages SET #{CLS_COLS.keys.map { "#{_1}=?" }.join(', ')} WHERE path=?", [*CLS_COLS.keys.map { r[_1] }, to])
    out(ok: true, to: to, from: r['path'])
    end
  rescue => e
    fail_out(e, 'MOVE_FAILED')
  end
when 'find_zips' # フォルダー配下の .zip を再帰的に列挙
  root = File.expand_path(a['path']); prog('ZIP の検索', nil, nil, root, '検索', force: true)
  plog('search', "ZIP の検索：#{root}")
  zs, nskip = zip_targets(root, on_dir: ->(d) { prog('ZIP の検索', nil, nil, d, '検索') }); zs.sort!
  zs.each { plog('search', "発見：#{File.basename(_1)}") }; plog('search', "#{zs.size} 個の ZIP を発見しました。")
  plog('search', "アプリ・Unity プロジェクト・解凍済みフォルダーの中の ZIP #{nskip} 個は対象外にしました。") if nskip.positive?
  out(paths: zs)
when 'unzip' # 1件ずつ: <dest>/<zip名>/ へ展開 → 中の .zip も1段展開 → .unitypackage を登録
  begin
    zip = File.expand_path(a['zip']); raise UpmError.new('ZIP_FILE_NOT_FOUND', "ZIP が見つかりません: #{zip}") unless File.file?(zip)
    plog('unzip', "解凍：#{File.basename(zip)}")
    dir = File.join(File.expand_path(a['dest']), File.basename(zip, '.*'))
    zkey = "#{File.basename(zip)}|#{File.size(zip)}" # 自動整理で展開フォルダーが無くなるため、解凍済みは config に記録して判定
    raise StopIteration if (cfg['unzipped'] || []).include?(zkey) && !a['overwrite']
    if Dir.exist?(dir) && !Dir.empty?(dir) # 解凍済み → スキップ（再解凍指定時は別名フォルダーへ）
      raise StopIteration unless a['overwrite']
      dir = uniq_path(dir)
    end
    tmp = "#{dir}.__upm_tmp"
    begin
      FileUtils.rm_rf(tmp); prog('解凍', nil, nil, zip, '解凍', force: true); zwarn = unzip_to(zip, tmp)
      c = Dir.children(tmp) # ZIP 直下がフォルダー1つだけなら二重フォルダーにしない
      src = c.size == 1 && File.directory?(File.join(tmp, c[0])) ? File.join(tmp, c[0]) : tmp
      FileUtils.rm_rf(dir) if Dir.exist?(dir) && Dir.empty?(dir)
      File.rename(src, dir); FileUtils.rm_rf(tmp); plog('unzip', "展開先：#{dir}")
    rescue
      FileUtils.rm_rf(tmp); raise
    end
    inner_err = zwarn.dup
    zip_targets(dir, inner: true)[0].each do |z| # ZIP 内 ZIP（1段のみ。アプリの部品の ZIP は展開しない）
      prog('解凍（ZIP 内の ZIP）', nil, nil, z, '解凍', force: true); (inner_err.concat(unzip_to(z, uniq_path(z.delete_suffix(File.extname(z))))) rescue inner_err << "#{File.basename(z)}: #{$!.message}")
    end
    plog('scan', "ファイルスキャン開始：#{dir}"); pk = find_ext(dir, '.unitypackage')
    pk.each { plog('scan', "発見：パッケージファイル #{File.basename(_1)}") }
    plog('scan', 'ファイル捜索終了'); plog('scan', "パッケージファイル #{pk.size} 件を発見しました。"); plog('scan', '操作を終了します。')
    prog('パッケージ情報登録', nil, nil, dir, '登録', force: true) unless pk.empty?
    pk.each { |f| register(f, '', "ZIP: #{File.basename(zip)}") }
    if a['move_zip'] # 元ZIPを <dest>/_zip/ へ格納
      # 失敗しても（使用中・権限なしなど）解凍と登録は済んでいるので、インポートは失敗にせず警告にする
      begin
        to = move_file(zip, File.join(File.expand_path(a['dest']), '_zip', File.basename(zip))); plog('unzip', "元の ZIP を移動：#{zip} → #{to}")
      rescue => e
        inner_err << "元の ZIP を _zip へ移動できませんでした。ZIP は元の場所に残っています（#{File.basename(zip)}: #{e.message}）"
        plog('unzip', "元の ZIP を移動できません：#{zip}　#{e.message}", 'er')
      end
    end
    # 展開したフォルダー（ZIP と同じ名前）をそのままセットとして登録。パッケージも付属ファイルも動かさない
    unless pk.empty?
      l = lib_for(pk[0]); db = open_db(l)
      pk.each { |f| db.execute('UPDATE packages SET setdir=?, zip=? WHERE path=?', [(l['path'] && rel_of(dir, l['path'].tr('\\', '/'))).to_s, File.basename(zip), f]) }
      analyze(l, db, pk.size, pk)
      if l['path'] && (rd = rel_of(dir, l['path'].tr('\\', '/')))
        sync_sets(l, db, walk(dir, &SCAN_SKIP).map { |r, *x| ["#{rd}/#{r}", *x] }, full: false)
      end
    end
    c = cfg; c['unzipped'] = (c['unzipped'] || []) | [zkey]; save_cfg(c)
    out(ok: true, dir: dir, found: pk.size, warn: inner_err, moved: [])
  rescue StopIteration
    plog('unzip', "解凍済みのためスキップ：#{File.basename(zip)}"); out(ok: true, skipped: true, dir: dir, found: 0)
  rescue => e
    plog('unzip', "失敗：#{e.message}", 'er'); fail_out(e, 'IMPORT_FAILED')
  end
when 'update'
  open_db(find(a['lib'])).execute('UPDATE packages SET tags=?, memo=? WHERE id=?', [a['tags'].to_s, a['memo'].to_s, a['id']]); out(ok: true)
when 'hide' # 一覧から隠す / 再表示（ファイル・登録はそのまま）
  open_db(find(a['lib'])).execute('UPDATE packages SET hidden=? WHERE id=?', [a['on'].to_i.zero? ? 0 : 1, a['id']]); out(ok: true)
when 'unregister' # 登録解除: DB から削除。ライブラリ内のファイルは excluded に入れて再スキャンで戻らないようにする
  begin
    l = find(a['lib']); db = open_db(l) or raise UpmError.new('LIBRARY_OFFLINE', 'ライブラリが未接続です')
    r = db.get_first_row('SELECT path FROM packages WHERE id=?', [a['id']]) or raise UpmError.new('PACKAGE_NOT_REGISTERED', '登録が見つかりません')
    db.execute('DELETE FROM packages WHERE id=?', [a['id']])
    (c = cfg; c['excluded'] = (c['excluded'] || []) | [r['path']]; save_cfg(c)) if l['path']
    out(ok: true)
  rescue => e
    fail_out(e, 'UNREGISTER_FAILED')
  end
when 'stats' # Information 画面用の集計
  s = { packages: 0, missing: 0, hidden: 0, files: 0, excluded: (cfg['excluded'] || []).size }
  libs.each do |l|
    db = open_db(l) or next
    s[:packages] += db.get_first_value('SELECT count(*) FROM packages WHERE missing=0')
    s[:missing] += db.get_first_value('SELECT count(*) FROM packages WHERE missing=1')
    s[:hidden] += db.get_first_value('SELECT count(*) FROM packages WHERE hidden=1')
    s[:files] += db.get_first_value('SELECT count(*) FROM files WHERE missing=0')
  end
  out(s)
when 'graph' # File Graph（Information）用: ライブラリごとに、パッケージ / 付属ファイル / 未登録 / ドライブの空き
  # 実際にフォルダーを走査して、DB に登録されているかで分ける（サイズは実ファイルの値）
  items = libs.select { _1['path'] }.map do |l|
    g = { key: l['key'], name: l['name'], path: l['path'], offline: true }
    db = open_db(l) or next g
    pk = db.execute('SELECT path FROM packages WHERE missing=0').to_h { [_1['path'].downcase, 1] }
    fl = db.execute('SELECT path FROM files WHERE missing=0').to_h { [_1['path'].downcase, 1] }
    c = { pkg: [0, 0], asset: [0, 0], other: [0, 0] }
    walk(l['path'], &SCAN_SKIP).each do |r, dir, size|
      next if dir || r.split('/').last.start_with?('.')
      p = File.join(l['path'], r).downcase
      k = pk[p] ? :pkg : fl[p] ? :asset : :other
      c[k][0] += 1; c[k][1] += size.to_i
    end
    free, total = disk_space(l['path'])
    g.merge(offline: false, free: free, total: total,
            parts: [{ k: 'pkg', n: c[:pkg][0], b: c[:pkg][1], dir: l['path'] },
                    { k: 'asset', n: c[:asset][0], b: c[:asset][1], dir: l['path'] },
                    { k: 'other', n: c[:other][0], b: c[:other][1], dir: l['path'] }])
  end
  out(items: items)
else
  warn "unknown: #{cmd}"; exit 1
end

# Unity 側(UPMBridge)用。name=表示名（Unitypackageから読み取ったアセット名。無ければファイル名）、fname=ファイル名
if %w[add_lib rm_lib add_file rm_file scan update purge move unzip analyze organize unregister classify classify_web classify_again set_class].include?(cmd) && !(cmd == 'organize' && a['dry'])
  rows = all_rows.sort_by { [_1['name'].downcase, _1['fname'].downcase] }; roots = libs.to_h { [_1['key'], _1['path'].to_s.tr('\\', '/').chomp('/')] }
  sp = ->(lib, sd) { sd.to_s.empty? ? '' : "#{roots[lib]}/#{sd}" }
  all = rows.map { |r| r.slice('lib', 'id', 'name', 'fname', 'version', 'parent_name', 'path', 'size', 'mtime', 'missing', 'tags', 'memo', 'category', 'avatars', 'rel', 'atags', 'set', 'zip').merge('setpath' => sp.(r['lib'], r['setdir'])).transform_values { |v| v.nil? ? '' : v } }
  # セット: パッケージと付属ファイルをまとめたもの（path = フォルダー、packages = パッケージのパス、files = 付属ファイル）
  fl = libs.flat_map { |l| (db = open_db(l)) ? db.execute("SELECT path,name,kind,size,setdir FROM files WHERE missing=0 AND setdir != ''").map { clean(_1).merge('lib' => l['key']) } : [] }.group_by { [_1['lib'], _1['setdir'].downcase] }
  sets = rows.reject { _1['setdir'].to_s.empty? || _1['missing'].to_i == 1 }.group_by { [_1['lib'], _1['setdir'].downcase] }.map do |k, g|
    { 'lib' => k[0], 'name' => g[0]['set'], 'path' => sp.(k[0], g[0]['setdir']), 'zip' => g.map { _1['zip'] }.find { !_1.to_s.empty? }.to_s, 'packages' => g.map { _1['path'] },
      'files' => (fl[k] || []).first(500).map { _1.slice('path', 'name', 'kind', 'size') } }
  end
  File.write(File.join(DATA, 'index.json'), JSON.generate(format: FORMAT, items: all, sets: sets))
end
