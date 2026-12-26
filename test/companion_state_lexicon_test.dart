// [夥伴七狀態詞表 2026-12-22] 回歸鎖：七態詞表對映 + listening 心跳 + 防呆
//
// 病例動機：借鑑 Freefall BuddyState 語彙，把夥伴運行狀態收斂為七態
// （idle/listening/thinking/working/paused/waiting/error），全部綁真實進程：
// - stage 對映走既有 ConversationActivityStore 真相源軌（不另開真相源）
// - listening 綁語音全雙工心跳（TTL 失效，不留幽靈燈）
// - waiting 綁確認閘（confirmPendingProvider 注入，刀二真實事件源）
// - 沒有事件源的狀態保留詞條不硬造（誠實鐵則）——本測鎖住對映表。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/companion_state_lexicon.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';

void main() {
  late ConversationActivityStore store;

  setUp(() {
    store = ConversationActivityStore.instance;
    store.clearAllForTest();
  });

  group('stage → 七態對映', () {
    test('既有 stage 語彙各自對映正確', () {
      expect(stageToCompanionState('thinking'), CompanionState.thinking);
      expect(stageToCompanionState('tool_start'), CompanionState.working);
      expect(stageToCompanionState('tool_done'), CompanionState.working);
      expect(stageToCompanionState('retry'), CompanionState.working);
      expect(stageToCompanionState('intent_ack'), CompanionState.working);
      expect(stageToCompanionState('paused'), CompanionState.paused);
      expect(stageToCompanionState('waiting'), CompanionState.waiting);
      expect(stageToCompanionState('timeout'), CompanionState.error);
      expect(stageToCompanionState('error'), CompanionState.error);
    });

    test('非法/未知 stage 值回 null（防呆：不硬套七態，UI 走既有 fallback）', () {
      expect(stageToCompanionState('definitely_not_a_stage'), isNull);
      expect(stageToCompanionState(''), isNull);
      expect(stageToCompanionState(null), isNull);
    });
  });

  group('companionStateFor 七態查詢', () {
    test('無活動 → idle', () {
      expect(
        companionStateFor('conv-x', store: store),
        CompanionState.idle,
      );
    });

    test('運行中各 stage → 對應態（truth：store setStage 直通）', () {
      store.start('c1', Object());
      for (final pair in {
        'thinking': CompanionState.thinking,
        'paused': CompanionState.paused,
        'tool_start': CompanionState.working,
        'error': CompanionState.error,
      }.entries) {
        store.setStage('c1', pair.key);
        expect(
          companionStateFor('c1', store: store),
          pair.value,
          reason: 'stage=${pair.key} 應顯示七態詞表的 ${pair.value}',
        );
      }
    });

    test('未知 stage 的運行中對話 fallback working（燈不滅，語意保守）', () {
      store.setStage('c2', 'mystery_stage');
      expect(
        companionStateFor('c2', store: store),
        CompanionState.working,
      );
    });

    test('確認閘掛號中 → waiting（provider 注入，刀二事件源接縫）', () {
      final ctrl = Object();
      store.start('c3', ctrl);
      store.setStage('c3', 'tool_start'); // 若無確認應為 working
      expect(
        companionStateFor('c3',
            store: store, confirmPendingProvider: (id) => id == 'c3'),
        CompanionState.waiting,
        reason: '確認倒數進行中覆蓋 stage——「等待你」優先於「執行中」',
      );
      expect(
        companionStateFor('c3',
            store: store, confirmPendingProvider: (id) => false),
        CompanionState.working,
      );
    });

    test('listening 綁語音心跳——心跳中＝聆聽中，過期＝idle', () {
      store.voiceListeningBeat('c4');
      expect(
        companionStateFor('c4', store: store),
        CompanionState.listening,
      );
      // TTL 過期（餵 10 秒前的假時間戳，免真等）
      store.seedListeningBeatForTest(
          'c4', DateTime.now().subtract(const Duration(seconds: 10)));
      expect(
        companionStateFor('c4', store: store),
        CompanionState.idle,
        reason: '心跳失聯＝不宣稱聆聽（誠實鐵則，不留幽靈燈）',
      );
    });

    test('loop 在跑時心跳不搶態（thinking/working 優先於 listening）', () {
      store.start('c5', Object());
      store.setStage('c5', 'thinking');
      store.voiceListeningBeat('c5');
      expect(
        companionStateFor('c5', store: store),
        CompanionState.thinking,
        reason: '打字＋語音混合場景：loop 語意優先',
      );
    });

    test('voiceListeningEnd 明確斷鏈 + finish 銷帳清心跳', () {
      store.voiceListeningBeat('c6');
      store.voiceListeningEnd('c6');
      expect(store.isVoiceListening('c6'), isFalse);

      store.start('c7', Object());
      store.voiceListeningBeat('c7');
      store.finish('c7');
      expect(store.isVoiceListening('c7'), isFalse,
          reason: '對話收尾後心跳一併銷帳');
    });
  });
}
