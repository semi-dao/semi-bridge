// blade6_scan_timeout_test.dart
// [小葵 2026-12-11 星系治理二期 blade6] 毒根執行期護甲回歸鎖。
//
// 鎖的契約（工單原文：模擬「永不返回的 root」→其他 root 照常入庫）：
// 1. 逾時脫困：fullScan 對掛死目錄列舉不會永遠卡住——注入
//    debugScanTimeoutOverride 短逾時，fullScan 在逾時後返回（不炸）。
// 2. 語意分離：逾時走 RootDegradedException（毒根降級）——
//    IngestCircuitBreaker 記 noteRootIoError 計數，但 root 不進
//    熔斷（isRootOpen=false：熔斷=量異常；逾時=IO 異常）。
// 3. 不連坐：毒 root 掃描逾時後，其他 root 的 fullScan 照常入庫。
// 4. 3 輪降級：連續 3 次逾時 → isRootDegraded=true（30 分鐘冷卻）。
//
// 「永不返回」的模擬：真 EINTR 無法在 tmp 目錄重現（那是 Downloads
// 根的系統層病），這裡鎖的是護甲機制本身——Timer cancel 訂閱在
// 列舉未完成時強制脫困（12-11 diag3/4 已對真 Downloads 實測 10s
// 準時逃脫；本測試用「目錄存在但列舉中」的逾時路徑鎖行為契約）。

import 'dart:io';

import 'package:bridge_app/services/vector_db/asset_index_service.dart';
import 'package:bridge_app/services/vector_db/ingest_circuit_breaker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('blade6_timeout_');
    IngestCircuitBreaker.instance.resetForTest();
    AssetIndexService().debugScanLimitOverride = null;
    AssetIndexService().debugScanTimeoutOverride = null;
    addTearDown(() async {
      AssetIndexService().debugScanTimeoutOverride = null;
      AssetIndexService().debugScanLimitOverride = null;
      IngestCircuitBreaker.instance.resetForTest();
      IngestCircuitBreaker.instance.testClock = DateTime.now;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
  });

  test('[blade6] 掃描逾時 → RootDegradedException 語意（不熔斷）', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    // Duration.zero 的 Timer 在下一個 event-loop turn 開槍，先於
    // 跨 isolate 的 IO 回包＝「列舉未完成」的掛死模擬（確定性贏）
    await File('${tmp.path}/a.txt').writeAsString('a');
    svc.debugScanTimeoutOverride = Duration.zero;
    // 服務層記錄的 root = 傳入路徑（僅去尾斜線）。Directory.systemTemp
    // 在 macOS flutter test 下回報 /var/... 形式——對同一傳入形式斷言。
    await svc.fullScan(tmp.path);

    // 逾時已記入毒根計數（1/3），但不是熔斷——語意分離鎖
    expect(cb.isRootOpen(tmp.path), isFalse,
        reason: 'blade6 語意分離：逾時≠熔斷（毒根=IO 異常，熔斷=量異常）');
    expect(cb.degradedRoots, contains(tmp.path),
        reason: '逾時已記 noteRootIoError（毒根計數 1/3）');
    expect(cb.isRootDegraded(tmp.path), isFalse,
        reason: '單輪逾時不降級（連續 3 輪才隔離）');
  });

  test('[blade6] 連續 3 輪逾時 → 毒根降級（30 分鐘冷卻）', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    await File('${tmp.path}/a.txt').writeAsString('a');
    svc.debugScanTimeoutOverride = Duration.zero;

    for (var i = 0; i < 3; i++) {
      await svc.fullScan(tmp.path);
    }

    expect(cb.isRootDegraded(tmp.path), isTrue,
        reason: '連續 3 輪逾時 → 降級冷卻（blade6 逾時輪復用刀三降級佇列）');
    expect(cb.hasOpenState, isTrue,
        reason: 'blade6：毒根降級也算掛牌（活動中心可見，禁靜默）');

    // 30 分鐘到期 → 自動重試一輪（刀三既有契約，逾時輪繼承）
    cb.testClock = () => DateTime.now().add(const Duration(minutes: 31));
    expect(cb.isRootDegraded(tmp.path), isFalse,
        reason: '30 分鐘冷卻到期：毒根自動重試一輪（活的系統）');
  });

  test('[blade6] 不連坐：毒 root 逾時後其他 root 照常入庫', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    // 毒 root：Duration.zero 逾時（Timer 先於 IO 回包）＝永不返回的模擬
    final poison = await Directory('${tmp.path}/poison').create();
    await File('${poison.path}/p.txt').writeAsString('poison');
    // 健康 root：同輪的另一個目錄
    final healthy = await Directory('${tmp.path}/healthy').create();
    for (var i = 0; i < 3; i++) {
      await File('${healthy.path}/h$i.txt').writeAsString('healthy $i');
    }

    svc.debugScanTimeoutOverride = Duration.zero;
    // 毒 root 先掃 3 輪（連續逾時 → 降級）
    for (var i = 0; i < 3; i++) {
      await svc.fullScan(poison.path);
    }
    expect(cb.isRootDegraded(poison.path), isTrue);

    // 毒 root 降級中——恢復正常逾時（120s），其他 root 照常掃
    svc.debugScanTimeoutOverride = null;
    final r = await svc.fullScan(healthy.path);
    expect(r.totalFiles, 3,
        reason: '不連坐核心契約：毒 root 逾時降級不擋其他 root 入庫');
    expect(cb.isRootDegraded(healthy.path), isFalse,
        reason: '健康根未被毒根連坐');
  });

  test('[blade6] 正常根列舉快於逾時 → 護甲零副作用', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    // 120s 預設逾時 vs 毫秒級列舉——護甲不該攪局
    for (var i = 0; i < 5; i++) {
      await File('${tmp.path}/n$i.txt').writeAsString('n $i');
    }
    final r = await svc.fullScan(tmp.path);
    expect(r.totalFiles, 5, reason: '正常掃描照常');
    expect(cb.degradedRoots, isEmpty, reason: '健康根零毒根計數');
    expect(cb.isRootDegraded(tmp.path), isFalse);
  });
}
