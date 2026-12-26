// drift_observer_service.dart
// [向量庫補完計劃 §A5 2026-12-19 Blue 開案] 意義漂移觀測 v0——cluster centroid
// 時間序列＋漂移速率報告落盤。
//
// 定義（案卷 §A5）：對每個穩定聚類（topic_cluster 欄值，id 跨重建穩定已由
// A3 稽核——讀法照抄 topic_trajectory_service：DISTINCT topic_cluster 排除
// solo/NULL/幽靈/missing）維護「centroid 時間序列」：成員按時間分桶
// （預設一季＝90 天），每桶質心 = normalize(mean(桶內向量))；相鄰桶漂移速率
// = 1 − cos(centroid_q, centroid_{q+1})。漂移速率 > [driftSignificantThreshold]
// （0.03 常數）→ 該段標記「漂移顯著」。
//
// 桶座標系：以「epoch 起算的固定季度格線」（ts ~/ bucketMs 整數除法），
// 空桶照序列留位（centroid=null，速率跨桶計算）——同一庫重跑桶邊界永不抖動
//（冪等），不會因資料決定分位數而漂移。
//
// 落盤：brain_state/drift_report_v1.json（冪等覆蓋重建，先 .tmp 再 rename）。
// 路徑比照 void_scout_service 約定：$BRIDGE_BRAIN_STATE 覆寫 ??
// ~/Library/Application Support/<APP_SUPPORT_DIR>/brain_state。
//
// 可重跑：[DriftObserverService.runOnce()] 為正式重跑路徑（非一次性腳本）——
// 指挥官重現單一行指令：
//   BRIDGE_DRIFT_SMOKE=1 flutter test test/services/vector_db/drift_report_run_test.dart
//（煙霧測試經 testMembersReader seam 走唯讀直連，報告/落盤/排序邏輯 100%
//  複用產品程式碼；檔帳永在盤上——A3 教訓：煙霧腳本自清＝宣稱無檔帳）。
//
// 生命樹儀表掛點（誠實列後續刀）：dream_reflection／life_tree 現行選材走
// life_tree_store（int id 語意），與 asset_index（String id 系）纏繞同 A3——
// v0 先落盤 drift_report_v1.json，供夢境/儀表後續刀直接讀盤（比照
// readTrajectoryReport 慣例）。
//
// 誠實邊界：
//   - 只算「有向量且已歸屬具名 cluster」的列（solo/NULL/幽靈/missing 不進序列）
//   - 桶內質心是算術平均後再歸一化（球面平均的 v0 近似，未做迭代 slerp 質心）
//   - 「漂移顯著」是觀測標記不是因果判定（意義真的變了？還是入庫來源換了？
//     判讀屬反省迴路 A6／夢境層的工作）
//   - 只有單一非空桶的叢（資料未跨季）速率序列為空，significant=false 誠實呈現

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';
import 'cluster_assigner_service.dart' show vecOfBlob;

/// 漂移顯著閾值：相鄰桶 centroid cosine 距離 > 此值 → 標記「漂移顯著」。
/// 0.03 ≈ cos < 0.97：同一議題的座標在兩季間明顯挪位。
const double driftSignificantThreshold = 0.03;

/// 預設分桶寬度：一季（90 天，毫秒）。
const int defaultBucketMs = 90 * 86400000;

/// 漂移序列——一個主題聚類的 centroid 時間線。
class DriftSeries {
  /// 主題鍵（topic_cluster 欄值）
  final String topic;
  final int memberCount;

  /// 分桶寬度（ms），報告內可複現
  final int bucketMs;

  /// 桶序列（依桶序）：空桶 centroid=null，但 bucket_start_ts 照序列給位
  final List<DriftBucket> buckets;

  /// 相鄰非空桶的漂移速率（1 − cos），跨空桶計算（跳過 null 桶）
  final List<DriftStep> rates;

  const DriftSeries({
    required this.topic,
    required this.memberCount,
    required this.bucketMs,
    required this.buckets,
    required this.rates,
  });

  /// 最大單段速率（無相鄰非空桶 → null）
  double? get maxRate =>
      rates.isEmpty ? null : rates.map((r) => r.rate).reduce(math.max);

  /// 是否存在「漂移顯著」段（任一速率 > [driftSignificantThreshold]）
  bool get significant =>
      rates.any((r) => r.rate > driftSignificantThreshold);

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'members': memberCount,
        'bucket_ms': bucketMs,
        'buckets': buckets.map((b) => b.toJson()).toList(),
        'rates': rates.map((r) => r.toJson()).toList(),
        'max_rate': maxRate == null
            ? null
            : double.parse(maxRate!.toStringAsFixed(6)),
        'significant': significant,
      };
}

/// 一個時間桶：起點（固定格線）＋質心（空桶 null）。
class DriftBucket {
  final int bucketStartTs; // epoch ms（格線對齊：桶序 × bucketMs）
  final int memberCount;
  final List<double>? centroid; // normalize(mean(v))；空桶／零範數 → null

  const DriftBucket({
    required this.bucketStartTs,
    required this.memberCount,
    required this.centroid,
  });

  Map<String, dynamic> toJson() => {
        'bucket_start': DateTime.fromMillisecondsSinceEpoch(bucketStartTs)
            .toIso8601String(),
        'bucket_start_ts': bucketStartTs,
        'members': memberCount,
        'centroid': centroid
            ?.map((x) => double.parse(x.toStringAsFixed(6)))
            .toList(),
      };
}

/// 相鄰非空桶間的一段漂移。
class DriftStep {
  final int fromBucketTs;
  final int toBucketTs;

  /// 跨過的桶數（相鄰＝1；中間有空桶 >1，誠實標記插值距離）
  final int bucketGap;
  final double rate; // 1 − cos(centroid_from, centroid_to)
  final bool significant;

  const DriftStep({
    required this.fromBucketTs,
    required this.toBucketTs,
    required this.bucketGap,
    required this.rate,
    required this.significant,
  });

  Map<String, dynamic> toJson() => {
        'from': DateTime.fromMillisecondsSinceEpoch(fromBucketTs)
            .toIso8601String(),
        'to':
            DateTime.fromMillisecondsSinceEpoch(toBucketTs).toIso8601String(),
        'bucket_gap': bucketGap,
        'rate': double.parse(rate.toStringAsFixed(6)),
        'significant': significant,
      };
}

/// 純函數核心：成員（向量＋時間戳）→ centroid 時間序列＋漂移速率。
///
/// 語意（測試鎖死）：
///   - 桶座標 = ts ~/ bucketMs（epoch 固定格線，冪等；負 ts 為零以下桶，合法）
///   - 桶範圍 = 最小桶序..最大桶序（首尾非空，中間空桶留位 centroid=null）
///   - centroid = normalize(mean(桶內向量))；零範數桶 → null（誠實不編造方向）
///   - 速率 = 相鄰「非空」桶對的 1 − cos，跨空桶計算，bucket_gap 如實標記
///   - 0/1 成員、全同向量（序列平穩）→ 速率 0 或序列空，significant=false
DriftSeries driftSeries(
  String topic,
  List<({List<double> v, int ts})> members, {
  int bucketMs = defaultBucketMs,
  double threshold = driftSignificantThreshold,
}) {
  // 1) 分桶（固定格線整數除法）
  final byBucket = <int, List<List<double>>>{};
  for (final m in members) {
    final b = m.ts ~/ bucketMs;
    byBucket.putIfAbsent(b, () => <List<double>>[]).add(m.v);
  }
  final bucketIdx = byBucket.keys.toList()..sort();

  // 2) 序列留位：min..max 全桶（空桶 centroid=null）
  final buckets = <DriftBucket>[];
  if (bucketIdx.isNotEmpty) {
    for (var b = bucketIdx.first; b <= bucketIdx.last; b++) {
      final vs = byBucket[b];
      buckets.add(DriftBucket(
        bucketStartTs: b * bucketMs,
        memberCount: vs?.length ?? 0,
        centroid: vs == null ? null : _centroid(vs),
      ));
    }
  }

  // 3) 相鄰非空桶速率（跨空桶計算，gap 標記）
  final rates = <DriftStep>[];
  DriftBucket? prev;
  for (final b in buckets) {
    if (b.centroid == null) continue;
    if (prev != null) {
      final gap =
          (b.bucketStartTs - prev.bucketStartTs) ~/ bucketMs;
      final rate = 1.0 - _cos(prev.centroid!, b.centroid!);
      rates.add(DriftStep(
        fromBucketTs: prev.bucketStartTs,
        toBucketTs: b.bucketStartTs,
        bucketGap: gap,
        rate: rate,
        significant: rate > threshold,
      ));
    }
    prev = b;
  }

  return DriftSeries(
    topic: topic,
    memberCount: members.length,
    bucketMs: bucketMs,
    buckets: buckets,
    rates: rates,
  );
}

// ── 向量工具（本檔私用，768 維通用，不假設維度）──

/// 桶內質心：算術平均（補零到最大維度）→ 歸一化；零範數 → null。
List<double>? _centroid(List<List<double>> vs) {
  if (vs.isEmpty) return null;
  final dim = vs.map((v) => v.length).reduce(math.max);
  final mean = List<double>.filled(dim, 0.0);
  for (final v in vs) {
    for (var i = 0; i < v.length; i++) {
      mean[i] += v[i];
    }
  }
  for (var i = 0; i < dim; i++) {
    mean[i] /= vs.length;
  }
  var n = 0.0;
  for (final x in mean) {
    n += x * x;
  }
  if (n <= 1e-24) return null; // 向量互相抵消（零範數）→ 無質心方向
  final s = math.sqrt(n);
  return mean.map((x) => x / s).toList();
}

double _cos(List<double> a, List<double> b) {
  final len = a.length < b.length ? a.length : b.length;
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < len; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (math.sqrt(na) * math.sqrt(nb));
}

// ── 服務層 ──

class DriftObserverService {
  DriftObserverService._();
  static final DriftObserverService instance = DriftObserverService._();

  static const String reportFileName = 'drift_report_v1.json';

  /// [測試用] 覆寫落盤目錄（單測指到 tmp，不碰真 brain_state）
  @visibleForTesting
  String? testReportDir;

  /// [測試用] 注入假成員來源（單測不碰 BrainDatabase singleton）；
  /// 非 null 時 [_readMembers] 改走此 seam。
  @visibleForTesting
  List<({List<double> v, int ts})>? Function(String cluster)? testMembersReader;

  /// [測試用] seam 模式下所有系列的叢集名單（不碰 DB DISTINCT 查詢）。
  @visibleForTesting
  List<String>? seamClusterNames;

  /// [測試用] 覆寫分桶寬度（null＝[defaultBucketMs]）。
  @visibleForTesting
  int? testBucketMs;

  /// [測試用] 還原注入點。
  @visibleForTesting
  void resetForTest() {
    testReportDir = null;
    testMembersReader = null;
    seamClusterNames = null;
    testBucketMs = null;
  }

  /// 報告落盤路徑（brain_state/，比照 void_scout_service 約定）。
  /// 注意：動態讀 testReportDir（runOnce 落盤當下才解析）；reportPath 一律
  /// 經 getter 取用，勿快取字串值。
  static String get reportPath {
    final dir = instance.testReportDir ??
        Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_state';
    return '$dir/$reportFileName';
  }

  /// 單一主題漂移序列：讀 asset_index 該 cluster 全部成員（embedding blob ＋
  /// created_at）→ [driftSeries]。DB 未開／查無成員 → 空序列（不擲錯）。
  DriftSeries topicDrift(String cluster) =>
      driftSeries(cluster, _readMembers(cluster), bucketMs: _bucketMs());

  /// ★正式可重跑路徑：全 cluster 一輪漂移報告 → 冪等落盤 [reportPath]。
  /// 回傳報告 JSON（同落盤內容）。DB 未開 → clusters 空清單照落盤（誠實）。
  /// 指挥官／工具重現一律走此函數（非一次性腳本，檔帳永在）。
  Map<String, dynamic> runOnce({bool writeReport = true}) {
    final bucketMs = _bucketMs();
    final report = <String, dynamic>{
      'generated_at': DateTime.now().toIso8601String(),
      'significance_threshold': driftSignificantThreshold,
      'bucket_ms': bucketMs,
      'clusters': <Map<String, dynamic>>[],
      'significant_topics': <Map<String, dynamic>>[], // ★漂移顯著議題清單
    };
    final seriesList = <DriftSeries>[];
    final seamActive = testMembersReader != null;
    if (seamActive || BrainDatabase.instance.isInitialized) {
      final clusterNames = <String>[];
      if (seamActive) {
        // 測試模式：叢集名單由 seamClusterNames 決定（不碰 DB）
        clusterNames.addAll(seamClusterNames ?? const []);
      } else {
        for (final r in BrainDatabase.instance.db.select(
            "SELECT DISTINCT topic_cluster FROM asset_index "
            "WHERE topic_cluster IS NOT NULL AND topic_cluster != 'solo' "
            "AND embedding IS NOT NULL "
            "AND (ghost_at IS NULL OR ghost_at = 0) "
            "ORDER BY topic_cluster")) {
          clusterNames.add(r['topic_cluster'] as String);
        }
      }
      for (final c in clusterNames) {
        seriesList.add(driftSeries(c, _readMembers(c), bucketMs: bucketMs));
      }
    }
    // 排序：顯著的排前面、最大速率大的排前面（醒目用）
    seriesList.sort((a, b) {
      final s = (b.significant ? 1 : 0).compareTo(a.significant ? 1 : 0);
      if (s != 0) return s;
      return (b.maxRate ?? -1).compareTo(a.maxRate ?? -1);
    });
    for (final s in seriesList) {
      (report['clusters'] as List).add(s.toJson());
      if (s.significant) {
        (report['significant_topics'] as List).add({
          'topic': s.topic,
          'members': s.memberCount,
          'max_rate': double.parse(s.maxRate!.toStringAsFixed(6)),
          'significant_steps': s.rates
              .where((r) => r.significant)
              .map((r) => r.toJson())
              .toList(),
        });
      }
    }
    report['cluster_count'] = seriesList.length;
    report['significant_count'] =
        seriesList.where((s) => s.significant).length;
    if (writeReport) _writeReport(report);
    return report;
  }

  int _bucketMs() => testBucketMs ?? defaultBucketMs;

  /// 讀某 cluster 全部成員（有向量、非幽靈），比照 topic_trajectory_service
  /// 同款篩選（多一層 index_status != 'missing' 防幽靈列污染質心）。
  List<({List<double> v, int ts})> _readMembers(String cluster) {
    final seam = testMembersReader;
    if (seam != null) return seam(cluster) ?? const [];
    final out = <({List<double> v, int ts})>[];
    if (!BrainDatabase.instance.isInitialized) return out;
    try {
      final rows = BrainDatabase.instance.db.select(
        'SELECT embedding, created_at FROM asset_index '
        'WHERE topic_cluster = ? AND embedding IS NOT NULL '
        'AND (ghost_at IS NULL OR ghost_at = 0) '
        "AND COALESCE(index_status, '') != 'missing' "
        'ORDER BY created_at ASC, rowid ASC',
        [cluster],
      );
      for (final r in rows) {
        final v = vecOfBlob(r['embedding']);
        if (v == null) continue;
        final ca = r['created_at'];
        out.add((
          v: v,
          ts: ca is int ? ca : int.tryParse('$ca') ?? 0,
        ));
      }
    } catch (e) {
      debugPrint('[Drift] 讀 cluster "$cluster" 失敗: $e');
    }
    return out;
  }

  void _writeReport(Map<String, dynamic> json) {
    try {
      final f = File(reportPath);
      f.parent.createSync(recursive: true);
      // 冪等覆蓋重建：先寫 .tmp 再 rename
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));
      tmp.renameSync(f.path);
    } catch (e) {
      debugPrint('[Drift] 報告寫盤失敗（不影響回傳）: $e');
    }
  }
}

/// 讀盤上報告（UI／掛點消費用）。無檔或解析失敗 → null。
Map<String, dynamic>? readDriftReport() {
  try {
    final f = File(DriftObserverService.reportPath);
    if (!f.existsSync()) return null;
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
