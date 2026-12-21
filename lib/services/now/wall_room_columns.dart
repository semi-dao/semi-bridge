// wall_room_columns.dart
// [2026-12-08 六房欄位化·刀2] 選材器＋髒磚閘＋跨欄內容指紋（純函數零 IO）。
// 規格案卷：作戰室/BRIDGE/此刻牆六房欄位化-v0.md
//
// 鐵則：
// - 純函數零 IO（textCache 由呼叫端預載，渲染期即時分類，免 DB 回填）
// - 確定性：同池同 seed 重算結果一致（排序只依池序，無任何隨機源）
// - Pool 項取 ext 由 path 後綴（刀1 合約：渲染期即時呼叫）
// - 內部術語（BSP/room/cursor 等）不出現在任何使用者可見文字

import 'now_wall.dart';
import 'wall_room_classifier.dart';
import 'wall_tag_vocabulary.dart';

/// 欄寬配比（[2026-12-08 Blue 案卷定案初值]：水流25 門20 鐘擺12 心腦15
/// 靈魂12 橋16＝100）。順序＝kWallRoomColumns。加總寬容誤差 ±0.5。
const Map<String, double> kWallRoomWidths = {
  'stream': 0.25,
  'doors': 0.20,
  'pendulums': 0.12,
  'heartMind': 0.15,
  'fraile': 0.12,
  'bridges': 0.16,
};

/// 各房一句白話說明（fail-open 骨架磚文案；案卷「房間名+一句白話說明」）。
const Map<String, String> kWallRoomBlurbs = {
  'stream': '日記、發文、照片——生活最近這樣流。',
  'doors': '計畫、草案、標案——正在推進的門。',
  'pendulums': '提醒、待辦、警報——時間在敲鐘。',
  'heartMind': '對話與記憶——跟誰聊到什麼。',
  'fraile': '夢境、反思、安靜時刻——心裡的聲音。',
  'bridges': '文書、書籍、入庫——其他收進來的。',
};

/// 池項副檔名（小寫、無點；path 後綴直取——無點回空字串）。
String wallItemExt(Map<String, dynamic> f) {
  final name = (f['path'] as String? ?? '').split('/').last.toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1);
}

/// [2026-12-18 標籤驅動此刻牆·刀3] 池項標籤（asset_index.tags 經池來源
/// 注入；manifest 橋接欄→toJson 'tags' 鍵）。非 List／缺欄＝空表＝
/// 牆端 fail-open 退回路徑規則（現行為不破壞）。
List<String> wallItemTags(Map<String, dynamic> f) {
  final raw = f['tags'];
  if (raw is! List) return const [];
  return [for (final t in raw) t.toString()];
}

/// [2026-12-18 標籤驅動此刻牆·刀3] 池項歸房（單一咽喉點）：
/// ① 標籤優先——tags 含系統詞：「程式碼」→ null（第7類永不落牆，Blue 令）；
///    六欄詞→ wallRoomKeyOfTag 反查房鍵。
/// ② 灰區副檔名＋無系統詞（未歸屬）→ null＝暫不進牆
///    （等向量庫頁人工歸屬；貼上系統詞即歸房進牆）。
/// ③ 其餘（含只帶自訂詞的灰區檔）→ classifyRoomForWall（現行為不破壞）。
/// 確定性：純函數零 IO，同池項恆同輸出。
String? wallItemRoom(Map<String, dynamic> f) {
  final path = f['path'] as String? ?? '';
  final ext = wallItemExt(f); // 小寫無點
  final tags = wallItemTags(f);
  for (final t in tags) {
    if (t == kCodeTagWord) return null; // 程式碼類永不進六欄輪播（最高優先）
    final rk = wallRoomKeyOfTag(t);
    if (rk != null) return rk; // 六欄系統詞直接定房（優先於路徑規則）
  }
  // 走到這裡＝無系統詞。灰區副檔名＝未歸屬→暫不進牆（等人工歸屬）。
  final lowerExt = ext.isEmpty ? '' : '.$ext';
  if (kGrayZoneExts.contains(lowerExt)) {
    return null; // 未歸屬灰區→暫不進牆
  }
  return classifyRoomForWall(
      path, ext: ext, source: f['source'] as String? ?? '');
}

// ═══════════════════════════════════════════════════════════════
// [刀4] 髒磚閘——三類殘骸不落牆（tool_call 對話殘骸／純日期管線／碎字）
// ═══════════════════════════════════════════════════════════════

/// [刀4] 標題/內文是否髒磚。三判：① tool_call / shows the template 等機器
/// 殘骸（路徑或內文命中）② 純日期管線磚（「| 2026-12-08」型 markdown 表格
/// 殘骸：去掉日期/管線符號/空白後一無所有）③ 碎字（<10 字元——「2 a」/
/// 「mem」型，肉眼讀不到東西）。純函數；[text] 傳標題或摘錄皆可。
bool wallIsDirtyBrick(String path, String text) {
  final p = path.toLowerCase();
  if (p.contains('tool_call') ||
      p.contains('toolcall') ||
      p.contains('shows the template')) {
    return true;
  }
  final t = text.trim();
  // 空文字＝路徑-only 判定（圖磚走此路）：路徑 tool_call 已判，無其他
  // 路徑型髒磚規則——放行（圖磚本體由縮圖管線把關）。
  if (t.isEmpty) return false;
  if (t.length < 10) return true; // 碎字磚（<10）
  final stripped = t
      .replaceAll(RegExp(r'[|\s]'), '') // 管線與空白
      .replaceAll(
          RegExp(r'(?<!\d)\d{1,4}[-/_年.\d]*日?'), '') // 日期（2026-12-08 等）
      .replaceAll(RegExp(r'[:：,，]'), '');
  if (stripped.isEmpty) return true; // 純日期管線磚
  final lower = t.toLowerCase();
  if (lower.contains('tool_call') || lower.contains('shows the template')) {
    return true;
  }
  return false;
}

// ═══════════════════════════════════════════════════════════════
// [刀5] 跨欄內容指紋——content 前 200 字去空白數字指紋（樣板句洗版病根）
// ═══════════════════════════════════════════════════════════════

/// [刀5] 內容指紋：取 text 前 200 字、去空白＋數字＋常見分隔符 → FNV-1a 32bit。
/// 目的＝「1.$1:無變化——發想期持續」型樣板句（檔名不同但首段雷同）跨欄
/// 只上一次。null/空 → 空字串（不參與去重）。
String wallContentFingerprint(String? text) {
  if (text == null) return '';
  var t = text.trim();
  if (t.isEmpty) return '';
  // 剝 frontmatter（--- ... ---）：樣板句常在正文首段
  if (t.startsWith('---')) {
    final lines = t.split('\n');
    for (var i = 1; i < lines.length; i++) {
      if (lines[i].trim() == '---') {
        t = lines.sublist(i + 1).join('\n');
        break;
      }
    }
  }
  if (t.length > 200) t = t.substring(0, 200);
  final norm = t.replaceAll(RegExp(r'[\s\d|｜·:：,，。\-_/]+'), '');
  if (norm.isEmpty) return '';
  var h = 0x811c9dc5;
  for (final c in norm.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  return 'f${h.toRadixString(16)}';
}

/// 池項標題（plainFileTitle 全文優先→檔名，與 wallDedupPage titleOf 同源）。
String _titleOf(Map<String, dynamic> f, Map<String, String> textCache) {
  final p = f['path'] as String? ?? '';
  return plainFileTitle(textCache[p], p.split('/').last);
}

/// 池項摘錄（首 200 字白話文本，剝 frontmatter/標記行——髒磚閘＋指紋共用）。
String _excerptOf(String? text) {
  if (text == null) return '';
  var lines = text.split('\n');
  if (lines.isNotEmpty && lines.first.trim() == '---') {
    for (var i = 1; i < lines.length; i++) {
      if (lines[i].trim() == '---') {
        lines = lines.sublist(i + 1);
        break;
      }
    }
  }
  for (final raw in lines) {
    final l = raw.trim();
    if (l.isEmpty) continue;
    if (l.startsWith('#') || l.startsWith('<!') || l.startsWith('<?')) continue;
    if (RegExp(r'^[-*+>|]').hasMatch(l)) continue;
    final t = l
        .replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1')
        .replaceAll(RegExp(r'\*(.+?)\*'), r'$1')
        .replaceAll('`', '')
        .trim();
    if (t.isEmpty) continue;
    return t.length > 200 ? t.substring(0, 200) : t;
  }
  return '';
}

// ═══════════════════════════════════════════════════════════════
// [刀2] 六欄選材器
// ═══════════════════════════════════════════════════════════════

/// [刀2] 單一房間的選材結果：磚序列（池序新→舊保留）＋ fail-open 旗標。
class WallRoomFeed {
  const WallRoomFeed({required this.room, required this.bricks, required this.hasMaterial});

  final String room;

  /// 已過髒磚閘＋跨欄指紋去重的磚（池序新→舊）。空＝該房 0 料。
  final List<Map<String, dynamic>> bricks;

  /// 該房是否真有材料（fail-open 判定用：false＝欄降級骨架磚）。
  /// 注意：0 料≠池空——池空時六欄全部 fail-open（骨架磚全開）。
  final bool hasMaterial;
}

/// [刀2] 六欄選材器主函數：pool → 六房欄列（每欄磚序列）。
///
/// 歸房：classifyRoomForWall(path, ext, source) 渲染期即時呼叫（ext 由
/// path 後綴，source 由池項 source/folder 欄位帶入——手機上傳圖→水流）。
/// 髒磚閘：tool_call/純日期管線/碎字 → 不落牆（判讀源＝textCache 標題＋
/// 摘錄；圖磚無內文只走路徑判）。
/// 跨欄去重：內容指紋（前 200 字歸一化）同指紋全牆只上一次（先到先得＝
/// 池序新→舊，最新的樣板代表先上牆）；既有 wallTitleKey 群鑰（同標題
/// 洗版）在同欄內限額沿用（牆=整牆：priorPages 語意內化為本函數全域）。
/// 圖磚：無內文指紋＝各欄獨立（同圖跨欄不會發生——歸房唯一確定性）。
///
/// 確定性：零隨機源，同 pool+textCache 恆同結果。
///
/// [presetFingerprints]＝[刀1] 專訪頭卡預登記指紋（wallCleanInterviews
/// 回填）：欄頭卡先上牆的專訪內容，同指紋池磚在他欄不再洗第二次。
Map<String, WallRoomFeed> wallRoomSelect(
  List<Map<String, dynamic>> pool,
  Map<String, String> textCache, {
  int quotaPerGroup = 2,
  Set<String>? presetFingerprints,
  void Function(String room, Map<String, dynamic> f, String reason)? onRejected,
}) {
  // 全域洗版榜：標題群鑰＋內容指紋（跨欄跨群組共帳）
  final titleSeen = <String, int>{};
  final fpSeen = <String, int>{
    for (final k in presetFingerprints ?? const <String>{}) k: 1,
  };
  final out = <String, List<Map<String, dynamic>>>{};
  for (final r in kWallRoomColumns) {
    out[r] = <Map<String, dynamic>>[];
  }
  for (final f in pool) {
    final path = f['path'] as String? ?? '';
    if (path.isEmpty) continue;
    // [2026-12-18 標籤驅動此刻牆·刀3] 歸房改吃標籤（wallItemRoom 咽喉點：
    // 系統詞優先→程式碼跳過→未歸屬灰區跳過→其餘路徑規則＝現行為）。
    final room = wallItemRoom(f);
    if (room == null) {
      onRejected?.call('', f, 'tag-skip');
      continue;
    }
    final isText = wallIsTextFile(f);
    final fullText = isText ? textCache[path] : null;
    final title = _titleOf(f, textCache);
    final excerpt = isText ? _excerptOf(fullText) : '';
    // ── [刀4] 髒磚閘（文字磚：摘錄髒或標題髒才攔；中文短標題＝正常產品
    // 標題不是碎字，摘錄乾淨就放行；圖磚：路徑判）──
    if (!isText) {
      if (wallIsDirtyBrick(path, '')) {
        onRejected?.call(room, f, 'dirty-path');
        continue;
      }
    } else {
      final excerptDirty =
          excerpt.isNotEmpty && wallIsDirtyBrick(path, excerpt);
      // 標題髒磚判：只認 tool_call／純日期管線（短標題≠碎字磚——真實池的
      // 中文標題 2-4 字是常態，不能因短就攔）
      final titleDirty = wallIsDirtyBrick(path, title) &&
          title.length >= 10;
      if (excerptDirty || titleDirty) {
        onRejected?.call(room, f, 'dirty-text');
        continue;
      }
    }
    // ── [刀5] 跨欄去重：內容指紋（同首段樣板全牆一次）──
    final fp = isText ? wallContentFingerprint(fullText) : '';
    if (fp.isNotEmpty) {
      if (fpSeen.containsKey(fp)) {
        onRejected?.call(room, f, 'dup-fingerprint');
        continue;
      }
      fpSeen[fp] = 1;
    }
    // ── 同群限額（既有 wallTitleKey 群鑰制沿用：同文案不同檔一面牆 ≤2）──
    final tk = wallTitleKey(title);
    final groupKey = tk.isNotEmpty ? 't:$tk' : wallDedupGroupKey(f);
    final n = titleSeen[groupKey] ?? 0;
    if (n >= quotaPerGroup) {
      onRejected?.call(room, f, 'dup-title-group');
      continue;
    }
    titleSeen[groupKey] = n + 1;
    out[room]!.add(f);
  }
  return {
    for (final r in kWallRoomColumns)
      r: WallRoomFeed(room: r, bricks: out[r]!, hasMaterial: out[r]!.isNotEmpty),
  };
}

/// [刀2] 房間材料磚數——fail-open 判定的池端真相（骨架磚只給 0 料欄）。
/// hasMaterial=false 的欄顯示房間骨架文字磚（房間名＋白話說明）。
bool wallRoomHasAnyMaterial(Map<String, WallRoomFeed> feeds) =>
    feeds.values.any((e) => e.hasMaterial);

// ═══════════════════════════════════════════════════════════════
// [刀1 收尾] 專訪頭卡髒磚閘＋指紋登記（純函數）
// ═══════════════════════════════════════════════════════════════

/// [刀1] 專訪頭卡清洗（引擎端呼叫，L660 組裝前）：對「將顯示的摘錄文字」
/// （question＋answer＋title）逐卡過髒磚閘（wallIsDirtyBrick——
/// tool_call/>>>/純日期管線/碎字等 raw log 特徵），髒卡不顯示、順位乾淨
/// 卡遞補；全髒＝空表＝欄頭退回池選材（fail-open 不破——不留黑槽不炸牆）。
///
/// 病根（活體 OCR 實錄）：conversations.json 助手訊息殘骸「"tool_call>>>」
/// 上牆。萃取器（pickBridgeInterviews）端金句萃取剝了 tag/情緒殼，但
/// tool_call 殘骸若落在第一句讀點前會直接成為 question/answer——引擎端
/// 最後一道閘兜底（判讀源＝最終顯示字串，非整份 raw conversation）。
///
/// 決定性：零隨機源，順位遍歷同輸入恆同輸出。
List<Map<String, String>> wallCleanInterviews(
    List<Map<String, String>> interviews) {
  final clean = <Map<String, String>>[];
  for (final iv in interviews) {
    final question = iv['question'] ?? '';
    final answer = iv['answer'] ?? '';
    final title = iv['title'] ?? '';
    // 髒判定對象＝最終顯示的摘錄字串（問句/金句答/對話標題三者任一髒
    // ＝該卡不出——上牆的是整張卡不是單一欄位）。path 傳空字串＝純內容
    // 判（專訪卡無檔案路徑，路徑型規則不適用）。
    // 標題碎字不攔（<10 字的對話標題是常態——池端同款 title>=10 護欄）；
    // 問句/答句的碎字與純日期管線由 wallIsDirtyBrick 共用判把關。
    final dirty = _wallRawLogResidue(question) ||
        _wallRawLogResidue(answer) ||
        _wallRawLogResidue(title) ||
        wallIsDirtyBrick('', question) ||
        (answer.isNotEmpty && wallIsDirtyBrick('', answer)) ||
        (title.length >= 10 && wallIsDirtyBrick('', title));
    if (!dirty) clean.add(iv);
  }
  return clean;
}

/// [刀1] raw log 殘骸特徵（工單點名清單）：tool_call／tool_use／>>>／
/// Shows the template——wallIsDirtyBrick 內建其中三項，此處補 tool_use
/// 與 >>>（專訪線專用，不動池端共用閘的鎖定行為）。
bool _wallRawLogResidue(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return false;
  return t.contains('tool_call') ||
      t.contains('toolcall') ||
      t.contains('tool_use') ||
      t.contains('>>>') ||
      t.contains('shows the template');
}

/// [刀1] 專訪卡上牆後的內文指紋（跨欄指紋集預登記）：問句＋金句答串接
/// 成顯示內文（與 _bridgeTile 顯示欄位同源），經 wallContentFingerprint
/// 歸一化——同篇對話的殘影磚（池端 conversations 備份檔）同指紋在他欄
/// 不再洗第二次。
Set<String> wallInterviewFingerprints(
    Iterable<Map<String, String>> interviews) {
  final fps = <String>{};
  for (final iv in interviews) {
    final fp = wallContentFingerprint(
        '${iv['question'] ?? ''}\n${iv['answer'] ?? ''}');
    if (fp.isNotEmpty) fps.add(fp);
  }
  return fps;
}

// ═══════════════════════════════════════════════════════════════
// [2026-12-09 雜誌版面·刀1] magazine 切點求解器（純函數·第二迭代）
// ═══════════════════════════════════════════════════════════════

/// magazine 切點求解器：roomDemand（六房需求）→ 左欄寬切點。
/// 固定基準 0.45（左封面 45%）＋各房磚量加權微調，白名單 [0.38, 0.52]
/// 死守。確定性：seedKey.hashCode 派生抖動，同 seed 同輸出。
///
/// 算法：
///   1. 需求總量 = roomDemand 六房磚數總和（0 料→0）
///   2. 左側房（stream/doors/fraile）需求比 = 左需求 / 總需求
///      （分母 0 防護：全 0 → 0.45 基準）
///   3. 切點 = 0.45 × (0.9 + 0.2 × 左側需求比)
///      → 左側需求 0 時 = 0.405（左欄讓位）、左側滿載時 = 0.495
///   4. seedKey 雜湊抖動 ±0.008（同 seed 恆同值）
///   5. clamp 0.38~0.52（白名單硬界）
double _magazineSplitLeft(int seedKey, Map<String, int> roomDemand) {
  const base = 0.45;
  var leftDemand = 0, totalDemand = 0;
  for (final e in roomDemand.entries) {
    final n = e.value < 0 ? 0 : e.value;
    totalDemand += n;
    if (e.key == 'stream' || e.key == 'doors' || e.key == 'fraile') {
      leftDemand += n;
    }
  }
  final ratio = totalDemand == 0 ? 0.5 : leftDemand / totalDemand;
  var x = base * (0.9 + 0.2 * ratio);
  // 種子抖動：FNV-1a 32bit 種子→±0.008 微調（決定性）
  var h = 0x811c9dc5 ^ (seedKey & 0x7FFFFFFF);
  for (var i = 0; i < 3; i++) {
    h = ((h ^ (h << 5)) * 0x01000193) & 0xFFFFFFFF;
  }
  final jitter = ((h % 2001) - 1000) / 125000.0; // ±0.008
  x += jitter;
  return x.clamp(0.38, 0.52);
}

/// [刀1] magazine 雜誌版面切點組（完整解）：主切點 + 左內切 + 右三段切。
/// 純函數、確定性（同 seedKey+roomDemand 恆同輸出）。
///
/// 返回結構（加總恆等於 1.0，供 Row flex 消費）：
///   splits[0] = 左欄寬（0.38~0.52 白名單）
///   splits[1] = 右欄寬（1 - splits[0]）
///   splits[2] = 左內垂直切（封面圖 60% 上 / 文字磚下）→ 0.5~0.7
///   splits[3..5] = 右欄三段水平切（35/30/35 微調）→ 加總 1.0
///   splits[6] = 右上段內水平切（一圖一文 pair 圖左文右 → 文字寬）→ 0.35~0.55
List<double> magazineSplits(int seedKey, Map<String, int> roomDemand) {
  final left = _magazineSplitLeft(seedKey, roomDemand);
  final right = 1.0 - left;
  // 左內垂直：封面圖高比 0.60 基準（0.5~0.7 白名單）
  var coverH = 0.60 + ((seedKey.abs() % 7) - 3) / 50.0; // 0.60±0.06
  coverH = coverH.clamp(0.50, 0.70);
  // 右欄三段（上 pair/中雙小格/下長條）35/30/35 微調：需求加權
  var topSeg = 0.35, midSeg = 0.30, botSeg = 0.35;
  {
    final stream = (roomDemand['stream'] ?? 0).clamp(0, 1000);
    final doors = (roomDemand['doors'] ?? 0).clamp(0, 1000);
    final pend = (roomDemand['pendulums'] ?? 0).clamp(0, 1000);
    final hm = (roomDemand['heartMind'] ?? 0).clamp(0, 1000);
    final t = stream + doors + pend + hm;
    if (t > 0) {
      // 上段餵 stream+doors（封面配套的短新聞）；中段餵 hm（雙小格）；下段
      // 恆 0.35（長條讓位制）。上/中比微調，總和死守 0.65。
      final sd = (stream + doors) / t;
      topSeg = (0.20 + 0.30 * sd).clamp(0.22, 0.48);
      midSeg = 0.65 - topSeg;
      botSeg = 0.35;
    }
  }
  // 右上段內 pair 切（圖左/文右）：文字需求多→文字側寬
  var pairText = 0.45;
  {
    final hm = (roomDemand['heartMind'] ?? 0).clamp(0, 1000);
    final doors = (roomDemand['doors'] ?? 0).clamp(0, 1000);
    final t = hm + doors;
    if (t > 0) pairText = (0.30 + 0.25 * (doors / t)).clamp(0.30, 0.55);
  }
  return [left, right, coverH, topSeg, midSeg, botSeg, pairText];
}

/// [刀1] magazine 讓位邏輯（純函數）：0 料房的槽整槽讓位給有料的房。
/// 返回：有料房序列（按 kWallRoomColumns 房序）＋讓位磚配額——供組版
/// 從有料房額外取磚補位。全房 0 料→空表（組版端 fail-open 全骨架）。
List<String> magazineRoomPriority(Map<String, int> roomDemand) {
  final out = <String>[];
  for (final r in kWallRoomColumns) {
    final n = (roomDemand[r] ?? 0).clamp(0, 1000);
    if (n > 0) out.add(r);
  }
  return out; // 房序保序（水流→門→鐘擺→心腦→靈魂→橋）
}
