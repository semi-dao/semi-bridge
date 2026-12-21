/// [intent-ack 2026-12-05 Blue 令] 意圖句續跑閘門——迴路整合測試
///
/// 規格真相源：作戰室/BRIDGE/intent-ack-continuation-規格-v1.md §四驗收 2：
/// 「迴路整合測試：模擬『意圖句收尾』的回合 → nudge 注入 → 第二輪真的呼叫
/// 工具 → 收尾。斷言 messages 序列合法（role 交替）。」
///
/// 另鎖（規格鐵則的迴路面）：
/// - 單回合 nudge 上限 2 次（防無限迴圈）
/// - 合成 nudge 帶 _synthetic 標記（過濾器可剔——不進 conversations.json）
/// - onStage 'intent_ack' 黃燈訊號有發（App 超越點的真相源軌）
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/intent_ack_gate.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 按序吐回應的 mock，並記錄每次收到的完整 messages（偵測 nudge 注入＋
/// _synthetic 標記＋role 交替驗證）。
class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  /// 每次收到 message list 的快照（深拷 content，_synthetic 標記原樣）
  final List<List<Map<String, dynamic>>> seenMessages = [];
  /// 每次收到 message list 的 content 串接（文案搜尋用）
  final _seen = <String>[];
  /// onStage 收到的 (stage, detail) 序列
  final stages = <(String, String?)>[];

  ScriptedLLMClient(this.script);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    seenMessages.add(
        messages.map((m) => Map<String, dynamic>.from(m)).toList());
    _seen.add(messages.map((m) => m['content'].toString()).join('\n'));
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }

  /// LLM 是否收過 intent-ack nudge 注入文字（規格 §二原句開頭）
  bool get sawIntentAckNudge =>
      _seen.any((c) => c.contains('你剛剛說要去') && c.contains('沒有實際執行'));

  /// 歷次送案中 _synthetic 訊息數的最大值＝nudge 總注入次數
  int get maxSyntheticCount => seenMessages
      .map((ms) => ms.where((m) => IntentAckGate.isSynthetic(m)).length)
      .reduce((a, b) => a > b ? a : b);

  /// 歷次送案最後一則 user 訊息（本輪 nudge 或原任務）
  Map<String, dynamic>? lastUserOf(int callIdx) {
    final ms = seenMessages[callIdx];
    for (var i = ms.length - 1; i >= 0; i--) {
      if (ms[i]['role'] == 'user') return ms[i];
    }
    return null;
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

String _toolCall(String name) =>
    '<<<tool_call>>>{"name":"$name","args":{}}<<<tool_call_end>>>';

/// 驗證 role 序列合法（跳過 system，user/assistant 嚴格交替——規格 §四驗收 2）
void _expectRoleAlternation(List<Map<String, dynamic>> messages,
    {required String because}) {
  String? prev;
  for (final m in messages) {
    if (m['role'] == 'system') continue;
    final role = m['role'] as String;
    expect(role == 'user' || role == 'assistant', isTrue,
        reason: '$because：role 只能是 user/assistant（$role）');
    if (prev != null) {
      expect(role != prev, isTrue,
          reason: '$because：相鄰兩則同 role（$prev→$role）——序列不合法');
    }
    prev = role;
  }
}

/// 任務訊息（非分析詞表命中——讓測試專走 intent-ack 閘門，不與分析查證 nudge 互踩）
const _taskMsg = '幫我確認 plugin 端視窗建立細節';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    // 非 chat 模式（taskModeActive）→ 不走直通道，進主迴圈
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('intent-ack 迴路整合（規格 §四驗收 2）', () {
    test('① 意圖句收尾 → nudge 注入 → 第二輪真的呼叫工具 → 收尾'
        '（黃燈訊號＋role 交替）', () async {
      // Q3.8n 病例形態：打了 [[TASK_DONE]] 假收工，內容全是未來式宣告
      final llm = ScriptedLLMClient([
        '我接下來會去檢查 plugin 端視窗建立細節，查完再回報。[[TASK_DONE]]',
        _toolCall('alpha'), // 被 nudge 逼出真的工具呼叫
        '檢查完成：plugin 端視窗走 NSPanel 通道，建立流程已確認。[[TASK_DONE]]',
      ]);
      final stages = <(String, String?)>[];
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _taskMsg,
        maxTurns: 10,
        onStage: (stage, {toolName, detail}) => stages.add((stage, detail)),
      );
      expect(llm.sawIntentAckNudge, isTrue,
          reason: '意圖句收尾必須吃到 nudge——「宣告了檢查卻零工具呼叫」'
              '不能直接收工');
      expect(result.turns.any((t) => t.toolCall != null), isTrue,
          reason: 'nudge 生效後模型補上真的工具呼叫');
      expect(result.reply, contains('NSPanel'), reason: '有實據後正常收尾');
      // 黃燈訊號（App 超越點——走既有 onStage 軌）
      expect(
          stages.any((s) => s.$1 == 'intent_ack'), isTrue,
          reason: 'intent_ack stage 必須發出（UI 黃燈真相源訊號）');
      // role 交替合法（規格 §四驗收 2 的斷言面）——歷次送案全驗
      for (var i = 0; i < llm.seenMessages.length; i++) {
        _expectRoleAlternation(llm.seenMessages[i],
            because: '第 ${i + 1} 次送案');
      }
      // 合成 nudge 必帶 _synthetic 標記（過濾器可剔——不進 conversations.json）
      for (final ms in llm.seenMessages) {
        for (final m in ms) {
          if (m['content'].toString().contains('你剛剛說要去')) {
            expect(IntentAckGate.isSynthetic(m), isTrue,
                reason: 'nudge 訊息必帶 _synthetic 標記');
          }
        }
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('② 單回合上限 2 次：連續意圖句收尾 → 只注入 2 次後放行收工', () async {
      final llm = ScriptedLLMClient([
        '我接下來會去檢查 X。[[TASK_DONE]]', // 第 1 次 nudge
        '我會去查看 Y。[[TASK_DONE]]', // 第 2 次 nudge
        '我將去確認 Z。[[TASK_DONE]]', // 上限已達 → 放行收工
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _taskMsg,
        maxTurns: 10,
      );
      expect(llm.maxSyntheticCount, 2,
          reason: '規格鐵則：單回合上限 2 次（防無限迴圈）——第 3 次不再注入');
      expect(result.reply, contains('確認 Z'),
          reason: '用盡後放行收工——誠實線交給 evidenceGrade，不硬凹');
      for (var i = 0; i < llm.seenMessages.length; i++) {
        _expectRoleAlternation(llm.seenMessages[i],
            because: '第 ${i + 1} 次送案（上限測試）');
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('③ 總結型收尾（無 future-ack）→ 零注入（不誤傷）', () async {
      final llm = ScriptedLLMClient([
        '任務完成：plugin 端視窗走 NSPanel 通道，細節已確認無誤。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _taskMsg,
        maxTurns: 10,
      );
      expect(llm.maxSyntheticCount, 0,
          reason: '總結型收尾零誤傷——正常工作報告直接放行');
      expect(result.reply, contains('NSPanel'), reason: '照常收工');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④ 有工具結果後再宣告下一步 → 不攔（模型已在做事）', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'), // 先真的執行
        '我接下來會去檢查更多細節。[[TASK_DONE]]', // 有實績後宣告下一步收尾
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _taskMsg,
        maxTurns: 10,
      );
      expect(llm.maxSyntheticCount, 0,
          reason: '規格條件 1：全迴路有工具呼叫 → 不攔（收尾宣告下一步屬'
              '正常節奏，不把正常報告逼成僵局）');
      expect(result.turns.any((t) => t.toolCall != null), isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑤ 迴路端源碼契約鎖：閘門呼叫點＋CLM 封存跳過＋API 剝離存在'
        '（防被人無意間拔掉）', () {
      final loopSrc = File('lib/services/agent_loop/agent_loop.dart')
          .readAsStringSync();
      expect(loopSrc.contains('intentAckGateEnabled'), isTrue,
          reason: '閘門啟用旗標存在（三態設定接線）');
      expect(loopSrc.contains('IntentAckGate.perTurnNudgeCap'), isTrue,
          reason: '上限常數接線存在（≤2 次/回合）');
      expect(
          loopSrc.contains(
              "if (IntentAckGate.isSynthetic(m)) continue;"),
          isTrue,
          reason: 'CLM 封存跳過 _synthetic——合成 nudge 不進 ContextStore 長期記憶');
      expect(
          loopSrc.contains(
              "IntentAckGate.syntheticMark: true,"),
          isTrue,
          reason: '注入點必帶 _synthetic 標記（鐵則）');

      final clientSrc =
          File('lib/services/agent_loop/production_agent_loop_llm_client.dart')
              .readAsStringSync();
      expect(
          clientSrc.contains('IntentAckGate.syntheticMark'), isTrue,
          reason: 'production client API 面剝離 _synthetic——送出 body 零內部標記');
    });
  });
}
