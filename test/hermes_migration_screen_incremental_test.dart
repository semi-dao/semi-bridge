// hermes_migration_screen_incremental_test.dart
// [R-1 補刀 2026-11-27] 第一環「增量更新」接上 UI 的回歸鎖——
// runAll() 曾是孤兒碼（全 lib 零 UI 引用，指南第 2 步教 Blue 點一個不存在的按鈕）。
// 本檔鎖住：按鈕在場、點擊觸發 runAll（注入 mock）、loading 防連點、頁內報告渲染。
// ⚠️ 只測 UI 接線——runAll 本體的落庫語意由 memory_converge_knife3_test.dart 守。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/screens/desktop/settings/hermes_migration_screen.dart';
import 'package:bridge_app/services/hermes_incremental_update_service.dart';
import 'package:bridge_app/theme/tier_style.dart';

/// 注入用假服務——runAll 可控制完成時機（驗 loading 態）
class _FakeIncremental extends HermesIncrementalUpdateService {
  _FakeIncremental(this.onRun);
  final Future<IncrementalUpdateReport> Function() onRun;
  int calls = 0;

  @override
  Future<IncrementalUpdateReport> runAll() {
    calls++;
    return onRun();
  }
}

Future<void> pumpScreen(WidgetTester tester,
    HermesIncrementalUpdateService svc) async {
  final tierTheme = await loadDefaultTierTheme();
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(extensions: [tierTheme]),
    home: HermesMigrationScreen(incrementalUpdateService: svc),
  ));
}

void main() {
  group('R-1：大搬家精靈第一環增量更新按鈕', () {
    testWidgets('按鈕在場，文案「執行增量更新」（對齊指南第 2 步）', (tester) async {
      await pumpScreen(tester, _FakeIncremental(() async => IncrementalUpdateReport()));
      expect(find.text('執行增量更新'), findsOneWidget);
      // 同頁風格：第二環向導同時在場（增量區塊插在兩者之間）
      expect(find.textContaining('任務遷移（第二環'), findsOneWidget);
    });

    testWidgets('點擊 → 觸發注入服務的 runAll → 頁內渲染報告（非 SnackBar）',
        (tester) async {
      final fake = _FakeIncremental(() async => IncrementalUpdateReport(
            soulUpdated: true,
            soulNote: 'SOUL 全文已覆寫 soulMd（1234 字元）',
            memoriesWritten: 126,
            memoriesSkippedDuplicate: 3,
            profileMemoriesWritten: 36,
            schedulesScanned: 66,
            schedulesMigrate: 25,
            schedulesReincarnate: 18,
            schedulesSkip: 23,
            newIdsVsV1: 2,
          ));
      await pumpScreen(tester, fake);

      await tester.ensureVisible(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pumpAndSettle();

      expect(fake.calls, 1, reason: '一擊一跑——runAll 必須真的被接上');
      // 報告四項筆數全部渲染在頁內
      expect(find.text('增量更新完成'), findsOneWidget);
      expect(find.textContaining('SOUL 覆寫'), findsOneWidget);
      expect(find.textContaining('126 條（重複攔截 3 條）'), findsOneWidget);
      expect(find.textContaining('profile 記憶入庫'), findsOneWidget);
      expect(find.textContaining('66 條：直遷 25／轉世 18／不遷 23'), findsOneWidget);
      // 完成後按鈕變「再跑一次」（冪等重跑入口還在）
      expect(find.text('再跑一次增量更新'), findsOneWidget);
    });

    testWidgets('執行中：按鈕消失（防連點雙跑）＋ loading 指示在場', (tester) async {
      final gate = Completer<IncrementalUpdateReport>();
      final fake = _FakeIncremental(() => gate.future);
      await pumpScreen(tester, fake);

      await tester.ensureVisible(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pump(); // 進入 running 態

      expect(find.byKey(const Key('incrementalUpdateButton')), findsNothing,
          reason: '執行中不得有可點的執行按鈕——防連點雙跑');
      expect(find.textContaining('執行中：'), findsOneWidget);

      gate.complete(IncrementalUpdateReport(
          memoriesWritten: 1, soulSkipped: true, soulSkipReason: '跳過：soulMd 已是最新內容'));
      await tester.pumpAndSettle();

      expect(fake.calls, 1);
      expect(find.textContaining('跳過：soulMd 已是最新內容'), findsOneWidget);
    });

    testWidgets('寧紅字：failures 逐條渲染，不靜默', (tester) async {
      final fake = _FakeIncremental(() async =>
          IncrementalUpdateReport(failures: ['W2 排程: 模擬爆炸']));
      await pumpScreen(tester, fake);

      await tester.ensureVisible(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('incrementalUpdateButton')));
      await tester.pumpAndSettle();

      expect(find.textContaining('W2 排程: 模擬爆炸'), findsOneWidget);
    });
  });
}
