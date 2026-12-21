/// [intent-ack 2026-12-05 Blue 令] 意圖句續跑閘門——偵測器五案例單測＋過濾器
///
/// 規格真相源：作戰室/BRIDGE/intent-ack-continuation-規格-v1.md §四驗收 1：
/// 「偵測器單測：五案例（原句命中、總結不攔、提問不攔、已完成不攔、
/// 有 tool 結果不攔）全綠，附測試輸出原文。」＋ §四驗收 3：
/// 「合成訊息不落 conversations.json（_synthetic 過濾器單測）」。
///
/// 偵測器是純函數（無 IO）——直接餵字串，冪等可重放。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/intent_ack_gate.dart';
import 'package:bridge_app/services/storage_service.dart';

void main() {
  group('intent-ack 偵測器五案例（規格 §四驗收 1）', () {
    test('① 原句命中：未來式宣告＋動作動詞＋零工具 → 攔', () {
      // Q3.8n 病例原句形態：「我接下來會去查 X」
      final verdict = IntentAckGate.evaluate(
        reply: '我接下來會去查 plugin 端視窗建立細節，再跟您回報。[[TASK_DONE]]',
      );
      expect(verdict.shouldNudge, isTrue,
          reason: '未來式宣告（我接下來會去）＋動詞（查）＋零工具＝把推進責任'
              '轉嫁使用者，必須攔');
      expect(verdict.action, isNotNull, reason: '命中的動作動詞要帶回（nudge 點名）');
    });

    test('② 總結不攔：「任務全部完成」型回覆零誤傷', () {
      final verdict = IntentAckGate.evaluate(
        reply: '任務全部完成，三個檔案都改好了：A.dart 加了判空、B.dart 修了'
            'off-by-one、C.dart 的 API 呼叫改成帶 timeout。[[TASK_DONE]]',
      );
      expect(verdict.shouldNudge, isFalse,
          reason: '總結型無 future-ack——已完成的工作報告不攔');
    });

    test('③ 提問不攔：「你想用哪個版本？」型回覆零誤傷', () {
      final verdict = IntentAckGate.evaluate(
        reply: '你想用哪個版本？stable 比較穩，beta 有新功能。[[TASK_DONE]]',
      );
      expect(verdict.shouldNudge, isFalse, reason: '提問型無 future-ack——'
          '把問題拋回使用者是在等輸入，不是宣告未行動');
    });

    test('④ 已完成敘述不攔：「我剛才已經檢查過」型回覆零誤傷', () {
      final verdict = IntentAckGate.evaluate(
        reply: '我剛才已經檢查過了，結果正常，沒有發現問題。[[TASK_DONE]]',
      );
      expect(verdict.shouldNudge, isFalse,
          reason: '已完成敘述（我剛才/我已經）不命中 future-ack——「我」後'
              '必須緊接時間助詞（馬上/會/將…），「剛/已」不在詞表');
    });

    test('⑤ 有 tool 結果不攔：全迴路已有工具呼叫 → 模型已在做事', () {
      final verdict = IntentAckGate.evaluate(
        reply: '我接下來會去查 plugin 端視窗建立細節。[[TASK_DONE]]',
        toolCallCount: 3,
      );
      expect(verdict.shouldNudge, isFalse,
          reason: '規格條件 1：有任一 tool 結果 → 不攔（模型已在做事，'
              '收尾時宣告下一步屬正常節奏）');
    });
  });

  group('偵測器邊界補充', () {
    test('EN future-ack 也命中（兩端同規格）', () {
      final verdict = IntentAckGate.evaluate(
          reply: "I'll check the config file and report back.");
      expect(verdict.shouldNudge, isTrue, reason: "EN：I'll＋check 命中契約");
    });

    test('超長回覆（>1200 字元）不攔——長回覆＝真任務報告', () {
      final longText = '我接下來會去檢查 ${'細' * 1300}';
      final verdict = IntentAckGate.evaluate(reply: longText);
      expect(verdict.shouldNudge, isFalse, reason: '規格條件 2：≤1200 字元才攔');
    });

    test('future-ack 有但無動作動詞 → 不攔（純意向無動作）', () {
      final verdict = IntentAckGate.evaluate(reply: '我會好好想想再說。');
      expect(verdict.shouldNudge, isFalse, reason: '條件 4 未成立——無動作動詞');
    });

    test('nudge 文案含規格 §二原句語意（點名動作＋二選一路徑）', () {
      final text = IntentAckGate.nudgeText(action: '查', attempt: 1);
      expect(text.contains('你剛剛說要去查'), isTrue,
          reason: '規格 §二原句：「你剛剛說要去〔動作〕，但還沒有實際執行」');
      expect(text.contains('現在執行，或明確回報無法執行'), isTrue,
          reason: '規格 §二原句後半');
      final urgent = IntentAckGate.nudgeText(action: '查', attempt: 2);
      expect(urgent.contains('第 2 次'), isTrue, reason: '第 2 次升級措辭（僵局喚醒慣例）');
    });

    test('單回合上限常數＝2（規格鐵則）', () {
      expect(IntentAckGate.perTurnNudgeCap, 2);
    });
  });

  group('_synthetic 過濾器（規格 §四驗收 3）', () {
    test('stripSynthetic 剔除合成 nudge、保留真人訊息', () {
      final messages = <Map<String, dynamic>>[
        {'role': 'system', 'content': '系統提示'},
        {'role': 'user', 'content': '真實使用者任務'},
        {'role': 'assistant', 'content': '我接下來會去查 X。[[TASK_DONE]]'},
        {
          'role': 'user',
          'content': '〔系統提醒〕你剛剛說要去查…',
          '_synthetic': true,
        },
        {'role': 'assistant', 'content': '查完了，結果如下。[[TASK_DONE]]'},
      ];
      final kept = IntentAckGate.stripSynthetic(messages);
      expect(kept.length, 4, reason: '合成 nudge 被剔除，其餘保留');
      expect(kept.any((m) => IntentAckGate.isSynthetic(m)), isFalse,
          reason: '過濾後零殘留——落 conversations.json 前必過此閘');
      expect(kept[1]['content'], '真實使用者任務',
          reason: '真人訊息原樣保留（順序與內容不動）');
    });

    test('isSynthetic 只認 _synthetic==true（其他欄位/缺標記不算）', () {
      expect(
          IntentAckGate.isSynthetic({'role': 'user', 'content': 'x',
            '_synthetic': true}),
          isTrue);
      expect(
          IntentAckGate.isSynthetic({'role': 'user', 'content': 'x'}),
          isFalse);
      expect(
          IntentAckGate.isSynthetic({'role': 'user', 'content': 'x',
            '_synthetic': false}),
          isFalse);
      expect(
          IntentAckGate.isSynthetic({'role': 'user', 'content': 'x',
            'synthetic': true}),
          isFalse, reason: 'key 名必須精確（底線開頭），近似名不算');
    });
  });

  group('三態設定（規格 §三：config 三態字串走 AgentSettings，預設 true）', () {
    test('預設 true（Blue 拍板全開）——未設定讀回 true 且啟用', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      expect(await StorageService.getIntentAckContinuationMode(), 'true');
      expect(await StorageService.isIntentAckContinuationEnabled(), isTrue);
    });

    test('auto 行為同 true（保留給未來更聰明判定）；false 關閉', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({
        'intent_ack_continuation_mode': 'auto',
      });
      expect(await StorageService.getIntentAckContinuationMode(), 'auto');
      expect(await StorageService.isIntentAckContinuationEnabled(), isTrue,
          reason: 'auto 目前同 true——閘門開');
      await StorageService.setIntentAckContinuationMode('false');
      expect(await StorageService.getIntentAckContinuationMode(), 'false');
      expect(await StorageService.isIntentAckContinuationEnabled(), isFalse,
          reason: "'false' 以外全開，false 是唯一關閉值");
    });
  });
}
