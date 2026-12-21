// CrashGuard 測試——崩潰迴圈守門員（自救三刀・刀一 + 星系治理二期 刀二）
//
// [小葵 2026-10-31 Safe Mode 刀一] 原始四測線（3 次/10 分鐘觸發、優雅
// 退出清零、round-trip、閾值外不觸發）。
//
// [小葵 2026-12-10 星系治理二期 刀二] 判定改「異常退場」後測線全面
// 改版（回歸鎖——鎖的是新契約）：
// 1. 異常退場判定：快速重啟（<90s 無反證）計崩潰，3 次觸發 Safe Mode
// 2. 慢重啟（>90s，如裝機替換/開發期重啟）不計——不再誤觸發（11-30
//    Blue 令拔橫幅的元凶：watchdog 重拉/裝機被當崩潰）
// 3. watchdog 重拉旗標（v6 約定）→ 不計崩潰（重拉≠崩潰）
// 4. 優雅退出（正常關閉）清零
// 5. round-trip 跨進程
// 6. 窗口淘汰
// 7. 事件流（白話繁中）
// 8. exitSafeMode（重啟 hook）
// 9. safeMode 持久（跨實例）
// 10. [刀二] noteSafeModeSkip 留痕（事件流）
//
// 可注入設計：CrashGuard 支援注入 storageDir（tmp 目錄）與 clock（fake time）、
// watchdogFlagOverride（旗標檔）、crashReportDirOverride（crash report 目錄）。

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/system/crash_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmpDir;
  late DateTime fakeNow;

  /// 每個測線都用乾淨實例：走私有建構不碰單例（單例保留給正式程式）
  CrashGuard makeGuard() {
    final guard = CrashGuard.forTest();
    guard.init(tmpDir);
    guard.clock = () => fakeNow;
    guard.crashReportDirOverride = null; // 測試環境無 crash report
    return guard;
  }

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('bridge_crash_guard_test_');
    fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
    addTearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
  });

  group('CrashGuard 刀二新契約', () {
    test('快速異常重啟 3 次 → 第 3 次啟動進 Safe Mode（fallback 判定）',
        () async {
      final guard = makeGuard();

      // jetsam 連殺節奏：60 秒一次（< 90s grace，無 crash report 反證
      // → 保守計崩潰）。三段間隔都 60s。
      await guard.markLaunched();
      expect(guard.safeMode, isFalse, reason: '第 1 次啟動不該觸發');

      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse, reason: '第 2 次啟動不該觸發');

      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isTrue, reason: '60s 連續 3 次重啟該進 Safe Mode');
    });

    test('慢重啟（>90s：裝機替換/開發期重啟）不計崩潰——不誤觸發', () async {
      final guard = makeGuard();

      // 裝機場景：重啟間隔 2 分鐘（120s > 90s grace）——不是崩潰節奏
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse,
          reason: '刀二：慢重啟（裝機/開發期）不是崩潰迴圈，不得誤進 Safe Mode'
              '（11-30 誤觸發元凶）');
    });

    test('watchdog 重拉旗標 → 不計崩潰（重拉≠崩潰，v6 約定）', () async {
      final guard = makeGuard();
      final flag = File('${tmpDir.path}/${CrashGuard.watchdogFlagName}');
      guard.watchdogFlagOverride = flag;

      // 第 1 次啟動
      await guard.markLaunched();

      // watchdog 在拉起前寫旗標（新鮮：現在時間）
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await flag.writeAsString(fakeNow.toIso8601String());

      // 第 2 次啟動（watchdog 拉起）：旗標被消費，不計崩潰
      await guard.markLaunched();
      expect(await flag.exists(), isFalse, reason: '旗標讀完即刪（單次消費）');

      // 再快速重啟一次（60s）：仍只有 0 個崩潰 → 不觸發
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse,
          reason: 'watchdog 拉起不該計入崩潰——拉活是照顧不是傷害');
    });

    test('舊 watchdog 旗標（過期 >120s）不算數', () async {
      final guard = makeGuard();
      final flag = File('${tmpDir.path}/${CrashGuard.watchdogFlagName}');
      guard.watchdogFlagOverride = flag;

      await guard.markLaunched();

      // 旗標是 3 分鐘前的（過期）——不算 watchdog 拉起
      final stale = fakeNow.subtract(const Duration(minutes: 3));
      await flag.writeAsString(stale.toIso8601String());

      // 60s 後重啟：旗標過期 → fallback 判定（60s < 90s → 計崩潰）
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();

      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isTrue,
          reason: '過期旗標不算 watchdog 拉起——快速重啟仍該判定崩潰');
    });

    test('優雅退出清零——正常關閉不算崩潰', () async {
      final guard = makeGuard();

      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse);

      // 使用者正常關閉 App（lifecycle detached）→ clearHeartbeat
      await guard.clearHeartbeat();

      // 重啟後：就算快速也從零起算
      fakeNow = fakeNow.add(const Duration(seconds: 30));
      final guard2 = makeGuard();
      await guard2.markLaunched();
      expect(guard2.safeMode, isFalse, reason: '優雅退出後重啟計數應歸零');

      // 驗證檔案也被清空（只剩本次啟動一筆）
      final file = File('${tmpDir.path}/crash_guard.json');
      final raw = jsonDecode(await file.readAsString()) as List;
      expect(raw, hasLength(1), reason: '檔案裡只剩本次啟動那一筆');
    });

    test('持久化 round-trip——跨進程讀回同一份 heartbeat', () async {
      // 進程 A：兩次快速啟動（崩潰節奏）
      final guardA = makeGuard();
      await guardA.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guardA.markLaunched();

      // 進程 B：新實例讀同一份檔案 → 第三次啟動觸發
      final guardB = makeGuard();
      expect(guardB.safeMode, isFalse, reason: '尚未 markLaunched 前不該有判定');
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guardB.markLaunched();
      expect(guardB.safeMode, isTrue,
          reason: '跨進程 heartbeat 應該接得上（jetsam 殺掉的進程來不及清檔）');
    });

    test('閾值外不觸發——分散的啟動（窗口滾動淘汰舊紀錄）', () async {
      final guard = makeGuard();

      // 三次啟動，但每次間隔超過 10 分鐘——窗口內永遠只有 1 筆
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(minutes: 11));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse, reason: '間隔 11 分鐘：第一筆已被窗口淘汰');

      fakeNow = fakeNow.add(const Duration(minutes: 11));
      await guard.markLaunched();
      expect(guard.safeMode, isFalse, reason: '分散啟動不該誤判為崩潰迴圈');

      // 驗證窗口淘汰真的有發生：檔案裡只有最後一筆
      final file = File('${tmpDir.path}/crash_guard.json');
      final raw = jsonDecode(await file.readAsString()) as List;
      expect(raw, hasLength(1), reason: '窗口外的舊紀錄該被淘汰');
    });

    test('事件流：進入 Safe Mode 時廣播 safe_mode_entered（白話繁中）',
        () async {
      final guard = makeGuard();

      // 先種兩筆（崩潰節奏）
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();

      // 訂閱事件流（刀二 DiagnosticBox 的合約線）
      final events = <CrashGuardEvent>[];
      final sub = guard.eventStream.listen(events.add);
      addTearDown(sub.cancel);

      // 第三次啟動 → 觸發
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      await Future<void>.delayed(Duration.zero); // 讓 stream 事件送達

      expect(events, hasLength(1));
      expect(events.single.type, 'safe_mode_entered');
      expect(events.single.detail, contains('安全模式'));
      expect(events.single.detail, contains('資料完好無損'),
          reason: '白話安撫是誠實 UI 的一部分');
    });

    test('exitSafeMode：清 heartbeat、safeMode=false、重啟 hook 被呼叫',
        () async {
      final guard = makeGuard();
      var restartCalled = 0;
      guard.exitRestartHook = () async => restartCalled++;

      // 進 Safe Mode（崩潰節奏三連發）
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isTrue);

      // 使用者按〔重試背景服務〕
      await guard.exitSafeMode();
      expect(guard.safeMode, isFalse);
      expect(restartCalled, 1, reason: '背景索引重啟動作該被呼叫一次');

      // heartbeat 檔被清空
      final file = File('${tmpDir.path}/crash_guard.json');
      final raw = jsonDecode(await file.readAsString()) as List;
      expect(raw, isEmpty, reason: '退出 Safe Mode 時重啟計數歸零');
    });

    test('safeMode 狀態持久（跨實例）——退出前重啟仍讀到 Safe Mode', () async {
      // 進程 A：三次快速啟動進 Safe Mode
      final guardA = makeGuard();
      await guardA.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guardA.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guardA.markLaunched();
      expect(guardA.safeMode, isTrue);

      // 模擬 Safe Mode 下又被殺一次：進程 B 重啟（窗口內、崩潰節奏）
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      final guardB = makeGuard();
      await guardB.markLaunched();
      expect(guardB.safeMode, isTrue,
          reason: 'Safe Mode 該跨啟動持續（判定依據是持久化 heartbeat）');
    });

    test('[刀二] noteSafeModeSkip：跳過自啟必留事件（黑盒子合約線）',
        () async {
      final guard = makeGuard();
      final events = <CrashGuardEvent>[];
      final sub = guard.eventStream.listen(events.add);
      addTearDown(sub.cancel);

      await guard.noteSafeModeSkip(
        service: '自動檔案巡邏（背景索引）',
        reason: '測試注入',
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(events.single.type, 'safe_mode_skip');
      expect(events.single.detail, contains('自動檔案巡邏'), reason: '服務名要出現');
      expect(events.single.detail, contains('跳過'), reason: '白話說跳過');
    });

    test('[刀二] safeModeSince 時戳——狀態帶時間（過期可顯示）', () async {
      final guard = makeGuard();
      expect(guard.safeModeSince, isNull, reason: '未進 Safe Mode 前無時戳');

      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      await guard.markLaunched();
      expect(guard.safeMode, isTrue);
      expect(guard.safeModeSince, fakeNow,
          reason: '進入時間=判定時間（fake clock）');

      await guard.exitSafeMode();
      expect(guard.safeModeSince, isNull, reason: '退出後時戳清空');
    });
  });
}
