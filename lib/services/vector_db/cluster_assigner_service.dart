// cluster_assigner_service.dart
// [星系治理 切片2 2026-12-10 Blue 開案] 增量歸屬——新檔入庫後接歸屬鏈
//
// 病：初期全量入庫走「IngestBackfillService._deriveTopicCluster」——純
// 檔名前綴/日期系列鍵（巡查紀錄-、bridge_image_、2026-06-13_晨間拾穗
// → 晨間拾穗），有生命感的 UMAP 叢。但增量入庫（fastScan → INSERT →
// generateEmbeddings）從不跑 _deriveTopicCluster（它只吃
// display_title IS NULL 的啟動回填列）→ 新檔全落 solo＝外圍星塵殼
// 「位置毫無規律地閃著」。實測 DB：solo 9,825 列（70%）。
//
// 歸屬規則（在真實 DB 上校準——見 commit 訊息）：
//   1. 先跑檔名系列鍵（_deriveTopicCluster 同規則——零成本、精確）
//   2. 有向量＋無系列鍵 → 最近叢質心 cosine（質心由該叢有向量的
//      成員現算，norm 後比較）
//   3. 雙閘門才歸屬：
//      a. sim >= 0.80（校準依據：真成員 p10=0.899/p2=0.818，
//         跨域噪訊 max≈0.77（.sol 打 quiet-2 假歸屬）；0.80 落在護城河）
//      b. root 親和——該叢成員中來自同 folder_root 的比例 >= 10%
//         （生成圖像跨 bridge_media 兩 root 737 列，10% 門檻相容；
//         橋樑計劃/Downloads 檔打不進農場叢＝正確 solo）
//   4. 都不過 → solo（最後手段，不是預設）
//
// 誠實邊界：
//   - 質心只用有真向量的成員（8,529/12,671 有向量；1,121 完全無向量
//     的先補嵌再歸屬——本服務不做嵌入）
//   - 無向量檔：只走系列鍵；向量後補（夜戰回填任務分批跑）
//   - 冪等：只重寫 topic_cluster='solo' 或 NULL 的列，人工/上游已歸屬
//     的絕不覆蓋（尊重使用者手動歸類）

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';

/// 歸屬判定純函數——測試鎖死的核心語意。
///
/// 回傳最近的叢名（雙閘門通過）或 null（真 solo——最後手段）。
String? assignCluster({
  required List<double> vector,
  required Map<String, List<double>> centroids,
  required String folderRoot,
  required Map<String, Map<String, int>> clusterRootCounts,
  double simThreshold = 0.80,
  double rootShareMin = 0.10,
}) {
  String? bestCluster;
  var bestSim = -1.0;
  for (final e in centroids.entries) {
    final cvec = e.value;
    var sim = 0.0;
    for (var i = 0; i < vector.length && i < cvec.length; i++) {
      sim += vector[i] * cvec[i];
    }
    if (sim > bestSim) {
      bestSim = sim;
      bestCluster = e.key;
    }
  }
  if (bestCluster == null || bestSim < simThreshold) return null;

  // root 親和閘：該叢有多少比例成員來自同 folder_root
  final roots = clusterRootCounts[bestCluster];
  if (roots == null) return null;
  final tot = roots.values.fold(0, (a, b) => a + b);
  if (tot == 0) return null;
  final share = (roots[folderRoot] ?? 0) / tot;
  if (share < rootShareMin) return null;

  return bestCluster;
}

/// blob（768 float32 little-endian）→ List<double>。
List<double>? vecOfBlob(dynamic blob) {
  if (blob is! List<int>) return null;
  if (blob.isEmpty || blob.length % 4 != 0) return null;
  final bd = ByteData.sublistView(
      blob is Uint8List ? blob : Uint8List.fromList(blob));
  return List<double>.generate(
    blob.length ~/ 4,
    (i) => bd.getFloat32(i * 4, Endian.little),
  );
}

class ClusterAssignResult {
  final int checked;
  final int bySeriesKey; // 檔名系列鍵歸屬（零成本精確）
  final int byVector; // 質心歸屬（雙閘門）
  final int stayedSolo; // 真 solo（誠實保留）
  final int noVector; // 無向量（留給補嵌回填）
  final Duration elapsed;

  const ClusterAssignResult({
    required this.checked,
    required this.bySeriesKey,
    required this.byVector,
    required this.stayedSolo,
    required this.noVector,
    required this.elapsed,
  });

  Map<String, dynamic> toJson() => {
        'checked': checked,
        'by_series_key': bySeriesKey,
        'by_vector': byVector,
        'stayed_solo': stayedSolo,
        'no_vector': noVector,
        'elapsed_ms': elapsed.inMilliseconds,
      };
}

class ClusterAssignerService {
  ClusterAssignerService._();
  static final ClusterAssignerService instance = ClusterAssignerService._();

  /// 質心至少 5 成員（噪訊叢不入場）。
  static const int minClusterSize = 5;

  /// 歸屬相似度閘（校準見檔頭）。
  static const double simThreshold = 0.80;

  /// root 親和閘（生成圖像跨 root 相容門檻）。
  static const double rootShareMin = 0.10;

  bool _running = false;
  bool get isRunning => _running;

  /// 對 solo/NULL 列跑歸屬。冪等（只碰 solo/NULL）。批量 [limit] 禮貌回填。
  Future<ClusterAssignResult> assign({
    int limit = 500,
    bool quiet = false,
  }) async {
    final sw = Stopwatch()..start();
    if (!BrainDatabase.instance.isInitialized) {
      return const ClusterAssignResult(
          checked: 0,
          bySeriesKey: 0,
          byVector: 0,
          stayedSolo: 0,
          noVector: 0,
          elapsed: Duration.zero);
    }
    if (_running) {
      if (!quiet) debugPrint('[ClusterAssign] 上一輪未完，跳過');
      return const ClusterAssignResult(
          checked: 0,
          bySeriesKey: 0,
          byVector: 0,
          stayedSolo: 0,
          noVector: 0,
          elapsed: Duration.zero);
    }
    _running = true;
    try {
      return _run(sw, limit, quiet: quiet);
    } finally {
      _running = false;
    }
  }

  ClusterAssignResult _run(Stopwatch sw, int limit, {required bool quiet}) {
    final db = BrainDatabase.instance.db;

    // ── 質心預載：每叢（>=5 有向量成員）平均向量 + root 分佈 ──
    final centroids = <String, List<double>>{};
    final clusterRootCounts = <String, Map<String, int>>{};
    final clusterMembers = <String, List<List<double>>>{};
    for (final r in db.select('''
      SELECT topic_cluster, folder_root, embedding FROM asset_index
      WHERE topic_cluster IS NOT NULL AND topic_cluster != 'solo'
        AND embedding IS NOT NULL
    ''')) {
      final c = r['topic_cluster'] as String;
      final root = r['folder_root'] as String? ?? '';
      clusterRootCounts.putIfAbsent(c, () => {});
      clusterRootCounts[c]![root] = (clusterRootCounts[c]![root] ?? 0) + 1;
      final v = vecOfBlob(r['embedding']);
      if (v != null) clusterMembers.putIfAbsent(c, () => []).add(v);
    }
    for (final e in clusterMembers.entries) {
      if (e.value.length < minClusterSize) continue; // 噪訊叢不入場
      final n = e.value.length;
      final dim = e.value.first.length;
      final cent = List<double>.filled(dim, 0.0);
      for (final v in e.value) {
        for (var i = 0; i < dim; i++) {
          cent[i] += v[i];
        }
      }
      var norm = 0.0;
      for (var i = 0; i < dim; i++) {
        cent[i] /= n;
        norm += cent[i] * cent[i];
      }
      norm = math.sqrt(norm);
      centroids[e.key] = norm > 0
          ? cent.map((x) => x / norm).toList()
          : cent;
    }
    if (!quiet) {
      debugPrint(
          '[ClusterAssign] 質心 ${centroids.length} 叢（成員門檻 $minClusterSize）');
    }

    // ── 待歸屬列：solo/NULL，活檔優先（ghost 與 status=missing 死列不
    // 浪費計算）；created_at DESC＝新檔先歸（增量情境優先，舊積壓慢慢
    // 分批回填）。誠實邊界：status='missing' 但 ghost_at 尚未被同步器
    // 標上的列（下輪 GhostSync 才標）也在這裡先擋——它們多數是真幽靈。
    final pending = db.select('''
      SELECT id, file_name, folder_root, embedding FROM asset_index
      WHERE (topic_cluster IS NULL OR topic_cluster = 'solo')
        AND (ghost_at IS NULL OR ghost_at = 0)
        AND COALESCE(index_status, '') != 'missing'
      ORDER BY created_at DESC
      LIMIT ?
    ''', [limit]);

    var bySeriesKey = 0, byVector = 0, stayedSolo = 0, noVector = 0;
    for (final r in pending) {
      final id = r['id'] as String;
      final fname = r['file_name'] as String? ?? '';
      final root = r['folder_root'] as String? ?? '';

      // 路1：檔名系列鍵（與 IngestBackfillService._deriveTopicCluster
      // 同規則——單一真相在檔名規則）。solo 結果直接跳過。
      final key = seriesKeyOf(fname);
      if (key != 'solo') {
        db.execute(
          'UPDATE asset_index SET topic_cluster = ? WHERE id = ?',
          [key, id],
        );
        bySeriesKey++;
        continue;
      }

      // 路2：向量質心（雙閘門）
      final v = vecOfBlob(r['embedding']);
      if (v == null) {
        noVector++;
        continue; // 留給補嵌回填
      }
      final hit = assignCluster(
        vector: v,
        centroids: centroids,
        folderRoot: root,
        clusterRootCounts: clusterRootCounts,
        simThreshold: simThreshold,
        rootShareMin: rootShareMin,
      );
      if (hit != null) {
        db.execute(
          'UPDATE asset_index SET topic_cluster = ? WHERE id = ?',
          [hit, id],
        );
        byVector++;
      } else {
        stayedSolo++; // 真 solo——最後手段，誠實保留
      }
    }

    final res = ClusterAssignResult(
      checked: pending.length,
      bySeriesKey: bySeriesKey,
      byVector: byVector,
      stayedSolo: stayedSolo,
      noVector: noVector,
      elapsed: sw.elapsed,
    );
    if (!quiet || bySeriesKey + byVector > 0) {
      debugPrint('[ClusterAssign] ✅ ${res.toJson()}');
    }
    try {
      db.execute(
        "INSERT OR REPLACE INTO brain_meta (key, value) VALUES "
        "('cluster_assign_status', ?)",
        ['{"by_series_key":$bySeriesKey,"by_vector":$byVector,'
            '"stayed_solo":$stayedSolo,"no_vector":$noVector}'],
      );
    } catch (_) {}
    return res;
  }

  /// 系列鍵推導（與 IngestBackfillService._deriveTopicCluster 同規則）。
  /// 公開讓「增量歸屬」與測試共用同一個真相源。
  static String seriesKeyOf(String fileName) {
    var name = fileName.trim();
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    for (final prefix in [
      'inspection-record-',
      'bridge_image_',
      'canvas-workflow-',
      'pack_',
    ]) {
      if (name.startsWith(prefix)) {
        return switch (prefix) {
          'inspection-record-' => '巡查紀錄',
          'bridge_image_' => '生成圖像',
          'canvas-workflow-' => '畫布工作流',
          _ => '打包',
        };
      }
    }
    final m = RegExp(r'^\d{4}-\d{2}-\d{2}[_-](.+)$').firstMatch(name);
    if (m != null) return m.group(1)!;
    final m2 = RegExp(r'^([\u4e00-\u9fa5]{2,8})[_-]').firstMatch(name);
    if (m2 != null) return m2.group(1)!;
    return 'solo';
  }
}
