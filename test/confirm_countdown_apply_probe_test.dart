// [confirm 倒數膠囊 2026-12-22] 能力探測煙霧測試（真跑 loop 到確認閘）：
// _invokeToolConfirmation 餵掛點時——掛點若只宣告 toolName/args（凍結區
// chat_controller 既有形態）照常呼叫（NoSuchMethodError fallback 兩參）；
// 掛點若宣告 conversationId 可選參則帶上對話歸屬（waiting 態真相）。
// Function.apply 探測，chat_controller 凍結區零動。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/confirm_countdown_service.dart';
import 'package:bridge_app/services/chat_modes.dart';

class _ScriptedLLM implements AgentLoopLLMClient {
  final List<String> script;
  int i = 0;
  _ScriptedLLM(this.script);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    if (i >= script.length) return '結束';
    return script[i++];
  }
}

/// 需確認的危險工具（canvas_clear_canvas 在 confirmationRequired 清單）
class _ClearCanvasTool extends AgentTool {
  int executions = 0;
  @override
  String get name => 'canvas_clear_canvas';
  @override
  String get description => '清空畫布（測試）';
  @override
  Map<String, dynamic> get parameters => const {'type': 'object', 'properties': {}};
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    executions++;
    return AgentToolResult.success('已清空');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    await ChatModeService.instance.setMode('engineering');
    ConfirmCountdownService.instance.resetForTest();
    ConfirmCountdownService.messageAppenderOverride = null;
  });

  test('凍結區形態掛點（僅 toolName/args）——探測 fallback，拒絕生效不執行', () async {
    final tool = _ClearCanvasTool();
    final registry = AgentToolRegistry()..register(tool);
    final loop = AgentLoop(toolRegistry: registry, llmClient: _ScriptedLLM([
      '<<<tool_call>>>{"name":"canvas_clear_canvas","args":{}}<<<tool_call_end>>>',
      '好，我停了。',
    ]));
    var confirmedCalls = 0;
    // 凍結區 setter 形態：只有 toolName/args 兩個具名參
    loop.onToolConfirmation =
        ({required String toolName, required Map<String, dynamic> args}) async {
      confirmedCalls++;
      return false; // 拒絕
    };
    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '清空畫布',
      conversationId: 'probe-conv-1',
      maxTurns: 4,
    );
    expect(confirmedCalls, 1, reason: '確認閘必須被呼叫（探測不破）');
    expect(tool.executions, 0, reason: '拒絕＝工具不得執行');
    expect(result.turns.first.toolResult?.content,
        contains('使用者拒絕了此操作'));
  });

  test('擴參掛點（帶 conversationId 可選參）——歸屬送達（waiting 態真相）', () async {
    final tool = _ClearCanvasTool();
    final registry = AgentToolRegistry()..register(tool);
    final loop = AgentLoop(toolRegistry: registry, llmClient: _ScriptedLLM([
      '<<<tool_call>>>{"name":"canvas_clear_canvas","args":{}}<<<tool_call_end>>>',
      '清空完成。',
    ]));
    String? seenConvId;
    loop.onToolConfirmation = ({
      required String toolName,
      required Map<String, dynamic> args,
      String? conversationId,
    }) async {
      seenConvId = conversationId;
      return true; // 准許
    };
    await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '清空畫布',
      conversationId: 'probe-conv-2',
      maxTurns: 4,
    );
    expect(seenConvId, 'probe-conv-2',
        reason: '掛點吃得下 conversationId 時必須帶上（膠囊/waiting 歸屬）');
    expect(tool.executions, 1, reason: '准許＝放行執行');
  });

  test('確認等待期間 loop 對話歸屬登記（currentLoopConversationId）', () async {
    final tool = _ClearCanvasTool();
    final registry = AgentToolRegistry()..register(tool);
    final loop = AgentLoop(toolRegistry: registry, llmClient: _ScriptedLLM([
      '<<<tool_call>>>{"name":"canvas_clear_canvas","args":{}}<<<tool_call_end>>>',
      '結束。',
    ]));
    String? loopIdAtConfirm;
    loop.onToolConfirmation =
        ({required String toolName, required Map<String, dynamic> args}) async {
      loopIdAtConfirm =
          ConfirmCountdownService.instance.currentLoopConversationId;
      return false;
    };
    await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '清空畫布',
      conversationId: 'probe-conv-3',
      maxTurns: 4,
    );
    expect(loopIdAtConfirm, 'probe-conv-3',
        reason: 'run() 開始即登記，askWithCountdown fallback 查得到歸屬');
  });
}
