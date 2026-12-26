// void_scout_service.dart
// [向量庫補完計劃 §A4 2026-12-19 Blue 開案] 孤島哨兵 v0——空白偵測的第一刀。
//
// 定義（案卷 §0 ④「空白偵測」）：一條新記憶入庫後，若它到「其他所有既有
// 條目」的最近鄰 cosine 距離 > 閾值，代表它跟整個人生庫完全不相連——孤島。
// v0 只做「記帳＋報告落盤」（UI 列表可讀），不主動彈訊（弹訊＝A1 路由器
// 問盲區語意的后续，案卷拍板先不搶）。
//
// 演算法（純向量數學、零新依賴，比照 cluster_assigner_service.dart 讀法）：
//   1. 讀 asset_index 有向量的列（768 維 f32 little-endian blob，vecOfBlob）
//   2. focus（單條新入庫 id）：直接算它到所有其他列的最近鄰
//   3. focus=null：對最近 [recentLimit] 列逐條算最近鄰（其他列＝全庫減自己）
//   4. 最近鄰 cosine 距離 = 1 − max(cos)，> [threshold] → 孤島
//
// 校準（12-19 活庫實測，最新 300 列抽樣）：最近鄰距離 median≈0.0007、
// p90≈0.04、max≈0.16（副本/同系列檔近邻≈0）。0.55 是極保守上界——
// v0 寧漏報不误報（誤報=狼來了，漏報=哨兵下次還在看）。
//
// 防刷：brain_meta['void_scout_last_run'] 時間戳，runGuarded() 一天最多一輪
//（觸點在 incremental_ingest_service 一輪完成處，fail-open fire-and-forget）。
//
// 落盤：brain_state/void_scout_report_v1.json（冪等覆蓋重建）。路徑比照
// k1_bootstrapper.dart 約定：$BRIDGE_BRAIN_STATE 覆寫 ??
// ~/Library/Application Support/<APP_SUPPORT_DIR>/brain_state。
//
// 誠實邊界：
//   - 掃的是「有向量的列」——無向量列（補嵌排隊中）暫不可判，下輪再驗
//   - focus=null 時只掃最近 recentLimit 列（全庫 O(n²) 不在入庫輪做）
//   - 這是「最近鄰判據」不是「全域空白掃描」（案卷 §A4 空白偵測後段
//     的補集抽樣探測屬後續刀，誠實標註：孤島哨兵只抓點，不畫地圖）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';
import 'cluster_assigner_service.dart' show vecOfBlob;

/// 孤島判定結果（一條候選）。
class VoidIsland {
  final String id;
  final String preview; // 內容前 80 字（檔名＋摘要開頭）
  final double nearestDistance; // 1 − max cosine
  final String? nearestId;
  final String? nearestName;

  const VoidIsland({
    required this.id,
    required this.preview,
    required this.nearestDistance,
    this.nearestId,
    this.nearestName,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'preview': preview,
        'nearest_distance': double.parse(nearestDistance.toStringAsFixed(4)),
        'nearest_id': nearestId,
        'nearest_name': nearestName,
      };
}

/// 最近鄰 cosine 距離的純函數核心——假向量注入，測試鎖死用。
///
/// [candidates] 待判條目（id → vector）；[pool] 全池（含 candidates 本身，
/// 比對時自動排除同 id 自己）。回傳各候選的最近鄰資訊（未套閾值）。
List<VoidIsland> nearestNeighborReport({
  required Map<String, List<double>> candidates,
  required Map<String, List<double>> pool,
  Map<String, String> names = const {},
}) {
  // 預先算池內各向量 norm（O(P·d) 一次，省掉內圈重複開方）
  final norms = <String, double>{};
  for (final e in pool.entries) {
    var n = 0.0;
    for (final x in e.value) {
      n += x * x;
    }
    norms[e.key] = math.sqrt(n);
  }
  final out = <VoidIsland>[];
  for (final c in candidates.entries) {
    var bestSim = -2.0; // cosine 下界 -1，-2＝未碰過任何列
    String? bestId;
    for (final p in pool.entries) {
      if (p.key == c.key) continue; // 到自己不算相連
      var dot = 0.0;
      final a = c.value;
      final b = p.value;
      final len = a.length < b.length ? a.length : b.length;
      for (var i = 0; i < len; i++) {
        dot += a[i] * b[i];
      }
      final na = norms[c.key]!;
      final nb = norms[p.key]!;
      final sim = (na > 0 && nb > 0) ? dot / (na * nb) : 0.0;
      if (sim > bestSim) {
        bestSim = sim;
        bestId = p.key;
      }
    }
    out.add(VoidIsland(
      id: c.key,
      preview: names[c.key] ?? c.key,
      nearestDistance: bestId == null ? 2.0 : 1.0 - bestSim,
      nearestId: bestId,
      nearestName: bestId == null ? null : names[bestId],
    ));
  }
  return out;
}

/// 套閾值筛孤島：最近鄰距離 > threshold（嚴格大於＝邊界值不算孤島）。
List<VoidIsland> filterIslands(
  List<VoidIsland> report, {
  double threshold = VoidScoutService.islandThreshold,
}) =>
    report.where((e) => e.nearestDistance > threshold).toList();

class VoidScoutResult {
  final int checked;
  final List<VoidIsland> islands;
  final Duration elapsed;

  const VoidScoutResult({
    required this.checked,
    required this.islands,
    required this.elapsed,
  });

  bool get skipped => checked == 0 && islands.isEmpty;

  Map<String, dynamic> toJson() => {
        'scanned_at': DateTime.now().toIso8601String(),
        'threshold': 0.55,
        'checked': checked,
        'island_count': islands.length,
        'islands': islands.map((e) => e.toJson()).toList(),
      };
}

/// 孤島哨兵本體。
class VoidScoutService {
  VoidScoutService._();
  static final VoidScoutService instance = VoidScoutService._();

  /// 孤島閾值（最近鄰 cosine 距離 > 此值 → 孤島）。可調常數——校準根據見檔頭。
  static const double islandThreshold = 0.55;

  /// 一天最多一輪（runGuarded 防刷閘）。
  static const Duration minRunInterval = Duration(hours: 24);

  /// focus=null 時掃最近 N 列（全庫 O(n²) 不在入庫輪做）。
  static const int recentLimit = 300;

  static const String _metaKeyLastRun = 'void_scout_last_run';
  static const String reportFileName = 'void_scout_report_v1.json';

  bool _running = false;
  bool get isRunning => _running;

  /// 報告落盤路徑（brain_state/，比照 k1_bootstrapper 約定）。
  static String get reportPath {
    final dir = Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_state';
    return '$dir/$reportFileName';
  }

  /// 入庫輪鉤子專用：一天最多一輪，其餘靜默跳過。失敗只 log（fail-open）。
  Future<void> runGuarded() async {
    if (_running) return;
    try {
      if (BrainDatabase.instance.isInitialized) {
        final last = _lastRunMs();
        if (last != null) {
          final gap =
              DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last));
          if (gap < minRunInterval) return; // 今天已掃過
        }
      }
      final res = await run();
      if (res.checked > 0) {
        debugPrint('[VoidScout] 本輪掃 ${res.checked} 列，孤島 ${res.islands.length} 個');
      }
    } catch (e) {
      debugPrint('[VoidScout] 本輪失敗（不影響入庫輪）: $e');
    }
  }

  int? _lastRunMs() {
    try {
      final rows = BrainDatabase.instance.db.select(
          'SELECT value FROM brain_meta WHERE key = ?', [_metaKeyLastRun]);
      if (rows.isEmpty) return null;
      final v = rows.first['value'];
      return v is int ? v : int.tryParse('$v');
    } catch (_) {
      return null;
    }
  }

  /// 一輪巡邏。[focusId] 指定單條新入庫列（只驗它）；null＝掃最近 [recentLimit] 列。
  /// 回傳後報告冪等覆蓋寫入 [reportPath]，並在 brain_meta 落時間戳。
  /// DB 未開／上一輪未結束 → skipped result（不動盤上舊報告）。
  Future<VoidScoutResult> run({String? focusId, int? recentLimitOverride}) async {
    final sw = Stopwatch()..start();
    if (!BrainDatabase.instance.isInitialized) {
      return VoidScoutResult(checked: 0, islands: const [], elapsed: Duration.zero);
    }
    if (_running) {
      return VoidScoutResult(checked: 0, islands: const [], elapsed: Duration.zero);
    }
    _running = true;
    try {
      final rows = _readRows(focusId: focusId, limit: recentLimitOverride ?? recentLimit);
      final report = nearestNeighborReport(
        candidates: rows.candidates,
        pool: rows.pool,
        names: rows.names,
      );
      final islands = filterIslands(report, threshold: islandThreshold);
      final res = VoidScoutResult(
        checked: report.length,
        islands: islands,
        elapsed: sw.elapsed,
      );
      await _writeReport(res.toJson());
      _stampLastRun();
      debugPrint('[VoidScout] 掃 ${report.length} 列 → 孤島 ${islands.length} 個'
          '（閾值 $islandThreshold，${sw.elapsedMilliseconds}ms）');
      return res;
    } finally {
      _running = false;
    }
  }

  /// 讀庫：pool=全庫有向量列（輕欄位，不拉 content_text 全量）、
  /// candidates=focus 單條或最近 limit 列。
  _ScanInput _readRows({required String? focusId, required int limit}) {
    final db = BrainDatabase.instance.db;
    // 池：全庫有向量列（12-19 實測 13,798 列，輕欄位掃描可入庫輪承受）
    final poolVecs = <String, List<double>>{};
    final names = <String, String>{};
    for (final r in db.select(
        'SELECT id, file_name, embedding FROM asset_index '
        'WHERE embedding IS NOT NULL '
        'AND (ghost_at IS NULL OR ghost_at = 0) '
        "AND COALESCE(index_status, '') != 'missing'")) {
      final v = vecOfBlob(r['embedding']);
      if (v == null) continue;
      final id = r['id'] as String;
      poolVecs[id] = v;
      names[id] = r['file_name'] as String? ?? id;
    }
    final candidates = <String, List<double>>{};
    if (focusId != null) {
      if (poolVecs.containsKey(focusId)) candidates[focusId] = poolVecs[focusId]!;
    } else {
      for (final r in db.select(
          'SELECT id FROM asset_index '
          'WHERE embedding IS NOT NULL '
          'AND (ghost_at IS NULL OR ghost_at = 0) '
          "AND COALESCE(index_status, '') != 'missing' "
          'ORDER BY created_at DESC LIMIT ?',
          [limit])) {
        final id = r['id'] as String;
        if (poolVecs.containsKey(id)) candidates[id] = poolVecs[id]!;
      }
    }
    return _ScanInput(candidates: candidates, pool: poolVecs, names: names);
  }

  Future<void> _writeReport(Map<String, dynamic> json) async {
    try {
      final f = File(reportPath);
      await f.parent.create(recursive: true);
      // 冪等覆蓋重建：atomically 先寫 .tmp 再 rename
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(json));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[VoidScout] 報告寫盤失敗（不影響記帳）: $e');
    }
  }

  void _stampLastRun() {
    try {
      BrainDatabase.instance.db.execute(
        'INSERT OR REPLACE INTO brain_meta (key, value) VALUES (?, ?)',
        [_metaKeyLastRun, '${DateTime.now().millisecondsSinceEpoch}'],
      );
    } catch (_) {}
  }
}

class _ScanInput {
  final Map<String, List<double>> candidates;
  final Map<String, List<double>> pool;
  final Map<String, String> names;
  const _ScanInput({
    required this.candidates,
    required this.pool,
    required this.names,
  });
}

/// 讀盤上報告（UI 列表/查證用）。無檔或解析失敗 → null。
Map<String, dynamic>? readVoidScoutReport() {
  try {
    final f = File(VoidScoutService.reportPath);
    if (!f.existsSync()) return null;
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
