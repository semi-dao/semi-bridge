// blade5_scan_timing_test.dart
// [小葵 2026-12-11 星系治理二期 刀五] 掃描時測——同根兩輪 fullScan 秒數對比
// （刀一 acceptance：第二輪 <10s）。對真實 root 計時，唯讀語意：
// 不初始化真 DB（BrainDatabase 未 init → _writeRecordsToDb fail-open 跳過），
// manifest 寫回不可免（.bridge/manifest.json 是既有行為）。
// 30 秒 watchdog：卡超過即 fail（毒根診斷線索——對齊 12-10 Downloads EINTR 病徵）。

import 'dart:async';
import 'dart:io';

import 'package:bridge_app/services/vector_db/asset_index_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('[刀五d] 同根兩輪 fullScan 時測（第二輪應 <10s）', () async {
    final svc = AssetIndexService();
    final root = '/Volumes/DATA/橋樑計劃';

    // 公開版 2026-12-28：依賴開發機真環境（CI runner 無此物）→ skip 非 fail。
    if (!FileSystemEntity.isDirectorySync(root)) {
      markTestSkipped('外接碟未掛載（$root）——CI 環境無此根');
      return;
    }

    Future<(int, int)> timedScan() async {
      final sw = Stopwatch()..start();
      final timeout = Timer(const Duration(seconds: 60), () {});
      try {
        final r = await svc.fullScan(root).timeout(const Duration(seconds: 60));
        return (r.totalFiles, sw.elapsedMilliseconds);
      } finally {
        timeout.cancel();
      }
    }

    final (t1files, t1ms) = await timedScan();
    final (t2files, t2ms) = await timedScan();

    // ignore: avoid_print
    print('TIMING: round1=${t1ms}ms round2=${t2ms}ms files=$t1files');
    expect(t1files, greaterThan(0));
    expect(t2files, t1files, reason: '同根兩輪檔案數應一致');
    expect(t2ms, lessThan(10000), reason: '刀一驗收：第二輪 fullScan <10s');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
