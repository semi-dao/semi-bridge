/// [A案 2026-11-27 Blue 令] 分析任務強制查證 nudge——回歸鎖
///
/// 病例（event_ledger row 380，Blue 二次抓包）：「分析我們記憶系統的
/// 依賴關係」走雲端 glm-5.3，零工具呼叫（actionTrail 空），用心跳注入
/// 的狀態摘要「感覺」作答。K1 判 need_memory_lookup 卻沒真去查。
/// Blue 拍板：「已經叫他分析了，出來的答案當然是要查證過的」——
/// 誠實標籤不是不查證的護身符。
///
/// 鎖三件事：
/// 1. 分析型任務＋全程零工具呼叫 → 注入查證 nudge（不直接收工）
/// 2. nudge 後模型補上工具呼叫 → 正常收工（nudge 不殘留、不误傷）
/// 3. 純聊天（不命中分析意圖）→ 零誤觸發（照常走直通道/自主收工）
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 按序吐回應的 mock，並記錄每次收到的 prompt（偵測 nudge 是否注入）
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

  /// LLM 是否收過「分析查證 nudge」注入文字
  bool get sawVerifyNudge =>
      _seen.any((c) => c.contains('沒有實據的結構分析＝不合格回覆'));

  /// LLM 是否收過查證 nudge 的升級措辭（第 3 次起）
  bool get sawVerifyNudgeUrgent =>
      _seen.any((c) => c.contains('憑印象推測」——使用者看得出來你沒查過'));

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

const _analysisMsg = '分析我們記憶系統的依賴關係';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    // 非 chat 模式（taskModeActive）→ 不走直通道，進主迴圈（分析查證令管轄域）
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('A案 分析查證 nudge', () {
    test('① 分析型任務＋零工具「感覺」作答 → 觸發查證 nudge（不收工）',
        () async {
      // 病例重現：模型嘴上聊聊（甚至打 [[TASK_DONE]] 正規收工）零工具
      final llm = ScriptedLLMClient([
        '我們的記憶系統大致是：日记→向量庫→注入。[[TASK_DONE]]', // 第一次：零工具
        '好，我查了。依賴關係如圖。[[TASK_DONE]]', // 第二次：假裝查了仍零工具
        _toolCall('alpha'), // 第三次：被 nudge 逼出工具呼叫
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
      expect(llm.sawVerifyNudge, isTrue,
          reason: '分析任務零工具必須吃到「先查實據」nudge，不能直接收工');
      // nudge 逼出工具後正常收尾
      expect(result.turns.any((t) => t.toolCall != null), isTrue,
          reason: 'nudge 生效後模型補上了工具呼叫');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('② nudge 後補上工具呼叫 → 正常收工（不再重複注入）', () async {
      final llm = ScriptedLLMClient([
        '我先講講直覺上的依賴關係。[[TASK_DONE]]', // 零工具 → nudge
        _toolCall('alpha'), // 聽話去查
        '查完了，依賴是 A→B→C。[[TASK_DONE]]', // 有實據後收工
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
      expect(llm.sawVerifyNudge, isTrue, reason: '第一輪零工具吃到 nudge');
      // 有工具呼叫後 turns 不再全空 → nudge 條件解除，收工放行
      expect(result.reply, contains('A→B→C'), reason: '有實據後正常收工');
      expect(result.turns.any((t) => t.toolCall != null), isTrue);
      // nudge 只注入一次（工具出現後條件消失）——第二次呼叫不应再帶 nudge 文字
      // （第三次 complete 的 prompt 裡最後一則 user 注入不該是查證 nudge）
      expect(llm.sawVerifyNudgeUrgent, isFalse,
          reason: '聽話補工具後不該升級到僵局措辭');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('③ 純聊天不誤觸發（自由對話走直通道／分析詞表不命中 → 零查證 nudge）',
        () async {
      // 正道：自由對話模式（chat）的閒聊走對話直通道，根本不進主迴圈
      // （分析查證令只管主迴圈）。K1 對閒聊常誤判 need_memory_lookup
      // （病例史 L585），所以「純聊天零誤觸發」由直通道分流的架構保證。
      await ChatModeService.instance.setMode('chat');
      final llm = ScriptedLLMClient([
        '今天天氣不錯，適合曬太陽。',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '今天天氣怎麼樣？我有点累。',
        maxTurns: 10,
      );
      expect(llm.sawVerifyNudge, isFalse, reason: '純聊天零誤觸發');
      expect(result.reply, contains('曬太陽'), reason: '聊天照常自主收工');
      // 若直通道失敗回退主迴圈，分析詞表對閒聊句也不該命中
      expect(result.usedChatBypass || !llm.sawVerifyNudge, isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('④ 詞表回歸鎖：病例原句命中、閒聊句不命中（source-level）', () {
      final src =
          File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
      expect(src.contains('_analysisIntent'), isTrue,
          reason: '分析意圖詞表存在（A案 2026-11-27）');
      expect(src.contains('analysisVerifyRequired'), isTrue,
          reason: '查證旗標存在——防被人無意間拔掉');
      // [三層訊號 2026-11-27] 去模式牆：查證旗標不得再被 !isChatMode 挡住
      expect(src.contains('analysisVerifyRequired = !isChatMode'), isFalse,
          reason: '模式牆已拆除——查證令不受 ChatMode 排除（Blue A案拍板）');
      expect(src.contains('analysisTaskTurn'), isTrue,
          reason: '逐輪升級訊號存在——分析訊息命中詞表→本輪走完整裝備');
    });

    // ── [A案三層訊號 2026-11-27] 去模式牆＋逐輪升級 ──────────────
    test('⑤ 13:03 病例回歸鎖：自由對話模式＋分析訊息 → nudge 照觸發',
        () async {
      // 去模式牆前：ChatMode=chat（自由對話）→ isChatMode=true → 直通道
      // 短路，查證令根本碰不到（13:03 病例）。去牆＋逐輪升級後：分析訊息
      // 命中詞表→本輪升級為任務輪→完整裝備主迴圈→零工具吃到查證 nudge。
      await ChatModeService.instance.setMode('chat');
      final llm = ScriptedLLMClient([
        '依賴關係大概是：注入→K1→向量庫。[[TASK_DONE]]', // 零工具「感覺」作答
        _toolCall('alpha'), // 被 nudge 逼出去查
        '查證完成。依賴如上述。[[TASK_DONE]]',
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
      expect(llm.sawVerifyNudge, isTrue,
          reason: '自由對話模式下分析任務同樣必須查證——模式只管語氣不管查證');
      expect(result.turns.any((t) => t.toolCall != null), isTrue,
          reason: '逐輪升級後工具面完整可用，nudge 逼得出實據');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('⑥ 自由對話模式＋純閒聊 → 不誤觸發（照常直通道）', () async {
      await ChatModeService.instance.setMode('chat');
      final llm = ScriptedLLMClient([
        '累了就早點休息喔，明天會好一点。',
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool('alpha')),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '今天天氣怎麼樣？我有点累。',
        maxTurns: 10,
      );
      expect(llm.sawVerifyNudge, isFalse,
          reason: '閒聊不命中分析詞表→逐輪升級不觸發→零誤觸');
      expect(result.reply, contains('休息'), reason: '閒聊照常自主收工');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
