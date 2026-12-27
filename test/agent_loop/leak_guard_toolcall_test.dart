import 'dart:convert';

import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// [根治刀 H 2026-12-27 夜戰] 洩漏偵測閘 vs 原生工具協議文字——現場病例重現。
/// 病例：「用終端機數 ~/Movies 有幾個檔案」六連敗。裸 vLLM 重放同 payload
/// 三參數組 ×3 全部正確回 tool_calls（run_terminal）＝模型與 vLLM 無罪。
/// 真兇假說：api_service 適配器把 delta.tool_calls 轉回 marker 文字後，
/// 內容含 `|`（ls -1 ~/Movies | wc -l）→ _looksLikeLeakedReasoning 的
/// zh 語言錯配分支 codeish 正則命中 pipe → 整段合法工具呼叫被當
/// 「思考外洩」替換成攔截話術 → 工具丟失 → nudge 循環燒六輪。
/// 反證：R7 的 find 指令無 pipe → 過閘 → 成功。
void main() {
  String markerCall(String name, Map<String, dynamic> args) =>
      '<<<tool_call>>${jsonEncode({'name': name, 'args': args})}'
      '<<<tool_call_end>>>';

  group('洩漏閘 tool-call-aware（根治刀 H）', () {
    test('含 pipe 的工具呼叫不被誤殺——病例重現（ls | wc）', () {
      final s = markerCall('run_terminal', {'command': 'ls ~/Movies | wc -l'});
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isFalse,
          reason: 'pipe 在 tool call 的 args 值是合法 shell 語法，非洩漏');
      expect(AgentToolCallParser.parse(s).length, 1);
    });

    test('含 cat/grep/sed 指令的工具呼叫不被誤殺', () {
      final s =
          markerCall('run_terminal', {'command': "cat notes.txt | grep TODO"});
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isFalse,
          reason: 'codeish 詞表的 cat/grep/sed 在 args 內同樣合法');
      expect(AgentToolCallParser.parse(s).length, 1);
    });

    test('真洩漏（marker 外的英文思考獨白含代碼字元）照樣抓', () {
      final s = 'Let me think about this. I should run `cat file.txt | wc -l` '
          'to count the lines, then summarize the result for the user here.';
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isTrue,
          reason: 'marker 外的獨白含 codeish 仍要抓——防退化');
    });

    test('多工具呼叫全含 pipe 都不誤殺', () {
      final s = markerCall('run_terminal', {'command': 'ls -1 | wc -l'}) +
          '\n' +
          markerCall('run_terminal', {'command': 'grep -c x a.txt | head -3'});
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isFalse);
      expect(AgentToolCallParser.parse(s).length, 2);
    });

    test('空字串/純中文回覆零回歸', () {
      expect(
          AgentLoop.looksLikeLeakedReasoningForTest('好的，我幫你看看。', 'zh'),
          isFalse);
      expect(AgentLoop.looksLikeLeakedReasoningForTest('', 'zh'), isFalse);
    });

    test('工具呼叫前有簡短中文交付句（邊想邊做）不誤殺', () {
      final s = '我來數一下。\n' +
          markerCall('run_terminal', {'command': 'find ~/Movies | wc -l'});
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isFalse);
      expect(AgentToolCallParser.parse(s).length, 1);
    });
  });
}
