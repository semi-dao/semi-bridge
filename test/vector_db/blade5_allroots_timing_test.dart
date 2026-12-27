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
      '/Volumes/DATA/橋樑計劃',
      '/Users/alice/Documents/bridge_media',
      '/Users/alice/Documents/bridge_media/images',
      '/Volumes/DATA/農場資料庫',
      '/Users/alice/Documents/bridge_media/documents/proposals',
      '/Users/alice/Documents/bridge_media/documents/rules',
      '/Users/alice/Documents/bridge_media/documents/specs',
      '/Users/alice/Documents/bridge_media/documents/reports',
    ];
    // 公開版：此測試量的是「開發機真資料根」的掃描時效——沒有這些根就無物可量，
    // 正確行為是 skip（不是 fail）。開發者設 BRIDGE_TIMING_ROOTS=1 明確啟用。
    final present = roots.where((r) => Directory(r).existsSync()).toList();
    if (Platform.environment['BRIDGE_TIMING_ROOTS'] != '1' && present.length < roots.length) {
      markTestSkipped('開發機資料根不全（${present.length}/${roots.length}）——設 BRIDGE_TIMING_ROOTS=1 強制啟用');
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
