# encoding: utf-8
# 自動分類: .unitypackage の中身（ファイル構造）・名前・Web（BOOTH / GitHub）の情報から、種類と対応アバターを判定する
#   Web の検索は web.js（main.js）が行い、ここでは検索語の作成・候補の照合・判定を行う
#   DB の列: category=種類 / avatars=対応アバター（カンマ区切り） / rel=関係（本体・専用・対応） / atags=Web のタグ
#            sig=中身の特徴(JSON) / sigm=sig を作ったときの "版:size:mtime" / web=採用した Web の情報(JSON) / webm=検索済みの "版:検索語" / cman=1 手動で設定
CLS_COLS = { 'category' => "TEXT DEFAULT ''", 'avatars' => "TEXT DEFAULT ''", 'rel' => "TEXT DEFAULT ''", 'atags' => "TEXT DEFAULT ''", 'sig' => "TEXT DEFAULT ''",
             'sigm' => "TEXT DEFAULT ''", 'web' => "TEXT DEFAULT ''", 'webm' => "TEXT DEFAULT ''", 'cman' => 'INTEGER DEFAULT 0' }.freeze
SIG_VER = 1; WEB_VER = 2
CATS = %w[アバター本体 衣装 髪型 アクセサリー 小物・小道具 テクスチャ・メイク アバター向けギミック モーション・表情 衣装対応データ ワールドアセット ワールド向けギミック ツール シェーダー その他].freeze

# 対応アバターの辞書: 表示名 → 別名。data/avatars.json（{"表示名": ["別名", …]}）で追加できる
AVATAR_BASE = {
  'ショコラ' => %w[Chocolat], 'シフォン' => %w[Chiffon], 'ミント' => %w[Mint], 'ミルク' => %w[Milk], 'ミルク Re' => ['Milk RE', 'ミルクRe', 'Milk(Re)'], 'ラスク' => %w[Rusk], 'カリン' => %w[Karin],
  'ライム' => %w[Lime], 'ココア' => %w[Cocoa], 'ぷらむ' => %w[Plum プラム], 'ここあ' => [], 'こまど共通素体' => %w[こまど Komado コマド], 'デルタフレア' => %w[DELTAFLAIR DELTA_FLAIR],
  'しなの' => %w[Shinano], 'マヌカ' => %w[Manuka], '桔梗' => %w[Kikyo], 'セレスティア' => %w[Selestia], '萌' => %w[Moe], '森羅' => %w[Shinra], '水瀬' => %w[Minase], 'リーファ' => %w[Leefa],
  '舞夜' => %w[Maya], '京狐' => %w[Keiko], '真冬' => %w[Mafuyu], '瑞希' => %w[Mizuki], 'まめひなた' => %w[Mamehinata], 'キプフェル' => %w[Kipfel], 'イメリス' => %w[Imeris], 'あのん' => %w[Anon],
  '愛莉' => %w[Airi], 'ルルネ' => %w[Rurune], 'ミルティナ' => %w[Milltina], 'ハオラン' => %w[Haolan], 'シロア' => %w[Shiroa しろあ], '竜胆' => %w[Rindo], 'うささき' => %w[Usasaki], '薄荷' => %w[Hakka],
  'ロポリこん' => %w[Lopolykon], 'メイユン' => %w[Meiyun], 'ソフィナ' => %w[Sophina], '彼方' => %w[Kanata], '狐雪' => %w[Koyuki], 'ナユ' => %w[Nayu], 'チセ' => %w[Chise], 'かなえ' => %w[Kanae], 'くうた' => %w[Kuuta],
  'フィオナ' => %w[Fiona], 'ウルフェリア' => %w[Wolferia], 'リアアリス' => %w[Lia_Alice], 'イヨ' => %w[Iyo], 'エク' => %w[Eku], 'プラチナ' => %w[Platinum], 'フィリナ' => %w[Firina], 'サフィー' => %w[Safy],
  'ルシュカ' => %w[Rushka], 'ゾメちゃん' => %w[Zome], '幽狐族のお姉様' => %w[幽狐 Yuuko], 'ナノデビ' => %w[Nanodevi なのでび], 'あまなつ' => %w[Amanatsu], 'ネメシス' => %w[Nemesis], 'ラシューシャ' => %w[Lasyusha],
  'マリシア' => %w[Marycia], 'ドラゴンのお姉さん' => [], 'ユギ ミヨ' => %w[Yugi_Miyo ユギミヨ], '量産型のらきゃっと' => %w[のらきゃっと NoraCat], 'アルティエ' => %w[Altier], 'ヴェール' => %w[Veil], 'ルミナ' => %w[Lumina]
}.freeze
# ほかの意味（味・色・一般の語）でも使う別名。中身のフォルダー名などの弱い根拠だけでは採用しない
AMBIG = %w[ミント ミルク ライム ココア プラム カリン 萌 Moe Mint Milk Lime Cocoa Plum Maya Anon Platinum プラチナ Veil Nemesis Lumina エク イヨ ここあ 彼方 ナユ チセ].freeze

def avatar_dict
  $avatar_dict ||= begin
    d = AVATAR_BASE.transform_values(&:dup); f = File.join(DATA, 'avatars.json')
    (JSON.parse(File.read(f, encoding: 'UTF-8')).each { |k, v| d[k] = ((d[k] || []) + Array(v)).uniq } if File.exist?(f)) rescue nil
    d.flat_map { |n, al| [n, *al].uniq.map { |a| [n, a, alias_re(a), AMBIG.include?(a)] } }
  end
end
# 英字の別名は単語として一致したものだけ（Mint は Minted に一致しない）。語の区切りは空白扱いにしてから比べる（split_words）
# カタカナだけの別名は前後がカタカナなら一致しない（ミント は コミントに一致しない）。漢字1文字は前後が漢字・かなでないときだけ
def alias_re(a)
  case a
  when /\A[\x20-\x7e]+\z/ then /(?<![a-z])#{Regexp.escape(a.tr('_', ' ')).gsub('\\ ', '[\\s_]*')}(?![a-z])/i
  when /\A[\p{Katakana}ー]+\z/ then /(?<![\p{Katakana}ー])#{Regexp.escape(a)}(?![\p{Katakana}ー])/
  when /\A\p{Han}\z/ then /(?<![\p{Han}\p{Hiragana}])#{Regexp.escape(a)}(?![\p{Han}\p{Hiragana}])/
  when /\A\p{Hiragana}{1,3}\z/ then /(?<!\p{Hiragana})#{Regexp.escape(a)}(?!\p{Hiragana}(?<!用|対))/
  else /#{Regexp.escape(a)}/i end
end
def split_words(s) = s.to_s.unicode_normalize(:nfkc).gsub(/([a-z])([A-Z])/, '\1 \2').tr('_', ' ')
# 文字列に出てくるアバター。weak: あいまいな別名を採用しない
def avatars_in(text, weak: false)
  raw = text.to_s.unicode_normalize(:nfkc); t = "#{raw.tr('_', ' ')}\n#{split_words(raw)}"
  r = avatar_dict.select { |_, _, re, am| !(weak && am) && t =~ re }.map(&:first).uniq
  r.delete('ミルク') if r.include?('ミルク Re') && split_words(raw).gsub(/(milk|ミルク)\s*\(?re/i, '') !~ /(?<![a-z])milk(?![a-z])|ミルク/i
  r
end

# ---------- 中身（ファイル構造）の特徴 ----------
SIG_READ_MAX = 6 * 1024 * 1024
def read_sig(path, &pr) = read_pkg(path, &pr)[2]
# 1回の読み取りで [guid→パス, 実体のある guid, 中身の特徴] を返す
def read_pkg(path, &pr)
  pn = {}; has = {}; fl = Hash.new { |h, k| h[k] = [] }
  File.open(path, 'rb') do |io|
    sz = [io.size, 1].max; gz = Zlib::GzipReader.new(io)
    Gem::Package::TarReader.new(gz).each do |e|
      pr&.call(io.pos.fdiv(sz))
      g, f = e.full_name.sub(%r{\A\./}, '').split('/', 2); next unless f
      if f == 'pathname' then pn[g] = e.read.to_s.lines.first.to_s.strip.force_encoding('UTF-8').scrub
      elsif f == 'asset'
        has[g] = true; next if e.header.size > SIG_READ_MAX
        head = e.read(512).to_s.b; next if head.include?("\0")
        b = head + e.read.to_s.b
        fl[g] << :avatar if b.include?('baseAnimationLayers:') && b.include?('ViewPosition:')
        fl[g] << :udon if b.include?('serializedProgramAsset:') || b.include?('serializedUdonProgramAsset:') || b.include?('UdonSharpBehaviour')
        fl[g] << :armature if b.include?('2df373bf91cf30b4bbd495e11cb1a2ec')                                              # MA Merge Armature
        fl[g] << :menu if b.include?('7ef83cb0c23d4d7c9d41021e544a1978') || b.include?('1bb122659f724ebf85fe095ac02dc339') # MA Menu Installer / Merge Animator
        fl[g] << :exmenu if b.include?('controls:') && b.include?('subMenu:')                                             # VRC Expressions Menu
        fl[g] << :skinned if head.start_with?('%YAML') && b.include?('SkinnedMeshRenderer:')
      end
    end
  ensure
    gz&.close rescue nil
  end
  fs = pn.select { |g, _| has[g] }; ext = Hash.new(0)
  fs.each_value { |p| ext[File.extname(p).downcase.delete('.')] += 1 }
  fs_editor = fs.values.count { |p| p =~ /\.(cs|dll)\z/i && p =~ %r{/Editor/|\APackages/}i }
  sig = { 'ext' => ext, 'editor' => fs_editor, 'flags' => fl.values.flatten.tally.transform_keys(&:to_s),
    'prefabs' => fs.values.grep(/\.prefab\z/i).map { File.basename(_1, '.*') }.uniq.first(200),
    'dirs' => fs.values.flat_map { |p| File.dirname(p).split('/')[1..] || [] }.tally.sort_by { -_2 }.map(&:first).first(60) }
  [pn, has, sig]
end

# ---------- Web の検索語 ----------
WEB_STOP = (GENERIC + %w[profile profiles tool tools set main quest pc prefabs costume outfit avatar avatars swimsuit glasses 改変用 インナー お試し版 installer package vpm room hair ring]).uniq.freeze
# コピー番号・拡張表記・環境名を外した名前（表示とは別。検索用）
def web_clean(n)
  strip_ver(n.to_s.sub(/\s*\(\d+\)\z/, '')).gsub(/(?:_|-|\s)(?:PC|Quest|Android|unity\d+|all|set|MA|URP|Ver\.?|v\d+)\z/i, '').gsub(/(?:_|-)(?:v)?\d{2,8}\z/i, '').tr('_†★☆', ' ').gsub(/\s+/, ' ').strip
end
def web_queries(r)
  zip = stem(zip_of(r))
  as = r['asset'].to_s; as = '' if as =~ /\A[a-z]+(\.[a-z0-9_-]+){2,}\z/
  id = [r['fname'] || r['name'], as, r['aroot'].to_s].map { _1.to_s[/\A(?:com|net|jp|org|dev)\.[\w-]+\.([\w-]+)/i, 1] || _1.to_s[%r{Packages/[\w-]+(?:\.[\w-]+)*\.([\w-]+)}, 1] }.compact
  [web_clean(r['fname'] || r['name']), web_clean(as), web_clean(zip), *id].map(&:strip)
    .reject { |q| norm(q).size < 3 || WEB_STOP.include?(q.downcase) || q =~ /\A[\d.\s]+\z/ || q.start_with?('!') }.uniq { norm(_1) }.first(3)
end
# 候補の照合: 0〜1.5。0.6 以上を採用
def web_score(r, c, queries)
  t = norm(c['name']); s = 0.0
  q = queries.map { norm(_1) }.select { t.include?(_1) || (_1.size >= 5 && _1.include?(t) && t.size >= 4) }.max_by(&:size)
  if q
    long = q =~ /[^\x00-\x7f]/ ? 4 : 7
    s += q.size >= long ? 0.6 : 0.35
    s += 0.15 if t == q
  end
  # 追加データ・対応品（「◯◯対応」「◯◯ Addon」など）を本体と取り違えない
  if q && (t =~ /#{Regexp.escape(q)}(対応|専用|用)/ || (c['name'] =~ /add-?\s?on|追加|シェイプキー|テクスチャ|texture/i && norm(r['fname'] || r['name']) !~ /addon|追加|shape|テクスチャ|texture|tex/))
    s -= 0.45
  end
  # 名前がアバター名そのもの（DELTAFLAIR など）なら、そのアバター向けの衣装・肌などではなく、キャラクターの商品だけを一致とする
  s -= 0.8 if q && c['cat'] != '3Dキャラクター' && avatar_dict.any? { |_, al, _, _| norm(al) == q }
  segs = r['aroot'].to_s.split('/')[1..].to_a.map { norm(_1) }.select { _1.size >= 4 }
  shop = [c['shop'], c['sub']].map { norm(_1) }.select { _1.size >= 4 }
  s += 0.35 if segs.any? { |g| shop.any? { |h| g.include?(h) || h.include?(g) } }
  d = norm(c['desc']); fn = norm(web_clean(r['fname'] || r['name']))
  s += 0.3 if fn.size >= 6 && d.include?(fn)
  if c['src'] == 'booth' then s += 0.1 if c['cat'].to_s =~ /3D/ || Array(c['tags']).any? { _1 =~ /VRChat/i }
                              s -= 0.4 unless c['cat'].to_s =~ /3D|ソフト|ハード|VRoid|ゲーム/
  else s += 0.1 if [c['desc'], *Array(c['tags'])].join(' ') =~ /vrchat|unity|udon|vpm/i
       s -= 0.3 unless [c['name'], c['desc'], *Array(c['tags'])].join(' ') =~ /vrchat|vrc|unity|udon|vpm/i end
  s
end

# ---------- 判定 ----------
CAT_WORDS = {
  '衣装対応データ' => [[/(mochi\s*fitter|もちふぃった).*\S|Outfit\s*Retargeting|Kisetter.*profile|着せったー.*プロファイル|_Profiles\b|変換プロファイル/i, 5]],
  '髪型' => [[/(?<![a-z])(hair|ponytail|twin\s*tail|bun\s*hair)(?![a-z])|ヘア(?!ピン|バンド|アクセ)|髪型|ツインテ|ついんてーる|ポニーテール|ウィッグ/i, 4]],
  '衣装' => [[/(?<![a-z])(outfit|costume|dress|maid|swim\s*suit|bikini|hoodie|jersey|jacket|coat|skirt|shirt|uniform|denim|boots|sneakers|loafers?|shoes|couture|wear|clothes|spats|miko|parka)(?![a-z])|衣装|服(?!装)|水着|メイド|めいど|パーカ|ジャージ|スパッツ|セーラー|制服|スカート|ワンピース|コート|デニム|靴|ブーツ|スニーカー|巫女|下着|インナー|ランジェリー|ニット|浴衣|着物/i, 4]],
  'アクセサリー' => [[/(?<![a-z])(eye\s*patch|glasses|ring|earring|piercing|necklace|choker|mask|hat|cap|headphones?|accessor(y|ies)|tail|ears?|wing)(?![a-z])|眼帯|メガネ|めがね|指輪|ピアス|ネックレス|チョーカー|帽子|アクセ|獣耳|しっぽ|ヘアピン|yubiwa/i, 3]],
  'テクスチャ・メイク' => [[/(?<![a-z])(texture|makeup|skin|matcap|eye\s*tex)(?![a-z])|テクスチャ|メイク|肌|瞳|アイテク/i, 3]],
  'モーション・表情' => [[/(?<![a-z])(motion|dance|pose|emote|expression|face\s*anim)(?![a-z])|モーション|ダンス|ポーズ|表情/i, 3]],
  'アバター向けギミック' => [[/(?<![a-z])(go\s*loco|locomotion|gimmick|hand\s*menu|attach\s*to|choked|sleep(ing)?\s*(system|kit)?)(?![a-z])|ギミック|お触り|撫で|なでな|Nadena/i, 3]],
  'ワールド向けギミック' => [[/(?<![a-z])(udon|iwasync|yama\s*player|qv\s*pen|video\s*player|keypad|u\s*keyboard|visitors?\s*board|on\s*player)(?![a-z])|ワールド(用|向け)?ギミック|動画プレイヤー/i, 5]],
  'ワールドアセット' => [[/(?<![a-z])(world|room|sky\s*box|furniture|funiture|house|caf[eé]|classroom|one\s*room|desk|chair)(?![a-z])|ワールド|家具|部屋(?!着)|背景|建物|スカイボックス/i, 3]],
  'シェーダー' => [[/(?<![a-z])shaders?(?![a-z])|シェーダ|filamented|liltoon$/i, 3]],
  'ツール' => [[/mochi\s*fitter\s*\d|(?<![a-z])(tool|editor|converter|installer|adjuster|generater|generator|deleter|controller|importer|blend\s*share)(?![a-z])|ツール|エディタ拡張|改変支援/i, 3]]
}.freeze
BOOTH_CAT = { '3Dキャラクター' => 'アバター本体', '3D衣装' => '衣装', '3D装飾品' => 'アクセサリー', '3Dテクスチャ' => 'テクスチャ・メイク', '3Dモーション・アニメーション' => 'モーション・表情',
              '3D環境・ワールド' => 'ワールドアセット', '3D小道具' => '小物・小道具', '3D靴' => '衣装', '3D髪型' => '髪型', '3D衣装・装飾品' => '衣装' }.freeze

def classify_row(r)
  sig = JSON.parse(r['sig'].to_s) rescue {}
  web = JSON.parse(r['web'].to_s) rescue {}
  fn = r['fname'] || r['name']; ex = Hash.new(0).merge(sig['ext'] || {}); f = Hash.new(0).merge(sig['flags'] || {})
  title = web['name'].to_s; tags = Array(web['tags']); pt = Hash.new(0.0)
  own = split_words([fn, r['asset'], r['aroot'].to_s.split('/').last].compact.uniq.join(' / '))
  CAT_WORDS.each { |c, ws| ws.each { |re, w| pt[c] += w if own =~ re; pt[c] += w * 0.6 if !title.empty? && split_words(title) =~ re; pt[c] += w * 0.4 if tags.any? { split_words(_1) =~ re } } }
  # ファイル構造
  model = ex['fbx'] + ex['blend'] + ex['obj']; code = ex['cs'] + ex['dll']; n = ex.values.sum
  if f['avatar'].positive? then pt['アバター本体'] += f['armature'].positive? ? 2 : 5 end
  if f['udon'].positive? then pt['ワールド向けギミック'] += 5; pt['ワールドアセット'] += (model > 10 ? 3.5 : 1.5) if model > 5 || ex['unity'].positive? end
  pt['ワールドアセット'] += 1.5 if ex['unity'].positive? && f['avatar'].zero? && f['skinned'].zero? && code < 3
  pt['ワールドアセット'] += 1 if model.positive? && f['skinned'].zero? && f['exmenu'].zero? && code.zero?
  (pt['衣装'] += 2; pt['髪型'] += 0.5) if f['armature'].positive?
  pt['衣装'] += 1.5 if f['skinned'].positive? && model.positive? && f['avatar'].zero?
  pt['アバター向けギミック'] += 2.5 if (f['menu'].positive? || f['exmenu'].positive?) && f['armature'].zero? && f['avatar'].zero?
  pt['モーション・表情'] += 2.5 if n.positive? && ex['anim'].fdiv(n) > 0.5 && f['menu'].zero?
  pt['テクスチャ・メイク'] += 3 if n.positive? && (ex['png'] + ex['psd'] + ex['tga'] + ex['mat']).fdiv(n) > 0.85 && model.zero? && code.zero?
  pt['シェーダー'] += 3 if n.positive? && (ex['shader'] + ex['cginc'] + ex['hlsl']).fdiv(n) > 0.4
  pt['ツール'] += 3 if code.positive? && f['udon'].zero? && sig['editor'].to_i.fdiv(code) > 0.5 && model < 3
  # Web
  if web['src'] == 'booth'
    if (c = BOOTH_CAT[web['cat'].to_s])
      pt[c] += c == '小物・小道具' ? 3 : 5
      (pt['髪型'] += 2) if c == 'アクセサリー' && "#{own} #{title}" =~ CAT_WORDS['髪型'][0][0]
    elsif web['cat'].to_s =~ /ツール・システム/
      wd = "#{title} #{tags.join(' ')}"
      k = f['udon'].positive? || wd =~ /udon|ワールド/i ? 'ワールド向けギミック' : sig['editor'].to_i.positive? && f['menu'].zero? && f['exmenu'].zero? ? 'ツール' : 'アバター向けギミック'
      pt[k] += 3.5
    end
  elsif web['src'] == 'github'
    wd = [title, web['desc'], *tags].join(' '); pt[f['udon'].positive? || wd =~ /udon|world/i ? 'ワールド向けギミック' : 'ツール'] += 2.5
  end
  # 対応データは「本体のツール」と区別する: 名前に対象アバターがあるか、プログラムを含まない
  pt['衣装対応データ'] = 0 if pt['衣装対応データ'].positive? && own !~ /profile|プロファイル/i && avatars_in([fn, r['asset']].join(' / ')).empty? && own !~ /Outfit\s*Retargeting/i
  (pt['衣装対応データ'] += 6) if pt['衣装対応データ'].positive?
  cat, best = pt.max_by { _2 }; cat = 'その他' if best.to_f < 2.5

  # 対応アバター: 名前・商品名・タグ・種類（バリエーション）＝強い根拠 / 説明文の「対応アバター」欄と中身のプレハブ名＝補助
  av = avatars_in([fn, r['asset'], r['aroot'].to_s.split('/')[1..]].flatten.compact.join(' / '))
  unless web.empty?
    av |= avatars_in([title, *tags].join(' / ')) if web['src'] == 'booth'
    vs = Array(web['vars']); av |= avatars_in(vs.join(' / '))
    av |= avatars_in(web['sec'].to_s) if av.size != 1 || cat != '衣装対応データ'
  end
  # 名前にアバターが書いてある（＝そのアバター用のファイル）ときは、商品全体の対応一覧より優先する
  nm = avatars_in([fn, r['asset']].join(' / ')); nm.delete('ミルク') if avatars_in(fn).include?('ミルク Re')
  av = nm unless nm.empty?
  if av.empty? && !%w[ワールドアセット ワールド向けギミック ツール シェーダー].include?(cat)
    av = avatars_in(Array(sig['prefabs']).join(' / '), weak: true); av |= avatars_in(Array(sig['dirs']).join(' / '), weak: true)
  end
  av = [] if %w[ワールドアセット ワールド向けギミック シェーダー].include?(cat)
  av = av.first(1) if cat == 'アバター本体' && av.size > 1 && !nm.empty?
  # 本体なのに辞書に無いアバターは、アセット名をアバター名にする（アバター別の絞り込みに出すため）
  av = [r['asset'].to_s.empty? ? web_clean(fn) : r['asset']] if cat == 'アバター本体' && av.empty?
  rel = av.empty? ? '' : cat == 'アバター本体' ? '本体' : av.size == 1 ? '専用' : '対応'
  rel = '対応' if rel == '専用' && "#{title} #{web['sec']}" =~ /共通素体|対応ギミック|汎用/ && av == ['こまど共通素体']
  rel = '対応' if rel == '専用' && av == ['こまど共通素体']
  { 'category' => cat, 'avatars' => av.join(', '), 'rel' => rel, 'atags' => tags.reject { _1 =~ /\A(VRChat|VRC)\z/i }.first(20).map { _1.tr(',', ' ') }.join(', ') }
end

def save_class(db, r)
  return if r['cman'].to_i == 1
  c = classify_row(r)
  db.execute('UPDATE packages SET category=?, avatars=?, rel=?, atags=? WHERE id=?', [c['category'], c['avatars'], c['rel'], c['atags'], r['id']]); r.merge!(c)
end
def sig_key(r) = "#{SIG_VER}:#{r['size']}:#{r['mtime']}"
def web_key(r) = "#{WEB_VER}:#{web_queries(r).join('|')}"

# 中身の特徴をまだ読んでいないものを limit 件ずつ読み、判定して保存
def cls_scan(limit)
  todo = libs.flat_map { |l| (db = open_db(l)) ? db.execute('SELECT * FROM packages WHERE missing=0').map { [l, db, clean(_1)] } : [] }.reject { |_, _, r| r['sigm'] == sig_key(r) }
  n = [todo.size, limit].min
  todo.first(n).each_with_index do |(_, db, r), i|
    prog('ファイル構造の解析', i + 1, n, r['path'], '解析', force: true)
    sig = begin
      read_sig(r['path']) { |p| prog('ファイル構造の解析', i + 1, n, r['path'], '解析', p: p) }
    rescue StandardError, NoMemoryError => e
      plog('classify', "中身を読めません：#{r['name']}　#{e.message}", 'er'); {}
    end
    r['sig'] = JSON.generate(sig); r['sigm'] = sig_key(r)
    db.execute('UPDATE packages SET sig=?, sigm=? WHERE id=?', [r['sig'], r['sigm'], r['id']])
    save_class(db, r); plog('classify', "分類：#{r['name']} → #{r['category']}#{r['avatars'].to_s.empty? ? '' : "（#{r['avatars']}）"}")
  end
  todo.size - n
end
# Web でまだ調べていないもの（同じ検索語のものは1つにまとめる）
def cls_pending(force)
  rows = libs.flat_map { |l| (db = open_db(l)) ? db.execute('SELECT * FROM packages WHERE missing=0').map { clean(_1).merge('lib' => l['key']) } : [] }
  rows.reject { |r| r['cman'].to_i == 1 || web_queries(r).empty? || (!force && r['webm'] == web_key(r)) }
      .group_by { web_key(_1) }.map { |_, g| { 'name' => g[0]['name'], 'queries' => web_queries(g[0]), 'ids' => g.map { |r| "#{r['lib']}:#{r['id']}" } } }
end
# Web の候補を照合して保存し、判定し直す。done=false（通信できなかった）のものは「検索済み」にしない
def cls_apply(ids, cands)
  res = nil
  ids.each do |k|
    lk, id = k.split(':'); l = find(lk) or next; db = open_db(l) or next
    r = clean(db.get_first_row('SELECT * FROM packages WHERE id=?', [id.to_i]) || {}); next if r.empty?
    qs = web_queries(r); c, s = cands.map { [_1, web_score(r, _1, qs)] }.max_by { _2 }
    hit = c && s >= 0.6 ? c.slice('src', 'id', 'name', 'url', 'cat', 'tags', 'vars', 'sec', 'shop').merge('score' => s.round(2)) : nil
    hit['desc'] = c['desc'].to_s[0, 300] if hit
    r['web'] = hit ? JSON.generate(hit) : ''; r['webm'] = web_key(r)
    db.execute('UPDATE packages SET web=?, webm=? WHERE id=?', [r['web'], r['webm'], r['id']]); save_class(db, r)
    plog('classify', "#{hit ? "一致：#{r['name']} → #{hit['name']}" : "一致なし：#{r['name']}"} → #{r['category']}#{r['avatars'].to_s.empty? ? '' : "（#{r['avatars']}）"}")
    res ||= hit
  end
  res
end
