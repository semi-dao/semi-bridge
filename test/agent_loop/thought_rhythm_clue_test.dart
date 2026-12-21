/// [思考節奏 2026-11-28 Blue 令] 獨白攔截升級為思考線索廣播——回歸鎖
///
/// Blue 拍板：「不能太囉唆把所有的獨白都洩漏，但要讓使用者有跟著一起
/// 思考的節奏」——分寸參考 Hermes：進行中=一句話狀態（動詞+受詞），
/// 不展示思考全文；終局=一行白話過程回顧。
///
/// 鎖四件事：
/// ① 獨白命中 → extractClue 抽出線索短語：非空、≤20字、全中文
/// ② 線索走 stageDetail 通道（onStage 回調收到含線索的 detail）
/// ③ 正常白話收工不觸發（無過程回顧、無獨白 stage 廣播）
/// ④ 曾有攔截 → 終局交付回覆尾附一行「（過程：…）」回顧
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 逐字複製 11-28 開光 Q1 病例原文（同 monologue_leak_guard_test.dart）
const _caseMonologue =
    'Hmm, looking at the format examples in the system prompt, I should '
    'emit it as a single block. That matches the 鐵律 example format, so '
    "I'll do that now. Let me check what tools I need to use.";

class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  ScriptedLLMClient(this.script);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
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

String _toolCall(String name) =>
    '<<<tool_call>>>{"name":"$name","args":{}}<<<tool_call_end>>>';

/// stage 廣播記錄（stageDetail 通道＝controller onStage 收件的同一入口）
class _StageEvent {
  final String stage;
  final String? detail;
  _StageEvent(this.stage, this.detail);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('思考線索廣播（MonologueGuard.extractClue）', () {
    test('①a 病例獨白命中→線索短語：非空、≤20字、全中文', () {
      final clue = MonologueGuard.extractClue(_caseMonologue);
      expect(clue, isNotNull, reason: '病例獨白必須抽得出動作線索');
      expect(clue!.length, lessThanOrEqualTo(20),
          reason: 'Hermes 分寸：狀態列一句話短語，≤20字');
      expect(RegExp(r'^[\u4e00-\u9fff]+$', unicode: true).hasMatch(clue),
          isTrue,
          reason: '線索必須是中文短語（不是英文獨白殘渣）');
    });

    test('①b 各型獨白都有映射（格式/工具/收工/查看/等待）', () {
      expect(MonologueGuard.extractClue(
              'Let me check the system prompt again before I continue.'),
          '正在核對回覆格式');
      expect(MonologueGuard.extractClue(
              "I'll make a tool_call to slot_invoke now."),
          '正在規劃下一步動作');
      expect(MonologueGuard.extractClue(
              'Okay, I should emit this block and mark TASK_DONE.'),
          '在組織回覆內容');
      expect(
          MonologueGuard.extractClue('Let me look at the results first.'),
          '正在查看手邊的資料');
      expect(MonologueGuard.extractClue('Wait, still waiting for the tool result.'),
          '正在等工具結果');
    });

    test('③ 正常白話（中英交付）不產線索——不觸發不硬凹', () {
      expect(
          MonologueGuard.extractClue(
              '記憶系統和羅盤是互相依賴的：羅盤讀記憶的卡片，記憶收羅盤的結果。'),
          isNull,
          reason: '白話中文交付不該被抽線索（未命中即 null，呼叫端不硬凹）');
      expect(
          MonologueGuard.extractClue(
              "I'll send you the summary file now. The memory system reads "
              'the compass cards and writes results back.'),
          isNull,
          reason: '正常英文交付句不觸發線索抽取');
    });
  });

  group('引擎級廣播（AgentLoop → stageDetail 通道）', () {
    test('② 獨白攔截→線索走 stageDetail 通道（onStage 收到含線索 detail）',
        () async {
      final stages = <_StageEvent>[];
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        _caseMonologue, // 收工意圖獨白 → 攔截重生成（線索應廣播）
        '羅盤跟記憶系統是雙向依賴，我查過了。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '記憶系統跟羅盤是怎麼互相依賴的？',
        maxTurns: 10,
        onStage: (stage, {toolName, detail}) =>
            stages.add(_StageEvent(stage, detail)),
      );
      expect(
          stages.any((e) => (e.detail ?? '').contains('正在核對回覆格式')),
          isTrue,
          reason: '攔截時必須把動作線索走 stageDetail 廣播（狀態列顯示，'
              '不是獨白全文）');
      expect(stages.any((e) => (e.detail ?? '').contains('Hmm')), isFalse,
          reason: 'stageDetail 絕不得帶英文獨白全文');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④ 曾有攔截→終局回覆尾附一行白話過程回顧', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        _caseMonologue, // 第一次攔截（線索記入本輪清單）
        '羅盤跟記憶系統是雙向依賴：互讀互寫。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '記憶系統跟羅盤是怎麼互相依賴的？',
        maxTurns: 10,
      );
      expect(result.reply.contains('互讀互寫'), isTrue,
          reason: '交付本體不變');
      expect(result.reply.contains('（過程：'), isTrue,
          reason: '曾有獨白攔截→附「（過程：…——細節見技術細節區）」一行回顧');
      expect(result.reply.contains('format examples'), isFalse,
          reason: '回顧只放中文線索，絕不放獨白全文');
      // 回顧只一行（不囉唆）：過程行之後無第二個過程行
      expect('（過程：'.allMatches(result.reply).length, 1);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('③b 正常白話收工→零線索廣播零回顧（不干擾）', () async {
      final stages = <_StageEvent>[];
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        '查完了：羅盤讀記憶的決策紀錄，記憶收羅盤的輸出——雙向依賴。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '記憶系統跟羅盤是怎麼互相依賴的？',
        maxTurns: 10,
        onStage: (stage, {toolName, detail}) =>
            stages.add(_StageEvent(stage, detail)),
      );
      expect(result.reply.contains('（過程：'), isFalse,
          reason: '無攔截＝無回顧，交付原樣');
      expect(stages.any((e) => (e.detail ?? '').contains('（重新整理中）')),
          isFalse,
          reason: '無攔截＝不廣播獨白線索');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
