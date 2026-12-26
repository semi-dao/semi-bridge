// [confirm 倒數膠囊 2026-12-22] 回歸鎖：沉默＝拒絕（超時自動 deny）
//
// 鐵則：
// - 超時自動 deny＋對話流系統級記錄一筆（走 messageAppenderOverride 斷言）
// - 准許放行 / 拒絕路徑各自 completer 正確
// - pendingConfirm 掛號中 → waiting 態（接刀一七狀態詞表的事件源）
// - 倒數時長常數集中一处（confirmCountdownDefaultTimeout）
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/companion_state_lexicon.dart';
import 'package:bridge_app/services/confirm_countdown_service.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';

void main() {
  late ConfirmCountdownService svc;
  late DateTime fakeNow;
  late List<(String, String, Map<String, dynamic>)> appended;

  setUp(() {
    svc = ConfirmCountdownService.instance;
    svc.resetForTest();
    fakeNow = DateTime(2026, 12, 22, 12, 0, 0);
    svc.clockOverride = () => fakeNow;
    appended = [];
    ConfirmCountdownService.messageAppenderOverride =
        (convId, content, meta) => appended.add((convId, content, meta));
  });

  tearDown(() {
    svc.resetForTest();
    ConfirmCountdownService.messageAppenderOverride = null;
    ConversationActivityStore.instance.clearAllForTest();
  });

  void advance(Duration d) => fakeNow = fakeNow.add(d);

  group('confirm 倒數膠囊', () {
    test('倒數常數 30s 集中定义', () {
      expect(confirmCountdownDefaultTimeout, const Duration(seconds: 30));
    });

    test('准許放行 → completer true，無系統記錄', () async {
      final f = svc.begin(
        toolName: 'restart_app',
        args: const {},
        conversationId: 'c1',
        isDestructive: true,
      );
      expect(svc.pendingOf('c1'), isNotNull,
          reason: '掛號中——waiting 態/UI 膠囊的真相查詢');
      advance(const Duration(seconds: 5));
      svc.resolve(svc.pendingOf('c1')!.id);
      expect(await f, isTrue);
      expect(appended, isEmpty, reason: '准許不寫系統記錄（只有超時 deny 寫）');
      expect(svc.pendingOf('c1'), isNull);
    });

    test('拒絕路徑 → completer false，不寫系統記錄', () async {
      final f = svc.begin(
        toolName: 'canvas_clear_canvas',
        args: const {},
        conversationId: 'c2',
        isDestructive: true,
      );
      svc.reject(svc.pendingOf('c2')!.id);
      expect(await f, isFalse);
      expect(appended, isEmpty);
    });

    test('沉默＝拒絕：超時自動 deny＋對話流系統級記錄一筆', () async {
      final f = svc.begin(
        id: 't-timeout',
        toolName: 'run_terminal',
        args: const {'command': 'rm -rf /tmp/x'},
        conversationId: 'c3',
        isDestructive: true,
      );
      // 未到期限——還在掛號（假時鐘下手動判 deadline）
      advance(const Duration(seconds: 29));
      expect(svc.pendingOf('c3'), isNotNull);
      expect(fakeNow.isBefore(svc.pendingOf('c3')!.deadline), isTrue);
      // 過期——expire 即 _checkExpired 對外的確定性入口（定時器只負責按時呼叫它）
      advance(const Duration(seconds: 2));
      svc.expire('t-timeout');
      expect(await f, isFalse, reason: '沉默＝拒絕');
      expect(appended.length, 1, reason: '超時拒絕必須在對話流留一筆系統記錄');
      expect(appended.first.$1, 'c3');
      expect(appended.first.$2, contains('沉默＝拒絕'));
      expect(appended.first.$2, contains('未執行'));
      expect(appended.first.$3['kind'], 'confirm_timeout_denied');
      expect(svc.wasSilentlyTimedOut('run_terminal'), isTrue,
          reason: 'agent_loop 端拒絕措辭要能區分沉默超時');
      expect(svc.wasSilentlyTimedOut('restart_app'), isFalse);
    });

    test('掛號中 → 七態查詢回 waiting（刀一 waiting 的真實事件源）', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      store.start('c4', Object()); // 假裝 loop 在跑（tool_start 中）
      store.setStage('c4', 'tool_start');
      expect(
        companionStateFor('c4',
            store: store,
            confirmPendingProvider: (id) =>
                ConfirmCountdownService.instance.pendingOf(id) != null),
        CompanionState.working,
        reason: '未開確認閘＝執行中',
      );
      final f = svc.begin(
        toolName: 'generate_image',
        args: const {'prompt': 'x'},
        conversationId: 'c4',
      );
      expect(
        companionStateFor('c4',
            store: store,
            confirmPendingProvider: (id) =>
                ConfirmCountdownService.instance.pendingOf(id) != null),
        CompanionState.waiting,
        reason: '確認閘開啟中＝等待你（紫燈）',
      );
      svc.resolve(svc.pendingOf('c4')!.id);
      expect(await f, isTrue);
      expect(
        companionStateFor('c4',
            store: store,
            confirmPendingProvider: (id) =>
                ConfirmCountdownService.instance.pendingOf(id) != null),
        CompanionState.working,
        reason: '判決出爐＝回到執行中',
      );
    });

    test('超時自動 deny 判定（deadline 語意：過期瞬間起可 expire）', () async {
      final f = svc.begin(
        id: 't-deadline',
        toolName: 'canvas_execute',
        args: const {},
        conversationId: 'c5',
        timeout: const Duration(seconds: 1),
      );
      expect(svc.pendingOf('c5')!.deadline,
          fakeNow.add(const Duration(seconds: 1)));
      advance(const Duration(seconds: 2));
      expect(fakeNow.isAfter(svc.pendingOf('c5')!.deadline), isTrue,
          reason: 'ticker 過期判定的同一條件');
      svc.expire('t-deadline');
      expect(await f, isFalse);
      expect(appended.length, 1);
    });

    test('倒數條剩餘時間遞減正確', () async {
      final f = svc.begin(
        toolName: 'canvas_remove',
        args: const {},
        conversationId: 'c6',
        timeout: const Duration(seconds: 30),
      );
      final req = svc.pendingOf('c6')!;
      expect(svc.remainingOf(req), const Duration(seconds: 30));
      advance(const Duration(seconds: 12));
      expect(svc.remainingOf(req), const Duration(seconds: 18));
      advance(const Duration(seconds: 60));
      expect(svc.remainingOf(req), Duration.zero,
          reason: '不給負數');
      svc.reject(req.id);
      expect(await f, isFalse);
    });
  });
}
