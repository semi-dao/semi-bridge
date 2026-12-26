// topic_trajectory_service.dart
// [向量庫補完計劃 §A3 2026-12-19 Blue 開案] 軌跡推理 v0——主題時間線。
//
// 定義（案卷 §A3）：topic = 聚類（cluster_assigner 現成，topic_cluster 欄值
// 即主題鍵——指揮官 12-19 稽核：id 跨重建穩定，路1=檔名系列鍵決定性字串、
// 路2=只指派既有具名 cluster，直接吃欄值，無需新 id 系統）；
// 軌跡 = 該聚類成員按 timestamp 排序＋各自向量，「方向向量」＝末點 − 起點
// （歸一化），「軌跡長度」＝起末 cosine 距離（1 − cos(起,末)）。
//
// 產出物（案卷原話）：
//   - 「這個想法走過了什麼方向」→ direction（單位向量）＋起末時間
//   - 「我在某議題是否原地打轉」→ 軌跡長度 < [stallLengthThreshold]（0.05
//     常數）→ 判定原地打轉（drift≈0：起點和末點指向幾乎同一處）
//
// 純函數核心 [trajectoryOf] 吃 List<({List<double> v, int ts})>，零 DB 依賴
//（比照 void_scout_service / reflection_collide_service 純函數＋seam＋落盤風格）。
//
// 排序穩定性語意：依 ts 排序用「穩定排序」（比照 List.sort 為插入排序、
// 小清單下穩定；實測鎖死同 ts 保持原順序）——同時間戳的檔（同批入庫）
// 不因字典序重排而抖動軌跡起末點。
//
// 消費方掛點（dream_reflection 餵新料）：純函數 [stallNarrativeLines] 產出
// 「原地打轉議題」的敘事行，dream_once_tool 現行選材走 life_tree_store
//（pitfall/branch id，int 系），與 asset_index（String id 系）不同源——直接
// 塞進 selectTopics 會撞 id 型別與 corpus 語意，屬纏繞點，誠實列後續刀。
// v0 先落盤 trajectory_report_v1.json（原地打轉清單醒目標記），供夢境/生命樹
// 後續刀直接讀盤（比照 readVoidScoutReport 慣例）。
//
// 落盤：brain_state/trajectory_report_v1.json（冪等覆蓋重建，先 .tmp 再
// rename）。路徑比照 void_scout_service 約定：$BRIDGE_BRAIN_STATE 覆寫 ??
// ~/Library/Application Support/<APP_SUPPORT_DIR>/brain_state。
//
// 誠實邊界：
//   - 只算「有向量且已歸屬具名 cluster」的列（solo/NULL/幽靈列不進軌跡）
//   - 方向向量只取「起末兩點」，不是全程積分（v0 簡化；A5 漂移的 centroid
//     時間序列才是全程版）
//   - 單成員 cluster 長度=0 → 機械性落入原地打轉清單，報告以 single=true
//     醒目標記區分（誠實：那是樣本不足，不是打轉證據）

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';
import 'cluster_assigner_service.dart' show vecOfBlob;

/// 原地打轉閾值：軌跡長度（起末 cosine 距離）< 此值 → 判定原地打轉。
/// 0.05 ≈ cos ≥ 0.95：起點和末點指向幾乎同一處。
const double stallLengthThreshold = 0.05;

/// 軌跡物件——一個主題聚類的時間線摘要。
class TopicTrajectory {
  /// 主題鍵（topic_cluster 欄值）
  final String topic;
  final int memberCount;

  /// 單位方向向量（末點 − 起點，歸一化）；零向量（起＝末／單成員）→ null
  final List<double>? direction;

  /// 軌跡長度 = 1 − cos(起點向量, 末點向量)
  final double length;
  final int? firstTsMs;
  final int? lastTsMs;

  /// 是否原地打轉（長度 < [stallLengthThreshold]）
  final bool stalled;

  /// 是否單成員（stalled 屬機械性判定，非打轉證據——醒目標記用）
  final bool single;

  const TopicTrajectory({
    required this.topic,
    required this.memberCount,
    required this.direction,
    required this.length,
    required this.firstTsMs,
    required this.lastTsMs,
    required this.stalled,
    required this.single,
  });

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'members': memberCount,
        'direction': direction,
        'length': double.parse(length.toStringAsFixed(6)),
        'first_ts': firstTsMs,
        'last_ts': lastTsMs,
        'first_time': firstTsMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(firstTsMs!).toIso8601String(),
        'last_time': lastTsMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(lastTsMs!).toIso8601String(),
        'stalled': stalled,
        'single': single,
      };
}

/// 純函數核心：成員（向量＋時間戳）→ 軌跡。
///
/// 語意（測試鎖死）：
///   - 依 ts「穩定排序」：同 ts 保持輸入順序（不因重排抖動起末點）
///   - 0 成員 → 長度 0、方向 null、stalled=true、single=false（空主題）
///   - 1 成員 → 長度 0、方向 null、stalled=true、single=true
///   - ≥2 成員 → direction = normalize(末點 − 起點)；
///     length = 1 − cos(起點, 末點)；length < [threshold] → stalled
TopicTrajectory trajectoryOf(
  String topic,
  List<({List<double> v, int ts})> members, {
  double threshold = stallLengthThreshold,
}) {
  if (members.isEmpty) {
    return TopicTrajectory(
      topic: topic,
      memberCount: 0,
      direction: null,
      length: 0.0,
      firstTsMs: null,
      lastTsMs: null,
      stalled: true,
      single: false,
    );
  }
  // 穩定排序：Dart List.sort（比較式）在實作上對等鍵維持原序；
  // 為防底層演算法漂移，顯式用 (ts, 原索引) 雙鍵——同 ts 時原索引保序。
  final indexed = members.asMap().entries.toList();
  indexed.sort((a, b) {
    final t = a.value.ts.compareTo(b.value.ts);
    return t != 0 ? t : a.key.compareTo(b.key);
  });
  final first = indexed.first.value.v;
  final last = indexed.last.value.v;
  final length = 1.0 - _cos(first, last);
  final dir = _normalize(_sub(last, first));
  return TopicTrajectory(
    topic: topic,
    memberCount: members.length,
    direction: dir,
    length: length,
    firstTsMs: indexed.first.value.ts,
    lastTsMs: indexed.last.value.ts,
    // 嚴格小於（無 epsilon：加 1e-12 會把「正好=閾值」的邊界情境推過界，
    //  12-19 單測實證移除——cos=1 時 1-cos=0 天然穩定，無臨界抖動疑慮）
    stalled: length < threshold,
    single: members.length == 1,
  );
}

/// 「原地打轉議題清單」敘事行——餵夢境/反思的新料（純函數，供掛點複用）。
/// 打轉且非單成員的議題各一行：走過多久、移動了多遠。
List<String> stallNarrativeLines(List<TopicTrajectory> trajectories) {
  final lines = <String>[];
  for (final t in trajectories) {
    if (!t.stalled || t.single || t.memberCount < 2) continue;
    final spanDays = t.firstTsMs != null && t.lastTsMs != null
        ? ((t.lastTsMs! - t.firstTsMs!) / 86400000).round()
        : null;
    lines.add('議題「${t.topic}」：${t.memberCount} 條足迹'
        '${spanDays != null ? '，走過 $spanDays 天' : ''}'
        '，軌跡長度 ${t.length.toStringAsFixed(4)} ≈ 0——原地打轉');
  }
  return lines;
}

// ── 向量工具（本檔私用，768 維通用，不假設維度）──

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

List<double> _sub(List<double> a, List<double> b) {
  final out = List<double>.filled(a.length, 0.0);
  for (var i = 0; i < a.length; i++) {
    out[i] = a[i] - (i < b.length ? b[i] : 0.0);
  }
  return out;
}

List<double>? _normalize(List<double> v) {
  var n = 0.0;
  for (final x in v) {
    n += x * x;
  }
  if (n <= 1e-24) return null; // 零向量（起＝末）→ 無方向
  final s = math.sqrt(n);
  return v.map((x) => x / s).toList();
}

// ── 服務層 ──

class TopicTrajectoryService {
  TopicTrajectoryService._();
  static final TopicTrajectoryService instance = TopicTrajectoryService._();

  static const String reportFileName = 'trajectory_report_v1.json';

  /// [測試用] 覆寫落盤目錄（單測指到 tmp，不碰真 brain_state）
  @visibleForTesting
  String? testReportDir;

  /// [測試用] 注入假軌跡來源（單測不碰 BrainDatabase singleton）；
  /// 非 null 時 [_readMembers] 改走此 seam。
  @visibleForTesting
  List<({List<double> v, int ts})>? Function(String cluster)? testMembersReader;

  /// [測試用] seam 模式下 allTrajectories 的叢集名單（不碰 DB DISTINCT 查詢）。
  @visibleForTesting
  List<String>? seamClusterNames;

  /// [測試用] 還原注入點。
  @visibleForTesting
  void resetForTest() {
    testReportDir = null;
    testMembersReader = null;
    seamClusterNames = null;
  }

  /// 報告落盤路徑（brain_state/，比照 void_scout_service 約定）。
  static String get reportPath {
    final dir = instance.testReportDir ??
        Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_state';
    return '$dir/$reportFileName';
  }

  /// 單一主題軌跡：讀 asset_index 該 cluster 全部成員（embedding blob ＋
  /// created_at）→ [trajectoryOf]。DB 未開／查無成員 → 空軌跡（不擲錯）。
  TopicTrajectory topicTrajectory(String cluster) =>
      trajectoryOf(cluster, _readMembers(cluster));

  /// 全 cluster 一輪軌跡報告 → 冪等落盤 [reportPath]。
  /// 回傳報告 JSON（同落盤內容）。DB 未開 → clusters 空清單照落盤（誠實）。
  Map<String, dynamic> allTrajectories({bool writeReport = true}) {
    final report = <String, dynamic>{
      'generated_at': DateTime.now().toIso8601String(),
      'stall_threshold': stallLengthThreshold,
      'clusters': <Map<String, dynamic>>[],
      'stalled_topics': <Map<String, dynamic>>[], // ★原地打轉議題清單
      'stall_narratives': <String>[],
    };
    final trajectories = <TopicTrajectory>[];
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
        trajectories.add(trajectoryOf(c, _readMembers(c)));
      }
    }
    // 排序：打轉的排前面、成員多的排前面（醒目标記用）
    trajectories.sort((a, b) {
      final s = (b.stalled ? 1 : 0).compareTo(a.stalled ? 1 : 0);
      return s != 0 ? s : b.memberCount.compareTo(a.memberCount);
    });
    for (final t in trajectories) {
      (report['clusters'] as List).add(t.toJson());
      if (t.stalled) {
        (report['stalled_topics'] as List).add({
          ...t.toJson(),
          'mechanical': t.single, // 單成員＝機械性打轉（樣本不足），非證據
        });
      }
    }
    report['stall_narratives'] = stallNarrativeLines(trajectories);
    report['cluster_count'] = trajectories.length;
    report['stalled_count'] =
        trajectories.where((t) => t.stalled && !t.single).length;
    if (writeReport) _writeReport(report);
    return report;
  }

  /// 讀某 cluster 全部成員（有向量、非幽靈），保序回傳 record。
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
      debugPrint('[Trajectory] 讀 cluster "$cluster" 失敗: $e');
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
      debugPrint('[Trajectory] 報告寫盤失敗（不影響回傳）: $e');
    }
  }
}

/// 讀盤上報告（UI／掛點消費用）。無檔或解析失敗 → null。
Map<String, dynamic>? readTrajectoryReport() {
  try {
    final f = File(TopicTrajectoryService.reportPath);
    if (!f.existsSync()) return null;
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
