# UPM インストーラの作成（Windows / Inno Setup 6）
#   使い方: ruby installer\build.rb        → dist\UPM-Setup-<バージョン>.exe
#   1) dist\stage に配布するファイルを集める
#      - Electron 本体（UPM.exe と実行に必要なファイル。言語ファイルは ja / en-US のみ）
#      - アプリ（resources\app: main.js / preload.js / upm.rb / public / unity / README.txt / package.json）
#      - Ruby（このビルドに使っている Ruby から、UPM の実行に必要な部分だけ: ruby.exe・標準ライブラリ・sqlite3・fiddle）
#   2) 同梱した Ruby だけで動くかを確認（PATH や Ruby の環境変数を外して upm.rb を実行）
#   3) Inno Setup のコンパイラ（ISCC.exe）で installer\UPM.iss をコンパイル
#   過去の版を作り直すとき: UPM_APP_SRC=<その版のソース（git worktree など）> UPM_VER=<版> ruby installer\build.rb
#     （Electron 本体・ライセンス・Ruby は今の環境のものを使い、アプリ部分だけをそのソースから入れる）
require 'fileutils'; require 'json'; require 'rbconfig'; require 'open3'; require 'tmpdir'

ROOT = File.expand_path('..', __dir__)
DIST = File.join(ROOT, 'dist'); STAGE = File.join(DIST, 'stage')
SRC = File.expand_path(ENV['UPM_APP_SRC'] || ROOT) # アプリ部分（resources\app）のソース
VER = ENV['UPM_VER'] || JSON.parse(File.read(File.join(SRC, 'package.json')))['version']
def step(t) = puts("== #{t}")
def cp(src, dst) = (FileUtils.mkdir_p(File.dirname(dst)); FileUtils.cp_r(src, dst))

step "UPM #{VER}: 配布ファイルを #{STAGE} に集めます"
FileUtils.rm_rf(STAGE); FileUtils.mkdir_p(STAGE)

# ---- Electron 本体（リポジトリ直下の UPM.exe 一式）----
%w[UPM.exe chrome_100_percent.pak chrome_200_percent.pak d3dcompiler_47.dll ffmpeg.dll icudtl.dat libEGL.dll libGLESv2.dll
   resources.pak snapshot_blob.bin v8_context_snapshot.bin version vk_swiftshader.dll vk_swiftshader_icd.json vulkan-1.dll].each do |f|
  src = File.join(ROOT, f); abort "見つかりません: #{src}" unless File.exist?(src)
  cp(src, File.join(STAGE, f))
end
# ライセンス: Electron / Chromium のものは node_modules から（リポジトリ直下の LICENSE は UPM 自体の MIT License）
ED = File.join(ROOT, 'node_modules', 'electron', 'dist')
cp(File.join(ED, 'LICENSE'), File.join(STAGE, 'LICENSE.electron.txt')); cp(File.join(ED, 'LICENSES.chromium.html'), File.join(STAGE, 'LICENSES.chromium.html'))
cp(File.join(ROOT, 'LICENSE'), File.join(STAGE, 'LICENSE.txt'))
%w[ja en-US].each { |l| cp(File.join(ROOT, 'locales', "#{l}.pak"), File.join(STAGE, 'locales', "#{l}.pak")) } # 他の言語は英語で表示される

# ---- アプリ（resources\app）: 現在のソースから ----
APP = File.join(STAGE, 'resources', 'app')
%w[main.js web.js preload.js upm.rb classify.rb README.txt].each { |f| cp(File.join(SRC, f), File.join(APP, f)) if File.exist?(File.join(SRC, f)) || !%w[web.js classify.rb].include?(f) } # web.js / classify.rb は 0.2.3 から
%w[public unity].each { |d| cp(File.join(SRC, d), File.join(APP, d)) }
pkg = JSON.parse(File.read(File.join(SRC, 'package.json'))).reject { |k, _| %w[devDependencies scripts].include?(k) }.merge('version' => VER)
File.write(File.join(APP, 'package.json'), JSON.pretty_generate(pkg))

# ---- Ruby（必要な部分だけ）----
RB = RbConfig::CONFIG['prefix']; RBV = RbConfig::CONFIG['ruby_version']; ARCH = RbConfig::CONFIG['arch']
RDST = File.join(STAGE, 'ruby')
step "Ruby #{RUBY_VERSION}（#{RB}）から必要な部分を同梱します"
%w[ruby.exe rubyw.exe ruby_builtin_dlls].each { |f| cp(File.join(RB, 'bin', f), File.join(RDST, 'bin', f)) }
Dir[File.join(RB, 'bin', '*.dll')].each { |f| cp(f, File.join(RDST, 'bin', File.basename(f))) }
cp(File.join(RB, 'lib', 'ruby', RBV), File.join(RDST, 'lib', 'ruby', RBV))          # 標準ライブラリ
cp(File.join(RB, 'lib', 'ruby', 'site_ruby'), File.join(RDST, 'lib', 'ruby', 'site_ruby')) # RubyInstaller の実行時処理（DLL の検索など）
FileUtils.mkdir_p(File.join(RDST, 'lib', 'ruby', 'vendor_ruby'))
G = File.join(RB, 'lib', 'ruby', 'gems', RBV); GD = File.join(RDST, 'lib', 'ruby', 'gems', RBV)
cp(File.join(G, 'specifications', 'default'), File.join(GD, 'specifications', 'default')) # 標準添付の gem（json / digest など）
Dir[File.join(G, 'specifications', 'default', '*.gemspec')].each do |s| # 標準添付 gem の実体（gems\ にあるもの）
  d = File.join(G, 'gems', File.basename(s, '.gemspec')); cp(d, File.join(GD, 'gems', File.basename(d))) if File.directory?(d)
end
# UPM が使う gem: sqlite3（DB）・fiddle（Windows の高速なファイル列挙・ドライブの空き容量）
NEED = %w[sqlite3 fiddle]
NEED.each do |n|
  spec = Gem::Specification.find_all_by_name(n).max_by(&:version) or abort "gem #{n} がインストールされていません（gem install #{n}）"
  cp(spec.loaded_from, File.join(GD, 'specifications', File.basename(spec.loaded_from)))
  cp(spec.full_gem_path, File.join(GD, 'gems', File.basename(spec.full_gem_path)))
  ext = spec.extension_dir
  cp(ext, GD + ext.delete_prefix(G)) if ext && File.directory?(ext) && !spec.extensions.empty?
  puts "  gem #{spec.full_name}"
end
lic = File.join(RB, 'LICENSE.txt'); cp(lic, File.join(RDST, 'LICENSE.txt')) if File.exist?(lic)

# ---- 7-Zip（ZIP の解凍に使う。7z.exe・7z.dll とライセンス。7-Zip は GNU LGPL で再配布可）----
SZ = [ENV['SEVENZIP_DIR'], *[ENV['ProgramFiles'], ENV['ProgramW6432']].compact.map { File.join(_1, '7-Zip') }].compact.find { File.file?(File.join(_1, '7z.exe')) } or
  abort '7-Zip が見つかりません（winget install 7zip.7zip。または SEVENZIP_DIR に 7z.exe のあるフォルダーを指定）'
step "7-Zip（#{SZ}）を同梱します"
%w[7z.exe 7z.dll License.txt].each { |f| cp(File.join(SZ, f), File.join(STAGE, '7zip', f)) }

# ---- 同梱した Ruby だけで動くか確認 ----
step '同梱した Ruby だけで動くか確認します（PATH・Ruby の環境変数を外して実行）'
env = ENV.to_h.reject { |k, _| k =~ /\A(RUBYOPT|RUBYLIB|GEM_HOME|GEM_PATH|GEM_SPEC_CACHE|BUNDLE_.*|RUBY_.*)\z/i }
env['PATH'] = %w[System32 System32\Wbem System32\WindowsPowerShell\v1.0].map { File.join(ENV['SystemRoot'] || 'C:\Windows', _1) }.join(';') + ';' + ENV['SystemRoot'].to_s
rx = File.join(RDST, 'bin', 'ruby.exe')
o, st = Open3.capture2e(env, rx, '-e', "require 'sqlite3'; require 'fiddle'; require 'json'; require 'zlib'; require 'rubygems/package'; require 'digest'; require 'open3'; require 'fileutils'; print RUBY_VERSION, ' sqlite3 ', SQLite3::VERSION, ' / ', Gem.dir", unsetenv_others: true)
abort "同梱した Ruby で読み込めません:\n#{o}" unless st.success?
abort "同梱していない Ruby の gem を参照しています: #{o}" unless o.include?(File.join(RDST, 'lib').tr('\\', '/')) || o.downcase.include?(RDST.downcase.tr('\\', '/'))
puts "  #{o}"
Dir.mktmpdir do |data| # 空のデータでコマンドを実行（初めて使う PC と同じ状態）
  [*%w[libs list stats graph], *(File.exist?(File.join(APP, 'classify.rb')) ? ['classify_pending'] : [])].each do |c|
    o, st = Open3.capture2e(env.merge('UPM_DATA' => data), rx, File.join(APP, 'upm.rb'), c, stdin_data: '{}', unsetenv_others: true)
    abort "upm.rb #{c} が失敗しました:\n#{o}" unless st.success?
    puts "  upm.rb #{c}: #{o.lines.grep(/\A\{/).last.to_s.strip[0, 80]}"
  end
  # 同梱の 7-Zip で、日本語のファイル名の ZIP を解凍できるか（main.js と同じく UPM_7Z で渡す）
  src = File.join(data, 'src'); FileUtils.mkdir_p(File.join(src, 'テスト')); File.write(File.join(src, 'テスト', 'a.unitypackage'), 'x')
  zip = File.join(data, 'テスト.zip')
  o, st = Open3.capture2e(File.join(STAGE, '7zip', '7z.exe'), 'a', '-tzip', zip, File.join(src, 'テスト'))
  abort "同梱の 7-Zip で ZIP を作れません:\n#{o}" unless st.success?
  o, st = Open3.capture2e(env.merge('UPM_DATA' => data, 'UPM_7Z' => File.join(STAGE, '7zip', '7z.exe')), rx, File.join(APP, 'upm.rb'), 'unzip',
                          stdin_data: JSON.generate(zip: zip, dest: File.join(data, 'out')), unsetenv_others: true)
  r = JSON.parse(o.lines.grep(/\A\{/).last.to_s) rescue {}
  abort "同梱の 7-Zip での解凍に失敗しました:\n#{o}" unless r['ok'] && r['found'] == 1 && o.include?('7-Zip')
  puts "  7-Zip で解凍: #{r['found']} 件のパッケージを発見"
end

# ---- Inno Setup でコンパイル ----
iscc = [ENV['ISCC'], File.join(ENV['LOCALAPPDATA'].to_s, 'Programs', 'Inno Setup 6', 'ISCC.exe'),
        'C:/Program Files (x86)/Inno Setup 6/ISCC.exe', 'C:/Program Files/Inno Setup 6/ISCC.exe'].compact.find { File.exist?(_1) }
abort 'Inno Setup 6 が見つかりません（winget install JRSoftware.InnoSetup）' unless iscc
step "Inno Setup でインストーラを作成します（#{iscc}）"
size = Dir[File.join(STAGE, '**', '*')].select { File.file?(_1) }.sum { File.size(_1) }
puts "  配布ファイル: #{Dir[File.join(STAGE, '**', '*')].count { File.file?(_1) }} 個 / #{(size / 1024.0**2).round(1)} MB"
o, st = Open3.capture2e(iscc, "/DAppVer=#{VER}", "/DAppNum=#{VER[/\A\d+(\.\d+)*/]}","/DStage=#{STAGE}", "/O#{DIST}", File.join(__dir__, 'UPM.iss'))
abort "ISCC が失敗しました:\n#{o}" unless st.success?
FileUtils.rm_rf(STAGE) unless ENV['KEEP_STAGE'] # 集めたファイル（約260MB）は消す。残す場合は KEEP_STAGE=1
out = File.join(DIST, "UPM-Setup-#{VER}.exe")
puts "完成: #{out}（#{(File.size(out) / 1024.0**2).round(1)} MB）"
