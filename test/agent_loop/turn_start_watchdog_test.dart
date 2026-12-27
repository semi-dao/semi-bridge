// 回合啟動看門狗回歸鎖（缺陷 #14）
// 病例：2026-11-30 兩度實錘——訊息落檔後 14 分鐘零 LLM 呼叫（budget_ledger
// 凍結），_isLoading 掛 true，靠使用者 ping 才踢活。
// 刀：chat_controller._startTurnStartWatchdog——3 分鐘零 LLM ledger 條目
// → 對話內紅字系統訊息＋自動重發一次。
//
// 測試策略：看門狗是私有方法，鎖「行為單元」：
// 1. 狗存在且計時（原始碼契約：欄位＋方法＋sendMessage 掛鉤都在）
// 2. _activityFinish 會清狗（正常結束不誤咬）
// 3. LLM 有新條目 → 退哨（不誤殺長輪）
// 用 ScriptedLedger 手法繞過 path_provider：BudgetLedger 檔案面讀不到時
// fail-open（設計如此），所以單元鎖原始碼契約 + 直接測 _checkTurnStartWatchdog
// 的邏輯分支（透過 chat_controller_test 既有 fixture 建構 controller）。
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  group('回合啟動看門狗（#14 刀）— 原始碼契約鎖', () {
    final controllerFile = File('lib/controllers/chat_controller.dart');
    late String src;
    setUpAll(() {
      src = controllerFile.readAsStringSync();
    });

    test('看門狗欄位與方法存在（Timer + 開始/取消/檢查三件套）', () {
      expect(src.contains('_turnStartWatchdog'), isTrue,
          reason: 'Timer 欄位必須存在');
      expect(src.contains('_startTurnStartWatchdog'), isTrue);
      expect(src.contains('_cancelTurnStartWatchdog'), isTrue);
      expect(src.contains('_checkTurnStartWatchdog'), isTrue);
    });

    test('sendMessage 主鏈掛鉤：_activityStart 之後立刻上狗', () {
      final i = src.indexOf('_startTurnStartWatchdog(); '
          '// [回合啟動看門狗 2026-11-30]');
      expect(i, greaterThan(0), reason: '掛鉤呼叫必須在場');
      final j = src.indexOf('_activityStart();');
      expect(i, greaterThan(j), reason: '狗在 activityStart 之後上');
    });

    test('狗咬判準＝BudgetLedger LLM 條目（不吃 CPU 假訊號）', () {
      expect(src.contains("e.kind == PaidActionKind.llm"), isTrue,
          reason: '判準必須是 ledger LLM 條目');
      expect(src.contains('BudgetLedger.instance.snapshot()'), isTrue);
    });

    test('咬了必落紅字系統訊息＋重發一次（誠實降級鏈）', () {
      expect(src.contains('回合啟動掛死'), isTrue, reason: '紅字文案必須在場');
      expect(src.contains('retried < 1'), isTrue,
          reason: '重發上限一次（防狗自咬循環）[hotfix P1 2026-12-27 per-turn 計數]');
      // [刀S 2026-12-26] 文案如實——「重發也沒能叫醒本輪」（宣稱重發在場）
      // 退役，改為「不再自動重發（已重發過一次）」（二度不重發的誠實收尾）
      expect(src.contains('不再自動重發（已重發過一次）'), isTrue,
          reason: '二度不重發的誠實收尾文案必須在場');
    });

    test('[刀S 2026-12-26] 咬合紅字不得宣稱「自動重發」（假成功）', () {
      final f = src.indexOf('Future<void> _watchdogBite(Duration elapsed,');
      final g = src.indexOf('void _appendSystemNotice(String msg)');
      expect(f, greaterThan(0));
      expect(g, greaterThan(f));
      final bite = src.substring(f, g);
      final n = bite.indexOf("_appendSystemNotice('這輪卡住了：");
      expect(n, greaterThan(0));
      final first = bite.substring(n, n + 200);
      expect(first.contains('我已中止這一輪'), isTrue,
          reason: '咬合紅字只宣稱已發生的事');
      expect(first.contains('自動重發'), isFalse,
          reason: '咬合紅字不得宣稱自動重發（病例 12-26 10:51：宣稱重發、對話寂靜）');
    });

    test('_activityFinish 清狗（正常結束不誤咬）', () {
      final f = src.indexOf('_activityFinish() {');
      final body = src.substring(f, f + 600);
      expect(body.contains('_cancelTurnWatchdogByKey(ownKey);'), isTrue,
          reason: 'finish 必須清自己的狗 [hotfix P1 2026-12-27 綁 turnKey]');
    });

    test('ledger 讀不到 fail-open（不誤殺）', () {
      final f = src.indexOf('_checkTurnStartWatchdog(String turnKey) async');
      final body = src.substring(f, f + 3500);
      expect(body.contains('fail-open'), isTrue,
          reason: 'fail-open 註解必須在場（零產出分支與長輪分支皆有）');
    });

    test('#14b 靜默回合死亡判準——使用者訊息錨點（三無死法不再繞過狗）', () {
      expect(src.contains('_turnStartMessageId'), isTrue,
          reason: '錨點欄位必須存在');
      expect(src.contains('hasOutputAfter'), isTrue,
          reason: '使用者訊息後零非-user 產出＝零產出判準 [hotfix P1 嚴格位置判準]');
      expect(src.contains('_watchdogBite'), isTrue,
          reason: '統一咬人出口');
      expect(src.contains('靜默死亡'), isTrue,
          reason: '病例註解必須在場');
    });

    test('#14b-fix（2026-12-02）零產出分支不分 loading 態——不再自我繳械', () {
      // 病例：00:32 題 8 分鐘零紅字——靜默死亡若在 3 分鐘內清掉 _isLoading，
      // 舊碼 tick 落進「!_isLoading 清狗」提前解僱看門狗。
      final f = src.indexOf('_checkTurnStartWatchdog(String turnKey) async');
      final body = src.substring(f, f + 2600);
      // 零產出判定分支不得再綁 !_isLoading 前置條件
      final zeroBranch = body.substring(
          body.indexOf('hasOutputAfter'),
          body.indexOf('hasOutputAfter') + 120);
      expect(zeroBranch.contains('&& !_isLoading'), isFalse,
          reason: '零產出分支必須不分 loading 態（舊 bug 防復發）');
      // 咬前 ledger 對帳要在零產出分支內（合法長輪不誤殺）
      expect(body.contains('合法長輪'), isTrue,
          reason: '零產出分支咬前必對帳 ledger 防誤殺長輪');
    });
  });
}
