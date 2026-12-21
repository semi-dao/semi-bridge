
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_call_parser.dart';

void main() {
  test('現場病例 16:32 replay 文字+工具呼叫', () {
    const s = '好，我現在去刷新。\n\n<<<tool_call>>{"name":"browser_screenshot","args":{"url":"https://news.ycombinator.com"}}<<<tool_call_end>>>';
    final calls = AgentToolCallParser.parse(s);
    expect(calls.length, 1, reason: '文字+完美工具呼叫必須解析出 1 個');
    expect(calls.first.name, 'browser_screenshot');
    expect(AgentToolCallParser.hasMalformedToolCallIntent(s), isFalse,
        reason: '完美呼叫不得誤判格式崩潰');
  });
}
