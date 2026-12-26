// reflection_collide_service.dart
// [向量庫補完計劃 §A6 2026-12-19 Blue 開案] 反省迴路 v0——知識複利，主動碰撞。
//
// 定義（案卷 §A6）：cross_reference_service 是被動的（你問它才碰）。本刀升級
// 成「空閒/cron 時段主動把『最近入庫』×『半年前的庫』對撞」，產出
// 「新資料可能改寫了哪個舊結論」候選單。
//
// ⚠️ 防呆鐵則（案卷明示，code review 重點）：
//   碰撞結果【只進情報池】（本報告 JSON 落盤），永不直接改記憶——
//   記憶鐵律：永不刪，改寫＝新增註記。本服務【零寫記憶表】：
//   對 DB 只有一條 SELECT（asset_index 輕欄位），UPDATE/INSERT/DELETE 零。
//
// 兩層架構：
//   1. 碰撞引擎（純向量、零模型）：新列（最近 recentDays 天入庫）× 舊列
//      （created_at 相差 > gapDays 天），cos > 閾值（預設 0.72）→ 候對。
//      純函數 [collideCrossTime]，假向量注入測試鎖死。
//   2. 判讀層（走 DGX q38n，Blue 令「讓 DGX 穩穩地跑」——禁走雲端 API）：
//      每個候對送一句 prompt，回「VERDICT=改寫|補充|無關 ＋一句理由」。
//      端點 fallback 階梯 + 模型名執行期 GET /v1/models 現取禁寫死
//      （比照 logprob_decision_service / concept_extractor 協議鐵則）。
//      q38n 不可達 → 候對清單照落盤、verdict 欄留 null（誠實降級不假成功）。
//
// 落盤：brain_state/reflection_collide_v1.json（冪等覆蓋重建，先 .tmp 再
// rename）。路徑比照 void_scout_service 約定：$BRIDGE_BRAIN_STATE 覆寫 ??
// ~/Library/Application Support/<APP_SUPPORT_DIR>/brain_state。
//
// 掛接：v0 純服務＋手觸發 [runReflectionCollide()]。
// 【C1 發車 2026-12-20】上排程——比照 void_scout runGuarded 現成先例：
// [ReflectionCollideService.runGuarded()] 一天最多一輪（brain_meta
// 'reflection_collide_last_run' 時間戳防刷閘、fail-open），由
// brain_container_service 啟動鏈掛 Timer（延遲首輪＋每日輪），
// 每晚一輪碰撞判讀、候對單進情報池（零改記憶，風險最低——案卷發車清單 C1）。
//
// 校準（12-19 活庫實測）：庫 11,112 列有向量，created_at 分佈 0～141 天前
// （2026-07-31 大批 ＋ 12 月增量）。recentDays=14 × gapDays=90 下新側約
// 數百列 × 舊側（7-31 批為主）數千列，O(N×M) 點積在 Mac 承受範圍內。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';
import 'cluster_assigner_service.dart' show vecOfBlob;

/// 跨時碰撞結果（一條候對：新記憶 × 可能改寫到的舊記憶）。
class CollidePair {
  final String newId;
  final String oldId;
  final String newPreview;
  final String oldPreview;

  /// 新列與舊列的 created_at 相差天數
  final int gapDays;
  final double cosine;

  /// DGX 判讀：'改寫' | '補充' | '無關'；null = 判讀層不可達/失敗（誠實留白）
  final String? verdict;
  final String? reason;

  const CollidePair({
    required this.newId,
    required this.oldId,
    required this.newPreview,
    required this.oldPreview,
    required this.gapDays,
    required this.cosine,
    this.verdict,
    this.reason,
  });

  CollidePair withVerdict(String? verdict, String? reason) => CollidePair(
        newId: newId,
        oldId: oldId,
        newPreview: newPreview,
        oldPreview: oldPreview,
        gapDays: gapDays,
        cosine: cosine,
        verdict: verdict,
        reason: reason,
      );

  Map<String, dynamic> toJson() => {
        'new_id': newId,
        'old_id': oldId,
        'new_preview': newPreview,
        'old_preview': oldPreview,
        'gap_days': gapDays,
        'cosine': double.parse(cosine.toStringAsFixed(4)),
        'verdict': verdict,
        'reason': reason,
      };
}

/// 碰撞引擎純函數（零模型、零 IO）——測試鎖死用。
///
/// [rows]：全庫候選池（id → (向量, created_at 毫秒, 預覽名)）。
/// 新側 = created_at >= now − recentDays；舊側 = 與「該新列」的 created_at
/// 相差 > gapDays（逐對判定，非全域常數）。cos > [cosThreshold]（嚴格大於）
/// → 候對。每個新列至多留 [topPerNew] 個舊鄰居（cos 最高者先），
/// 全域再依 cos 降序截到 [maxPairs]。
List<CollidePair> collideCrossTime({
  required Map<String, ({List<double> vec, int createdAtMs, String preview})>
      rows,
  required DateTime now,
  int recentDays = 14,
  int gapDays = 90,
  double cosThreshold = ReflectionCollideService.cosThreshold,
  int topPerNew = 3,
  int maxPairs = 60,
}) {
  final recentCutoff =
      now.subtract(Duration(days: recentDays)).millisecondsSinceEpoch;
  final newIds = <String>[];
  final oldIds = <String>[];
  for (final e in rows.entries) {
    if (e.value.createdAtMs >= recentCutoff) {
      newIds.add(e.key);
    } else {
      oldIds.add(e.key);
    }
  }
  // 舊側 norm 預先算一次（O(M·d)）
  final oldNorms = <String, double>{};
  for (final id in oldIds) {
    var n = 0.0;
    for (final x in rows[id]!.vec) {
      n += x * x;
    }
    oldNorms[id] = math.sqrt(n);
  }
  final out = <CollidePair>[];
  for (final nid in newIds) {
    final nv = rows[nid]!;
    var nNorm = 0.0;
    for (final x in nv.vec) {
      nNorm += x * x;
    }
    nNorm = math.sqrt(nNorm);
    if (nNorm == 0) continue;
    // 該新列的舊鄰居 TopK（min-heap 簡化：全收集再排序，M 千級可承受）
    final hits = <CollidePair>[];
    for (final oid in oldIds) {
      final ov = rows[oid]!;
      // 時距閘：新列必須比舊列晚 > gapDays 天（旧→新才有「改寫」方向性）
      final gap = (nv.createdAtMs - ov.createdAtMs) / 86400000.0;
      if (gap <= gapDays) continue;
      var dot = 0.0;
      final a = nv.vec;
      final b = ov.vec;
      final len = a.length < b.length ? a.length : b.length;
      for (var i = 0; i < len; i++) {
        dot += a[i] * b[i];
      }
      final oNorm = oldNorms[oid]!;
      if (oNorm == 0) continue;
      final cos = dot / (nNorm * oNorm);
      if (cos > cosThreshold) {
        hits.add(CollidePair(
          newId: nid,
          oldId: oid,
          newPreview: nv.preview,
          oldPreview: ov.preview,
          gapDays: gap.floor(),
          cosine: cos,
        ));
      }
    }
    hits.sort((a, b) => b.cosine.compareTo(a.cosine));
    out.addAll(hits.take(topPerNew));
  }
  out.sort((a, b) => b.cosine.compareTo(a.cosine));
  return out.take(maxPairs).toList();
}

/// VERDICT 行解析純函數——「VERDICT=改寫|補充|無關 ＋一句理由」容錯解析。
/// 抓不到三類之一 → (null, null)（誠實：不猜）。
({String? verdict, String? reason}) parseVerdictLine(String text) {
  // 容錯：大小寫、全形等號、VERDICT: 冒號寫法都吃；繁簡雙兼容
  //（prompt 用簡體下指令→模型多回簡體「改写」，但繁中環境也可能回「改寫」）
  final m = RegExp(
          r'VERDICT\s*[=＝:：]\s*(改寫|改写|補充|补充|無關|无关)',
          caseSensitive: false)
      .firstMatch(text);
  if (m == null) return (verdict: null, reason: null);
  // 正規化為繁體三類（單一真相：報告欄位用詞與案卷一致）
  const norm = {
    '改写': '改寫',
    '补充': '補充',
    '无关': '無關',
  };
  final verdict = norm[m.group(1)] ?? m.group(1);
  // 理由＝VERDICT 詞之後的剩餘文字（去頭尾標點空白）
  final tail = text
      .substring(m.end)
      .trim()
      .replaceAll(RegExp(r'^[＋+，,。:：\-—]+'), '')
      .trim();
  return (verdict: verdict, reason: tail.isEmpty ? null : tail);
}

/// 判讀 prompt（案卷指定句式）。
String buildCollidePrompt(String oldText, String newText) =>
    '这两段记忆（旧/新）是否互相改写、补充、还是无关？'
    '只回一行：VERDICT=改写|补充|无关 ＋ 一句理由。\n'
    '【旧】$oldText\n'
    '【新】$newText';

/// 判讀 seam——fake 注入用（單測不碰網路）。
typedef VerdictJudge = Future<({String? verdict, String? reason})> Function(
    String oldText, String newText);

class ReflectionCollideResult {
  final int newCount;
  final int oldCount;
  final List<CollidePair> pairs;
  final bool dgxReached; // 判讀層本轮是否至少成功判到一筆
  final Duration elapsed;

  const ReflectionCollideResult({
    required this.newCount,
    required this.oldCount,
    required this.pairs,
    required this.dgxReached,
    required this.elapsed,
  });

  bool get skipped => newCount == 0 && oldCount == 0 && pairs.isEmpty;

  Map<String, dynamic> toJson() => {
        'collided_at': DateTime.now().toIso8601String(),
        'schema': 'reflection_collide_v1',
        'new_count': newCount,
        'old_count': oldCount,
        'pair_count': pairs.length,
        'dgx_reached': dgxReached,
        'elapsed_ms': elapsed.inMilliseconds,
        'rules': {
          'cos_threshold': ReflectionCollideService.cosThreshold,
          'gap_days': ReflectionCollideService.gapDays,
          'recent_days': ReflectionCollideService.recentDays,
        },
        // 防呆鐵則註記：本檔案是情報池，不是記憶——記憶永不刪
        'note': '碰撞結果只進情報池，永不直接改記憶（記憶鐵律：永不刪）',
        'pairs': pairs.map((e) => e.toJson()).toList(),
      };
}

/// 反省迴路本體。
class ReflectionCollideService {
  ReflectionCollideService._();
  static final ReflectionCollideService instance = ReflectionCollideService._();

  /// cosine 閾值（案卷 §A6 指定 0.72，嚴格大於才入選）
  static const double cosThreshold = 0.72;

  /// 新舊時距門檻（>90 天才算「跨時空」）
  static const int gapDays = 90;

  /// 「最近入庫」定義：最近 N 天
  static const int recentDays = 14;

  /// 每新列至多幾個舊鄰居
  static const int topPerNew = 3;

  /// 全域候對上限（判讀層每對一請求，上限防轟炸 DGX）
  static const int maxPairs = 60;

  /// 端點 fallback 階梯（比照 logprob_decision_service 協議鐵則）
  static const List<String> _candidateBases = [
    'http://127.0.0.1:18400/v1',
    'http://spark-f043.local:18400/v1',
  ];

  /// 連線探測 timeout
  static const Duration _probeTimeout = Duration(seconds: 4);

  /// 單次判讀請求 timeout
  static const Duration _requestTimeout = Duration(seconds: 15);

  static const String reportFileName = 'reflection_collide_v1.json';

  /// [C1 發車 2026-12-20] 一天最多一輪（runGuarded 防刷閘，比照 void_scout
  /// _metaKeyLastRun 慣則——執行軌跡：brain_meta 這條時間戳＝最後啟動時間，
  /// 報告檔 collided_at＝最後成功落盤時間，儀表兩者可讀）。
  static const Duration minRunInterval = Duration(hours: 24);
  static const String metaKeyLastRun = 'reflection_collide_last_run';

  /// 端點快取（探通者勝，10 分鐘 TTL）
  String? _liveBase;
  String? _liveModel;
  DateTime? _probeAt;
  static const Duration _probeTtl = Duration(minutes: 10);

  bool _running = false;
  bool get isRunning => _running;

  /// [測試用] 注入判讀器（跳過整個 DGX HTTP 層）
  @visibleForTesting
  VerdictJudge? testJudge;

  /// [測試用] 覆寫落盤目錄（單測指到 tmp，不碰真 brain_state）
  @visibleForTesting
  String? testReportDir;

  /// [測試用] 清空快取
  @visibleForTesting
  void resetForTest() {
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    testJudge = null;
    testReportDir = null;
  }

  /// 報告落盤路徑（brain_state/，比照 void_scout_service 約定：
  /// $BRIDGE_BRAIN_STATE 覆寫 ?? 標準 Application Support/brain_state）。
  static String get reportPath {
    final dir = instance.testReportDir ??
        Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_state';
    return '$dir/$reportFileName';
  }

  /// 一輪碰撞。DB 未開／上一輪未結束 → skipped result（不動盤上舊報告）。
  /// [judge] 注入可覆蓋判讀層（測試/實驗用）；null → 走 DGX q38n。
  Future<ReflectionCollideResult> run({
    VerdictJudge? judge,
    Map<String, ({List<double> vec, int createdAtMs, String preview})>? rowsOverride,
    DateTime? nowOverride,
  }) async {
    final sw = Stopwatch()..start();
    if (_running) {
      return const ReflectionCollideResult(
        newCount: 0,
        oldCount: 0,
        pairs: [],
        dgxReached: false,
        elapsed: Duration.zero,
      );
    }
    _running = true;
    try {
      final now = nowOverride ?? DateTime.now();
      final rows = rowsOverride ?? _readRows();
      final recentCutoff =
          now.subtract(Duration(days: recentDays)).millisecondsSinceEpoch;
      var newCount = 0;
      var oldCount = 0;
      for (final r in rows.values) {
        if (r.createdAtMs >= recentCutoff) {
          newCount++;
        } else {
          oldCount++;
        }
      }
      var pairs = collideCrossTime(
        rows: rows,
        now: now,
        recentDays: recentDays,
        gapDays: gapDays,
        cosThreshold: cosThreshold,
        topPerNew: topPerNew,
        maxPairs: maxPairs,
      );
      debugPrint('[ReflectionCollide] 新 $newCount × 舊 $oldCount → '
          '候對 ${pairs.length} 對（cos>$cosThreshold、gap>$gapDays天）');

      // ── 判讀層（DGX q38n）──
      final effJudge = judge ?? testJudge ?? _dgxJudge;
      var verdictsOk = 0;
      final judged = <CollidePair>[];
      for (final p in pairs) {
        try {
          final v = await effJudge(p.oldPreview, p.newPreview);
          judged.add(p.withVerdict(v.verdict, v.reason));
          if (v.verdict != null) verdictsOk++;
        } catch (_) {
          judged.add(p); // verdict=null 誠實留白，候對照落盤
        }
      }
      pairs = judged;
      final dgxReached = verdictsOk > 0;
      if (!dgxReached && pairs.isNotEmpty) {
        debugPrint('[ReflectionCollide] 判讀層不可達——候對照落盤、verdict=null'
            '（誠實降級，不假成功）');
      }
      final res = ReflectionCollideResult(
        newCount: newCount,
        oldCount: oldCount,
        pairs: pairs,
        dgxReached: dgxReached,
        elapsed: sw.elapsed,
      );
      await _writeReport(res.toJson());
      _stampLastRun(); // [C1] 執行軌跡——最後啟動時間入 brain_meta
      debugPrint('[ReflectionCollide] 落盤 ${pairs.length} 對'
          '（判讀成功 $verdictsOk/${pairs.length}，${sw.elapsedMilliseconds}ms）');
      return res;
    } finally {
      _running = false;
    }
  }

  /// [C1 發車 2026-12-20] 排程輪專用：一天最多一輪，其餘靜默跳過。
  /// 比照 void_scout_service.runGuarded 現成先例——防刷閘讀 brain_meta
  /// 時間戳、失敗 fail-open（只 log，不影響啟動鏈其他服務）。
  /// DGX 不可達時由 [run] 本體誠實降級（候對照落盤 verdict=null），
  /// 此層不重複實作。上一輪未結束（_running）由 [run] 自行跳過。
  Future<void> runGuarded() async {
    if (_running) return;
    try {
      if (BrainDatabase.instance.isInitialized) {
        final last = _lastRunMs();
        if (last != null) {
          final gap =
              DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last));
          if (gap < minRunInterval) return; // 今天已跑過
        }
      }
      await run();
    } catch (e) {
      debugPrint('[ReflectionCollide] 排程輪失敗（不影響其他服務）: $e');
    }
  }

  int? _lastRunMs() {
    try {
      final rows = BrainDatabase.instance.db
          .select('SELECT value FROM brain_meta WHERE key = ?', [metaKeyLastRun]);
      if (rows.isEmpty) return null;
      final v = rows.first['value'];
      return v is int ? v : int.tryParse('$v');
    } catch (_) {
      return null;
    }
  }

  /// 執行軌跡——最後啟動時間寫 brain_meta（比照 void_scout 同款；儀表/
  /// MCP import_progress 可讀）。失敗 fail-open。
  void _stampLastRun() {
    try {
      if (!BrainDatabase.instance.isInitialized) return;
      BrainDatabase.instance.db.execute(
        'INSERT OR REPLACE INTO brain_meta (key, value) VALUES (?, ?)',
        [metaKeyLastRun, '${DateTime.now().millisecondsSinceEpoch}'],
      );
    } catch (_) {/* fail-open：報告檔 collided_at 仍是成功軌跡 */}
  }

  /// 讀庫（⚠️ 只讀：全服務對 DB 的唯一一條語句是這條 SELECT）。
  Map<String, ({List<double> vec, int createdAtMs, String preview})> _readRows() {
    final db = BrainDatabase.instance.db;
    final rows =
        <String, ({List<double> vec, int createdAtMs, String preview})>{};
    for (final r in db.select(
        'SELECT id, file_name, title, created_at, embedding FROM asset_index '
        'WHERE embedding IS NOT NULL '
        'AND (ghost_at IS NULL OR ghost_at = 0) '
        "AND COALESCE(index_status, '') != 'missing'")) {
      final v = vecOfBlob(r['embedding']);
      if (v == null) continue;
      final id = r['id'] as String;
      final name = (r['title'] as String?)?.trim();
      final preview =
          (name != null && name.isNotEmpty) ? name : (r['file_name'] as String? ?? id);
      rows[id] = (
        vec: v,
        createdAtMs: (r['created_at'] as int?) ?? 0,
        preview: preview.length > 120 ? preview.substring(0, 120) : preview,
      );
    }
    return rows;
  }

  /// 真·DGX 判讀器（默認）：端點階梯現取 → chat/completions → parse VERDICT。
  Future<({String? verdict, String? reason})> _dgxJudge(
      String oldText, String newText) async {
    final endpoint = await _resolveEndpoint();
    if (endpoint == null) return (verdict: null, reason: null);
    final base = endpoint.$1;
    final model = endpoint.$2;
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final req = await client.postUrl(Uri.parse('$base/chat/completions')).timeout(_requestTimeout);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'model': model,
        'messages': [
          {'role': 'user', 'content': buildCollidePrompt(oldText, newText)}
        ],
        'temperature': 0,
        'max_tokens': 64,
      }));
      final res = await req.close().timeout(_requestTimeout);
      if (res.statusCode != 200) return (verdict: null, reason: null);
      final body =
          await res.transform(utf8.decoder).join().timeout(_requestTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final text = (((json['choices'] as List?)?.first
              ['message'] as Map?)?['content'] ??
          '')
          .toString();
      return parseVerdictLine(text);
    } catch (_) {
      return (verdict: null, reason: null);
    } finally {
      client?.close(force: true);
    }
  }

  /// 端點 fallback 階梯：第一個 GET /models 探通者勝，快取 10 分鐘。
  /// 模型名執行期現取禁寫死（Clutch 漂移鐵則）。
  Future<(String base, String model)?> _resolveEndpoint() async {
    if (_liveBase != null && _liveModel != null && _probeAt != null) {
      if (DateTime.now().difference(_probeAt!) < _probeTtl) {
        return (_liveBase!, _liveModel!);
      }
    }
    for (final base in _candidateBases) {
      final model = await _fetchModelName(base);
      if (model != null) {
        _liveBase = base;
        _liveModel = model;
        _probeAt = DateTime.now();
        return (base, model);
      }
    }
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    return null;
  }

  /// GET {base}/models 取 data[0].id（比照 logprob_decision_service）
  Future<String?> _fetchModelName(String base) async {
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final req = await client.getUrl(Uri.parse('$base/models')).timeout(_probeTimeout);
      final res = await req.close().timeout(_probeTimeout);
      if (res.statusCode != 200) return null;
      final body =
          await res.transform(utf8.decoder).join().timeout(_probeTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final data = json['data'];
      if (data is! List || data.isEmpty) return null;
      final id = data[0]['id'];
      return (id is String && id.isNotEmpty) ? id : null;
    } catch (_) {
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  Future<void> _writeReport(Map<String, dynamic> json) async {
    try {
      final f = File(reportPath);
      await f.parent.create(recursive: true);
      // 冪等覆蓋重建：先寫 .tmp 再 rename
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(json));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[ReflectionCollide] 報告寫盤失敗（不影響本輪結果）: $e');
    }
  }
}

/// 手動觸發入口（v0 掛接面：之後接 cron/空閒排程時改呼叫端不動本服務）。
Future<ReflectionCollideResult?> runReflectionCollide() async {
  if (!BrainDatabase.instance.isInitialized) {
    debugPrint('[ReflectionCollide] BrainDatabase 未開，跳過本輪');
    return null;
  }
  return ReflectionCollideService.instance.run();
}

/// 讀盤上報告（UI 列表/查證用）。無檔或解析失敗 → null。
Map<String, dynamic>? readReflectionCollideReport() {
  try {
    final f = File(ReflectionCollideService.reportPath);
    if (!f.existsSync()) return null;
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
