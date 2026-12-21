// stuck_sentinel_test.dart
// [卡住偵測 shadow 2026-12-10 任務卡] StuckSentinel 合成序列斷言——
// 純函數零 IO，直接餵 List<AgentLoopTurn>。
//
// 覆蓋任務卡測試節六條：
// 1. 正常多元工具序列 → clear
// 2. 同工具同參連 3 次 → S1 ≥ 0.8
// 3. ABAB×3 → S2 ≥ 0.7
// 4. 空轉＋文字重複 → S3
// 5. 髒資料（空清單、單輪、toolCall null 全開）不炸
// 6. 參數雜湊對「同 tool 不同 args」正確區分

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/decision/stuck_sentinel.dart';

AgentLoopTurn toolTurn(int i, String name, [Map<String, dynamic>? args]) =>
    AgentLoopTurn(
      turnIndex: i,
      toolCall: AgentToolCall(name: name, args: args ?? const {}),
      llmRawOutput: '<<tool>> $name',
    );

AgentLoopTurn emptyTurn(int i, String text) => AgentLoopTurn(
      turnIndex: i,
      llmRawOutput: text,
    );

void main() {
  group('StuckSentinel.observe 合成序列', () {
    test('正常多元工具序列 → clear', () {
      final turns = [
        toolTurn(0, 'memory_search', {'q': 'a'}),
        toolTurn(1, 'read_source_file', {'path': 'x.dart'}),
        toolTurn(2, 'compass_read', {'topic': '羅盤'}),
        toolTurn(3, 'ui_get_state', {}),
        toolTurn(4, 'slot_invoke', {'slot_name': '畫圖表'}),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.score, 0.0);
      expect(v.signal, 'clear');
    });

    test('同工具同參連 3 次 → S1 ≥ 0.8', () {
      final turns = [
        toolTurn(0, 'memory_search', {'q': '依賴關係'}),
        toolTurn(1, 'memory_search', {'q': '依賴關係'}),
        toolTurn(2, 'memory_search', {'q': '依賴關係'}),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.signal, 's1_same_call');
      expect(v.score, greaterThanOrEqualTo(0.8));
    });

    test('ABAB×3 → S2 ≥ 0.7', () {
      final turns = [
        toolTurn(0, 'compass_read', {'topic': '記憶'}),
        toolTurn(1, 'memory_search', {'q': '羅盤'}),
        toolTurn(2, 'compass_read', {'topic': '記憶'}),
        toolTurn(3, 'memory_search', {'q': '羅盤'}),
        toolTurn(4, 'compass_read', {'topic': '記憶'}),
        toolTurn(5, 'memory_search', {'q': '羅盤'}),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.signal, 's2_alternating');
      expect(v.score, greaterThanOrEqualTo(0.7));
    });

    test('ABCABCABC（週期 3 ×3）→ 窗滑動後仍 S2 ≥ 0.7', () {
      // 8 輪滑動窗內 ABC 完整 3 週期（9 輪）放不下——第 9 輪時窗為
      // [b,c,a,b,c,a,b,c]，尾部 6 步 = BC 兩字週期 ×3 → 仍命中 S2。
      final turns = [
        toolTurn(0, 'a'),
        toolTurn(1, 'b'),
        toolTurn(2, 'c'),
        toolTurn(3, 'a'),
        toolTurn(4, 'b'),
        toolTurn(5, 'c'),
        toolTurn(6, 'a'),
        toolTurn(7, 'b'),
        toolTurn(8, 'c'),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.signal, 's2_alternating');
      expect(v.score, greaterThanOrEqualTo(0.7));
    });

    test('空轉＋文字重複 → S3', () {
      final text = '我正在思考如何處理這個問題，讓我再想想看接下來的步驟。';
      final turns = [
        toolTurn(0, 'memory_search', {'q': 'a'}),
        emptyTurn(1, text),
        emptyTurn(2, text),
        emptyTurn(3, text),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.signal, 's3_spinning');
      expect(v.score, greaterThanOrEqualTo(0.6));
    });

    test('髒資料：空清單不炸', () {
      final v = StuckSentinel.observe([]);
      expect(v.signal, 'clear');
      expect(v.score, 0.0);
    });

    test('髒資料：單輪不炸', () {
      final v = StuckSentinel.observe([toolTurn(0, 'a')]);
      expect(v.signal, 'clear');
    });

    test('髒資料：toolCall null 全開不炸', () {
      final v = StuckSentinel.observe([
        emptyTurn(0, 'a'),
        emptyTurn(1, 'b'),
        emptyTurn(2, 'c'),
      ]);
      expect(v.signal, 'clear');
    });

    test('參數雜湊：同 tool 不同 args 不誤判 S1', () {
      final turns = [
        toolTurn(0, 'memory_search', {'q': '甲'}),
        toolTurn(1, 'memory_search', {'q': '乙'}),
        toolTurn(2, 'memory_search', {'q': '丙'}),
      ];
      final v = StuckSentinel.observe(turns);
      // 同工具不同參數＝探索不是卡住（10-24 Blue 令精神：死循環的定義
      // 是同動作反覆，不是同工具連用）。
      expect(v.signal, 'clear');
    });

    test('參數雜湊：normalizeArgs 對同 tool 不同 args 區分', () {
      final a = StuckSentinel.normalizeArgs({'q': '甲', 'n': '2'});
      final b = StuckSentinel.normalizeArgs({'q': '乙', 'n': '2'});
      final c = StuckSentinel.normalizeArgs({'n': '2', 'q': '甲'});
      expect(a, isNot(b)); // 不同 args → 不同指紋
      expect(a, c); // key 順序無關 → 同指紋
    });

    test('S1 分數隨重複次數遞增（4 次 > 3 次）', () {
      final v3 = StuckSentinel.observe([
        toolTurn(0, 'x', {'a': '1'}),
        toolTurn(1, 'x', {'a': '1'}),
        toolTurn(2, 'x', {'a': '1'}),
      ]);
      final v4 = StuckSentinel.observe([
        toolTurn(0, 'x', {'a': '1'}),
        toolTurn(1, 'x', {'a': '1'}),
        toolTurn(2, 'x', {'a': '1'}),
        toolTurn(3, 'x', {'a': '1'}),
      ]);
      expect(v4.score, greaterThan(v3.score));
    });

    test('滑動窗：8 輪前的卡住已滑出窗外 → 不再報', () {
      // 前 8 輪 AAABBB 多元，尾 3 輪正常 → 窗內無訊號。
      final turns = [
        toolTurn(0, 'a', {'i': '1'}),
        toolTurn(1, 'a', {'i': '2'}),
        toolTurn(2, 'a', {'i': '3'}),
        toolTurn(3, 'b'),
        toolTurn(4, 'c'),
        toolTurn(5, 'd'),
        toolTurn(6, 'e'),
        toolTurn(7, 'f'),
        toolTurn(8, 'g'),
        toolTurn(9, 'h'),
      ];
      final v = StuckSentinel.observe(turns);
      expect(v.signal, 'clear');
    });
  });
}

// [小葵 12-10 補] 防測試污染真實帳本回歸鎖——純 observe 永不觸碰 CausalLedger
// （污染源排查後所補；全域隔離由 test/flutter_test_config.dart 把關）
