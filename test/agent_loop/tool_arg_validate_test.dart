// 刀② 2026-12-04：工具參數預檢（教學型容錯）——_validateToolArgs 單元測試
// 病例：小模型缺必填鍵/佔位符值 → 舊行為 Dart 例外堆疊餵 LLM（看不懂）。
// 新行為：教學型 failure（缺哪個鍵＋完整說明），模型一眼可修。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';

class _FakeTool extends AgentTool {
  @override
  String get name => 'fake_query';
  @override
  String get description => '查詢測試用假工具';
  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'query',
          description: '查詢關鍵字',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'limit',
          description: '結果上限',
          defaultValue: '10',
        ),
      ];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async =>
      AgentToolResult.success('ok');
}

void main() {
  final tool = _FakeTool();

  test('正常參數 → 通過（null）', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {'query': '此刻牆'});
    expect(r, isNull);
  });

  test('缺必填參數 → 教學型訊息點名缺哪個鍵', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {});
    expect(r, isNotNull);
    expect(r!, contains('缺必填參數「query」'));
    expect(r, contains('查詢關鍵字'));
  });

  test('必填為空字串 → 同缺必填', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {'query': '  '});
    expect(r, isNotNull);
    expect(r, contains('缺必填參數「query」'));
  });

  test('佔位符值「參數值」→ 點名佔位符', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {'query': '參數值'});
    expect(r, isNotNull);
    expect(r, contains('佔位符'));
    expect(r, contains('真實內容'));
  });

  test('選填參數缺 → 不報錯（通過）', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {'query': 'x'});
    expect(r, isNull);
  });

  test('訊息附完整參數說明（模型可自修）', () {
    final r = AgentLoop.validateToolArgsForTest(tool, {});
    expect(r, contains('fake_query'));
    expect(r, contains('limit')); // 完整說明含選填參數
  });
}
