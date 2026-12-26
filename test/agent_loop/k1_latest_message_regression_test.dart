// [刀A 2026-12-26 K1 守門員吃原始訊息] 回歸鎖
//
// 病例（偵察定讞）：chat_controller 組 fullUserMessage 時把歷史包進 user
// message（「以下是之前的對話歷史：…使用者最新訊息：$msg」）， InjectionPreparer.digestOf 取頭 150＋尾 150 字——頭 150 字必含「歷史」二字 → k1_gatekeeper._needRule 詞表恆命中 → 從第二輪起所有訊息恆判
// need_memory_lookup（event_ledger 401 輪：372 need_lookup／0 general_chat／
// 0 direct_action）。
//
// 修法：AgentLoop.run 新增 latestUserMessage 參數（原始使用者訊息，不含
// 歷史包裝）；InjectionPreparer.prepare 與 topToolsFor 三呼叫點改吃這個值。
// userMessage（含歷史）仍原封不動送 LLM——上下文不丟。
//
// 本測試鎖兩層：
//   ① 規則層（純邏輯）：純訊息不含「歷史」二字 → _needRule 不命中
//   ② InjectionPreparer 層：prepare(latest) 與 prepare(wrapped) 的 K1 分流不同
//   ③ AgentLoop 整合層：run(latestUserMessage:) 真的接線到 K1（非只加參數）
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/decision/decision_head.dart';
import 'package:bridge_app/services/decision/k1_gatekeeper.dart';
import 'package:bridge_app/services/brain_container/injection_preparer.dart';

void main() {
  const latestMsg = '列出 ~/Downloads 最近修改的 5 個檔案';

  // 與 chat_controller 組裝格式同款（:2489-2490）
  final wrappedMsg = '以下是之前的對話歷史：\n\n'
      '[使用者]\n你好\n\n---\n\n'
      '[夥伴]\n你好！今天想一起做什麼？\n\n---\n\n'
      '使用者最新訊息：\n$latestMsg';

  group('[刀A] K1 規則層吃純訊息', () {
    test('純訊息（無歷史包裝）不命中 _needRule 詞表', () async {
      // 沒頭沒模型時 escalate；有頭時走線性頭。兩者都不是 'rule' source。
      K1Gatekeeper.instance.loadHead(null);
      final d = await K1Gatekeeper.instance.classify(latestMsg);
      expect(d.source, isNot('rule'),
          reason: '純訊息不該被歷史詞表攔截（source 應為 escalate/head）');
    });

    test('歷史包裝串恆命中 _needRule（病根重現鎖——證明修法必要）', () async {
      K1Gatekeeper.instance.loadHead(null);
      final d = await K1Gatekeeper.instance.classify(
        InjectionPreparer.digestOf(wrappedMsg),
      );
      expect(d.source, 'rule', reason: '包裝串頭 150 字含「歷史」→ 規則層攔截');
      expect(d.label, K1Labels.needMemoryLookup);
    });
  });

  group('[刀A] InjectionPreparer 分流行為', () {
    test('digestOf(純訊息) 不含歷史詞', () {
      expect(InjectionPreparer.digestOf(latestMsg), isNot(contains('歷史')));
    });

    test('digestOf(包裝串) 含歷史詞（病根結構鎖）', () {
      expect(InjectionPreparer.digestOf(wrappedMsg), contains('歷史'));
    });
  });

  group('[刀A] AgentLoop 整合層——run() 接線', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      K1Gatekeeper.instance.loadHead(null); // 無頭→規則層/escalate 二選一
    });

    test('帶 latestUserMessage 時 K1 不吃歷史包裝（source≠rule）', () async {
      final llm = ScriptedLLMClient(['好的，我來列出。[[TASK_DONE]]']);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: wrappedMsg,
        latestUserMessage: latestMsg,
        maxTurns: 3,
      );
      final k1 = loop.lastK1DecisionForTest;
      expect(k1, isNotNull);
      expect(k1!.source, isNot('rule'),
          reason: '原始訊息無歷史詞→規則層不攔截（病根：包裝串恆命中「歷史」）');
    });

    test('不帶 latestUserMessage 時零回歸（仍吃 userMessage＝病根行為）',
        () async {
      final llm = ScriptedLLMClient(['好的，我來列出。[[TASK_DONE]]']);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: wrappedMsg,
        maxTurns: 3,
      );
      final k1 = loop.lastK1DecisionForTest;
      expect(k1, isNotNull);
      expect(k1!.source, 'rule', reason: '未傳原始訊息→沿用舊行為（包裝串命中）');
      expect(k1.label, K1Labels.needMemoryLookup);
    });

    test('歷史包裝串仍原封送 LLM（上下文不丟）', () async {
      final llm = ScriptedLLMClient(['好的。[[TASK_DONE]]']);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: wrappedMsg,
        latestUserMessage: latestMsg,
        maxTurns: 3,
      );
      expect(llm.seenPrompts.any((p) => p.contains('以下是之前的對話歷史')),
          isTrue,
          reason: '刀A 只改守門員輸入——LLM 仍收到完整歷史包裝');
    });
  });
}

/// 按序吐回應的 mock，並記錄每次收到的 prompt
class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  ScriptedLLMClient(this.script);
  final _seen = <String>[];
  List<String> get seenPrompts => _seen;

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    _seen.add(messages.map((m) => m['content'].toString()).join('\n'));
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }
}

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
