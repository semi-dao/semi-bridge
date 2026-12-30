// 此刻牆（報紙化）· 真資料餵送器（工單E）
//
// WallPaperDataFeed.build() → WallPaperData：七槽照「資料源地圖」
// 取真實資料，每槽獨立 try-catch → null（D1 降級，禁空殼）。
//
// 資料源（地圖已查證）：
//  1. hero：brain_container.asset_index file_path LIKE '%農場日記%' 最新
//     content_text（剝 [資料夾:…] 前導行 → H1 標題 → 首個 ## 段落前 3 句）；
//     頁數＝## 段數、字數＝content_text 長度；IG 草稿首句＝同日
//     晨間拾穗 IG 草稿（IG待發佈素材匣/草稿 最新）；附圖＝同日日期前後
//     最新照片紀錄（folder_origin root 拼絕對路徑，exists 才給）。
//  2. door：yingbenbu-today-tasks.json（DATA 碟優先、必 timeout；讀不到
//     → null）＋ brain_container.projects 最新 active → planTitle。
//  3. clock：同 tasks JSON 未完成 items 的 dueAt（未來 → 倒數天數）、
//     time（帶時刻待辦小字）。
//  4. mini：now_content.pickRecentRealDreams / pickRecentReflections
//     （與 _rescan 同管道，直接複用）。
//  5. mind：晨間拾穗（晨間內容 最新）讀經心得段 → question／answerLines。
//  6. soul：life_tree_dreams（LifeTreeStore）最新 conclusion →
//     soulTitle；同日晨間拾穗聖經金句 → soulVerse。
//  7. bridge：「書籍」＝asset_index 中「同目錄同時有 document 又有 image」
//     的資料夾（圖文嵌入標籤的檔案群）。規則（2026-12-12 實測）：
//     (folder_root, dirname) 分組、document≥1 且 image≥3、排除目錄段含
//     「備份/訓練集/node_modules」、排除 Downloads 根、排除純日期結尾
//     目錄名；書名＝目錄最後一段；預覽圖＝該書目錄 image 隨機一張
//     （Random() 每次 build 隨機）；取 top 5（圖多者先），不足 5 就給
//     現有數（卡自動畫空框）。全失敗 → null 走 D1 佔位。
//
// 純函數（獨立可測）：stripFolderPrefix / titleFromH1 / firstLines /
// countdownDays / sortNewest。
//
// 鐵則：每槽 try-catch → null；IO 必帶 timeout；fail-open 永不炸牆。
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../../../services/brain_container/brain_database.dart';
import '../../../services/life_tree/life_tree_store.dart';
import '../../../services/now/now_content.dart';
import 'wall_paper_data.dart';

/// 七槽真資料餵送器。
class WallPaperDataFeed {
  WallPaperDataFeed._();

  /// 一次性組裝七槽。任一槽失敗 → 該槽 null（D1），不影響其他槽。
  static Future<WallPaperData> build() async {
    // [12-09 工單F] 全文伴行 sink：各 builder 順路把全文放進來，
    // 只在靜讀彈窗出現（不上磚面）。
    final sink = <String, String>{};
    final hero = await _buildHero(sink: sink);
    final door = await _buildDoor(sink: sink);
    final clock = await _buildClock(sink: sink);
    final mini = _buildMini(sink: sink);
    final mind = await _buildMind(sink: sink);
    final soul = await _buildSoul(sink: sink);
    final bridge = _buildBridge(); // 書目錄掃描（asset_index 圖文群）
    return WallPaperData(
      hero: hero,
      door: door,
      clock: clock,
      mini: mini,
      mind: mind,
      soul: soul,
      bridge: bridge,
      fullTexts: sink,
    );
  }

  // -----------------------------------------------------------------------
  // 1. hero 水流槽
  // -----------------------------------------------------------------------
  static Future<HeroSlot?> _buildHero({Map<String, String>? sink}) async {
    String? diaryText;
    String? diaryFilePath;
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db == null) return null;
      final rows = db.select(
        "SELECT content_text, file_modified, file_path FROM asset_index "
        "WHERE file_path LIKE '%農場日記%' "
        "ORDER BY file_modified DESC LIMIT 1",
      );
      if (rows.isEmpty) return null;
      diaryText = rows.first['content_text'] as String? ?? '';
      diaryFilePath = rows.first['file_path'] as String?;
      if (diaryText.isEmpty) return null;
    } catch (_) {
      return null;
    }

    // ── 標題／內文／字數／頁數／地點 ──
    final stripped = stripFolderPrefix(diaryText);
    // 實測（2026-12-09）：db content_text 的前綴行含檔名尾巴，且本文
    // 直接以 H2 起頭（H1 只存在於磁碟原稿）。H1 取不到 → 用檔名日期
    // 合成「今日農場日記｜2026-12-08（週二）」。
    final h1 = titleFromH1(stripped);
    final heroTitle = h1 != null
        ? _heroTitleFromH1(h1)
        : _heroTitleFromFilePath(diaryFilePath);
    final bodyLines = firstLinesAfterFirstH2(stripped, 3);
    final wordCount = diaryText.length;
    final pageCount = _h2Count(stripped);
    final place = _placeFromText(stripped);

    // ── IG 草稿首句（同日晨間拾穗 IG 草稿）＋附圖 ──
    String? igFirst;
    String? imagePath;
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db != null) {
        final rows = db.select(
          "SELECT content_text FROM asset_index "
          "WHERE file_path LIKE '%IG待發佈素材匣/草稿%' "
          "ORDER BY file_modified DESC LIMIT 1",
        );
        if (rows.isNotEmpty) {
          final t = rows.first['content_text'] as String? ?? '';
          igFirst = _igDraftFirstLine(t);
        }
        // 附圖：同日（或最近）照片紀錄——asset_index image 最新一筆，
        // folder_root 拼絕對路徑；檔在才給（渲染端另有 exists 防護）。
        final imgs = db.select(
          "SELECT file_path, folder_root FROM asset_index "
          "WHERE asset_kind = 'image' "
          "AND file_path LIKE '%01_現況紀錄/照片紀錄%' "
          "ORDER BY file_modified DESC LIMIT 6",
        );
        for (final im in imgs) {
          final rel = im['file_path'] as String? ?? '';
          final root = im['folder_root'] as String? ?? '';
          final abs = root.endsWith('/') ? '$root$rel' : '$root/$rel';
          if (File(abs).existsSync()) {
            imagePath = abs;
            break;
          }
        }
      }
    } catch (_) {
      // IG 首句/附圖取不到 → null（各欄位 D1）
    }

    // 靜讀全文：整份日記（剝前導列後），只在彈窗出現。
    sink?['hero'] = stripped.trim();
    return HeroSlot(
      title: heroTitle,
      bodyLines: bodyLines.isEmpty ? null : bodyLines,
      diaryWordCount: wordCount,
      place: place,
      pageCount: pageCount,
      imagePath: imagePath,
      igDraftFirstLine: igFirst,
    );
  }

  /// H1「# 🌿 今日農場日記｜2026-12-08（週二）」→「今日農場日記｜2026-12-08（週二）」
  /// （去 emoji 前綴——渲染端 heroTitleBreak 斷行吃中文標點）。
  static String? _heroTitleFromH1(String? h1) {
    if (h1 == null) return null;
    var s = h1.trim();
    // 去 emoji 與空白前綴
    s = s.replaceFirst(RegExp(r'^[^\u4e00-\u9fff\w]+'), '');
    return s.isEmpty ? null : s;
  }

  /// 檔名 fallback：`…/2026-12-08_農場日記.md` →「今日農場日記｜2026-12-08（週二）」。
  /// （db content_text 實測無 H1——H1 只在磁碟原稿，本函式補齊。）
  static String? _heroTitleFromFilePath(String? filePath) {
    if (filePath == null) return null;
    final m = RegExp(r'(\d{4})-(\d{2})-(\d{2})_農場日記').firstMatch(filePath);
    if (m == null) return null;
    final d = DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!),
        int.parse(m.group(3)!));
    const weekCn = ['一', '二', '三', '四', '五', '六', '日'];
    return '今日農場日記｜'
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'
        '（週${weekCn[d.weekday - 1]}）';
  }

  /// IG 草稿首句：標題行（📱 IG 發想文…）後第一個非空行。
  static String? _igDraftFirstLine(String text) {
    final lines = text.split('\n');
    var seenTitle = false;
    for (final raw in lines) {
      final l = raw.trim();
      if (!seenTitle) {
        if (l.contains('IG 發想文')) seenTitle = true;
        continue;
      }
      if (l.isEmpty) continue;
      if (l.startsWith('#') || l.startsWith('---')) continue;
      return l;
    }
    return null;
  }

  /// 地點：內文關鍵字掃描（苗栗/宜蘭/員山…），無 → null。
  static String? _placeFromText(String text) {
    for (final kw in const ['苗栗', '宜蘭', '員山', '礁溪', '冬山', '三星']) {
      if (text.contains(kw)) return kw;
    }
    return null;
  }

  static int? _h2Count(String text) {
    final ms = RegExp(r'^##\s+', multiLine: true).allMatches(text);
    return ms.isEmpty ? null : ms.length;
  }

  // -----------------------------------------------------------------------
  // 2. door 門槽
  // -----------------------------------------------------------------------
  /// 營本部今日任務 JSON（DATA 碟優先；不存在 → null）。
  static Map<String, dynamic>? _readTasksJson() {
    const path =
        '/Volumes/DATA/農場資料庫/營本部/核心文件/yingbenbu-today-tasks.json';
    try {
      final f = File(path);
      if (!f.existsSync()) return null; // exists 先探（sync 快速失敗）
      final raw = f.readAsStringSync(); // 小檔（<10KB）同步讀安全
      final j = jsonDecode(raw);
      if (j is Map<String, dynamic>) return j;
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<DoorSlot?> _buildDoor({Map<String, String>? sink}) async {
    final tasks = await _readTasksJsonAsync();
    // [12-12] vault 圖：山門世界模型掃描照片（照片＋判讀敘述）。
    final vault = await _doorVaultImage();
    final vaultImagePath = vault.path;
    final vaultNarrative = vault.narrative;
    String? planName;
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db != null) {
        final rows = db.select(
          "SELECT name FROM projects WHERE status = 'active' "
          "ORDER BY updated_at DESC LIMIT 1",
        );
        if (rows.isNotEmpty) planName = rows.first['name'] as String?;
      }
    } catch (_) {
      // projects 讀不到 → planName null
    }

    // 待辦前 2 條（未完成 items title）
    List<String>? todoTop2;
    if (tasks != null) {
      final items = tasks['items'];
      if (items is List) {
        final undone = <String>[];
        for (final it in items) {
          if (it is Map && it['isDone'] != true) {
            final t = (it['title'] as String?)?.trim();
            if (t != null && t.isNotEmpty) undone.add(t);
            if (undone.length >= 2) break;
          }
        }
        todoTop2 = undone;
      }
    }

    // 靜讀全文：今日未完成待辦全列＋山門照片判讀（vault 主場時併呈）。
    // tasks 已在上游讀過（同一次 build 不重讀檔）。
    if (tasks?['items'] is List) {
      final lines = (tasks!['items'] as List)
          .whereType<Map>()
          .where((it) => it['isDone'] != true && (it['title'] as String?)?.trim().isNotEmpty == true)
          .map((it) => '・${(it['title'] as String).trim()}')
          .join('\n');
      if (lines.isNotEmpty) sink?['door'] = lines;
    }
    if (vaultNarrative != null && vaultNarrative.isNotEmpty) {
      final prev = sink?['door'];
      final vn = '【山門掃描】$vaultNarrative';
      sink?['door'] = prev == null || prev.isEmpty ? vn : '$prev\n$vn';
    }

    if (planName == null && (todoTop2 == null || todoTop2.isEmpty)) {
      // [12-12] 任務真相源全空時仍可由 vault 圖撐槽（山門照片＋判讀）。
      if (vaultImagePath == null && vaultNarrative == null) return null;
    }
    return DoorSlot(
      planName: planName,
      todoTop2: (todoTop2 == null || todoTop2.isEmpty) ? null : todoTop2,
      vaultImagePath: vaultImagePath,
      vaultNarrative: vaultNarrative,
    );
  }

  /// 山門世界模型掃描照片（asset_index tags 含「山門」且 asset_kind='image'
  /// 最新一張）：絕對路徑（existsSync 才給）＋該張 summary 剝前導的敘述。
  /// DB 讀不到 → 兩欄 null（卡走原樣 D1）。
  static Future<({String? path, String? narrative})> _doorVaultImage() async {
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db == null) return (path: null, narrative: null);
      final rows = db.select(
        "SELECT file_path, folder_root, summary FROM asset_index "
        "WHERE tags LIKE '%\"山門\"%' AND asset_kind = 'image' "
        "ORDER BY file_modified DESC LIMIT 6",
      );
      // 取前 6 張中第一張實際存在的（路徑＋敘述同張，不錯位）。
      for (final row in rows) {
        final rel = row['file_path'] as String? ?? '';
        final root = row['folder_root'] as String? ?? '';
        final abs = _absPath(root, rel);
        if (rel.isNotEmpty && File(abs).existsSync()) {
          return (path: abs, narrative: narrativeFromSummary(row['summary'] as String?));
        }
      }
      // 全不存在 → 只有敘述（第一張的），路徑 null。
      if (rows.isNotEmpty) {
        return (path: null, narrative: narrativeFromSummary(rows.first['summary'] as String?));
      }
      return (path: null, narrative: null);
    } catch (_) {
      return (path: null, narrative: null);
    }
  }

  /// 讀 tasks JSON（必 timeout：外部碟斷線不卡牆）。
  static Future<Map<String, dynamic>?> _readTasksJsonAsync() async {
    try {
      final j = await Future<Map<String, dynamic>?>(() => _readTasksJson())
          .timeout(const Duration(milliseconds: 800));
      return j;
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------------------
  // 3. clock 鐘擺槽
  // -----------------------------------------------------------------------
  static Future<ClockSlot?> _buildClock({Map<String, String>? sink}) async {
    final tasks = await _readTasksJsonAsync();
    if (tasks == null) return null;
    final items = tasks['items'];
    if (items is! List) return null;

    // 最近未來 dueAt → 倒數天數
    int? days;
    String? countdownLabel;
    DateTime? due;
    for (final it in items) {
      if (it is! Map) continue;
      if (it['isDone'] == true) continue;
      final dueAt = it['dueAt'];
      if (dueAt is! String) continue;
      final d = DateTime.tryParse(dueAt);
      if (d == null) continue;
      if (due == null || d.isBefore(due)) {
        due = d;
        countdownLabel = (it['title'] as String?)?.trim();
      }
    }
    if (due != null) {
      days = wallCountdownDays(due, DateTime.now());
    }

    // 帶時刻待辦（今日最近 time）
    String? timedTodoTime;
    String? timedTodoLabel;
    for (final it in items) {
      if (it is! Map) continue;
      if (it['isDone'] == true) continue;
      final time = it['time'];
      if (time is String && time.trim().isNotEmpty) {
        timedTodoTime = time.trim();
        timedTodoLabel = (it['title'] as String?)?.trim();
        break; // items 依 seq 排序，第一個帶時刻即最近
      }
    }

    if (days == null && timedTodoTime == null) return null;
    return ClockSlot(
      countdownDays: days,
      countdownLabel: countdownLabel,
      timedTodoTime: timedTodoTime,
      timedTodoLabel: timedTodoLabel,
    );
  }

  // -----------------------------------------------------------------------
  // 4. mini 枕邊索引槽（now_content 同管道）
  // -----------------------------------------------------------------------
  static MiniSlot? _buildMini({Map<String, String>? sink}) {
    try {
      final dreamMaps = pickRecentRealDreams(limit: 5); // [12-29 令] 04 心腦主體版：上限 5
      final quietMaps = pickRecentReflections(limit: 5);
      final dreams = dreamMaps
          .map((d) => dreamHeadline(d['conclusion'] as String? ?? ''))
          .toList();
      final quiets = quietMaps
          .map((r) => dreamHeadline(r['conclusion'] as String? ?? ''))
          .toList();
      if (dreams.isEmpty && quiets.isEmpty) return null;
      // 靜讀全文：夢境/反思 conclusion 全文（含日期），彈窗用。
      final buf = StringBuffer();
      for (final d in dreamMaps) {
        buf.writeln('【夢境】${d['createdAt'] ?? ''}\n${d['conclusion'] ?? ''}\n');
      }
      for (final r in quietMaps) {
        buf.writeln('【安靜時刻】${r['createdAt'] ?? ''}\n${r['conclusion'] ?? ''}\n');
      }
      if (buf.toString().trim().isNotEmpty) sink?['mini'] = buf.toString().trim();
      return MiniSlot(
        dreamTitles: dreams.isEmpty ? null : dreams,
        quietTitles: quiets.isEmpty ? null : quiets,
        // [刀1 12-30] 回應入口：id＋全文同序帶出
        dreamIds: [for (final d in dreamMaps) d['id'] as int? ?? 0],
        quietIds: [for (final r in quietMaps) r['id'] as int? ?? 0],
        dreamConclusions: [
          for (final d in dreamMaps) (d['conclusion'] as String? ?? '').trim()
        ],
        quietConclusions: [
          for (final r in quietMaps) (r['conclusion'] as String? ?? '').trim()
        ],
      );
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------------------
  // 5. mind 心腦槽（晨間拾穗讀經心得）
  // -----------------------------------------------------------------------
  static Future<MindSlot?> _buildMind({Map<String, String>? sink}) async {
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db == null) return null;
      final rows = db.select(
        "SELECT content_text FROM asset_index "
        "WHERE file_path LIKE '%晨間內容/%' "
        "ORDER BY file_modified DESC LIMIT 1",
      );
      if (rows.isEmpty) return null;
      final text = stripFolderPrefix(rows.first['content_text'] as String? ?? '');
      final qa = mindQuoteFromReflection(text);
      if (qa == null) return null;
      sink?['mind'] = text.trim(); // 靜讀全文＝晨間拾穗整份
      return MindSlot(
        caption: qa['caption'],
        question: qa['question'],
        answerLines: qa['answerLines'] == null
            ? null
            : (qa['answerLines'] as String).split('\n'),
        meta: qa['meta'],
      );
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------------------
  // 6. soul 靈魂槽（生命樹最新夢結論＋同日晨間拾穗金句）
  // -----------------------------------------------------------------------
  static Future<SoulSlot?> _buildSoul({Map<String, String>? sink}) async {
    String? soulTitle;
    try {
      // [12-09 抓包] 改走 pickRecentRealDreams（Real=濾掉「無養分卡/本場
      // 無顯著偏差」空殼標記，與 mini 榜同管道）——raw recentDreams 會把
      // 夢引擎內部語法直接上牆（內部語法永不示人鐵則）。
      final dreams = pickRecentRealDreams(limit: 1);
      if (dreams.isNotEmpty) {
        final c = (dreams.first['conclusion'] as String? ?? '').trim();
        if (c.isNotEmpty) {
          soulTitle = dreamHeadline(c); // 與 mini 同款標題萃取
          sink?['soul'] = c; // 靜讀全文＝夢 conclusion 全文
        }
      }
    } catch (_) {
      // fail-open（LifeTreeStore/picker 內建回空表）
    }
    if (soulTitle == null) return null;

    // 同日晨間拾穗經文金句
    String? soulVerse;
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db != null) {
        final rows = db.select(
          "SELECT content_text, file_modified FROM asset_index "
          "WHERE file_path LIKE '%晨間內容/%' "
          "ORDER BY file_modified DESC LIMIT 1",
        );
        if (rows.isNotEmpty) {
          final text = rows.first['content_text'] as String? ?? '';
          soulVerse = morningReadingVerse(text);
        }
      }
    } catch (_) {
      // 金句取不到 → null（meta 槽 D1）
    }

    return SoulSlot(
      title: soulTitle,
      bodyLines: null, // 深夢結論＝一句話標題，無第二行內文
      morningReadingMeta: soulVerse,
    );
  }


  // -----------------------------------------------------------------------
  // 7. bridge 橋槽——asset_index 圖文同目錄群（「書籍」）
  // -----------------------------------------------------------------------
  /// 「書籍」＝同目錄同時有 document（≥1）與 image（≥3）的資料夾。
  /// 排除：目錄段含「備份/訓練集/node_modules」、Downloads 根、純日期
  /// 結尾目錄名。書名＝目錄最後一段；預覽圖＝該書目錄 image 隨機一張。
  /// top 5（圖多者先）；不足 5 給現有數（卡畫空框）。全失敗 → null（D1）。
  static BridgeSlot? _buildBridge() {
    try {
      final db = BrainDatabase.instance.tryDb;
      if (db == null) return null;
      final rows = db.select(
        "SELECT file_path, folder_root, asset_kind FROM asset_index "
        "WHERE asset_kind IN ('document', 'image') "
        "ORDER BY file_modified DESC",
      );
      if (rows.isEmpty) return null;

      // (folder_root, dirname) 分組
      final groups = <String, _BookDir>{};
      for (final r in rows) {
        final root = r['folder_root'] as String? ?? '';
        final rel = r['file_path'] as String? ?? '';
        if (rel.isEmpty) continue;
        final kind = r['asset_kind'] as String? ?? '';
        final dir = _dirnameOf(rel);
        final key = '$root|$dir';
        var g = groups[key];
        if (g == null) {
          g = _BookDir(root: root, dir: dir);
          groups[key] = g;
        }
        if (kind == 'document') {
          g.docs++;
        } else {
          g.imagePaths.add(_absPath(root, rel));
        }
      }

      // 書目錄規則過濾＋排序（圖多者先）＋ top 5
      final books = groups.values
          .where((g) => g.docs >= 1 && g.imagePaths.length >= 3)
          .where((g) => !_isExcludedBookDir(g.dir))
          .toList()
        ..sort((a, b) => b.imagePaths.length.compareTo(a.imagePaths.length));
      if (books.isEmpty) return null;

      final rng = math.Random();
      final covers = <BridgeCover>[];
      for (final b in books.take(5)) {
        final title = _lastSegment(b.dir);
        if (title == null || title.isEmpty) continue;
        // 預覽圖：該書目錄 image 隨機一張（存在才給）
        String? imagePath;
        final pool = [...b.imagePaths]..shuffle(rng);
        for (final p in pool) {
          if (File(p).existsSync()) {
            imagePath = p;
            break;
          }
        }
        covers.add(BridgeCover(title: title, imagePath: imagePath));
      }
      if (covers.isEmpty) return null;
      return BridgeSlot(covers: covers);
    } catch (_) {
      return null; // fail-open：掃描失敗走 D1 佔位
    }
  }

  /// 純函數：file_path 的目錄部分（最後一個 / 之前；無 / → 空字串）。
  static String _dirnameOf(String relPath) {
    final i = relPath.lastIndexOf('/');
    return i <= 0 ? '' : relPath.substring(0, i);
  }

  /// 純函數：目錄排除規則（可測）——含「備份/訓練集/node_modules」、
  /// Downloads 根（空 dir）、純日期結尾目錄名。
  static bool _isExcludedBookDir(String dir) {
    if (dir.isEmpty) return true; // 根目錄直下（含 Downloads 根）
    for (final kw in const ['備份', '訓練集', 'node_modules']) {
      if (dir.contains(kw)) return true;
    }
    final last = _lastSegment(dir) ?? '';
    if (last.isNotEmpty) {
      // 純日期結尾（2026-12-11 / 20261211 / 2026_12_11）
      final stripped =
          last.replaceAll(RegExp(r'[-_/\.]'), '');
      if (RegExp(r'^\d{6,8}$').hasMatch(stripped)) return true;
    }
    return false;
  }

  /// 純函數：路徑最後一段（檔名或目錄葉名；無 → null）。
  static String? _lastSegment(String dir) {
    final segs = dir.split('/').where((s) => s.isNotEmpty).toList();
    return segs.isEmpty ? null : segs.last;
  }

  /// 純函數：root＋rel → 絕對路徑（同 hero 拼法）。
  static String _absPath(String root, String rel) =>
      root.endsWith('/') ? '$root$rel' : '$root/$rel';
}

/// 書目錄分組累積器（_buildBridge 內部用）。
class _BookDir {
  _BookDir({required this.root, required this.dir});
  final String root;
  final String dir;
  int docs = 0;
  final List<String> imagePaths = [];
}

// ---------------------------------------------------------------------------
// 純函數（獨立可測）
// ---------------------------------------------------------------------------

/// 剝 [資料夾: …] 前導行（asset_index content_text 標準前綴）。
/// 剝後第一個非空行通常即 H1。無前綴 → 原樣。
String stripFolderPrefix(String md) {
  var s = md;
  // 連續 […][…] 標籤行（資料夾/分類/屬性/來源）——整行吃掉
  s = s.replaceFirst(RegExp(r'^\s*(\[[^\]]*\]\s*)+'), '');
  return s.trimLeft();
}

/// asset_index image summary → 門卡敘述（[12-12] vault 圖用）。
/// summary 標準形狀（已查證 176 筆）：
/// `[資料夾: …] [屬性: …] 檔名.jpg 這幅影像展示了…（自然語言描述）`
/// 剝法：連續 […][…] 標籤 → 一個非空白檔名 token（含副檔名）→ 餘文。
/// 取餘文前 [maxSentences] 句（句號切分、句號保留）；無敘述 → null。
String? narrativeFromSummary(String? summary, {int maxSentences = 2}) {
  if (summary == null) return null;
  var s = summary.trim();
  if (s.isEmpty) return null;
  // 1) 剝連續 […][…] 標籤前綴（與 stripFolderPrefix 同型，但摘要內標籤
  //    為內嵌（非獨立行）——直接 replaceFirst 連續段）
  s = s.replaceFirst(RegExp(r'^(\[[^\]]*\]\s*)+'), '');
  // 2) 剝檔名 token（緊接的第一個非空白、非「[」開頭的詞，通常含副檔名）
  final m = RegExp(r'^(\S+\.(?:jpg|jpeg|png|gif|webp|JPG|PNG|HEIC|heic|mp4|mov))\s*')
      .firstMatch(s);
  if (m != null) {
    s = s.substring(m.end);
  } else {
    // 無副檔名檔名（罕見）→ 吃第一個 token，若緊跟敘述句首（非句讀）。
    final t = RegExp(r'^\S+\s+').firstMatch(s);
    if (t != null && !s.startsWith('[')) s = s.substring(t.end);
  }
  s = s.trim();
  if (s.isEmpty) return null;
  // 3) 句切分（。/！/？）取前 n 句
  final parts = s
      .split(RegExp(r'(?<=[。！？])'))
      .map((x) => x.trim())
      .where((x) => x.isNotEmpty)
      .take(maxSentences)
      .toList();
  if (parts.isEmpty) return null;
  return parts.join();
}

/// H1 標題（# 開頭第一個標題行）內文；無 → null。
String? titleFromH1(String md) {
  final m = RegExp(r'^#\s+(.+)$', multiLine: true).firstMatch(md);
  if (m == null) return null;
  final t = m.group(1)!.trim();
  return t.isEmpty ? null : t;
}

/// 首個 ## 段落起前 n 句（句號切分，句號保留在行尾）。
/// 段落內空行略過；不足 n 句 → 有幾句給幾句；無段落 → 空。
List<String> firstLinesAfterFirstH2(String md, int n) {
  final m = RegExp(r'^##\s+.+$', multiLine: true).firstMatch(md);
  if (m == null) return const [];
  final body = md.substring(m.end).trim();
  if (body.isEmpty) return const [];
  final parts = body
      .split('。')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .take(n)
      .map((s) => '$s。')
      .toList();
  return parts;
}

/// 倒數天數：dueAt − now 的日曆日差（當日=0、未來正數、過去負數→0 防呆）。
int wallCountdownDays(DateTime dueAt, DateTime now) {
  final a = DateTime(dueAt.year, dueAt.month, dueAt.day);
  final b = DateTime(now.year, now.month, now.day);
  final diff = a.difference(b).inDays;
  return diff < 0 ? 0 : diff;
}

/// 新→舊排序（file_modified ms int 降冪）。
List<T> sortNewest<T>(List<T> list, int Function(T) modifiedMs) {
  final out = [...list];
  out.sort((a, b) => modifiedMs(b).compareTo(modifiedMs(a)));
  return out;
}

/// 晨間拾穗讀經心得 → mind 語錄（問句=心得首句、答句=心得二三四句）。
/// 心得段結構（已查證）：`## 讀經心得（書卷）` → 一段散文。
Map<String, String>? mindQuoteFromReflection(String gleanText) {
  final m = RegExp(r'^##\s*讀經心得[^\n]*\n(.*?)(?=\n##\s|\n\*\*聖經金句\*\*)',
          multiLine: true, dotAll: true)
      .firstMatch(gleanText);
  if (m == null) return null;
  final para = m.group(1)!.trim();
  if (para.isEmpty) return null;
  final parts = para
      .split('。')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  final question = '${parts.first}。';
  final answer = [
    for (final p in parts.skip(1).take(2)) '$p。',
  ];
  return {
    'caption': '深談 001・晨間拾穗',
    'question': question,
    'answerLines': answer.join('\n'),
    'meta': '專訪式問答／晨間',
  };
}

/// 晨間拾穗聖經金句 → soul morningReadingMeta（「晨讀筆記・「{經文}」」）。
String? morningReadingVerse(String gleanText) {
  final m = RegExp(r'「([^「」]{6,})」').firstMatch(gleanText);
  if (m == null) return null;
  final verse = m.group(1);
  if (verse == null || verse.trim().isEmpty) return null;
  return '晨讀筆記・「${verse.trim()}」';
}
