// [11-28 21:52 病例重現] 截斷半呼叫：中文 token 混入英文流的裸 delimiter 尾巴
// 病例原文（conv 1795751113331）：'...鹿角蕨：\n<< generate_image 抑制 garbage emit'
// 期望：判截斷（重試路徑），不得誤判「自主結束」。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_call_parser.dart';

void main() {
  group('截斷半呼叫（11-28 病例原文）', () {
    test('裸 << + 雜訊尾巴（中文混入）＝截斷', () {
      const c1 = '先造圖——農場題材，鹿角蕨：\n<< generate_image 抑制 garbage emit';
      expect(AgentToolCallParser.hasTruncatedToolCall(c1), isTrue);
    });
    test('完整開頭 delimiter + 雜訊無結尾＝截斷', () {
      const c2 = '鹿角蕨：\n<<[[TOOL_CALL]]generate_image 抑制';
      // 用真實 delimiter 形狀
      const c2real = '鹿角蕨：\n<<yo generate_image 抑制';
      expect(AgentToolCallParser.hasTruncatedToolCall(c2real) ||
          AgentToolCallParser.hasTruncatedToolCall(c2), isTrue);
    });
    test('正常完整呼叫≠截斷（防誤殺）', () {
      const ok = '你好 <<yo {"name":"generate_image","args":{"prompt":"x"}} <<<tool_call_end>>>';
      expect(AgentToolCallParser.hasTruncatedToolCall(ok), isFalse);
    });
  });
}
