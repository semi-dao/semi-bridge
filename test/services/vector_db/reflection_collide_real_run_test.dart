// reflection_collide_real_run_test.dart
// [向量庫補完計劃 C1 2026-12-20 發車] 真庫煙霧（可重跑，非一次性腳本）——
// 經 ReflectionCollideService.runGuarded() 正式路徑對真 brain_container.db
// 跑一輪跨時碰撞判讀，落盤 brain_state/reflection_collide_v1.json（冪等覆蓋）。
//
// 設計（比照 drift_report_run_test／A3 教訓：煙霧腳本自清＝宣稱無檔帳）：
//   - 經 BrainDatabase.initialize()（冪等）開【真 brain_container.db】，
//     再走 ReflectionCollideService.runGuarded() 正式產品路徑：真庫
//     SELECT（服務內建 _readRows）＋ DGX q38n 判讀層（端點階梯現取，
//     零 judge 注入）＋正式 brain_state 落盤＋brain_meta 執行軌跡戳。
//   - ⚠️ 不注入 testReportDir／testJudge——注入会让「落盤/判讀」驗證
//     退化成測假。真 App 活體搶同一條 DB 時 runGuarded 可能 skipped
//     （上一輪未結束）或跑完照落盤——collided_at 未更新即誠實紅燈。
//   - 預設跳過：flutter test 一般輪不動真庫；煙霧輪下旗標啟用：
//       BRIDGE_REFLECT_SMOKE=1 flutter test test/services/vector_db/reflection_collide_real_run_test.dart
//     （指挥官重現只需這一條指令，檔帳永在盤上）

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/vector_db/reflection_collide_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealDirPathProvider extends PathProviderPlatform {
  // 沙箱外直跑（flutter test）：path_provider 無 plugin——直接給標準路徑
  static String get _homeAppSupport =>
      '${Platform.environment['HOME']}/Library/Application Support/farm.test.bridgeApp';

  @override
  Future<String?> getApplicationDocumentsPath() async => _homeAppSupport;
  @override
  Future<String?> getApplicationSupportPath() async => _homeAppSupport;
  @override
  Future<String?> getTemporaryPath() async => Directory.systemTemp.path;
  @override
  Future<String?> getLibraryPath() async => _homeAppSupport;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('真庫煙霧：runGuarded() 一輪碰撞判讀落盤 brain_state＋執行軌跡',
      () async {
    if (Platform.environment['BRIDGE_REFLECT_SMOKE'] != '1') {
      markTestSkipped('煙霧輪專屬——下 BRIDGE_REFLECT_SMOKE=1 啟用');
    }
    SharedPreferences.setMockInitialValues({});
    PathProviderPlatform.instance = _RealDirPathProvider();
    // 開【真庫】（比照 _getDbPath 標準推導：ApplicationSupport 路徑）。
    // 冪等；App 活體共用同一 WAL 庫——本測試全程只讀 asset_index 一條
    // SELECT＋寫 brain_meta 一條（零碰記憶表，服務防呆鐵則）。
    await BrainDatabase.instance.initialize();
    expect(BrainDatabase.instance.isInitialized, isTrue,
        reason: '真庫開不起来——runGuarded 會讀不到資料變空輪');

    final reportFile = File(ReflectionCollideService.reportPath);
    String? before;
    if (reportFile.existsSync()) {
      before = (jsonDecode(reportFile.readAsStringSync())
              as Map<String, dynamic>)['collided_at'] as String?;
    }
    // ignore: avoid_print — 煙霧診斷輸出（指挥官重現時直接看到前後對照）
    print('[ReflectSmoke] BEFORE collided_at=$before');

    // 真 App 活體 24/7 開著同一條 brain_meta——今天若已跑過一輪，
    // runGuarded 防刷閘會靜默跳過（這是正確行為，不是煙霧失敗）。
    // 煙霧要的是「本輪真的跑」——先把防刷戳暫時歸零（跑完由服務續回
    // 正戳），其餘全部照走 runGuarded 正式路徑。
    BrainDatabase.instance.db.execute(
      'INSERT OR REPLACE INTO brain_meta (key, value) VALUES (?, ?)',
      [ReflectionCollideService.metaKeyLastRun, '0']);
    await ReflectionCollideService.instance.runGuarded();

    expect(reportFile.existsSync(), isTrue,
        reason: '報告未落盤: ${reportFile.path}');
    final report =
        jsonDecode(reportFile.readAsStringSync()) as Map<String, dynamic>;
    final after = report['collided_at'] as String?;
    // ignore: avoid_print — 煙霧診斷輸出
    print('[ReflectSmoke] AFTER  collided_at=$after');
    // ignore: avoid_print — 煙霧診斷輸出
    print('[ReflectSmoke] new=${report['new_count']} old=${report['old_count']} '
        'pairs=${report['pair_count']} dgxReached=${report['dgx_reached']}');
    // ignore: avoid_print — 煙霧診斷輸出
    final pairs = (report['pairs'] as List? ?? [])
        .cast<Map<String, dynamic>>()
        .take(5);
    for (final p in pairs) {
      print('[ReflectSmoke] PAIR verdict=${p['verdict']} '
          'cos=${p['cosine']} old="${p['old_preview']}" new="${p['new_preview']}"');
    }
    expect(after, isNotNull);
    expect(report['schema'], 'reflection_collide_v1');
    expect(after, isNot(before), reason: 'collided_at 未更新——本輪沒真跑到');
    // 執行軌跡：run() 成功後 brain_meta 毫秒戳應由服務續回正值（非歸零殘留）
    final trail = BrainDatabase.instance.db.select(
        'SELECT value FROM brain_meta WHERE key = ?',
        [ReflectionCollideService.metaKeyLastRun]);
    final trailMs = int.tryParse('${trail.first['value']}') ?? 0;
    expect(trailMs, greaterThan(0), reason: '執行軌跡戳未續回');
    // ignore: avoid_print — 煙霧診斷輸出
    print('[ReflectSmoke] brain_meta 執行軌跡='
        '${DateTime.fromMillisecondsSinceEpoch(trailMs).toIso8601String()}');
    // ignore: avoid_print — 煙霧診斷輸出
    print('[ReflectSmoke] 落盤時間戳前後對照 $before -> $after');
    BrainDatabase.instance.close();
  }, timeout: Timeout(Duration(minutes: 8)));
}
