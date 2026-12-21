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
