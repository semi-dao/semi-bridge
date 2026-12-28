// blade8_tail_armor_test.dart
// [小葵 2026-12-11 星系治理二期 blade8] 掃描輪尾段護甲回歸鎖。
//
// 第三卡點定讞（活體裝機版 llbd 取證）：blade6 護了根層列舉、
// blade6-fix1 護了樹指紋走訪，但掃描輪「尾部檔案級 IO」無護甲——
// _saveManifest 的 writeAsString（manifest 落盤）與 _writeRecordsToDb
// 的搬家偵測 readAsBytes 都掛在 macOS TCC sandbox approval 卡死
// （kernel watchdog 噴發 174/分鐘）→ 輪次永不結束。
//
// 鎖的契約：
// 1. 尾段逾時脫困：fullScan 的 manifest 落盤/入庫掛死時，護甲 Timer
//    觸發後輪次照常返回（不永凍）——注入 debugTailTimeoutOverride（blade8 獨立開關——blade6 指紋護甲共用 debugScanTimeoutOverride，用錯會在指紋層先炸）
//    短逾時模擬掛死環境（Duration.zero：Timer 在事件迴圈下一個 turn
//    開槍，先於跨 isolate 的 IO 回包＝「掛死」的確定性模擬）。
// 2. 尾段毒化留痕但不降級不熔斷：noteRootIoError 有記（留痕）、
//    isRootOpen=false（熔斷=量異常）、單輪不降級（毒根計數 1/3）。
// 3. 尾段毒化後：掃描結果照常返回（records 已掃到）＝下游
//    generateEmbeddings/歸屬鏈不被尾段毒化擋住。
// 4. 正常路徑零副作用：健康環境下 manifest 落盤毫秒級，護甲不攪局。
//
// 「掛死」的模擬手法：與 blade6 測試同款——Duration.zero 的 Timer
// 先於 IO 完成開槍。真 TCC 卡死無法在 flutter test 沙盒重現（那是
// 系統層核准佇列病），這裡鎖的是護甲機制本身的行為契約。

import 'dart:io';

import 'package:bridge_app/services/vector_db/asset_index_service.dart';
import 'package:bridge_app/services/vector_db/ingest_circuit_breaker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('blade8_tail_');
    IngestCircuitBreaker.instance.resetForTest();
    AssetIndexService().debugScanLimitOverride = null;
    AssetIndexService().debugTailTimeoutOverride = null;
    addTearDown(() async {
      AssetIndexService().debugTailTimeoutOverride = null;
      AssetIndexService().debugScanLimitOverride = null;
      IngestCircuitBreaker.instance.resetForTest();
      IngestCircuitBreaker.instance.testClock = DateTime.now;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
  });

  test('[blade8] 尾段逾時 → 輪次照常返回（不永凍）', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    await File('${tmp.path}/a.txt').writeAsString('a');
    // Duration.zero：護甲 Timer 在 IO 完成前開槍＝尾段掛死模擬
    svc.debugTailTimeoutOverride = Duration.zero;

    // 若無 blade8 護甲：尾段（_saveManifest await 掛死）會讓這個
    // await 永不返回（測試逾時炸）。護甲在 Timer 觸發後放行。
    final result = await svc.fullScan(tmp.path);

    expect(result.totalFiles, 1,
        reason: '掃描結果照常返回——尾段毒化不丟已掃到的 records');
  });

  test('[blade8] 尾段毒化 → 留痕但不熔斷不降級（語意分離）', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    await File('${tmp.path}/a.txt').writeAsString('a');
    svc.debugTailTimeoutOverride = Duration.zero;
    await svc.fullScan(tmp.path);

    expect(cb.isRootOpen(tmp.path), isFalse,
        reason: 'blade8 語意分離：尾段毒≠熔斷（熔斷=量異常）');
    expect(cb.degradedRoots, contains(tmp.path),
        reason: 'noteRootIoError 有記（毒根計數 1/3——留痕）');
    expect(cb.isRootDegraded(tmp.path), isFalse,
        reason: '單輪尾段毒化不降級（連續 3 輪才隔離）');
  });

  test('[blade8] 健康環境 → 護甲零副作用', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    for (var i = 0; i < 5; i++) {
      await File('${tmp.path}/n$i.txt').writeAsString('n $i');
    }
    final r = await svc.fullScan(tmp.path);

    expect(r.totalFiles, 5, reason: '正常掃描照常（尾段毫秒級，護甲不攪局）');
    expect(cb.degradedRoots, isEmpty, reason: '健康環境零毒化計數');
    // manifest 有落盤（正常路徑不被誤殺）
    expect(File('${tmp.path}/.bridge/manifest.json').existsSync(), isTrue,
        reason: '健康環境 manifest 落盤照常');
  });

  test('[blade8] 尾段毒化 → 下輪重掃冪等（指紋未錯誤快取）', () async {
    final svc = AssetIndexService();
    final cb = IngestCircuitBreaker.instance;

    await File('${tmp.path}/a.txt').writeAsString('a');
    svc.debugTailTimeoutOverride = Duration.zero;
    // 第一輪：尾段毒化（manifest 沒落盤）
    await svc.fullScan(tmp.path);
    expect(cb.degradedRoots, contains(tmp.path));

    // 第二輪（恢復正常逾時）：同一棵樹重掃——尾段毒化丟的資料
    // 由下一輪補回（冪等契約：不是丟了就沒了）
    svc.debugTailTimeoutOverride = null;
    final r = await svc.fullScan(tmp.path);
    expect(r.totalFiles, 1,
        reason: '下輪重掃補回（尾段毒化=本輪丟棄，非永久遺失）');
  });
}
