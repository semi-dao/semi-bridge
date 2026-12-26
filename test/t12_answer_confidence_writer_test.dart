// [T12-① D2 2026-10-17] answer_confidence 唯一寫者驗收——
// Fable V3 斷鏈①「answerConfidence 零寫者」的閉環測試：
//   ① 評分表各階：直通道 0.85 / 全工具成功 0.95 / 部分失敗 0.60 /
//      hitTurnLimit 0.40 / 誠實自白降 0.1 / 取消與空回覆 null
//   ② setAnswerConfidence 補寫後 onlineCalibration 有訊號（斷鏈①復活證明）
//   ③ 補寫不破 hash 鏈（verifyChain 通過）
//   ④ 冪等：同輪重複補寫覆蓋、不重複
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:bridge_app/services/brain_container/event_ledger.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/answer_confidence_scorer.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';

void main() {
  // ── 評分器（純函數，無 fixture）──────────────────────────────
  group('AnswerConfidenceScorer.score 評分表', () {
    test('直通道（chat bypass）→ 0.85', () {
      final r = AgentLoopResult(
        reply: '早安～今天想先做什麼？',
        turns: const [],
        hitTurnLimit: false,
        cancelled: false,
        usedChatBypass: true,
        elapsed: const Duration(milliseconds: 800),
      );
      expect(AnswerConfidenceScorer.score(r), 0.85);
    });

    test('全裝多輪工具全成功 → 0.95', () {
      final turns = [
        AgentLoopTurn(
          turnIndex: 0,
          toolCall: const AgentToolCall(name: 'memory_search', args: {}),
          toolResult: AgentToolResult(success: true, content: 'ok'),
          llmRawOutput: 'raw',
        ),
        AgentLoopTurn(
          turnIndex: 1,
          toolCall: const AgentToolCall(name: 'read_source_file', args: {}),
          toolResult: AgentToolResult(success: true, content: 'ok'),
          llmRawOutput: 'raw',
        ),
        const AgentLoopTurn(
          turnIndex: 2,
          llmRawOutput: 'final',
          finalReply: 'final',
        ),
      ];
      final r = AgentLoopResult(
        reply: '查完了，答案是…',
        turns: turns,
        hitTurnLimit: false,
        cancelled: false,
        elapsed: const Duration(seconds: 5),
      );
      expect(AnswerConfidenceScorer.score(r), 0.95);
    });

    test('工具部分失敗 → 0.60', () {
      final turns = [
        AgentLoopTurn(
          turnIndex: 0,
          toolCall: const AgentToolCall(name: 'a', args: {}),
          toolResult: AgentToolResult(success: true, content: 'ok'),
          llmRawOutput: 'raw',
        ),
        AgentLoopTurn(
          turnIndex: 1,
          toolCall: const AgentToolCall(name: 'b', args: {}),
          toolResult: AgentToolResult(success: false, content: 'err'),
          llmRawOutput: 'raw',
        ),
        const AgentLoopTurn(
          turnIndex: 2,
          llmRawOutput: 'final',
          finalReply: 'final',
        ),
      ];
      final r = AgentLoopResult(
        reply: '部分查到了…',
        turns: turns,
        hitTurnLimit: false,
        cancelled: false,
        elapsed: const Duration(seconds: 5),
      );
      expect(AnswerConfidenceScorer.score(r), 0.60);
    });

    test('hitTurnLimit 截斷 → 0.40（證據被截斷，非完成態）', () {
      final turns = [
        AgentLoopTurn(
          turnIndex: 0,
          toolCall: const AgentToolCall(name: 'a', args: {}),
          toolResult: AgentToolResult(success: true, content: 'ok'),
          llmRawOutput: 'raw',
        ),
      ];
      final r = AgentLoopResult(
        reply: '（達上限強制收尾）',
        turns: turns,
        hitTurnLimit: true,
        cancelled: false,
        elapsed: const Duration(seconds: 30),
      );
      expect(AnswerConfidenceScorer.score(r), 0.40);
    });

    test('誠實自白（我不確定）→ 降一階 0.1', () {
      final r = AgentLoopResult(
        reply: '這個我不確定，沒看到相關紀錄。',
        turns: const [],
        hitTurnLimit: false,
        cancelled: false,
        usedChatBypass: true,
        elapsed: const Duration(milliseconds: 500),
      );
      expect(AnswerConfidenceScorer.score(r), 0.75);
    });

    test('取消輪 → null（無訊號≠零分）', () {
      final r = AgentLoopResult(
        reply: '（已取消）',
        turns: const [],
        hitTurnLimit: false,
        cancelled: true,
        elapsed: const Duration(seconds: 2),
      );
      expect(AnswerConfidenceScorer.score(r), isNull);
    });

    test('空回覆 → null', () {
      final r = AgentLoopResult(
        reply: '',
        turns: const [],
        hitTurnLimit: false,
        cancelled: false,
        elapsed: const Duration(seconds: 1),
      );
      expect(AnswerConfidenceScorer.score(r), isNull);
    });

    test('全裝零工具直接回答 → 0.85（同直通道語意）', () {
      final turns = const [
        AgentLoopTurn(turnIndex: 0, llmRawOutput: 'final', finalReply: 'final'),
      ];
      final r = AgentLoopResult(
        reply: '直接回答你',
        turns: turns,
        hitTurnLimit: false,
        cancelled: false,
        elapsed: const Duration(seconds: 1),
      );
      expect(AnswerConfidenceScorer.score(r), 0.85);
    });
  });

  // ── 補寫鏈路（in-memory DB fixture，t2 同款）────────────────
  group('setAnswerConfidence 補寫 → 校準訊號復活', () {
    late Database db;
    late EventLedger ledger;

    setUp(() {
      db = sqlite3.openInMemory();
      ledger = EventLedger.forTest(db);
    });

    tearDown(() => db.dispose());

    test('補寫後 onlineCalibration 看得到本輪（斷鏈①復活證明）', () {
      // 輪開頭落盤（answer_confidence NULL——生產路徑現況）
      ledger.appendTurn(
        turnId: 't1',
        input: 'q1',
        decision: 'd',
        confidence: 0.9,
        executor: 'agent_loop',
      );
      // 收尾補寫（本修復的新路徑）
      ledger.setAnswerConfidence('t1', 0.85);
      // 使用者接受
      ledger.appendReaction('t1', 'accepted');

      final calib = ledger.onlineCalibration();
      expect(calib, isNotEmpty, reason: '補寫前永遠是空的——這就是斷鏈①');
      final b = calib.firstWhere((c) => c.bucket == 0.8);
      expect(b.n, 1);
      expect(b.acc, 1.0);
    });

    test('補寫不破 hash 鏈', () {
      ledger.appendTurn(turnId: 't1', input: 'q1', executor: 'e');
      ledger.appendTurn(turnId: 't2', input: 'q2', executor: 'e');
      ledger.setAnswerConfidence('t1', 0.85);
      final (ok, n) = ledger.verifyChain();
      expect(ok, isTrue, reason: 'UPDATE 不觸 hash 欄——鏈必須完好');
      expect(n, greaterThanOrEqualTo(2));
    });

    test('冪等：同輪重複補寫覆蓋、不重複列', () {
      ledger.appendTurn(turnId: 't1', input: 'q1', executor: 'e');
      ledger.setAnswerConfidence('t1', 0.95);
      ledger.setAnswerConfidence('t1', 0.85); // 輕裝→全裝重跑：最終結果勝出
      final rows = db.select(
          "SELECT answer_confidence FROM event_ledger WHERE turn_id='t1' AND kind='turn'");
      expect(rows.length, 1, reason: '不得多列');
      expect(rows.first['answer_confidence'], 0.85);
    });

    test('補寫只動本輪：別輪的 NULL 不被污染', () {
      ledger.appendTurn(turnId: 't1', input: 'q1', executor: 'e');
      ledger.appendTurn(turnId: 't2', input: 'q2', executor: 'e');
      ledger.setAnswerConfidence('t1', 0.85);
      final other = db.select(
          "SELECT answer_confidence FROM event_ledger WHERE turn_id='t2' AND kind='turn'");
      expect(other.first['answer_confidence'], isNull,
          reason: 'WHERE turn_id 限定——絕不越界寫');
    });
  });
}
