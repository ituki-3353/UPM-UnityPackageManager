// 配置先: Assets/Editor/UPM/UPMBridge.cs
// UPMアプリが出力する data/index.json（全パッケージ）と data/lists.json（UPMで作成した Unity用リスト）を読み込むだけ（通信なし・アプリ起動不要）。
// UPMから自動導入した場合は index.json のパスも自動設定されます（手動導入時のみ指定）。Importの履歴は同フォルダの journal.jsonl に追記されます。
// 「中身」で .unitypackage 内のアセット一覧を読み、プロジェクトとの差分（新規 / 更新 / 別の場所に既存 / パス競合）を確認できます。
// チェックしたパッケージは表示順に1件ずつ一括インポートします（スクリプトのコンパイル完了を待って次へ進みます）。
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using UnityEditor;
using UnityEngine;

public class UPMBridge : EditorWindow
{
    [Serializable] class Item { public string lib, name, fname, version, parent_name, path, tags, memo; public int id, missing; public long size, mtime; } // name=アセット名（Unitypackageから読み取り。無ければファイル名）、fname=ファイル名
    [Serializable] class Res { public Item[] items; }
    [Serializable] class UList { public string name; public string[] paths; }
    [Serializable] class LRes { public UList[] lists; }

    // state: 0=新規 1=更新(同じGUID・同じ場所) 2=別の場所に既存(同じGUID) 3=パス競合(同じパスに別GUID)
    class Entry { public string guid, path, at; public int state; }
    class Contents { public long stamp; public List<Entry> entries = new List<Entry>(); public string error; public int[] n = new int[4]; public Vector2 sc; public bool diffOnly; }

    const string Key = "UPM_INDEX_PATH", KeySort = "UPM_SORT", KeyHide = "UPM_HIDE_MISSING", KeyDup = "UPM_DUP_ONLY", KeySrc = "UPM_SRC", KeyInter = "UPM_INTERACTIVE";
    static readonly string[] SortNames = { "名前順", "サイズ大きい順", "新しい順", "リスト順" };
    static readonly string[] StateNames = { "新規", "更新", "別の場所に既存", "パス競合" };
    static readonly string[] StateColors = { "#6c6", "#aaa", "#fc6", "#f66" };
    const string AllTags = "すべてのタグ", AllPkgs = "すべてのパッケージ";

    string indexPath, q = "", status = ""; Vector2 sc;
    List<Item> items = new List<Item>(); Dictionary<string, Item> byPath = new Dictionary<string, Item>();
    UList[] lists = new UList[0]; string[] srcNames = { AllPkgs }; int src;
    string[] tagList = { AllTags }; int tagIdx, sort; bool hideMissing = true, dupOnly, interactive = true;
    Dictionary<string, int> dupCount = new Dictionary<string, int>();
    HashSet<string> check = new HashSet<string>(), opened = new HashSet<string>();
    static readonly Dictionary<string, Contents> cache = new Dictionary<string, Contents>();
    DateTime loadedStamp, listsStamp;

    [MenuItem("Tools/UPM UnityPackage Manager")]
    static void Open() { GetWindow<UPMBridge>("UPM"); }

    public static string IndexPath()
    {
        var p = EditorPrefs.GetString(Key, "");
        if (string.IsNullOrEmpty(p)) // UPMが自動導入時に書き出したパスを使用
        {
            var f = Path.Combine(Application.dataPath, "Editor", "UPM", "upm_index_path.txt");
            if (File.Exists(f)) p = File.ReadAllText(f).Trim();
        }
        return p;
    }
    string ListsPath() { return string.IsNullOrEmpty(indexPath) ? "" : Path.Combine(Path.GetDirectoryName(indexPath), "lists.json"); }

    void OnEnable()
    {
        sort = EditorPrefs.GetInt(KeySort, 0); hideMissing = EditorPrefs.GetBool(KeyHide, true); dupOnly = EditorPrefs.GetBool(KeyDup, false);
        interactive = EditorPrefs.GetBool(KeyInter, true);
        indexPath = IndexPath();
        UPMImportQueue.Changed += OnQueue;
        Load();
    }
    void OnDisable() { UPMImportQueue.Changed -= OnQueue; }
    void OnQueue() { if (!UPMImportQueue.Busy) Reevaluate(); Repaint(); }
    void OnFocus()
    {
        if (string.IsNullOrEmpty(indexPath) || !File.Exists(indexPath)) return;
        var lp = ListsPath();
        if (File.GetLastWriteTime(indexPath) != loadedStamp || (File.Exists(lp) ? File.GetLastWriteTime(lp) : default(DateTime)) != listsStamp) Load();
        else Reevaluate();
    }

    static string Norm(string p) { return (p ?? "").Replace('\\', '/').ToLowerInvariant(); }
    static string DupKey(Item i) { return i.fname.ToLowerInvariant() + "|" + i.size; }
    static string Size(long b) { return b > 1048576 ? (b / 1048576f).ToString("0.0") + " MB" : (b / 1024) + " KB"; }

    void Load()
    {
        items.Clear(); dupCount.Clear(); byPath.Clear();
        if (string.IsNullOrEmpty(indexPath) || !File.Exists(indexPath)) { status = "index.json を指定してください（UPMの data フォルダ内）"; return; }
        try
        {
            items.AddRange(JsonUtility.FromJson<Res>(File.ReadAllText(indexPath)).items ?? new Item[0]);
            loadedStamp = File.GetLastWriteTime(indexPath);
            foreach (var i in items) { Fix(i); byPath[Norm(i.path)] = i; }
            foreach (var i in items.Where(i => i.missing == 0)) { var k = DupKey(i); dupCount[k] = dupCount.TryGetValue(k, out var n) ? n + 1 : 1; }
            var cur = tagIdx < tagList.Length ? tagList[tagIdx] : AllTags;
            tagList = new[] { AllTags }.Concat(items.SelectMany(i => i.tags.Split(',')).Select(t => t.Trim()).Where(t => t.Length > 0)
                .Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(t => t, StringComparer.OrdinalIgnoreCase)).ToArray();
            tagIdx = Math.Max(0, Array.IndexOf(tagList, cur));
            status = items.Count + " packages";
        }
        catch (Exception e) { status = "読み込み失敗: " + e.Message; }
        LoadLists();
        Reevaluate();
    }

    void LoadLists()
    {
        lists = new UList[0]; listsStamp = default(DateTime);
        var lp = ListsPath();
        try
        {
            if (File.Exists(lp))
            {
                lists = (JsonUtility.FromJson<LRes>(File.ReadAllText(lp)).lists ?? new UList[0]).Where(l => l != null && !string.IsNullOrEmpty(l.name)).ToArray();
                foreach (var l in lists) l.paths = l.paths ?? new string[0];
                listsStamp = File.GetLastWriteTime(lp);
            }
        }
        catch (Exception e) { status += "  / lists.json 読み込み失敗: " + e.Message; }
        srcNames = new[] { AllPkgs }.Concat(lists.Select(l => "リスト: " + l.name + " (" + l.paths.Length + ")")).ToArray();
        var saved = EditorPrefs.GetString(KeySrc, "");
        src = Math.Max(0, Array.FindIndex(lists, l => l.name == saved) + 1);
    }

    static void Fix(Item i)
    {
        i.tags = i.tags ?? ""; i.memo = i.memo ?? ""; i.version = i.version ?? ""; i.parent_name = i.parent_name ?? "";
        if (string.IsNullOrEmpty(i.fname)) i.fname = Path.GetFileNameWithoutExtension(i.path ?? "");
        if (string.IsNullOrEmpty(i.name)) i.name = i.fname;
    }
    int Dups(Item i) { return i.missing == 0 && dupCount.TryGetValue(DupKey(i), out var n) ? n : 0; }

    // 表示元: すべて / 選択中のリスト（UPM未登録のパスもファイル情報から表示）
    IEnumerable<Item> Source()
    {
        if (src == 0 || src > lists.Length) return items;
        return lists[src - 1].paths.Select(p =>
        {
            if (byPath.TryGetValue(Norm(p), out var it)) return it;
            var fi = new FileInfo(p); var ok = fi.Exists;
            var x = new Item { name = Path.GetFileNameWithoutExtension(p), path = p, missing = ok ? 0 : 1, size = ok ? fi.Length : 0, memo = "（UPM未登録）" };
            Fix(x); return x;
        });
    }

    IEnumerable<Item> View()
    {
        var tag = tagIdx > 0 ? tagList[tagIdx] : null;
        var v = Source().Where(it =>
            (!hideMissing || it.missing == 0) &&
            (!dupOnly || Dups(it) > 1) &&
            (q.Length == 0 || (it.name + " " + it.fname + " " + it.tags + " " + it.memo).IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0) &&
            (tag == null || it.tags.Split(',').Any(t => string.Equals(t.Trim(), tag, StringComparison.OrdinalIgnoreCase))));
        switch (sort)
        {
            case 1: return v.OrderByDescending(i => i.size);
            case 2: return v.OrderByDescending(i => i.mtime);
            case 3: return v;
            default: return v.OrderBy(i => i.name, StringComparer.OrdinalIgnoreCase);
        }
    }

    public static void Journal(string name)
    {
        var ip = IndexPath(); if (string.IsNullOrEmpty(ip)) return;
        var line = "{\"ts\":\"" + DateTime.UtcNow.ToString("o") + "\",\"action\":\"import\",\"detail\":\"" + name.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"}\n";
        try { File.AppendAllText(Path.Combine(Path.GetDirectoryName(ip), "journal.jsonl"), line); } catch { }
    }

    // ---------- .unitypackage の中身（gzip + tar の <guid>/pathname を読む） ----------
    static Contents GetContents(string file, bool read)
    {
        var k = Norm(file);
        if (!read) return cache.TryGetValue(k, out var hit) ? hit : null; // 描画中は再読込しない
        long st = File.Exists(file) ? File.GetLastWriteTimeUtc(file).Ticks : 0;
        if (cache.TryGetValue(k, out var c) && c.stamp == st) return c;
        c = ReadContents(file); c.stamp = st; Evaluate(c); cache[k] = c; return c;
    }

    static Contents ReadContents(string file)
    {
        var c = new Contents();
        try
        {
            using (var fs = File.OpenRead(file))
            using (var gz = new GZipStream(fs, CompressionMode.Decompress))
            {
                var h = new byte[512]; string longName = null; int n = 0; float total = Math.Max(1, fs.Length);
                while (ReadFull(gz, h, 512))
                {
                    if (h.All(b => b == 0)) break;
                    var name = longName ?? Str(h, 0, 100); longName = null;
                    var prefix = Str(h, 345, 155);
                    if (prefix.Length > 0 && Encoding.ASCII.GetString(h, 257, 5) == "ustar") name = prefix + "/" + name;
                    long size = Oct(h, 124, 12), pad = (512 - size % 512) % 512; var type = (char)h[156];
                    if (name.StartsWith("./")) name = name.Substring(2);
                    if (type == 'L' && size < 65536)
                    {
                        var b = new byte[size]; ReadFull(gz, b, (int)size); longName = Encoding.UTF8.GetString(b).TrimEnd('\0'); Skip(gz, pad); continue;
                    }
                    if (name.EndsWith("/pathname") && size < 65536)
                    {
                        var b = new byte[size]; ReadFull(gz, b, (int)size); Skip(gz, pad);
                        var p = Encoding.UTF8.GetString(b).Split('\n')[0].Trim();
                        if (p.Length > 0) c.entries.Add(new Entry { guid = name.Substring(0, name.IndexOf('/')), path = p });
                    }
                    else Skip(gz, size + pad);
                    if ((++n & 31) == 0 && EditorUtility.DisplayCancelableProgressBar("UPM", "中身を読み込み中: " + Path.GetFileName(file), fs.Position / total))
                    { c.error = "読み込みを中止しました（途中まで表示）"; break; }
                }
            }
        }
        catch (Exception e) { c.error = "読み込み失敗: " + e.Message; }
        finally { EditorUtility.ClearProgressBar(); }
        c.entries.Sort((a, b) => string.CompareOrdinal(a.path, b.path));
        return c;
    }

    static bool ReadFull(Stream s, byte[] b, int len)
    {
        int o = 0; while (o < len) { int r = s.Read(b, o, len - o); if (r <= 0) return false; o += r; }
        return true;
    }
    static readonly byte[] skipBuf = new byte[81920];
    static void Skip(Stream s, long len)
    {
        while (len > 0) { int r = s.Read(skipBuf, 0, (int)Math.Min(skipBuf.Length, len)); if (r <= 0) return; len -= r; }
    }
    static string Str(byte[] b, int off, int len)
    {
        int e = Array.IndexOf(b, (byte)0, off, len); return Encoding.UTF8.GetString(b, off, (e < 0 ? off + len : e) - off);
    }
    static long Oct(byte[] b, int off, int len)
    {
        if ((b[off] & 0x80) != 0) { long v = 0; for (int i = off + 1; i < off + len; i++) v = (v << 8) | b[i]; return v; } // base-256
        long r = 0; int j = off, end = off + len;
        while (j < end && b[j] == ' ') j++;
        for (; j < end && b[j] >= '0' && b[j] <= '7'; j++) r = r * 8 + (b[j] - '0');
        return r;
    }

    // プロジェクトの現状と比較
    static void Evaluate(Contents c)
    {
        c.n = new int[4];
        foreach (var e in c.entries)
        {
            var at = AssetDatabase.GUIDToAssetPath(e.guid);
            if (!string.IsNullOrEmpty(at) && !File.Exists(at) && !Directory.Exists(at)) at = "";
            e.at = at;
            e.state = at.Length > 0 ? (string.Equals(at, e.path, StringComparison.OrdinalIgnoreCase) ? 1 : 2)
                    : (File.Exists(e.path) || Directory.Exists(e.path)) ? 3 : 0;
            c.n[e.state]++;
        }
    }
    static void Reevaluate() { foreach (var c in cache.Values) Evaluate(c); }

    // ---------- GUI ----------
    void OnGUI()
    {
        GUILayout.BeginHorizontal(EditorStyles.toolbar);
        var ns = EditorGUILayout.Popup(src, srcNames, EditorStyles.toolbarPopup, GUILayout.Width(200));
        if (ns != src) { src = ns; EditorPrefs.SetString(KeySrc, src > 0 ? lists[src - 1].name : ""); if (src > 0 && sort == 0) { sort = 3; EditorPrefs.SetInt(KeySort, sort); } }
        q = GUILayout.TextField(q, EditorStyles.toolbarSearchField, GUILayout.MinWidth(80));
        if (GUILayout.Button("index.json指定", EditorStyles.toolbarButton, GUILayout.Width(100)))
        {
            var p = EditorUtility.OpenFilePanel("UPM index.json", "", "json");
            if (!string.IsNullOrEmpty(p)) { indexPath = p; EditorPrefs.SetString(Key, p); Load(); }
        }
        if (GUILayout.Button("更新", EditorStyles.toolbarButton, GUILayout.Width(40))) Load();
        GUILayout.EndHorizontal();

        GUILayout.BeginHorizontal(EditorStyles.toolbar);
        tagIdx = EditorGUILayout.Popup(tagIdx, tagList, EditorStyles.toolbarPopup, GUILayout.Width(140));
        var s = EditorGUILayout.Popup(sort, SortNames, EditorStyles.toolbarPopup, GUILayout.Width(110));
        if (s != sort) { sort = s; EditorPrefs.SetInt(KeySort, sort); }
        var h = GUILayout.Toggle(hideMissing, "欠損を隠す", EditorStyles.toolbarButton, GUILayout.Width(70));
        if (h != hideMissing) { hideMissing = h; EditorPrefs.SetBool(KeyHide, h); }
        var d = GUILayout.Toggle(dupOnly, "重複のみ", EditorStyles.toolbarButton, GUILayout.Width(60));
        if (d != dupOnly) { dupOnly = d; EditorPrefs.SetBool(KeyDup, d); }
        GUILayout.FlexibleSpace();
        GUILayout.EndHorizontal();

        var view = View().ToList();
        var importable = view.Where(i => File.Exists(i.path)).ToList();
        var checkedItems = importable.Where(i => check.Contains(Norm(i.path))).ToList();

        GUILayout.BeginHorizontal(EditorStyles.toolbar);
        if (GUILayout.Button("表示中をすべてチェック", EditorStyles.toolbarButton, GUILayout.Width(130))) foreach (var i in importable) check.Add(Norm(i.path));
        if (GUILayout.Button("チェック解除", EditorStyles.toolbarButton, GUILayout.Width(80))) check.Clear();
        if (GUILayout.Button("チェックの中身を確認", EditorStyles.toolbarButton, GUILayout.Width(120)))
            foreach (var i in checkedItems) { opened.Add(Norm(i.path)); GetContents(i.path, true); }
        GUILayout.FlexibleSpace();
        var inter = GUILayout.Toggle(interactive, new GUIContent("確認ダイアログ", "オン: Unity標準のインポート画面で1件ずつ確認 / オフ: すべてそのままインポート"), EditorStyles.toolbarButton, GUILayout.Width(90));
        if (inter != interactive) { interactive = inter; EditorPrefs.SetBool(KeyInter, inter); }
        GUI.enabled = checkedItems.Count > 0;
        if (GUILayout.Button("チェックした " + checkedItems.Count + " 件をインポート", EditorStyles.toolbarButton, GUILayout.Width(170)))
        {
            var msg = string.Join("\n", checkedItems.Take(30).Select((i, n) => (n + 1) + ". " + i.name)) + (checkedItems.Count > 30 ? "\n…ほか " + (checkedItems.Count - 30) + " 件" : "");
            if (EditorUtility.DisplayDialog("UPM 一括インポート", checkedItems.Count + " 件を表示順にインポートします。\n" + (interactive ? "（1件ずつインポート画面が開きます）" : "（確認なしでインポートします）") + "\n\n" + msg, "インポート", "キャンセル"))
            { UPMImportQueue.Enqueue(checkedItems.Select(i => i.path), interactive); check.Clear(); }
        }
        GUI.enabled = true;
        GUILayout.EndHorizontal();

        if (UPMImportQueue.Total > 0)
        {
            GUILayout.BeginHorizontal("box");
            var done = UPMImportQueue.Total - UPMImportQueue.Pending.Count;
            GUILayout.Label("インポート中 " + done + " / " + UPMImportQueue.Total + "  " + Path.GetFileNameWithoutExtension(UPMImportQueue.Current) + (EditorApplication.isCompiling ? "  （コンパイル待ち）" : ""), EditorStyles.boldLabel);
            if (GUILayout.Button("残りを中止", GUILayout.Width(80))) UPMImportQueue.Cancel();
            GUILayout.EndHorizontal();
        }

        sc = GUILayout.BeginScrollView(sc);
        foreach (var it in view) Row(it);
        GUILayout.EndScrollView();
        GUILayout.Label(status + (src > 0 ? "  /  " + lists[src - 1].name : "") + (view.Count != items.Count ? "  /  表示 " + view.Count : "") + (check.Count > 0 ? "  /  チェック " + checkedItems.Count : ""), EditorStyles.miniLabel);
    }

    void Row(Item it)
    {
        var k = Norm(it.path); bool exists = File.Exists(it.path); var c = exists ? GetContents(it.path, false) : null;
        GUILayout.BeginHorizontal("box");
        GUI.enabled = exists;
        var ck = GUILayout.Toggle(check.Contains(k), GUIContent.none, GUILayout.Width(16), GUILayout.Height(30));
        if (ck) check.Add(k); else check.Remove(k);
        GUI.enabled = true;
        GUILayout.BeginVertical();
        var n = Dups(it); var badge = "";
        if (c != null && c.entries.Count > 0) badge = c.n[0] == 0 ? "   [導入済み]" : c.n[0] < c.entries.Count ? "   [一部導入済み]" : "";
        GUILayout.Label(it.name + (it.version.Length > 0 ? "  v" + it.version : "") + (it.parent_name.Length > 0 ? "   [DLC: " + it.parent_name + "]" : "") + (n > 1 ? "   [重複×" + n + "]" : "") + (it.missing != 0 || !exists ? "   [見つかりません]" : "") + badge, EditorStyles.boldLabel);
        GUILayout.Label((it.fname != it.name ? it.fname + ".unitypackage  " : "") + Size(it.size) + "  " + it.tags + "  " + it.memo, EditorStyles.miniLabel);
        GUILayout.EndVertical();
        GUI.enabled = exists;
        var isOpen = opened.Contains(k);
        if (GUILayout.Button(isOpen ? "閉じる" : "中身", GUILayout.Width(50), GUILayout.Height(30)))
        { if (isOpen) opened.Remove(k); else { opened.Add(k); GetContents(it.path, true); } GUIUtility.ExitGUI(); }
        if (GUILayout.Button(new GUIContent("Import", it.path), GUILayout.Width(70), GUILayout.Height(30)))
            UPMImportQueue.Enqueue(new[] { it.path }, true);
        GUI.enabled = true;
        GUILayout.EndHorizontal();
        if (isOpen && exists) DrawContents(it, GetContents(it.path, true));
    }

    static GUIStyle rich;
    void DrawContents(Item it, Contents c)
    {
        if (rich == null) rich = new GUIStyle(EditorStyles.miniLabel) { richText = true };
        GUILayout.BeginVertical("helpbox");
        if (c.error != null) EditorGUILayout.HelpBox(c.error, MessageType.Warning);
        GUILayout.BeginHorizontal();
        GUILayout.Label("アセット " + c.entries.Count + "  /  " + string.Join("  ", Enumerable.Range(0, 4).Where(i => c.n[i] > 0).Select(i => "<color=" + StateColors[i] + ">" + StateNames[i] + " " + c.n[i] + "</color>")), rich);
        GUILayout.FlexibleSpace();
        c.diffOnly = GUILayout.Toggle(c.diffOnly, "新規以外のみ", GUILayout.Width(90));
        GUILayout.EndHorizontal();
        if (c.n[3] > 0) EditorGUILayout.HelpBox("パス競合: 同じ場所に別のアセット(GUID違い)があります。インポートすると別名で追加されるか、競合が起きる可能性があります。", MessageType.Warning);
        var list = c.diffOnly ? c.entries.Where(e => e.state != 0).ToList() : c.entries;
        c.sc = GUILayout.BeginScrollView(c.sc, GUILayout.Height(Mathf.Clamp(list.Count * 15 + 6, 24, 260)));
        foreach (var e in list.Take(2000))
            GUILayout.Label("<color=" + StateColors[e.state] + ">[" + StateNames[e.state] + "]</color> " + e.path + (e.state == 2 ? "   → 現在: " + e.at : ""), rich);
        if (list.Count > 2000) GUILayout.Label("…ほか " + (list.Count - 2000) + " 件", rich);
        GUILayout.EndScrollView();
        GUILayout.EndVertical();
    }
}

// 一括インポートのキュー。ドメインリロード（スクリプトのコンパイル）をまたいでも続行できるよう SessionState に保存
[InitializeOnLoad]
static class UPMImportQueue
{
    const string KQ = "UPM_Q", KBusy = "UPM_Q_BUSY", KTotal = "UPM_Q_TOTAL", KCur = "UPM_Q_CUR";
    static double waitUntil;
    public static event Action Changed;

    static UPMImportQueue()
    {
        AssetDatabase.importPackageCompleted += _ => Done(null);
        AssetDatabase.importPackageCancelled += _ => Done(null);
        AssetDatabase.importPackageFailed += (_, e) => Done(e);
        SessionState.SetBool(KBusy, false); // リロードは直前のインポート完了後に起こるので続きから
        waitUntil = EditorApplication.timeSinceStartup + 1;
        EditorApplication.update += Tick;
    }

    // 各行 "1|パス"（1=確認ダイアログあり / 0=なし）
    static List<string> Raw { get { return SessionState.GetString(KQ, "").Split('\n').Where(s => s.Length > 2).ToList(); } }
    public static List<string> Pending { get { return Raw.Select(s => s.Substring(2)).ToList(); } }
    public static bool Busy { get { return SessionState.GetBool(KBusy, false); } }
    public static int Total { get { return SessionState.GetInt(KTotal, 0); } }
    public static string Current { get { return SessionState.GetString(KCur, ""); } }
    static void Save(List<string> l) { SessionState.SetString(KQ, string.Join("\n", l)); }

    public static void Enqueue(IEnumerable<string> paths, bool interactive)
    {
        var add = paths.Select(p => (interactive ? "1|" : "0|") + p).ToList(); var l = Raw; l.AddRange(add); Save(l);
        SessionState.SetInt(KTotal, Total + add.Count);
        Changed?.Invoke();
    }
    public static void Cancel() { Save(new List<string>()); if (!Busy) Finish(); Changed?.Invoke(); }
    static void Finish() { SessionState.SetInt(KTotal, 0); SessionState.SetString(KCur, ""); }

    static void Done(string err)
    {
        if (err != null) Debug.LogError("[UPM] インポート失敗: " + Current + "\n" + err);
        SessionState.SetBool(KBusy, false);
        waitUntil = EditorApplication.timeSinceStartup + 1; // コンパイル開始を待つ
        Changed?.Invoke();
    }

    static void Tick()
    {
        if (Busy || EditorApplication.timeSinceStartup < waitUntil || EditorApplication.isCompiling || EditorApplication.isUpdating) return;
        var l = Raw;
        if (l.Count == 0) { if (Total != 0) { Finish(); Changed?.Invoke(); } return; }
        var inter = l[0][0] == '1'; var p = l[0].Substring(2); l.RemoveAt(0); Save(l); SessionState.SetString(KCur, p);
        if (!File.Exists(p)) { Debug.LogWarning("[UPM] ファイルが見つかりません: " + p); Changed?.Invoke(); return; }
        SessionState.SetBool(KBusy, true); Changed?.Invoke();
        UPMBridge.Journal(Path.GetFileNameWithoutExtension(p));
        AssetDatabase.ImportPackage(p, inter);
        if (!inter && Busy) { SessionState.SetBool(KBusy, false); waitUntil = EditorApplication.timeSinceStartup + 1; } // 確認なしは同期処理
    }
}
