// [Esc 安全機制 2026-12-22 Blue 拍板] 狀態機＋服務接線測試
//
// 一：escape_killswitch.dart 純邏輯矩陣（零 Flutter 語意，僅 flutter_test）。
// 二：EscapeSafetyService 接線——假 ConversationActivityStore 餵入
//     （storeOverride 測試接縫，比照 voice_typing_hotkey override 先例），
//     驗證 pause/resume 打 AgentLoop 全域閘門、killAll 走 requestStop。
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';
import 'package:bridge_app/services/safety/escape_killswitch.dart';
import 'package:bridge_app/services/safety/escape_safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final t0 = DateTime(2026, 12, 22, 12, 0, 0);
  Duration s(double sec) => Duration(microseconds: (sec * 1e6).round());

  EscapeKillSwitch sw() => EscapeKillSwitch();

  group('EscapeKillSwitch 三態語意（純邏輯）', () {
    test('閒置時 Esc 完全放行（鐵則：不讓 Esc 在閒置時壞掉）', () {
      final k = sw();
      expect(
          k.onEscape(
              eventTime: t0, isAgentRunning: false, isPaused: false),
          EscapeDecision.pass);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.1)),
              isAgentRunning: false,
              isPaused: false),
          EscapeDecision.pass,
          reason: '閒置連按也不該改寫 Esc（關彈窗等既有行為）');
    });

    test('執行中單下＝暫停', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: false),
          EscapeDecision.pause);
    });

    test('暫停中單下＝繼續', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: false),
          EscapeDecision.pause);
      expect(
          k.onEscape(eventTime: t0.add(s(3)), isAgentRunning: true, isPaused: true),
          EscapeDecision.resume);
    });

    test('<1s 雙下＝全停（執行中）', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: false),
          EscapeDecision.pause);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.5)), isAgentRunning: true, isPaused: false),
          EscapeDecision.killAll,
          reason: '間隔 0.5s < 1.0s 視窗＝連按＝全停');
    });

    test('<1s 雙下＝全停（暫停中按第一下也照樣配對成全停）', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: true),
          EscapeDecision.resume);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.9)), isAgentRunning: true, isPaused: true),
          EscapeDecision.killAll);
    });

    test('>1s 兩下＝暫停→繼續而不是全停', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: false),
          EscapeDecision.pause);
      expect(
          k.onEscape(
              eventTime: t0.add(s(1.5)), isAgentRunning: true, isPaused: true),
          EscapeDecision.resume,
          reason: '間隔超過 1.0s 視窗＝兩個獨立單擊（toggle 語意）');
    });

    test('全停後同對話的 Esc 放行（熄燈延遲視窗內不誤觸發）', () {
      final k = sw();
      expect(
          k.onEscape(
              eventTime: t0,
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-1'),
          EscapeDecision.pause);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.3)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-1'),
          EscapeDecision.killAll);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.4)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-1'),
          EscapeDecision.pass);
      // 熄燈完成（running=false）→ 放行（閒置鐵則）
      expect(
          k.onEscape(
              eventTime: t0.add(s(2)),
              isAgentRunning: false,
              isPaused: false,
              conversationId: 'conv-1'),
          EscapeDecision.pass);
      // 同對話重新開始運行 → 機制重新武裝：單下又回到暫停語意
      expect(
          k.onEscape(
              eventTime: t0.add(s(5)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-1'),
          EscapeDecision.pause);
      // 守衛：若跳過熄燈拍直接再按（<1s），依連按規則＝全停（非暫停）
      final k2 = EscapeKillSwitch();
      k2.onEscape(
          eventTime: t0,
          isAgentRunning: true,
          isPaused: false,
          conversationId: 'conv-2'); // pause
      expect(
          k2.onEscape(
              eventTime: t0.add(s(0.3)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-2'),
          EscapeDecision.killAll);
      // 不經熄燈拍、同對話 1s 內再按＝同一次連按的延續→維持全停放行
      expect(
          k2.onEscape(
              eventTime: t0.add(s(0.8)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-2'),
          EscapeDecision.pass);
    });

    test('全停後 idle 的 Esc 一律放行（不帶 conversationId 的退化路徑）', () {
      final k = sw();
      expect(
          k.onEscape(eventTime: t0, isAgentRunning: true, isPaused: false),
          EscapeDecision.pause);
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.2)), isAgentRunning: true, isPaused: false),
          EscapeDecision.killAll);
      // 全停收尾（running→false）＋之後任何 idle Esc＝放行
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.5)),
              isAgentRunning: false,
              isPaused: false),
          EscapeDecision.pass);
      expect(
          k.onEscape(
              eventTime: t0.add(s(9)),
              isAgentRunning: false,
              isPaused: false),
          EscapeDecision.pass);
    });

    test('reset 清空連按記憶與全停鎖定', () {
      final k = sw();
      k.onEscape(
          eventTime: t0,
          isAgentRunning: true,
          isPaused: false,
          conversationId: 'conv-9');
      k.onEscape(
          eventTime: t0.add(s(0.2)),
          isAgentRunning: true,
          isPaused: false,
          conversationId: 'conv-9'); // killAll
      k.reset();
      expect(
          k.onEscape(
              eventTime: t0.add(s(0.3)),
              isAgentRunning: true,
              isPaused: false,
              conversationId: 'conv-9'),
          EscapeDecision.pause,
          reason: 'reset 後視為全新對話：既非連按也非全停鎖定');
    });
  });

  group('EscapeSafetyService 接線（假 store）', () {
    late ConversationActivityStore store;
    late EscapeSafetyService svc;
    late List<String> notices;
    var stopHits = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = ConversationActivityStore.instance;
      store.clearAllForTest();
      svc = EscapeSafetyService.instance;
      svc.resetForTest();
      svc.storeOverride = store;
      notices = <String>[];
      EscapeSafetyService.noticeLog = notices;
      stopHits = 0;
      await EscapeSafetyService.instance.restore();
    });

    tearDown(() {
      EscapeSafetyService.noticeLog = null;
      svc.storeOverride = null;
      svc.resetForTest();
    });

    void running(String id) {
      store.start(id, Object());
      store.registerStop(id, () => stopHits++);
    }

    test('閒置 Esc 放行（回傳 false，不改寫既有行為）', () {
      expect(svc.onEscapePressed(), isFalse);
      expect(notices, isEmpty);
    });

    test('執行中 Esc×1 → 全域閘門暫停＋stage 寫 paused＋回饋', () {
      running('conv-1');
      expect(svc.onEscapePressed(), isTrue);
      expect(AgentLoop.pauseGatePaused, isTrue);
      expect(store.stageOf('conv-1'), 'paused');
      expect(notices.single, contains('已暫停'));
      // 暫停中再 Esc×1 → 繼續
      // （超過 1s 連按視窗需推時間——這裡用第二拍直接按：
      //  服務端時間取 DateTime.now()，短 interval 會被配對成 killAll，
      //  故先等 1.0s+ 再按，測的是真實 toggle 語意）
    });

    test('暫停中 Esc×1 → 繼續（間隔 >1s）', () async {
      running('conv-1');
      svc.onEscapePressed(); // pause
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(svc.onEscapePressed(), isTrue);
      expect(AgentLoop.pauseGatePaused, isFalse);
      expect(notices.last, contains('已繼續'));
    });

    test('連按兩下（<1s）→ 對所有運行中對話呼叫 stop＋解閘＋回饋', () async {
      running('conv-1');
      running('conv-2');
      svc.onEscapePressed(); // pause
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(svc.onEscapePressed(), isTrue); // killAll
      expect(stopHits, 2, reason: '兩個運行中對話都被 requestStop 直擊');
      expect(AgentLoop.pauseGatePaused, isFalse,
          reason: '全停前先解閘，被暫停的 loop 才聽得到 stop');
      expect(notices.last, contains('已全停'));
    });

    test('服務層全停後的熄燈延遲視窗：Esc 放行', () async {
      running('conv-1');
      svc.onEscapePressed(); // pause
      await Future<void>.delayed(const Duration(milliseconds: 200));
      svc.onEscapePressed(); // killAll（stop 鉤子不真的 finish，模擬熄燈延遲）
      // store 仍顯示 running（假 stop 不銷帳）→ 同對話後續 Esc 放行
      expect(svc.onEscapePressed(), isFalse);
    });

    test('關閉開關後 Esc 完全放行', () async {
      running('conv-1');
      await svc.setEnabled(false);
      expect(svc.onEscapePressed(), isFalse);
      expect(AgentLoop.pauseGatePaused, isFalse);
    });
  });
}
