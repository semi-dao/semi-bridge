/// 桌面此刻牆共用層（搬家清單延伸 2026-12-02：桌面右 2/3 比照手機端此刻牆）
///
/// 三個單一真相源在此匯流（桌面端與手機端共用同一套「此刻牆」判讀）：
///   1. `isSensitiveAssetForWall`——素材池敏感過濾（原 desktop_bridge_local_gateway
///      ._isSensitiveAsset 收編至此，gateway 改呼叫本函數＝單一真相源）。
///   2. `resizeToJpegForWall`——縮圖產生（原 ._resizeToJpeg 收編，Isolate 背景化）。
///   3. `buildDominoWallContent`——一面牆的內容組裝（hero 最新圖＋文字磚真內容＋
///      strip/minis 補圖輪轉＋時刻磚相遇數學＋里程碑＋陀飛輪＋VAULT 資料磚＋夢磚）。
///      呈現紀律比照手機端 mobile_home_screen._contentForPage（骨牌隨機韻律由
///      共用 widget DominoWall 自己保證，本函數只管「餵什麼進去」）。
///
/// 純函數模組：本檔不做 IO、不讀檔、不跨網路——bytes/文字由呼叫端（panel）預先
/// 塞進 imageCache/textCache。IO 與組裝分離，組裝可單測。
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as imglib;

import '../../widgets/mobile/domino_wall.dart';
import '../mobile/carousel/domino_engine.dart';
import '../mobile/carousel/moment_milestone.dart';
import 'now_content.dart';

// ═══════════════════════════════════════════════════════════════
// 單一真相源 1：敏感過濾（白名單制反過來——命中黑名單即攔）
// ═══════════════════════════════════════════════════════════════

/// 素材是否為敏感資產（身分證/護照/私鑰/合約掃描…）——此刻牆一律攔除。
/// 出處：desktop_bridge_local_gateway（原 private，現收編至此供桌面 panel 與
/// gateway 共用）。黑白名單為「路徑子串」比對，小寫化後命中任一即敏感。
bool isSensitiveAssetForWall(String lowerPath) {
  const patterns = [
    '身分', '身份', '護照', 'passport', 'id-card', 'idcard',
    '駕照', 'driver', 'backup-code', 'backup_code', 'backupcodes',
    '私鑰', 'secret', 'seed', '密碼', 'password', 'credential',
    '健保卡', '行照', '合约', '合同掃描',
  ];
  return patterns.any(lowerPath.contains);
}

/// 此刻牆素材池副檔名白名單（圖＋純文字，比照 gateway vaultList forWall 過濾）。
const Set<String> kWallImgExts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
const Set<String> kWallTextExts = {
  'md', 'txt', 'yaml', 'yml', 'csv', 'log', 'xml',
  'html', 'htm', 'ts', 'js', 'dart', 'py', 'sh', 'css', 'toml',
  'ini', 'conf', 'srt', 'vtt', 'back', 'bak', 'rtf',
  // [2026-12-08 Blue 令] json/jsonl 除名——機器帳單不好閱讀，不入牆。
};
const int kWallMaxTextBytes = 256 * 1024;

// ═══════════════════════════════════════════════════════════════
// 單一真相源 2：縮圖產生（Isolate 背景化，主執行緒零阻塞）
// ═══════════════════════════════════════════════════════════════

/// 原圖 bytes → 長邊 maxPx 的 JPEG bytes（解碼/縮放/編碼全在 Isolate）。
/// 出處：desktop_bridge_local_gateway._resizeToJpeg（收編共用）。失敗回 null。
Future<Uint8List?> resizeToJpegForWall(Uint8List bytes, int maxPx) async {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final out = await Isolate.run<List<int>?>(() {
    final img = imglib.decodeImage(data);
    if (img == null) return null;
    var w = img.width, h = img.height;
    final longSide = w > h ? w : h;
    if (longSide > maxPx) {
      final scale = maxPx / longSide;
      w = (w * scale).round();
      h = (h * scale).round();
    }
    final resized = imglib.copyResize(img, width: w, height: h);
    return Uint8List.fromList(imglib.encodeJpg(resized, quality: 85));
  });
  return out == null ? null : Uint8List.fromList(out);
}

// ═══════════════════════════════════════════════════════════════
// 素材池工具（比照手機端紀律）
// ═══════════════════════════════════════════════════════════════

/// 池項目是否文字檔（優先 kind 欄位，無則副檔名 fallback）。
bool wallIsTextFile(Map<String, dynamic> f) {
  final k = f['kind'] as String?;
  if (k == 'text') return true;
  if (k == 'image') return false;
  final name = (f['path'] as String? ?? '').split('/').last;
  return kWallTextExts.contains(name.toLowerCase().split('.').last);
}

/// 池項目檔名（去資料夾前綴）。
String wallNameOf(Map<String, dynamic> f) =>
    (f['path'] as String? ?? '').split('/').last;

/// 素材池頁數（每頁 5 素材：hero 圖 1＋文字磚 1＋strip 圖 1＋minis 圖 2）。
int wallPageCount(List<Map<String, dynamic>> pool, {int perPage = 5}) =>
    pool.isEmpty ? 1 : (pool.length / perPage).ceil();

/// [2026-12-08 五環節版位落地·刀一] 選題去重——同來源群鑰：
/// 父目錄 + 檔名主幹（去副檔名＋去日期後綴）。
/// 例：`/vault/diary/隨筆_2026-12-07.md` 與 `/vault/diary/隨筆_2026-12-06.md`
/// → 同群 `diary/隨筆`（一面牆最多 2 筆）。
String wallDedupGroupKey(Map<String, dynamic> f) {
  final path = f['path'] as String? ?? '';
  final segs = path.split('/');
  final parent = segs.length >= 2 ? segs[segs.length - 2] : '';
  final name = segs.isNotEmpty ? segs.last : '';
  final dot = name.lastIndexOf('.');
  var stem = dot > 0 ? name.substring(0, dot) : name;
  // 去日期後綴（_2026-12-07 / -20261207 / .20261207 / _1207 等常見格式）
  stem = stem
      .replaceAll(RegExp(r'[-_.]\d{4}[-_.]?\d{1,2}[-_.]?\d{1,2}$'), '')
      .replaceAll(RegExp(r'[-_.]\d{2,4}$'), '');
  return '$parent/$stem';
}

/// [12-08 洗版刀] 標題歸一化鑰：去日期 token（2026-12-07／12-07／20261207）、
/// 去尾綴流水號與空白。`真相源每日條目 | 2026-12-07` → `真相源每日條目|`。
/// 空標題回空字串（呼叫端 fallback 路徑鑰）。
/// [12-08 六欄收尾·刀2] 英文標題拍平補強（DGX Spark 系洗版收斂）：
/// ① 大小寫歸一（「Dgx Spark Report」與「dgx spark report」同鑰——OCR
///   實錄大小寫漂移洗版）② 尾綴序號/版本戳消滅（#001 / #3 / _01 / v1 /
///   v1.2.1 / -v3 等——cron 產出檔每份後綴不同但主體同文案）。規則純
///   函數確定性，真實樣本：AMMO_001 / daily_001 / skill-scout-2026-07-18 /
///   IG_LoRA_v3 / reminder-xxx-rule-v1。
String wallTitleKey(String title) {
  // [刀2] 先剝副檔名（.md/.txt——防禦性：plainFileTitle 正常已剝，裸檔名
  // 直入時副檔名會擋住後續字尾錨規則。僅認字母副檔名：'.08' 型數字尾
  // 是日期段不是副檔名）
  var t = title.replaceAll(RegExp(r'\.[a-zA-Z]{2,6}$'), '');
  // 先拍平日期各段間的所有分隔（2026-12-07／2026 12 07／2026年12月7日／2026_12_07
  // → 20261207），再由 \d{8} 規則一併消滅。
  final flat = RegExp(r'(\d{4})[\s\-_./年](\d{1,2})[\s\-_./月](\d{1,2})日?');
  t = t.replaceAllMapped(
      flat, (m) => '${m.group(1)}${m.group(2)}${m.group(3)}');
  t = t
      .replaceAll(RegExp(r'\d{4}[-_/]\d{1,2}[-_/]\d{1,2}日?'), '')
      .replaceAll(RegExp(r'(?<!\d)\d{6,8}(?!\d)'), '')
      .replaceAll(RegExp(r'(?<!\d)\d{1,2}[-/]\d{1,2}(?!\d)'), '');
  // [刀2] ① 大小寫歸一——英文系標題洗版（DGX/dgx、Spark/spark）主體
  // 同字不同大小寫＝同鑰。中文不受影響。
  // [刀2] ② 序號/版本戳消滅（全域——實錄戳常掛標題中段「彈藥 #001｜
  // 深掃報告」或被副檔名隔開）：#001/#3（井號序號）、v1/v1.2.1/v3
  // （版號，v 後吃 [.\d] 鏈）——cron 每檔戳不同但主體同文案＝同群。
  //   規則僅認 v+數字/#+數字的戳慣例，中段中文數字語意不受影響。
  t = t
      .replaceAll(RegExp(r'[#＃]\s*\d{1,4}'), '')
      .replaceAll(RegExp(r'v\d+(?:\.\d+)*'), '')
      .replaceAll(RegExp(r'^[#＃\s]+'), '')
      .replaceAll(RegExp(r'[\s|｜·:：\-_#＃]+'), '');
  // [刀2] ③ 分隔剝除後的尾碼數字剝除（_01→「 01」→「01」殘留——純流水
  // 尾碼＝cron 序號語意，非標題主體）。
  t = t.replaceAll(RegExp(r'\d{1,4}$'), '');
  return t.toLowerCase();
}

/// [2026-2-08 刀一→洗版刀] 選題去重公式（純函數）：
/// 同來源群一面牆最多 2 筆（[quota]）。群鑰＝**標題歸一化優先**
/// （[titleOf] 提供時；同文案不同檔=同群，殲滅「同一篇洗整牆」），
/// 標題取不到（文字未預取/無標題）fallback 舊路徑群鑰，行為不退回。
/// 超額項不丟棄——從本頁移除後，由池中後續未消費且配額未滿的項
/// 補位（[backfillFrom] 之後依池序遞補，維持頁滿度）；超額項留在池序
/// 裡自然順延至後頁（後頁重跑配額時接手）。池序新→舊不變。
List<Map<String, dynamic>> wallDedupPage(
  List<Map<String, dynamic>> pageItems,
  List<Map<String, dynamic>> pool, {
  int quota = 2,
  int backfillFrom = -1,
  String Function(Map<String, dynamic> f)? titleOf,
  List<Map<String, dynamic>>? priorPages,
}) {
  if (pageItems.isEmpty) return pageItems;
  String key(Map<String, dynamic> f) {
    if (titleOf != null) {
      final tk = wallTitleKey(titleOf(f) ?? '');
      if (tk.isNotEmpty) return 't:$tk';
    }
    return wallDedupGroupKey(f);
  }

  // [12-08 洗版刀·全牆化] 「一面牆最多 2 筆」的「牆」= 全部頁。前頁已上牆
  // 的同群項先計入配額（Blue 抓包：逐頁配額各自歸零＝每頁都看到同文案）。
  final seen = <String, int>{};
  for (final pf in (priorPages ?? const <Map<String, dynamic>>[])) {
    seen[key(pf)] = (seen[key(pf)] ?? 0) + 1;
  }
  final kept = <Map<String, dynamic>>[];
  for (final f in pageItems) {
    final k = key(f);
    final n = seen[k] ?? 0;
    if (n < quota) {
      seen[k] = n + 1;
      kept.add(f);
    }
    // 同群第 quota+1 筆起 → 不入本頁（順延後頁，不丟棄）
  }
  if (backfillFrom < 0 || kept.length >= pageItems.length) return kept;
  // 補位：去重挖出的空位由池序後續項遞補（未入本頁＋群配額未滿）
  final keptPaths = kept.map((f) => f['path']).toSet();
  for (var i = backfillFrom; kept.length < pageItems.length && i < pool.length; i++) {
    final cand = pool[i];
    final cp = cand['path'];
    if (cp == null || keptPaths.contains(cp)) continue;
    final k = key(cand);
    final n = seen[k] ?? 0;
    if (n >= quota) continue;
    seen[k] = n + 1;
    keptPaths.add(cp);
    kept.add(cand);
  }
  return kept;
}

/// 時間窗內素材數（此刻磚資料格用）——池 modified 落在 [startAt, endAt)。
int countPoolInWindow(
  List<Map<String, dynamic>> pool,
  DateTime startAt,
  DateTime endAt,
) {
  var n = 0;
  for (final f in pool) {
    final m = (f['modified'] as num?)?.toInt();
    if (m == null) continue;
    final t = DateTime.fromMillisecondsSinceEpoch(m);
    if (!t.isBefore(startAt) && t.isBefore(endAt)) n++;
  }
  return n;
}

/// [2026-12-02 Blue 令] 此格時間窗內的內容標題（下方長條塊 content 用）。
/// 池 path → basename 白話化（plainFileTitle 檔名分支，零額外 IO——不等
/// fullText，內容稍遜但即時且真實）。新→舊取 limit 條。
List<String> slotWindowTitles(
  List<Map<String, dynamic>> pool,
  DateTime startAt,
  DateTime endAt, {
  int limit = 2,
  bool allowFallback = false,
}) {
  final hit = <Map<String, dynamic>>[];
  for (final f in pool) {
    final m = (f['modified'] as num?)?.toInt();
    if (m == null) continue;
    final t = DateTime.fromMillisecondsSinceEpoch(m);
    if (!t.isBefore(startAt) && t.isBefore(endAt)) hit.add(f);
  }
  // [2026-12-02 Blue 令] 時間窗內零筆時的補位：取時間上最接近此窗的
  // 檔案（視窗開始以前最近的一批）——空長條塊比補位更沒用。
  // allowFallback 預設 false＝完全不變；兩端此刻牆長條塊開 true。
  if (hit.isEmpty && allowFallback) {
    final prior = <Map<String, dynamic>>[];
    for (final f in pool) {
      final m = (f['modified'] as num?)?.toInt();
      if (m == null) continue;
      if (DateTime.fromMillisecondsSinceEpoch(m).isBefore(startAt)) prior.add(f);
    }
    prior.sort((a, b) => (b['modified'] as num).compareTo(a['modified'] as num));
    return [
      for (final f in prior.take(limit))
        plainFileTitle(null, (f['path'] as String? ?? '').split('/').last),
    ];
  }
  hit.sort((a, b) => (b['modified'] as num).compareTo(a['modified'] as num));
  return [
    for (final f in hit.take(limit))
      plainFileTitle(null, (f['path'] as String? ?? '').split('/').last),
  ];
}

/// 決定性洗牌種子（YYYYMMDD‖格 k → FNV-1a 32-bit）——同一天同一格每次同序。
/// 出處：mobile_home_screen._daySeed（純函數，跨端複製並註明出處）。
int wallDaySeed(DominoSlot s, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final key =
      '${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}|${s.k}';
  var h = 0x811c9dc5;
  for (final c in key.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// 檔案卡白話標題（front matter title → 首個 # 標題 → 檔名去底線化）。
/// 出處：mobile_home_screen._plainFileTitle（純函數複製，同一判讀）。
String plainFileTitle(String? fullText, String fileName) {
  if (fullText != null && fullText.trim().isNotEmpty) {
    final lines = fullText.trimRight().split('\n');
    if (lines.first.trim() == '---') {
      for (var i = 1; i < lines.length; i++) {
        final l = lines[i].trim();
        if (l == '---') break;
        final m = RegExp(r'^title\s*[:：]\s*(.+)$').firstMatch(l);
        if (m != null) {
          final t = m.group(1)!
              .trim()
              .replaceAll(RegExp('^["\u0027]|["\u0027]\$'), '');
          if (t.isNotEmpty) return t;
        }
      }
    }
    var start = lines.first.trim() == '---' ? 1 : 0;
    if (start == 1) {
      for (var i = 1; i < lines.length; i++) {
        if (lines[i].trim() == '---') {
          start = i + 1;
          break;
        }
      }
    }
    for (var i = start; i < lines.length && i < start + 40; i++) {
      final m = RegExp(r'^#{1,3}\s+(.+)$').firstMatch(lines[i].trim());
      if (m != null && m.group(1)!.trim().isNotEmpty) {
        return m.group(1)!.trim();
      }
    }
  }
  if (fileName.isNotEmpty) {
    final dot = fileName.lastIndexOf('.');
    final base = dot > 0 ? fileName.substring(0, dot) : fileName;
    final spaced = base.replaceAll('_', ' ').trim();
    if (spaced.isNotEmpty) return spaced;
  }
  return '';
}

/// epoch ms → 「MM/DD HH:mm」在地時間（無效回空字串，誠實不編日期）。
/// 出處：mobile_home_screen._fileTimeLabel。
String fileTimeLabel(int? epochMs) {
  if (epochMs == null || epochMs <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.month)}/${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

/// [2026-12-08 圖磚三級 fallback 令] 圖磚標題——原始檔名在任何分支都不得
/// 出現在 UI（病灶：實牆出現「inspection-record-1796355409250-IMG 5165」
/// 垃圾標題＝plainFileTitle(null, basename) 檔名直出）。三級：
///   ① 該圖有 vision 判讀（照片視覺判讀線：VisionEmbeddingPipeline 把
///      描述寫進 asset_index.content_text；panel 掃描期批次預載進
///      visionCache——渲染期零 IO）→ 取判讀第一句截 60 字
///   ② 無判讀 → 白話日期（時間來源＝檔案 modified：「12/7 午後」式：
///      5-11 晨／11-14 午／14-17 午後／17-21 晚／夜間只留日期）
///   ③ 連日期都沒有 → 空字串（標題不顯示）
/// 決定性：純函數、零 IO——同檔恆同標題。文字磚不動（已走 fullText 萃取）。
/// [fileName] 僅為呼叫端簽名保留——本函數任何分支都不得回傳檔名內容。
String wallImageTitle(
    String fileName, String? visionText, int? modifiedEpochMs) {
  // ① vision 判讀第一句（句末標點前或滿 60 字）
  // [12-08  metadata 刀] 判讀庫 content_text 開頭常掛結構頭
  // 「[資料夾: …] [分類: …] [屬性: …]」——先整段剝除：
  //   剝完仍有散文 → 取第一句；只剩結構頭 → 取資料夾葉層名
  //   （「…/象耳鹿角蕨子株」葉層就是人類標題，內容為王令）；
  //   都沒有 → 落 ② 白話日期。任何情形不得洩方括號結構頭。
  if (visionText != null) {
    var v = visionText.trim();
    if (v.isNotEmpty) {
      // 資料夾葉層名備援（在任何剝除前先抓）
      final folder =
          RegExp(r'\[資料夾[:：]\s*([^\]]+)\]').firstMatch(v)?.group(1);
      var prose = v.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim();
      // 判讀散文裡常嵌原始檔名 token（「[來源: x] IMG_5164.JPG 這幅影像...」）
      // ——全位置剝除檔名樣式字串（含副檔名），雜誌牆上不得出現任何檔名。
      prose = prose
          .replaceAll(
              RegExp(
                  r'[\w\-. ]*?\.(?:jpg|jpeg|png|gif|webp|heic|heif|tiff?|bmp)',
                  caseSensitive: false),
              ' ')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      if (prose.isEmpty && folder != null && folder.trim().isNotEmpty) {
        final leaf = folder.trim().split('/').last.trim();
        if (leaf.isNotEmpty) {
          return leaf.length > 60 ? '${leaf.substring(0, 60)}…' : leaf;
        }
      }
      v = prose;
      if (v.isNotEmpty) {
        final cut = RegExp(r'[。．！？!?；;\n]').firstMatch(v);
        var s = (cut != null && cut.start > 0) ? v.substring(0, cut.start) : v;
        s = s.trim();
        if (s.isNotEmpty) return s.length > 60 ? '${s.substring(0, 60)}…' : s;
      }
    }
  }
  // ② 白話日期（誠實不編日期：modified 無效就不出）
  final d = _colloquialDateLabel(modifiedEpochMs);
  if (d.isNotEmpty) return d;
  // ③ 空字串＝標題不顯示
  return '';
}

/// epoch ms → 「M/D 時段」白話標籤（晨／午／午後／晚；夜間 21-5 只留 M/D）。
String _colloquialDateLabel(int? epochMs) {
  if (epochMs == null || epochMs <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
  final md = '${dt.month}/${dt.day}';
  final h = dt.hour;
  if (h >= 5 && h < 11) return '$md 晨';
  if (h >= 11 && h < 14) return '$md 午';
  if (h >= 14 && h < 17) return '$md 午後';
  if (h >= 17 && h < 21) return '$md 晚';
  return md; // 夜間：只留日期
}

/// 池項目取圖磚時間（manifest 的 'modified' 優先，測試樁 'ts' 後備）。
int? wallImageModified(Map<String, dynamic> f) =>
    (f['modified'] as num?)?.toInt() ?? (f['ts'] as num?)?.toInt();

// ═══════════════════════════════════════════════════════════════
// 單一真相源 3：一面牆的內容組裝
// ═══════════════════════════════════════════════════════════════
//
// 匯入端（panel）負責把池、imageCache（path→縮圖 bytes）、textCache（path→全文）
// 預先備好；本函數純組裝 DominoWallContent。組裝規則是手機端 _contentForPage 的
// 桌面比照版（同砖型、同內容規則；跨頁去重輪轉精簡為「全池已快取圖 seeded 洗牌
// ＋環形輪轉」，骨牌分割韻律由 DominoWall widget 自保）。

class NowWallInput {
  final List<Map<String, dynamic>> pool; // 已過濾＋modified 新→舊排序
  final Map<String, Uint8List> imageCache; // path → 縮圖 jpeg bytes
  final Map<String, String> textCache; // path → 全文
  final List<Map<String, String>> dreams; // now_content 產出（含 conclusion/decision/createdAt）
  final DateTime? pairedAt; // 相伴起算原點（里程碑）
  final ValueChanged<String>? onImageTap;
  final ValueChanged<String>? onTextTap;
  final int perPage;

  const NowWallInput({
    required this.pool,
    required this.imageCache,
    required this.textCache,
    required this.dreams,
    this.pairedAt,
    this.onImageTap,
    this.onTextTap,
    this.perPage = 5,
  });
}

/// 組裝第 [page] 頁一面牆。[slot]＝當前時刻格（DominoEngine.currentSlot()）——
/// 比照手機端：全牆共用同一 slot（骨牌韻律由 k+dateKey 決定），page 決定切片
/// 與補圖起始偏移。
DominoWallContent buildDominoWallContent(
    NowWallInput inp, int page, DominoSlot slot) {
  final pool = inp.pool;
  // 注：一面牆綁一個 slot（k 決定骨牌隨機韻律）；跨頁輪轉由 page 決定起始圖。
  final items = pool.skip(page * inp.perPage).take(inp.perPage).toList();

  Uint8List? hero;
  Uint8List? strip;
  final minis = <Uint8List>[];
  final miniPaths = <String>[];
  String heroPath = '', stripPath = '';
  Map<String, dynamic>? textItem;

  for (final f in items) {
    final path = f['path'] as String? ?? '';
    if (path.isEmpty) continue;
    if (wallIsTextFile(f)) {
      textItem ??= f; // 頁內最新文字檔（池已排序，第一個即最新）
      continue;
    }
    final img = inp.imageCache[path];
    if (img == null || img.isEmpty) continue; // 只收真有 bytes 的圖（誠實不佔假位）
    if (hero == null) {
      hero = img;
      heroPath = path;
    } else if (strip == null) {
      strip = img;
      stripPath = path;
    } else if (minis.length < 2) {
      minis.add(img);
      miniPaths.add(path);
    }
  }

  // 補圖：全池已快取圖 seeded 洗牌＋環形輪轉（每頁起始錯位，頁頁不撞同一批）。
  final usedPaths = <String>{
    if (heroPath.isNotEmpty) heroPath,
    if (stripPath.isNotEmpty) stripPath,
    ...miniPaths,
  };
  bool slotOpen() => hero == null || strip == null || minis.length < 2;
  if (slotOpen()) {
    final cachedImages = <String>[];
    for (final f in pool) {
      if (wallIsTextFile(f)) continue;
      final p = f['path'] as String? ?? '';
      if (p.isNotEmpty && (inp.imageCache[p]?.isNotEmpty ?? false)) {
        cachedImages.add(p);
      }
    }
    if (cachedImages.isNotEmpty) {
      final rng = math.Random(wallDaySeed(slot));
      cachedImages.shuffle(rng);
      final start = (page * 4) % cachedImages.length;
      for (var gi = 0; gi < cachedImages.length && slotOpen(); gi++) {
        final path = cachedImages[(start + gi) % cachedImages.length];
        if (usedPaths.contains(path)) continue;
        final bytes = inp.imageCache[path]!;
        if (hero == null) {
          hero = bytes;
          heroPath = path;
        } else if (strip == null) {
          strip = bytes;
          stripPath = path;
        } else {
          minis.add(bytes);
          miniPaths.add(path);
        }
        usedPaths.add(path);
      }
    }
  }
  while (minis.length > 2) {
    minis.removeLast();
    if (miniPaths.isNotEmpty && miniPaths.length > minis.length) {
      miniPaths.removeLast();
    }
  }

  // 文字磚真內容
  final textPath = textItem == null ? '' : textItem['path'] as String? ?? '';
  final textName = textItem == null ? '' : wallNameOf(textItem!);
  final fullText = inp.textCache[textPath];
  final isMoment = slot.source == CarouselSource.moment;
  final quote = fullText != null && fullText.trim().isNotEmpty
      ? fullText.trim()
      : (textName.isNotEmpty
          ? textName
          : (isMoment ? '時針與分針又相遇了一次。' : ''));
  final heroName = heroPath.isEmpty ? '' : wallNameOf({'path': heroPath});

  // 時刻磚：里程碑命中（滿月/第100天/週年）→ 標籤；否則「時 刻」常駐。
  String momentTitle = '時 刻';
  if (isMoment && inp.pairedAt != null) {
    momentTitle = momentMilestoneLabel(inp.pairedAt!) ?? '時 刻';
  }

  // VAULT 資料磚縮圖：本頁已用圖之外第一張已快取圖（全池新→舊＝最新優先）。
  Uint8List? dataThumb;
  String dataThumbPath = '';
  final usedByPage = <String>{
    if (heroPath.isNotEmpty) heroPath,
    if (stripPath.isNotEmpty) stripPath,
    ...miniPaths,
    if (textPath.isNotEmpty) textPath,
  };
  for (final f in pool) {
    if (wallIsTextFile(f)) continue;
    final path = f['path'] as String? ?? '';
    if (path.isEmpty || usedByPage.contains(path)) continue;
    final bytes = inp.imageCache[path];
    if (bytes == null || bytes.isEmpty) continue;
    dataThumb = bytes;
    dataThumbPath = path;
    break;
  }

  final dateKey =
      '${DateTime.now().year}${DateTime.now().month.toString().padLeft(2, '0')}${DateTime.now().day.toString().padLeft(2, '0')}';

  return DominoWallContent(
    heroImage: hero,
    heroCaption: heroName,
    quote: quote,
    quoteSource: textPath.isNotEmpty ? textName : '時刻 · 第 ${slot.k} 格',
    quoteTitle: plainFileTitle(fullText, textName),
    quoteTime:
        fileTimeLabel(textItem == null ? null : (textItem['modified'] as num?)?.toInt()),
    quotePath: textPath,
    stripImage: strip,
    stripPath: stripPath,
    heroPath: heroPath,
    minis: minis,
    miniPaths: miniPaths,
    momentTitle: momentTitle,
    momentDetail: '',
    dataValue: '${pool.length}',
    dataLabel: 'VAULT 素材池 · ${wallPageCount(pool, perPage: inp.perPage)} 頁',
    dataThumb: dataThumb,
    dataThumbPath: dataThumbPath,
    dreams: inp.dreams,
    isFirstChildPage: page == 0,
    onImageTap: inp.onImageTap,
    onTextTap: inp.onTextTap,
  );
}

/// 一面牆的 slot 資訊（DominoWall 標頭用）。
DominoSlotInfo wallSlotInfo(DominoSlot slot, int page,
    {int? slotAssetCount, List<String> preview = const []}) {
  final now = DateTime.now();
  final dateKey =
      '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  return DominoSlotInfo(
    k: slot.k,
    total: DominoEngine.totalSlotsPerDay,
    sourceLabel: slot.source == CarouselSource.moment ? '時刻' : '素材',
    windowLabel: _formatWindow(slot),
    dateKey: '$dateKey-p$page',
    slotAssetCount: slotAssetCount,
    preview: preview,
  );
}

String _formatWindow(DominoSlot s) {
  String two(int n) => n.toString().padLeft(2, '0');
  String hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
  return '${hm(s.startAt)}–${hm(s.endAt)}';
}
