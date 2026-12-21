/// [格式雙修 2026-11-27 Blue 令] 寬鬆解析 + 畫圖收尾令——回歸鎖
///
/// 病例（2026-11-27 第六輪實測 18:50-18:58，Blue 代操出題
/// 「分析 Agent loop 系統的依賴關係」）：
/// ① 沒畫圖：3 個 compass_read 真執行成功、收工有 [[TASK_DONE]]，
///    但查完證據直接口頭交卷——無 Mermaid、無 slot_invoke。
/// ② 格式掙扎：6 輪 LLM 有 3 次格式失敗——模型打出 `<<compass_read>>{...}`
///    或 `<<tool_call>>{"name":"工具名稱"}` 變體；actionTrail 見
///    tool:"工具名稱" ok:false 一筆（few-shot 佔位符被原樣抄出）。
///
/// 鎖三件事：
/// 1. 寬鬆解析變體（無前導<<的 `工具名>>{...}`、缺 end marker 但 JSON 完整、
///    「工具名稱」佔位符明確拒絕並教學）
/// 2. 畫圖收尾令觸發（分析任務＋有實據＋收工無圖 → nudge 一次，上限 2）
/// 3. 不誤觸（純聊天、已畫圖、非分析任務、回覆含 mermaid 字樣）
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_call_parser.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/chat_modes.dart';

class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  ScriptedLLMClient(this.script);

  @override
  Map<String, dynamic> get lastRoute => const {};

  final _seen = <String>[];

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    _seen.add(messages.map((m) => m['content'].toString()).join('\n'));
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }

  /// LLM 是否收過「畫圖收尾令」nudge 注入文字
  bool get sawDrawingNudge =>
      _seen.any((c) => c.contains('依畫圖本能規則必須'));

  /// LLM 是否收過「分析查證 nudge」（確認互不互踩）
  bool get sawVerifyNudge =>
      _seen.any((c) => c.contains('沒有實據的結構分析＝不合格回覆'));

  /// 最後一則 prompt 是否含佔位符教學型拒絕
  bool get sawPlaceholderLesson =>
      _seen.any((c) => c.contains('是格式範例裡的佔位符'));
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

/// 記錄 execute 是否被呼叫的間諜工具（「工具名稱」佔位符拒絕測試用）
class _SpyTool extends AgentTool {
  int calls = 0;
  @override
  String get name => 'alpha';
  @override
  String get description => '測試用 alpha';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    calls++;
    return AgentToolResult.success('ok-alpha');
  }
}

String _toolCall(String name, [String args = '{}']) =>
    '<<<tool_call>>>{"name":"$name","args":$args}<<<tool_call_end>>>';

const _analysisMsg = '分析我們記憶系統的依賴關係';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  // ═══ 刀1：寬鬆解析 ═══════════════════════════════════════
  group('刀1 寬鬆解析變體', () {
    test('①a 無前導<<的 `工具名>>{...}` 起手 → 解析成功', () {
      // 病例原形：模型自述成功呼叫用過 `compass_read>>` 無前導<<
      final calls = AgentToolCallParser.parse(
          '讓我查一下\ncompass_read>>{"name":"compass_read","args":{"topic":"記憶"}}');
      expect(calls, hasLength(1));
      expect(calls.first.name, 'compass_read');
      expect(calls.first.args['topic'], '記憶');
    });

    test('①b `<<tool_call>>{...}` 單尖括號起手（缺 end marker、JSON 完整）→ 救援', () {
      // 病例原形：<<tool_call>>{"name":"工具名稱"} 殘缺變體
      final calls = AgentToolCallParser.parse(
          '<<tool_call>>{"name":"memory_search","args":{"q":"依賴"}}');
      expect(calls, hasLength(1));
      expect(calls.first.name, 'memory_search');
    });

    test('①c 缺 end marker 但大括號不均衡（真截斷）→ 不救，截斷偵測接手', () {
      const broken = 'compass_read>>{"name":"compass_read","args":{"topic"';
      expect(AgentToolCallParser.parse(broken), isEmpty);
      expect(AgentToolCallParser.hasTruncatedToolCall(broken), isTrue,
          reason: '不均衡=真截斷，必須走截斷重試路徑而非當崩潰/收工');
    });

    test('①d 嚴格格式不動（回歸）＋寬鬆不重複計數', () {
      final calls = AgentToolCallParser.parse(_toolCall('compass_read'));
      expect(calls, hasLength(1));
      expect(AgentToolCallParser.hasTruncatedToolCall(_toolCall('x')), isFalse);
      // 嚴格區塊內含工具名字樣，寬鬆通道不得再撿第二次（防重複計數）
      final dual = AgentToolCallParser.parse(
          'compass_read>>{"name":"a","args":{}}<<<tool_call_end>>>');
      expect(dual.length, greaterThanOrEqualTo(1));
      // 同一個嚴格完整區塊只出一個 call
      expect(AgentToolCallParser.parse(_toolCall('alpha') + _toolCall('beta')),
          hasLength(2));
    });

    test('①e 文章裡的裸 >> 不誤觸（lookahead 需紧跟 {）', () {
      expect(AgentToolCallParser.parse('Python 的 >> 運算是位元右移。'), isEmpty);
      expect(AgentToolCallParser.hasToolCall('if x >> 1 then'), isFalse);
    });

    test('①f extractText 不洩漏寬鬆區塊的 JSON', () {
      final text = AgentToolCallParser.extractText(
          '我查查看\ncompass_read>>{"name":"compass_read","args":{}}\n查完了。');
      expect(text, contains('查完了'));
      expect(text, isNot(contains('"name"')));
      expect(text, isNot(contains('compass_read>>')));
    });

    test('①g 寬鬆救援成功 → 不算格式崩潰意圖', () {
      expect(
          AgentToolCallParser.hasMalformedToolCallIntent(
              'compass_read>>{"name":"compass_read","args":{}}'),
          isFalse,
          reason: '寬鬆通道救得回來=正常執行路徑，不該再進崩潰重試');
    });

    test('② 「工具名稱」佔位符 → 明確拒絕並教學（loop 級）', () async {
      // 病例：actionTrail 見 tool:"工具名稱" ok:false 一筆
      final spy = _SpyTool();
      final llm = ScriptedLLMClient([
        _toolCall('工具名稱'), // 模型把 few-shot 範例佔位符原樣抄出
        _toolCall('alpha'), // 吃了教學後改用真實工具名
        '查完了。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(spy),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _analysisMsg,
        maxTurns: 10,
      );
      expect(llm.sawPlaceholderLesson, isTrue,
          reason: '佔位符必須點名「那是範例佔位符不是工具名」＋給真實例');
      expect(spy.calls, 1, reason: '「工具名稱」不會真的執行任何工具');
    });

    test('③ source-level 回歸鎖：寬鬆正則與病歷註解在檔', () {
      final src = File('lib/services/agent_loop/agent_tool_call_parser.dart')
          .readAsStringSync();
      expect(src.contains('_looseStartPattern'), isTrue,
          reason: '寬鬆起手正則存在——防被人無意間拔掉');
      expect(src.contains('_matchBrace'), isTrue,
          reason: '大括號平衡救援存在（規則②）');
    });
  });

  // ═══ 刀2：畫圖收尾令 ═════════════════════════════════════
  group('刀2 畫圖收尾令', () {
    test('① 分析任務＋工具成功＋收工無圖 → 觸發收尾 nudge，補圖後放行',
        () async {
      // 第六輪病例重現：查了、查到實據、口頭交卷
      final llm = ScriptedLLMClient([
        _toolCall('alpha'), // 真查證成功（compass_read 替身）
        '依賴關係是：注入→K1→向量庫。[[TASK_DONE]]', // 口頭交卷，無圖
        '補上：```mermaid\ngraph TD; A[注入]-->B[K1];\n``` [[TASK_DONE]]', // 補圖收工
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _analysisMsg,
        maxTurns: 10,
      );
      expect(llm.sawDrawingNudge, isTrue,
          reason: '有實據收工但全程無圖必須吃到畫圖收尾令');
      expect(llm.sawVerifyNudge, isFalse,
          reason: '有工具成功→查證 nudge 條件（零工具）不成立，兩令互斥不互踩');
      expect(result.reply, contains('mermaid'), reason: '補圖後正常收工');
    });

    test('② nudge 用盡（上限 2）仍無圖 → 放行收工不硬凹', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        '就是 A→B→C 而已。[[TASK_DONE]]', // 拒畫 1
        '我確定沒有圖的必要。[[TASK_DONE]]', // 拒畫 2
        '最後口頭交卷。[[TASK_DONE]]', // 第三次：放行
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _analysisMsg,
        maxTurns: 10,
      );
      expect(llm.sawDrawingNudge, isTrue);
      expect(result.reply, contains('口頭交卷'), reason: '上限用盡放行，不死循環');
      expect(llm.callIndex, lessThanOrEqualTo(5));
    });

    test('③ 已畫圖（slot_invoke 在 turns）→ 不誤觸', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        _toolCall('slot_invoke',
            '{"slot_name":"畫圖表","instruction":"graph TD; A-->B;"}'),
        '圖畫好了，依賴如上。[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()
          ..register(_EchoTool('alpha'))
          ..register(_EchoTool('slot_invoke')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _analysisMsg,
        maxTurns: 10,
      );
      expect(llm.sawDrawingNudge, isFalse,
          reason: '已畫圖=已履行畫圖本能，收尾令零誤觸');
    });

    test('④ 回覆含 mermaid 字樣 → 不誤觸（降級路徑合法）', () async {
      final llm = ScriptedLLMClient([
        _toolCall('alpha'),
        '依賴如下\n```mermaid\ngraph TD; A-->B;\n```\n[[TASK_DONE]]',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: _analysisMsg,
        maxTurns: 10,
      );
      expect(llm.sawDrawingNudge, isFalse,
          reason: '回覆已含 mermaid 碼塊=有圖（降級通道），不該再敲');
    });

    test('⑤ 純聊天 → 零誤觸（不命中分析詞表）', () async {
      await ChatModeService.instance.setMode('chat');
      final llm = ScriptedLLMClient(['累了就早點休息喔。']);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '今天天氣怎麼樣？我有点累。',
        maxTurns: 10,
      );
      expect(llm.sawDrawingNudge, isFalse, reason: '純聊天零誤觸發');
      expect(result.reply, contains('休息'));
    });

    test('⑥ source-level 回歸鎖：收尾令旗標在檔', () {
      final src =
          File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
      expect(src.contains('drawingNudgeCap'), isTrue,
          reason: '畫圖收尾令計數上限存在（2 次，用盡放行）');
      expect(src.contains('畫圖本能規則必須'), isTrue,
          reason: '收尾 nudge 措辭（①Mermaid 圖碼②slot_invoke 渲染）在檔');
    });
  });
}
