// drift_report_run_test.dart
// [向量庫補完計劃 §A5 2026-12-19] 真庫煙霧（可重跑，非一次性腳本）——
// 經 DriftObserverService.runOnce() 正式路徑對真 brain_container.db 跑一輪
// centroid 漂移報告，落盤 brain_state/drift_report_v1.json（冪等覆蓋）。
//
// 设计（A3 教訓：煙霧腳本自清＝宣稱無檔帳）：
//   - 報告由服務自身落盤【正式 brain_state 路徑】，本測試刪 tmp、報告檔留在盤上
//   - 真庫直連走唯讀 sqlite3（App 活體 24/7 亦安全），經 testMembersReader
//     seam 餵正式 runOnce()——報告/排序/落盤邏輯 100% 走產品程式碼
//   - 預設跳過： flutter test 一般輪不動真庫；煙霧輪下旗標啟用：
//       BRIDGE_DRIFT_SMOKE=1 flutter test test/services/vector_db/drift_report_run_test.dart
//     （指挥官重現只需這一條指令，tool/drift_report_run.dart 為同款 CLI 殼）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:bridge_app/services/vector_db/drift_observer_service.dart';
import 'package:bridge_app/services/vector_db/cluster_assigner_service.dart'
    show vecOfBlob;

void main() {
  test('真庫煙霧：runOnce() 全 cluster 漂移報告落盤 brain_state', () {
    if (Platform.environment['BRIDGE_DRIFT_SMOKE'] != '1') {
      markTestSkipped('煙霧輪專屬——下 BRIDGE_DRIFT_SMOKE=1 啟用');
      return;
    }
    final home = Platform.environment['HOME'] ?? '.';
    // 公開版：bundle id 不寫死——掃 Application Support 下所有候選，取第一個有真庫的
    final appSupport = '$home/Library/Application Support';
    final candidates = [
      '$appSupport/bridge_app/brain_container.db',
      ...Directory(appSupport)
          .listSync()
          .whereType<Directory>()
          .map((d) => '${d.path}/brain_container.db')
          .where((p) => p.contains('bridge')),
    ];
    final existing = candidates.where((p) => File(p).existsSync()).toList()
      ..sort((a, b) => File(b).lengthSync().compareTo(File(a).lengthSync()));
    // 取最大者——開發機可能殘留多個 bundle 目錄（bridge_app/ 是空殼、
    // farm.*.bridgeApp/ 才是真庫 546MB），檔案大小是最可靠的真庫指紋。
    final brainPath = existing.isNotEmpty ? existing.first : candidates.first;
    expect(File(brainPath).existsSync(), isTrue, reason: '真庫找不到: $brainPath');

    final db = sqlite3.open(brainPath, mode: OpenMode.readOnly);
    final svc = DriftObserverService.instance..resetForTest();
    try {
      // 唯讀直連餵 seam（落盤仍走正式 reportPath，非 tmp）
      svc.testMembersReader = (cluster) {
        final rows = db.select(
          'SELECT embedding, created_at FROM asset_index '
          'WHERE topic_cluster = ? AND embedding IS NOT NULL '
          'AND (ghost_at IS NULL OR ghost_at = 0) '
          "AND COALESCE(index_status, '') != 'missing' "
          'ORDER BY created_at ASC, rowid ASC',
          [cluster],
        );
        final out = <({List<double> v, int ts})>[];
        for (final r in rows) {
          final v = vecOfBlob(r['embedding']);
          if (v == null) continue;
          final ca = r['created_at'];
          out.add((
            v: v,
            ts: ca is int ? ca : int.tryParse('$ca') ?? 0,
          ));
        }
        return out;
      };
      svc.seamClusterNames = db
          .select(
              "SELECT DISTINCT topic_cluster FROM asset_index "
              "WHERE topic_cluster IS NOT NULL AND topic_cluster != 'solo' "
              "AND embedding IS NOT NULL "
              "AND (ghost_at IS NULL OR ghost_at = 0) "
              "ORDER BY topic_cluster")
          .map((r) => r['topic_cluster'] as String)
          .toList();

      final report = svc.runOnce(); // 正式落盤路徑
      final clusterCount = report['cluster_count'] as int;
      // ignore: avoid_print — 煙霧診斷輸出（指挥官重現時要直接看到 TOP 清單）
      print('[DriftSmoke] cluster_count=$clusterCount '
          'significant_count=${report['significant_count']}');
      final sig = (report['significant_topics'] as List)
          .cast<Map<String, dynamic>>()
        ..sort((a, b) =>
            (b['max_rate'] as num).compareTo(a['max_rate'] as num));
      for (final s in sig.take(10)) {
        // ignore: avoid_print — 煙霧診斷輸出
        print('[DriftSmoke] TOP: ${s['topic']} '
            'members=${s['members']} max_rate=${s['max_rate']}');
      }
      // 断言：報告檔真的在正式路徑上且可讀回
      final f = File(DriftObserverService.reportPath);
      expect(f.existsSync(), isTrue, reason: '報告未落盤: ${f.path}');
      final onDisk = readDriftReport();
      expect(onDisk?['cluster_count'], clusterCount);
      expect(clusterCount, greaterThan(0), reason: '真庫 cluster 名單為空');
    } finally {
      svc.resetForTest();
      // ignore: deprecated_member_use — sqlite3 lockfile 版本用 dispose()（非 close()）
      db.dispose();
    }
  }, timeout: Timeout(Duration(minutes: 10)));
}
