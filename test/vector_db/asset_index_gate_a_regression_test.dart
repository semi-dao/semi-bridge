// asset_index_gate_a_regression_test.dart
// [小葵 2026-12-10 星系治理二期 刀四] 回歸鎖——閘 A「新增量」判據
//
// 鎖的是 12-10 定讞證據的病根：
// 病 1（刀三）：舊閘 A 以 records.length（存量總量）判暴衝——DATA 這種
//   8,777 檔的大根每輪必熔＝永久瞎。正常存量是事實不是暴衝。
//   新契約：掃已索引根（knownPaths 全命中）＋新增 1 檔 → 不熔；
//   首掃爆量（全都是新）→ 熔；增量爆量（新檔超限）→ 熔。
// 病 2（毒根）：單根 EINTR 由熔斷器計數隔離（見
//   ingest_circuit_breaker_test.dart 毒根組）——本檔鎖 fullScan 不因
//   根層 RootDegradedException 崩潰（掃到的部分照常入庫語意由
//   fullScan 簽名保證：不 rethrow 給呼叫端）。
//
// 測試環境與 tree_fingerprint_test 同款：tmp 目錄 + 不初始化真 DB
//（手動匯入路徑；DB 寫入 fail-open）。
// 閘 A 上限走 debugScanLimitOverride 注入（正式環境走 brain_meta）。

import 'dart:io';

import 'package:bridge_app/services/vector_db/asset_index_service.dart';
import 'package:bridge_app/services/vector_db/ingest_circuit_breaker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('gate_a_regression_');
    IngestCircuitBreaker.instance.resetForTest();
    AssetIndexService().debugScanLimitOverride = null;
    addTearDown(() async {
      AssetIndexService().debugScanLimitOverride = null;
      IngestCircuitBreaker.instance.resetForTest();
      IngestCircuitBreaker.instance.testClock = DateTime.now;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
  });

  test('[刀三] 大根+新增 1 檔 → 不熔（存量不是暴衝）', () async {
    final svc = AssetIndexService();
    // 注入小上限=5：5 個已知檔的根 + 1 新檔 = 只有 1 筆「新增」
    // 舊判據（records.length=6 > 5）會熔——新判據不熔。
    svc.debugScanLimitOverride = 5;

    // 佈置：5 檔既有根
    for (var i = 0; i < 5; i++) {
      await File('${tmp.path}/known_$i.txt').writeAsString('data $i');
    }
    // 首掃：5 筆全是新增 → 5 >= 5 熔（首掃全量語意）
    await expectLater(
      svc.fullScan(tmp.path),
      throwsA(isA<ScanAbortedException>()),
      reason: '首掃 5 檔=5 筆新增，觸頂熔斷（首掃全量都是新增）',
    );

    // 降上限語意復原：首掃已熔——改用無限上限先讓首掃完成
    svc.debugScanLimitOverride = null;
    final r1 = await svc.fullScan(tmp.path);
    expect(r1.totalFiles, 5, reason: '首掃完成（正式上限）');

    // 現在根已索引（knownPaths 5 筆）。把上限壓回 5，新增 1 檔：
    // 新增量=1 < 5 → 不熔（大根增量巡邏的健康姿勢）
    svc.debugScanLimitOverride = 5;
    await File('${tmp.path}/new_file.txt').writeAsString('new');
    final r2 = await svc.fullScan(tmp.path);
    expect(r2.totalFiles, 6, reason: '存量 5+新增 1 全部掃入');
    expect(IngestCircuitBreaker.instance.isRootOpen(tmp.path), isFalse,
        reason: '刀三核心契約：存量大根不熔——正常存量是事實不是暴衝');
  });

  test('[刀三] 增量爆量 → 熔（新檔超上限才是真暴衝）', () async {
    final svc = AssetIndexService();
    svc.debugScanLimitOverride = null;

    // 佈置：3 檔既有根，首掃完成（knownPaths=3）
    for (var i = 0; i < 3; i++) {
      await File('${tmp.path}/known_$i.txt').writeAsString('data $i');
    }
    final r1 = await svc.fullScan(tmp.path);
    expect(r1.totalFiles, 3);

    // 上限壓到 3，丟 5 個新檔：新增量 4 ≥ 3 → 熔
    svc.debugScanLimitOverride = 3;
    for (var i = 0; i < 5; i++) {
      await File('${tmp.path}/burst_$i.txt').writeAsString('burst $i');
    }
    // 模擬 IncrementalIngestService 的攔截行為（正式碼路徑：
    // on ScanAbortedException → tripScan）
    try {
      await svc.fullScan(tmp.path);
      fail('應該拋 ScanAbortedException');
    } on ScanAbortedException catch (e) {
      IngestCircuitBreaker.instance.tripScan(e.root, e.count);
    }
    expect(IngestCircuitBreaker.instance.isRootOpen(tmp.path), isTrue,
        reason: '熔斷進 root 狀態機');
  });

  test('[刀三] 掃描成功回報 → 半開銷熔（incremental 巡邏自癒）', () async {
    final cb = IngestCircuitBreaker.instance;
    final svc = AssetIndexService();

    // 手動熔一個（模擬前一輪熔）
    cb.tripScan(tmp.path, 12347);
    expect(cb.isRootOpen(tmp.path), isTrue);

    // 掃描成功（滿目錄、無新爆量）→ fullScan 內 noteRootScanSuccess 銷熔
    await File('${tmp.path}/a.txt').writeAsString('a');
    await svc.fullScan(tmp.path);
    expect(cb.isRootOpen(tmp.path), isFalse,
        reason: 'fullScan 成功＝半開試探成功——活的系統自動退熔');
  });

  test('[毒根] RootDegradedException 不穿 fullScan（單根降級不崩掃描）', () async {
    final cb = IngestCircuitBreaker.instance;
    final svc = AssetIndexService();

    // 預種毒根計數（3 輪 EINTR）——掃描層跳過該根
    for (var i = 0; i < 3; i++) {
      cb.noteRootIoError(tmp.path, '掃描被系統訊號中斷（EINTR）');
    }
    expect(cb.isRootDegraded(tmp.path), isTrue);

    // 毒根降級中：fullScan 不該炸（RootDegradedException 只在掃描中
    // 偵測到時才拋；降級 root 的「跳過」發生在 incremental 層）。
    // 這裡鎖的是：直接 fullScan 毒根本身不崩（掃到的部分照常）。
    await File('${tmp.path}/x.txt').writeAsString('x');
    final r = await svc.fullScan(tmp.path);
    expect(r.totalFiles, 1, reason: '毒根 direct fullScan 照常入庫（資料不損）');
  });
}
