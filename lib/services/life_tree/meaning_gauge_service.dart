// meaning_gauge_service.dart
// [向量庫補完計劃 §C2 2026-12-20 Blue 發車] 意義雷達——漂移/打轉報告的讀側儀表。
//
// 定義（案卷 §C2 發車清單）：「漂移儀表進生命樹」——A5 意義漂移報告
// （brain_state/drift_report_v1.json）＋ A3 軌跡報告
// （brain_state/trajectory_report_v1.json）彙整成一張 MeaningGauge 儀表，
// 餵生命樹頁純展示。**本服務對磁碟唯讀、對 DB 零接觸**——兩份報告由
// DriftObserverService.runOnce()／TopicTrajectoryService.allTrajectories()
// 產出，這裡只做「讀盤＋塌縮」，缺檔／解析失敗一律回 null 誠實降級。
//
// ⚠️ 軌跡報告的實際格式（讀真檔定案，非程式碼推想）：盤上
// trajectory_report_v1.json 是 A3 特攻重建的「煙霧重現」格式——
//   {scanned_at, clusters_total, stuck_count, stuck_list:
//     [{cluster, members, length, stuck}], sample_most_moved: [...], note}
// 而不是 TopicTrajectoryService 原生產的 {stalled_topics: [...]} 格式。
// 本服務兩種形狀都吃（先讀 stuck_list，找不到退回 stalled_topics），
// 以免報告檔日後重產回原格式時儀表瞎掉。
//
// 新舊旗標：報告時間（generated_at／scanned_at 取較新者）距現在 >7 天
// → isStale（UI 標「資料较舊」）。報告本身只在正式重跑時更新，舊屬常態，
// 這是誠實標記不是錯誤。
//
// 誠實邊界：
//   - stuck_count（報告宣稱的打轉總數）可能 > stuck_list 長度（清單被截短
//     過）——count 以宣稱數為準、清單照單顯示，兩者不一致屬報告檔自身的
//     誠實缺口，此處不假装補齊
//   - 單成員 cluster 的「打轉」是機械性判定（A3 誠實邊界），此層不額外加減
//   - stale 判定吃報告字串時間，解析不出來 → isStale=false（寧漏標不誤標）

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 資料新舊閾值：報告時間距現在超過此天數 → 標 stale。
const int meaningGaugeStaleDays = 7;

/// 一個顯著漂移議題（A5 significant_topics 一條的塌縮視圖）。
class DriftItem {
  final String topic;
  final int members;

  /// 最大單段漂移速率（1 − cos 質心距離）
  final double maxRate;

  const DriftItem({
    required this.topic,
    required this.members,
    required this.maxRate,
  });
}

/// 一個原地打轉議題（A3 stuck_list／stalled_topics 一條的塌縮視圖）。
class StalledItem {
  final String topic;
  final int members;

  /// 軌跡長度 = 1 − cos(起點, 末點)，越小越打轉
  final double length;

  const StalledItem({
    required this.topic,
    required this.members,
    required this.length,
  });
}

/// 意義雷達儀表——雨份報告讀盤後的單一物件（不可變）。
class MeaningGauge {
  /// 顯著漂移清單（依 maxRate 由大而小）
  final List<DriftItem> driftItems;

  /// 原地打轉清單（依 members 由多而少）
  final List<StalledItem> stalledItems;

  /// 掃描時間（兩份報告取較新者）；兩邊都解析不出時間 → null
  final DateTime? scannedAt;

  /// 報告涵蓋的叢总数（兩份報告取較大者；都缺 → null）
  final int? clustersTotal;

  /// 資料新舊旗標（scannedAt 距今 > [meaningGaugeStaleDays] 天）
  final bool isStale;

  const MeaningGauge({
    required this.driftItems,
    required this.stalledItems,
    required this.scannedAt,
    required this.clustersTotal,
    required this.isStale,
    this.stalledClaim,
  });

  /// 顯著漂移議題數（以清單長度為準——A5 落盤即按顯著筛過）
  int get driftCount => driftItems.length;

  /// 報告宣稱的打轉總數（stuck_count／stalled_count）；缺 → null
  final int? stalledClaim;

  /// 打轉議題數：報告宣稱數優先（可能 > 清單長度，見誠實邊界）；
  /// 宣稱缺 → 退回清單長度
  int get stalledCount => stalledClaim ?? stalledItems.length;

  /// 兩份報告都讀不到時 UI 用的「無資料」語意（非錯，是誠實空態）
  bool get hasData => driftItems.isNotEmpty || stalledItems.isNotEmpty;
}

/// 意義雷達讀取服務——全部唯讀、全部 fail-open 回 null。
class MeaningGaugeService {
  MeaningGaugeService._();
  static final MeaningGaugeService instance = MeaningGaugeService._();

  /// [測試用] 目錄注入點（比照 drift/trajectory 的 testReportDir 慣例）。
  @visibleForTesting
  static String? testDirOverride;

  @visibleForTesting
  static void resetForTest() => testDirOverride = null;

  /// brain_state 目錄（比照 void_scout/drift/trajectory 同款約定：
  /// $BRIDGE_BRAIN_STATE 覆寫 ?? ~/Library/Application Support/...）。
  static String get brainStateDir {
    final override = testDirOverride ??
        Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_state';
    return override;
  }

  static File get _driftFile =>
      File('$brainStateDir/drift_report_v1.json');
  static File get _trajectoryFile =>
      File('$brainStateDir/trajectory_report_v1.json');

  Map<String, dynamic>? _readJson(File f) {
    try {
      if (!f.existsSync()) return null;
      final decoded = jsonDecode(f.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      debugPrint('[MeaningGauge] 讀 ${f.path} 失敗（誠實降級）: $e');
      return null;
    }
  }

  /// 讀盤並彙整成儀表物件。兩份報告都缺 → null（缺檔誠實降級）。
  /// 單份缺 → 另一半照顯示（部分降級）。
  MeaningGauge? readGauge({DateTime? now}) {
    final drift = _readJson(_driftFile);
    final traj = _readJson(_trajectoryFile);
    if (drift == null && traj == null) return null;

    // ── A5：顯著漂移清單（依 maxRate 由大而小）──
    final driftItems = <DriftItem>[];
    for (final e in (drift?['significant_topics'] as List? ?? const [])) {
      if (e is! Map) continue;
      final topic = e['topic'];
      if (topic is! String) continue;
      driftItems.add(DriftItem(
        topic: topic,
        members: (e['members'] as num?)?.toInt() ?? 0,
        maxRate: (e['max_rate'] as num?)?.toDouble() ?? 0,
      ));
    }
    driftItems.sort((a, b) => b.maxRate.compareTo(a.maxRate));

    // ── A3：原地打轉清單（依 members 由多而少）──
    // 兩格式通吃：煙霧重建格式的 stuck_list ?? 原生產格式的 stalled_topics
    final stalledItems = <StalledItem>[];
    int? stalledClaim;
    final stuckList =
        (traj?['stuck_list'] as List?) ?? (traj?['stalled_topics'] as List?);
    if (stuckList != null) {
      for (final e in stuckList) {
        if (e is! Map) continue;
        final topic = (e['cluster'] ?? e['topic']) as String?;
        if (topic == null) continue;
        stalledItems.add(StalledItem(
          topic: topic,
          members: (e['members'] as num?)?.toInt() ?? 0,
          length: (e['length'] as num?)?.toDouble() ?? 0,
        ));
      }
      stalledItems
          .sort((a, b) => b.members.compareTo(a.members)); // 穩定排序
    }
    stalledClaim =
        (traj?['stuck_count'] as num?)?.toInt() ??
            (traj?['stalled_count'] as num?)?.toInt();

    // ── 掃描時間：兩份取較新者（字串格式不一律，一律經 tryParse）──
    final t1 = DateTime.tryParse('${drift?['generated_at'] ?? ''}');
    final t2 = DateTime.tryParse('${traj?['scanned_at'] ?? ''}');
    DateTime? scannedAt;
    if (t1 != null && t2 != null) {
      scannedAt = t1.isAfter(t2) ? t1 : t2;
    } else {
      scannedAt = t1 ?? t2;
    }

    final totalA = (drift?['cluster_count'] as num?)?.toInt();
    final totalB = (traj?['clusters_total'] as num?)?.toInt();
    final clustersTotal = (totalA != null && totalB != null)
        ? (totalA > totalB ? totalA : totalB)
        : (totalA ?? totalB);

    final stale = scannedAt == null
        ? false
        : (now ?? DateTime.now()).difference(scannedAt).inDays >
            meaningGaugeStaleDays;

    return MeaningGauge(
      driftItems: driftItems,
      stalledItems: stalledItems,
      scannedAt: scannedAt,
      clustersTotal: clustersTotal,
      isStale: stale,
      stalledClaim: stalledClaim,
    );
  }
}
