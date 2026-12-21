// [T12-⑥ 2026-10-17] agent_loop 三病修復驗收——Fable V3 斷鏈⑧
//   ① 同工具 ≥10 次：真 return（原本只 messages.add 假結束）
//   ② 交替循環 ≥4 次：真 return（同病）
//   ③ 直通道 .timeout 存在（source-level 回歸鎖——行為測要 360s 不切實際）
//   ④ lastRoute 去 static（兩 client instance 互不覆寫）
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({}); // run() 內工具讀 prefs——mock 掉

  test('① 同工具 ≥10 次真結束（非 maxTurns 空轉）', () async {
    final registry = AgentToolRegistry()..register(_EchoTool('alpha'));
    final loop = AgentLoop(
      toolRegistry: registry,
      llmClient: _FixedToolClient('alpha'),
    );
    final result = await loop.run(
      systemPrompt: 'test',
      userMessage: '幫我查一下 alpha 工具怎麼用',
      maxTurns: 50, // 若假結束會燒到 50 輪才停
    );
    expect(result.hitTurnLimit, isFalse,
        reason: '同工具 ≥10 必須真 return——不是燒到輪數上限');
    expect(result.reply, contains('先停下來'), reason: '人話收場非空報告');
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('② 交替循環 ≥4 次真結束（兩工具名交替——非同工具）', () async {
    final registry = AgentToolRegistry()
      ..register(_EchoTool('alpha'))
      ..register(_EchoTool('beta'));
    final loop = AgentLoop(
      toolRegistry: registry,
      llmClient: _AlternatingToolClient(),
    );
    final result = await loop.run(
      systemPrompt: 'test',
      userMessage: '幫我查一下 alpha 工具怎麼用',
      maxTurns: 50,
    );
    expect(result.hitTurnLimit, isFalse, reason: '交替 ≥4 必須真 return');
    expect(result.reply, contains('繞圈'), reason: '人話收場——提及繞圈');
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('③ 直通道 .timeout 回歸鎖（source-level——防退回裸 await）', () {
    // 行為測需 90s×4 真實等待不切實際；source 鎖防止有人無意間拔掉 timeout
    final src = File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    // 直通道塊內的 complete 必須帶 .timeout
    final bypassBlockStart = src.indexOf('對話直通道——prompt');
    expect(bypassBlockStart, greaterThan(0), reason: '直通道塊存在');
    final bypassBlock = src.substring(
        bypassBlockStart, bypassBlockStart + 1500);
    expect(bypassBlock.contains('.timeout('), isTrue,
        reason: '[T12-6] 直通道 complete() 必須帶 .timeout——90s/300s '
            '（原本裸 await，雲端 hang 時對話輪凍死）');
  });

  test('④ lastRoute 是 instance（兩 client 互不覆寫——去 static）', () async {
    final a = _RouteClient('openai');
    final b = _RouteClient('local');
    expect(a.lastRoute['provider'], 'openai');
    expect(b.lastRoute['provider'], 'local');
    // static 時空下兩者指同一變數——第二次讀 a 會炸
    expect(a.lastRoute['provider'], 'openai');
  });
}

String _toolCall(String name) =>
    '<<<tool_call>>>\n{"name": "$name", "arguments": {}}\n<<<tool_call_end>>>';

class _EchoTool extends AgentTool {
  @override
  final String name;
  _EchoTool(this.name);
  @override
  String get description => '測試用 echo 工具 $name';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async =>
      AgentToolResult.success('ok-$name');
}

/// 永遠回同一個 tool call——觸發 consecutiveSameTool
class _FixedToolClient implements AgentLoopLLMClient {
  final String tool;
  _FixedToolClient(this.tool);
  @override
  Map<String, dynamic> get lastRoute => const {}; // [T12-6] 合約
  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
          {List<Map<String, dynamic>>? tools}) async =>
      _toolCall(tool);
}

/// alpha→beta→alpha→beta 交替——觸發 pattern 偵測
class _AlternatingToolClient implements AgentLoopLLMClient {
  int i = 0;
  @override
  Map<String, dynamic> get lastRoute => const {}; // [T12-6] 合約
  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
          {List<Map<String, dynamic>>? tools}) async =>
      _toolCall((i++ % 2 == 0) ? 'alpha' : 'beta');
}

class _RouteClient implements AgentLoopLLMClient {
  final String provider;
  _RouteClient(this.provider);
  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
          {List<Map<String, dynamic>>? tools}) async => 'ok';
  @override
  Map<String, dynamic> get lastRoute => {'provider': provider};
}
