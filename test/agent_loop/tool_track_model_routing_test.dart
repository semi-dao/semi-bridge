/// 修智慧選模 2026-11-27：工具軌道禁路由到無 tool-call 模型
///
/// 病例（Blue 實測抓包）：「分析我們記憶系統的依賴關係」走預設直連，
/// 路由到本地模型（flutter_gemma，tool-calling 物理牆）→ 工具呼叫格式
/// 崩潰（殘缺 compass_read 文字）→ 自我修正死循環，零工具執行。
///
/// 鎖三件事：
/// 1. ToolCallCapability 純函式（白名單外本地模型＝無 tool-call 能力）
/// 2. agent loop 主迴圈（工具軌道）開 requireToolCapable 旗標
/// 3. 格式崩潰防呆——重試一次附精確範例，再崩潰如實回報（寧紅字不假成功）
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_call_parser.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/chat_modes.dart';
import 'package:bridge_app/services/provider_router.dart';
import 'package:bridge_app/services/tool_call_capability.dart';

/// 按序吐回應的 mock（同 agent_loop_integration_test 手法）
class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  /// [A案止血 v2 2026-11-27] 模擬路由儀表（is_local 判定雲端/本地）
  final Map<String, dynamic> route;
  ScriptedLLMClient(this.script, {this.route = const {}});

  @override
  Map<String, dynamic> get lastRoute => route;

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    _seen.add(messages
        .map((m) => m['content'].toString())
        .join('\n'));
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }

  /// LLM 是否收過「精確格式範例」重試提示
  bool get sawPreciseFormatHint => _seen.any((c) => c.contains('唯一精確格式'));

  /// [A案止血 v2] LLM 是否收過升級版 few-shot nudge（含可整段抄的 slot_invoke 範例）
  bool get sawFewShotNudge =>
      _seen.any((c) => c.contains('逐字複製下面範例的結構') && c.contains('slot_invoke') && c.contains('compass_read'));
  final _seen = <String>[];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('ToolCallCapability 純函式', () {
    test('白名單外的本地模型（flutter_gemma/gemma/e4b）＝無 tool-call 能力', () {
      // 現行白名單為空（未驗證合格的本地模型），一律 false
      expect(ToolCallCapability.localModelSupportsToolCalling('flutter_gemma'),
          isFalse);
      expect(ToolCallCapability.localModelSupportsToolCalling('gemma-4-e4b-q4'),
          isFalse);
      expect(ToolCallCapability.localModelSupportsToolCalling('任何本地模型'),
          isFalse);
    });

    test('shouldSkipLocalForToolTrack：工具軌道×白名單外＝跳過；純聊天＝可本地',
        () {
      // agent_loop 型對話（工具軌道）→ 白名單外本地模型必跳過
      expect(
          ToolCallCapability.shouldSkipLocalForToolTrack(
              toolTrack: true, localModel: 'flutter_gemma'),
          isTrue);
      // 純聊天軌 → 本地合法（本地優先不變）
      expect(
          ToolCallCapability.shouldSkipLocalForToolTrack(
              toolTrack: false, localModel: 'flutter_gemma'),
          isFalse);
      // 白名單內模型（模擬未來合格者）→ 工具軌道也可用
      // （用空清單驗證邏輯分支：白名單命中即不跳過）
      expect(
          ToolCallCapability.shouldSkipLocalForToolTrack(
              toolTrack: true, localModel: 'gpt-5'),
          isTrue); // gpt 不是本地模型，此純函式只管本地；雲端由呼叫端走雲端路徑
    });
  });

  group('AgentToolCallParser.hasMalformedToolCallIntent', () {
    test('殘缺 compass_read 文字（病例原文形態）＝格式崩潰', () {
      // Blue 抓包形態：模型想呼叫 compass_read 但只輸出殘缺文字
      expect(
          AgentToolCallParser.hasMalformedToolCallIntent(
              '我來查看一下\ncompass_read { "topic": 記憶'),
          isTrue);
    });

    test('完整可解析的 tool call 不算崩潰（走正常路徑）', () {
      expect(
          AgentToolCallParser.hasMalformedToolCallIntent(
              '<<<tool_call>>>{"name":"compass_read","args":{}}<<<tool_call_end>>>'),
          isFalse);
    });

    test('純聊天文字（無工具名無骨架）不誤觸', () {
      expect(
          AgentToolCallParser.hasMalformedToolCallIntent('今天天氣不錯，適合曬太陽。'),
          isFalse);
    });
  });

  group('AgentLoop 防呆刀', () {
    test('本地軌：格式崩潰→重試一次附精確範例→再崩潰→誠實報錯（不假成功不死循環）',
        () async {
      await ChatModeService.instance.setMode('engineering');
      // 模擬無 tool-call 能力模型：兩次輸出殘缺 compass_read 文字
      // route 未記帳＋provider 未設＝保守按本地從嚴（連續 2 次上限）
      final llm = ScriptedLLMClient([
        '我來呼叫工具看看\ncompass_read {"topic": 記憶', // 第一次崩潰
        '還是我直接說\ncompass_read 結果', // 第二次仍崩潰
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry(),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '分析我們記憶系統的依賴關係',
      );
      // ① 第一次崩潰後必須重試且附精確格式範例
      expect(llm.sawPreciseFormatHint, isTrue,
          reason: '第一次格式崩潰應注入精確格式範例重試');
      // ② 再崩潰→誠實報錯切模型，不假成功
      expect(result.reply, contains('無法遵循工具呼叫格式'));
      // ③ [UI 誠實顯示 v2] 禁斷言「此模型不支援」（誤診話術退役）
      expect(result.reply, isNot(contains('此模型不支援')));
      // ④ 未燒完輪數、未崩潰死循環（LLM 呼叫次數被封頂在個位數）
      expect(llm.callIndex, lessThan(6));
      expect(result.hitTurnLimit, isFalse);
    });

    // ── [A案止血 v2 2026-11-27 Blue 令] 雲端模型放寬重試＋few-shot 升級 ──
    test('雲端軌：格式崩潰重試上限放寬 4 次，第 2 次起 nudge 附 few-shot 範例',
        () async {
      await ChatModeService.instance.setMode('engineering');
      // 15:35 病例重現：雲端 glm-5.3 思考模式——content 散文提到工具名
      final llm = ScriptedLLMClient(
        [
          '我來查一下 compass_read 看看依賴', // 崩潰 1 → 標準精確格式提示
          '再用 memory_search 查一次', // 崩潰 2 → 升級 few-shot nudge
          '根據 compass_read 的結果來看', // 崩潰 3 → 升級 few-shot nudge
          '最後用 terminal 確認', // 崩潰 4 → 達上限，誠實收場
        ],
        route: const {'is_local': false, 'provider': 'zhipu', 'model': 'glm-5.3'},
      );
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry(),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '分析我們Agent loop系統的依賴關係',
      );
      // ① 雲端模型不再連續 2 次判死刑——重試滿 4 次才收場
      expect(llm.callIndex, greaterThanOrEqualTo(4),
          reason: '雲端模型格式崩潰重試上限 2→4（A案止血）');
      // ② 第 2 次起 nudge 升級：含兩個逐字可抄 few-shot（compass_read＋slot_invoke）
      expect(llm.sawFewShotNudge, isTrue,
          reason: '雲端第 2 次起必須附完整工具清單+2 個可整段抄的範例');
      // ③ 收場文案誠實版：不含「此模型不支援」斷言
      expect(result.reply, isNot(contains('此模型不支援')));
      expect(result.reply, contains('已重試'));
      expect(result.reply, contains('再試一次'));
    });

    test('報錯文案回歸鎖：源碼兩處收場訊息皆不含「此模型不支援」（source-level）',
        () {
      final src =
          File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
      expect(src.contains('此模型不支援'), isFalse,
          reason: '誠實顯示令——斷言不可支援是誤診話術，已全數退役');
      expect(src.contains('_buildFormatFewShotNudge'), isTrue,
          reason: '雲端升級 nudge 存在（工具清單+few-shot）');
      expect(src.contains('_formatCrashRouteIsCloud'), isTrue,
          reason: '雲端/本地分流判定存在——本地從嚴 2 次不變');
    });

    test('工具軌道（主迴圈）运行中 requireToolCapable 旗標開啟', () async {
      await ChatModeService.instance.setMode('engineering');
      ProviderRouter.instance.requireToolCapable = false;
      final llm = ScriptedLLMClient(['好的，收到。']);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry(),
        llmClient: llm,
      );
      await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我分析系統',
      );
      // 走到主迴圈＝工具軌道，旗標必須為 true
      expect(ProviderRouter.instance.requireToolCapable, isTrue);
    });
  });
}
