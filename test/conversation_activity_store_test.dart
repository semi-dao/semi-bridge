// [切對話思考狀態 2026-11-27 Blue 抓包] 回歸鎖：per-conversation loading
// 病例：跟 agent 講話他開始思考時，切到別的對話再切回來，完全沒有提示。
// 根因：思考狀態住在 DesktopChatPanel 欄位＋全域 _isLoading，切對話＝panel
// 重建（ValueKey）全部歸零，但 AgentLoop 在 controller 層背景照跑。
// 修法：ConversationActivityStore（services 層真相源，11-05 泡泡防斷流同款
// 思路）——運行中 controller 按對話 id 寫入，任何 UI 直讀；finish 認主銷帳。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';

void main() {
  late ConversationActivityStore store;
  // 假 controller 實例（owner 認主只要 identity，不需要真 ChatController）
  final ctrlA = Object();
  final ctrlB = Object();

  setUp(() {
    store = ConversationActivityStore.instance;
    store.clearAllForTest();
  });

  group('ConversationActivityStore 生命週期', () {
    test('start 後該對話 isRunning，其他對話不受污染', () {
      store.start('conv-1', ctrlA);
      expect(store.isRunning('conv-1'), isTrue);
      expect(store.isRunning('conv-2'), isFalse,
          reason: 'per-conversation：別的對話不該看到思考中');
      expect(store.runningIds, ['conv-1']);
    });

    test('finish 認主銷帳：只有擁有者收尾才熄燈', () {
      store.start('conv-1', ctrlA);
      store.finish('conv-1', owner: ctrlB);
      expect(store.isRunning('conv-1'), isTrue,
          reason: '非擁有者（例：切回後另一 controller 誤收尾）不得誤熄燈');
      store.finish('conv-1', owner: ctrlA);
      expect(store.isRunning('conv-1'), isFalse);
    });

    test('重複 start 換擁有者不清日誌（切回後又發新訊息場景）', () {
      store.start('conv-1', ctrlA);
      store.log('conv-1', '💭 舊 controller 的旁白');
      store.start('conv-1', ctrlB); // 新 controller 接手
      expect(store.logsOf('conv-1'), ['💭 舊 controller 的旁白'],
          reason: '日誌接續不中斷');
      store.finish('conv-1', owner: ctrlA); // 舊 loop 延遲收尾
      expect(store.isRunning('conv-1'), isTrue,
          reason: '舊 loop finish 認主失敗→燈不誤熄');
      store.finish('conv-1', owner: ctrlB);
      expect(store.isRunning('conv-1'), isFalse);
    });

    test('stage/log 先於 start 到達自動補 start（時序防呆）', () {
      store.setStage('conv-3', 'thinking', detail: '正在思考...');
      expect(store.isRunning('conv-3'), isTrue);
      expect(store.stageOf('conv-3'), 'thinking');
      expect(store.stageDetailOf('conv-3'), '正在思考...');
      store.log('conv-3', '🔧 web_search ✓');
      expect(store.logsOf('conv-3'), ['🔧 web_search ✓']);
    });

    test('日誌環形上限 200（panel _pushLoopLog 同規格）', () {
      store.start('conv-4', ctrlA);
      for (var i = 0; i < 250; i++) {
        store.log('conv-4', 'line $i');
      }
      final logs = store.logsOf('conv-4');
      expect(logs.length, 200);
      expect(logs.last, 'line 249');
      expect(logs.first, 'line 50', reason: '環形：留最新 200 條');
    });

    test('finish 冪等＋未 start 對話收尾為 no-op', () {
      store.start('conv-1', ctrlA);
      store.finish('conv-1', owner: ctrlA);
      store.finish('conv-1', owner: ctrlA); // 第二次不炸
      store.finish('never-started');
      store.finish(null);
      expect(store.runningIds, isEmpty);
    });
  });

  group('停止鍵直擊（panel 重建後打到真正在跑的 controller）', () {
    test('registerStop + requestStop 命中運行中對話', () {
      var stopped = 0;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => stopped++);
      expect(store.requestStop('conv-1'), isTrue);
      expect(stopped, 1);
      expect(store.requestStop('conv-9'), isFalse,
          reason: '沒在跑的對話回 false，呼叫端 fallback 停自己');
    });

    test('finish 自動除名 stop 登記', () {
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => {});
      store.finish('conv-1', owner: ctrlA);
      expect(store.requestStop('conv-1'), isFalse);
    });

    // ── [P2 多槽 stop hook 2026-12-27] 單槽互刪回歸鎖 ──
    // 病例（P0 根因報告 §1.3）：同 conv 相繼兩輪，前輪 finish 把後輪的
    // stop hook 一起刪掉 → abort/requestStop 對後輪永久失靈（12-26 斷線同族）。
    test('同對話重疊兩輪：前輪 finish 不得刪掉後輪的 stop hook', () {
      var firstStopped = 0;
      var secondStopped = 0;
      // 同一 controller（同 owner）兩輪——chat_controller 真實病例。
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => firstStopped++);
      store.registerStop('conv-1', () => secondStopped++);
      expect(store.registeredStopCount('conv-1'), 2,
          reason: '單槽時代這裡會是 1（後輪覆蓋前輪）');

      // 前輪收場（認主 owner=ctrlA）→ 只出隊自己那一筆。
      store.finish('conv-1', owner: ctrlA);
      expect(store.registeredStopCount('conv-1'), 1,
          reason: '前輪 finish 只移除自己的 hook，後輪的必須留下');

      // 後輪還在跑 → 停止鍵必須仍打得到。
      expect(store.requestStop('conv-1'), isTrue,
          reason: '12-26 requestStop 斷線病：後輪 stop 不得被前輪收場刪掉');
      expect(secondStopped, 1, reason: '留下的是後輪那支（FIFO）');
      expect(firstStopped, 0, reason: '前輪那支已出隊，不再被呼叫');
    });

    test('requestStop 對重疊多輪全部發射（每輪都要被停到）', () {
      var a = 0, b = 0;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => a++);
      store.registerStop('conv-1', () => b++);
      expect(store.requestStop('conv-1'), isTrue);
      expect(a, 1);
      expect(b, 1, reason: '單槽時代只有後輪會被停，前輪漏停');
    });

    test('requestStop 發射即出隊：連按不重複觸發、殘留不污染 FIFO', () {
      var hits = 0;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => hits++);
      expect(store.requestStop('conv-1'), isTrue);
      expect(store.registeredStopCount('conv-1'), 0,
          reason: '打過的鉤子不再在冊');
      expect(store.requestStop('conv-1'), isFalse,
          reason: '停止鍵連按／Esc 後再 abort 不得重複觸發同一輪');
      expect(hits, 1);
      // 殘留若沒清，下一輪 finish 的 FIFO 會出錯支——這裡驗證佇列乾淨起算。
      store.registerStop('conv-1', () => hits++);
      store.finish('conv-1', owner: ctrlA);
      expect(store.registeredStopCount('conv-1'), 0,
          reason: '新輪 finish 出隊的是自己那支（無殘留可錯配）');
    });

    test('registerStop 冪等：同一支 tear-off 重複登記不膨脹', () {
      var hits = 0;
      void hook() => hits++;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', hook);
      store.registerStop('conv-1', hook);
      expect(store.registeredStopCount('conv-1'), 1,
          reason: '同輪多次 registerStop（==相等）不得累積幽靈條目');
      store.requestStop('conv-1');
      expect(hits, 1);
    });

    test('requestStop fail-open：一支拋錯不阻斷其餘輪的中止', () {
      var good = 0;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () => throw StateError('壞鉤子'));
      store.registerStop('conv-1', () => good++);
      expect(store.requestStop('conv-1'), isTrue, reason: '有好壞混合→至少直擊一支');
      expect(good, 1, reason: '壞鉤子炸不得讓好鉤子漏發');
    });

    test('不同 owner 重疊：非擁有者 finish 不出隊擁有者的 stop', () {
      var newStop = 0;
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () {}); // 舊 controller 的鉤子（owner=ctrlA）
      store.start('conv-1', ctrlB); // 切回對話→新 controller 接手
      store.registerStop('conv-1', () => newStop++); // owner 綁到 ctrlB
      store.finish('conv-1', owner: ctrlA); // 舊 controller 延遲收尾（認主失敗）
      expect(store.isRunning('conv-1'), isTrue, reason: '燈不誤熄（既有語意）');
      expect(store.registeredStopCount('conv-1'), 2,
          reason: '認主失敗的 finish 一支都不該出隊');
      store.finish('conv-1', owner: ctrlB);
      expect(store.registeredStopCount('conv-1'), 1,
          reason: '新擁有者 finish 只出隊自己那支；舊 owner 的留待舊輪收場');
      expect(store.requestStop('conv-1'), isTrue);
    });

    test('finish 不帶 owner（純狀態收尾）出隊最早一筆', () {
      store.start('conv-1', ctrlA);
      store.registerStop('conv-1', () {});
      store.finish('conv-1');
      expect(store.registeredStopCount('conv-1'), 0,
          reason: 'owner=null 的 finish 相容舊語意：可出隊任一筆');
    });
  });

  test('notifyListeners：start/finish/階段變化都廣播（UI 即時重繪）', () {
    var notifications = 0;
    void listener() => notifications++;
    store.addListener(listener);
    store.start('conv-1', ctrlA);
    store.setStage('conv-1', 'tool_start');
    store.log('conv-1', '🔧 x ✓');
    store.finish('conv-1', owner: ctrlA);
    store.removeListener(listener);
    expect(notifications, greaterThanOrEqualTo(4));
  });
}
