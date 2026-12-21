/// [獨白洩漏根治 2026-11-28 Blue 令] 內部思考不出站——回歸鎖
///
/// 病例（2026-11-28 09:43 開光 Q1 考題）：「畫一張圖給我看：記憶系統跟
/// 羅盤之間是怎麼互相依賴的」——agent 查證做對（compass_read、grade=2），
/// 但最終 assistant 泡泡是純英文內部獨白「Hmm, looking at the format
/// examples in the system prompt... I'll emit it as a single block.
/// That matches the 鐵律 example format...」——思考過程沒剝掉就出站。
///
/// 鎖四件事：
/// 1. 獨白偵測命中（MonologueGuard.looksLikeMonologue）
/// 2. 白話中文回覆不誤殺
/// 3. 正常英文交付回覆不誤殺（僅偵測「過程自語」不是所有英文）
/// 4. 引擎級退回重生成保留 actionTrail（工具成果不丟）
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 逐字複製病例原文（2026-11-28 09:43 實際出站內容）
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
    _seen.add(messages.map((m) => m['content'].toString()).join('\n'));
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }

  /// LLM 是否收過「獨白退回重生成」nudge
  bool get sawMonologueRegen =>
      _seen.any((c) => c.contains('你剛才那段是內部思考，不是交付'));

  final _seen = <String>[];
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('獨白偵測（MonologueGuard）', () {
    test('① 病例原文命中獨白偵測', () {
      expect(MonologueGuard.looksLikeMonologue(_caseMonologue), isTrue,
          reason: '11-28 開光 Q1 出站獨白必須被偵測命中');
    });

    test('② 白話中文交付回覆不誤殺', () {
      const plainZh =
          '記憶系統和羅盤是互相依賴的：羅盤會讀記憶系統的經驗卡片來做判斷，'
          '記憶系統也會把羅盤的決策結果寫回去當素材。簡單說是雙向的循環。';
      expect(MonologueGuard.looksLikeMonologue(plainZh), isFalse,
          reason: '白話中文交付句絕不能被當獨白攔下');
    });

    test('③ 正常英文交付回覆不誤殺（僅偵測過程自語不是所有英文）', () {
      const plainEn =
          "I'll send you the summary file now. The memory system reads "
          'the compass cards and writes results back — a two-way loop.';
      expect(MonologueGuard.looksLikeMonologue(plainEn), isFalse,
          reason: '正常英文交付（哪怕 I\'ll 起手）不是過程自語，不得誤殺');
      // 反例加成驗證：英文交付＋內部術語引用才算自語
      const enWithInternals =
          "I'll check the system prompt format examples before I emit the "
          'block, so I should match the 鐵律 example format.';
      expect(MonologueGuard.looksLikeMonologue(enWithInternals), isTrue,
          reason: '過程語＋內部術語組合＝自語，定罪');
    });

    test('②b 剝除函式：獨白段剝掉、交付段留下', () {
      final mixed = '$_caseMonologue\n\n記憶系統跟羅盤是雙向依賴：\n'
          '羅盤讀記憶的卡片，記憶收羅盤的結果。[[TASK_DONE]]';
      final stripped = MonologueGuard.stripMonologue(mixed);
      expect(stripped.contains('雙向依賴'), isTrue,
          reason: '交付段必須保留');
      expect(stripped.contains('format examples'), isFalse,
          reason: '獨白段必須剝除');
    });
  });

  group('引擎級出口閘（AgentLoop）', () {
    test('④ 收工輪獨白命中 → 退回重生成一次，actionTrail 保留', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'), // 查證做對（病例：compass_read）
        _caseMonologue, // 收工意圖但整段是獨白 → 攔截重生成
        '羅盤跟記憶系統是雙向依賴，我查過了。[[TASK_DONE]]', // 重生成後正常交付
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
      expect(llm.sawMonologueRegen, isTrue,
          reason: '收工輪獨白必須吃到退回重生成 nudge，不得直接出站');
      expect(result.reply.contains('format examples'), isFalse,
          reason: '最終回覆絕不得含獨白內容');
      expect(result.turns.any((t) => t.toolCall != null), isTrue,
          reason: '退回重生成不丟 actionTrail——查證成果必須保留');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④b 重生成無效（再獨白）→ 剝除獨白段只留交付句', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        _caseMonologue, // 第一次攔截 → 重生成 nudge
        'Hmm, I need to decide how to emit this.\n\n'
        '兩邊互讀互寫，就是互相依賴。[[TASK_DONE]]', // 仍獨白＋交付混合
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
          reason: '重生成用盡→剝除獨白段，交付句要留下');
      expect(result.reply.contains('emit'), isFalse,
          reason: '獨白段（含 emit 等內部術語）不得出站');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④c 正常中文收工不受獨白閘干擾（reply 原樣交付）', () async {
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
      );
      expect(llm.sawMonologueRegen, isFalse,
          reason: '白話中文收工不得觸發獨白重生成');
      expect(result.reply.contains('雙向依賴'), isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
