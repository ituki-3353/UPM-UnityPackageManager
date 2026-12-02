// 自動分類用の Web 検索（BOOTH → 見つからなければ GitHub）。送るのは検索語（パッケージの名前）だけ
// Google などの検索結果ページは robots.txt で自動取得が禁じられているため使わない
const UA = 'UPM-UnityPackageManager/0.3'; // ブラウザーを装わず、アプリ名で名乗る
const sleep = ms => new Promise(r => setTimeout(r, ms));
const dec = s => String(s || '').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const norm = s => String(s || '').normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
const last = {}; // ホストごとに間隔を空ける（BOOTH 1.2 秒 / GitHub 6.5 秒 = 未認証の上限 10 回/分）
async function get(fetchFn, url, gap, json) {
  const h = new URL(url).host, w = (last[h] || 0) + gap - Date.now(); if (w > 0) await sleep(w);
  last[h] = Date.now();
  const r = await fetchFn(url, { headers: { 'User-Agent': UA, 'Accept-Language': 'ja', Accept: json ? 'application/json' : 'text/html' }, signal: AbortSignal.timeout(20000) });
  last[h] = Date.now();
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`HTTP ${r.status} (${h})`);
  return json ? r.json() : r.text();
}
// 説明文の「対応アバター」の部分だけを取り出す（見出しの行から、空行2つ・次の見出し・25 行まで）
function section(desc) {
  const ls = String(desc || '').split(/\r?\n/), out = [];
  for (let i = 0; i < ls.length; i++) {
    if (!/対応(アバター|素体|モデル|キャラ|3D)|対応一覧|対応衣装アバター|Supported? avatars?|Compatible/i.test(ls[i]) || /非対応|未対応/.test(ls[i])) continue;
    let blank = 0;
    for (let k = i; k < ls.length && k < i + 25; k++) {
      const t = ls[k].trim();
      if (!t) { if (++blank >= 2 && k > i + 2) break; continue; }
      if (k > i + 1 && /^[■◆●【▼◇▽#]/.test(t) && !/対応/.test(t)) break;
      blank = 0; if (!/非対応|未対応|使用(シェーダ|素材)|クレジット/.test(t)) out.push(t);
    }
    break;
  }
  return out.join('\n').slice(0, 1500);
}
const cache = new Map();
async function boothSearch(f, q) {
  if (cache.has(q)) return cache.get(q);
  const t = await get(f, 'https://booth.pm/ja/search/' + encodeURIComponent(q), 1200, false) || '';
  const r = [...t.matchAll(/<li class="item-card[^>]*?data-product-brand="([^"]*)"[^>]*?data-product-id="(\d+)"[^>]*?data-product-name="([^"]*)"/g)].slice(0, 20).map(m => ({ sub: dec(m[1]), id: m[2], name: dec(m[3]) }));
  cache.set(q, r); return r;
}
async function boothItem(f, id) {
  const k = 'i' + id; if (cache.has(k)) return cache.get(k);
  const d = await get(f, `https://booth.pm/ja/items/${id}.json`, 1200, true);
  const r = d && { src: 'booth', id: String(id), name: d.name, url: d.url || `https://booth.pm/ja/items/${id}`, cat: d.category?.name || '', tags: (d.tags || []).map(x => x.name),
    vars: (d.variations || []).map(x => x.name).filter(Boolean).slice(0, 80), shop: d.shop?.name || '', sub: d.shop?.subdomain || '', desc: String(d.description || '').slice(0, 6000), sec: section(d.description) };
  cache.set(k, r); return r;
}
// queries: 検索語（優先順）、author: フォルダー名（作者名のことが多い。候補の並べ替えに使う）
async function lookup(fetchFn, queries) {
  const out = [], seen = new Set();
  for (const q of queries) {
    const nq = norm(q), rs = await boothSearch(fetchFn, q);
    const sc = c => { const n = norm(c.name); return (n.includes(nq) ? 2 : 0) + (n === nq ? 1 : 0); };
    const top = rs.map((c, i) => ({ c, s: sc(c) - i * 0.01 })).sort((a, b) => b.s - a.s).slice(0, 2);
    for (const { c } of top) { if (seen.has(c.id)) continue; seen.add(c.id); const it = await boothItem(fetchFn, c.id); if (it) out.push(it); }
    if (top[0] && top[0].s >= 1.9) break; // 商品名に検索語が入っていれば、残りの検索語は調べない
  }
  if (!out.some(c => queries.some(q => norm(c.name).includes(norm(q))))) {
    const q = queries.find(x => /^[\x20-\x7e]{4,}$/.test(x));
    if (q) try {
      const d = await get(fetchFn, 'https://api.github.com/search/repositories?per_page=3&q=' + encodeURIComponent(q + ' in:name'), 6500, true);
      for (const x of d?.items || []) out.push({ src: 'github', id: x.full_name, name: x.name, url: x.html_url, cat: '', tags: x.topics || [], vars: [], shop: x.owner?.login || '', sub: '', desc: x.description || '', sec: '' });
    } catch {} // GitHub は補助。失敗しても BOOTH の結果だけで続ける
  }
  return out;
}
module.exports = { lookup, section };
