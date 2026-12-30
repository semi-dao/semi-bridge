// blade5_allroots_timing_test.dart
// [小葵 2026-12-11 星系治理二期 刀五] 毒根分離實驗——
// 跳過 Downloads（EINTR 毒根）後其餘 8 roots 的 fullScan 健康 計時。
// 不碰 Downloads = 證明「單一毒根是唯一卡點」的量化基礎。

import 'dart:io';
import 'package:bridge_app/services/vector_db/asset_index_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('8 healthy roots fullScan timing (Downloads excluded)', () async {
    final svc = AssetIndexService();
    final roots = [
      '/data/橋樑計劃',
      '/Users/alice/Documents/bridge_media',
      '/Users/alice/Documents/bridge_media/images',
      '/data/農場資料庫',
      '/Users/alice/Documents/bridge_media/documents/proposals',
      '/Users/alice/Documents/bridge_media/documents/rules',
      '/Users/alice/Documents/bridge_media/documents/specs',
      '/Users/alice/Documents/bridge_media/documents/reports',
    ];
    // [公開版 2026-12-28] 外接碟/媒體庫是開發機私有資料——不存在就誠實略過
    if (!FileSystemEntity.isDirectorySync(roots.first)) {
      markTestSkipped('無外接碟資料根（CI/乾淨機器預期）');
      return;
    }
    var totalMs = 0;
    for (final root in roots) {
      final sw = Stopwatch()..start();
      final r = await svc.fullScan(root).timeout(const Duration(seconds: 60));
      totalMs += sw.elapsedMilliseconds;
      // ignore: avoid_print
      print('ROOT: $root -> ${r.totalFiles} files, ${sw.elapsedMilliseconds}ms');
    }
    // ignore: avoid_print
    print('ALL_ROOTS_TOTAL: ${totalMs}ms');
    expect(totalMs, lessThan(60000), reason: '8 健全根應在 60s 內全掃完');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
