/// [第二刀 2026-11-27 Blue 拍板] 羅盤精靈提權畫圖表工具——回歸鎖
///
/// 設計：畫圖決策權交羅盤精靈（本地確定性詞表判定），agent 不用自己
/// 判斷「何時該畫圖」。每輪 userMessage 進精靈視覺結構性判定，命中→
/// 畫圖表工具卡提權（canvas_add_diagram 完整用法＋醒目 promptHint 注入）。
///
/// 鎖四件事：
/// 1. 精靈判定命中 → 工具卡提權＋promptHint 注入 LLM prompt
/// 2. 寬鬆詞表覆蓋 _analysisIntent 沒蓋的句式（「把這攤開來看」
///    「這中間的關係是什麼」——舊詞表追不到的新句式）
/// 3. 精靈 fail-open——異常輸入回未命中不擲例外（照舊走詞表，零回歸）
/// 4. 純聊天零誤觸——不命中→零注入（不該看到半個精靈提示）
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/chat_modes.dart';
import 'package:bridge_app/services/compass/spirit_diagram_judge.dart';

/// 按序吐回應的 mock，記錄每次收到的 prompt（偵測提權注入是否落地）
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

  /// LLM 是否收過精靈的醒目 promptHint
  bool get sawSpiritHint => _seen.any((c) => c.contains('本輪適合畫結構圖'));

  /// LLM 是否收過 canvas_add_diagram 的完整參數說明（提權=補完整用法）
  bool get sawDiagramToolBoost =>
      _seen.any((c) => c.contains('### canvas_add_diagram'));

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

AgentLoop _loopWith(ScriptedLLMClient llm) => AgentLoop(
      toolRegistry: AgentToolRegistry()
        ..register(_EchoTool('alpha'))
        ..register(_EchoTool('canvas_add_diagram')),
      llmClient: llm,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async {
    // 非 chat 模式（taskModeActive）→ 不走對話直通道，進主迴圈
    // （精靈提權掛縫在 _runInner 內，只管主迴圈）
    await ChatModeService.instance.setMode('engineering');
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('第二刀 精靈提權畫圖表工具', () {
    test('① 精靈判定命中 → 工具卡提權（完整用法）＋promptHint 醒目注入',
        () async {
      final llm = ScriptedLLMClient([
        '看完了，收工。[[TASK_DONE]]',
      ]);
      final result = await _loopWith(llm).run(
        systemPrompt: '你是測試助手。',
        userMessage: '分析我們記憶系統的依賴關係',
        maxTurns: 5,
      );
      expect(llm.sawSpiritHint, isTrue,
          reason: '命中分析意圖→精靈醒目提示必須注入 LLM prompt');
      expect(llm.sawDiagramToolBoost, isTrue,
          reason: '提權=canvas_add_diagram 完整參數說明補進 prompt');
      expect(result.turns, isNotEmpty);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('② 寬鬆詞表覆蓋舊 _analysisIntent 追不到的句式', () {
      // Blue 點名的兩個病例句式：舊詞表（動詞×名詞搭配）零命中，
      // 精靈寬鬆判定（名詞/動詞獨立命中）必須接住
      expect(SpiritDiagramJudge.judge('這中間的關係是什麼').shouldDraw, isTrue,
          reason: '「關係」獨立命中——舊詞表要「分析」動詞搭配才觸發');
      expect(SpiritDiagramJudge.judge('把這攤開來看').shouldDraw, isTrue,
          reason: '「攤開」結構動詞獨立命中——舊詞表根本沒這詞');
      // 舊詞表已覆蓋的句式，精靈同樣必須覆蓋（寬鬆是超集）
      expect(
          SpiritDiagramJudge.judge('分析我們記憶系統的依賴關係').shouldDraw,
          isTrue);
      expect(SpiritDiagramJudge.judge('幫我畫一張架構圖').shouldDraw, isTrue);
      expect(SpiritDiagramJudge.judge('把系統演進的狀態梳理一下').shouldDraw,
          isTrue);
    });

    test('③ 精靈 fail-open——異常輸入回未命中不擲例外', () {
      // 判定純函數：邊界輸入（空/空白/超短）一律「未命中」而非 crash——
      // 掛了＝照舊走 _analysisIntent 詞表，零回歸
      expect(SpiritDiagramJudge.judge('').shouldDraw, isFalse);
      expect(SpiritDiagramJudge.judge('   \n  ').shouldDraw, isFalse);
      expect(SpiritDiagramJudge.judge('嗯').shouldDraw, isFalse);
      expect(SpiritDiagramJudge.judge('？！…').shouldDraw, isFalse);
      // 空判定＝零注入（promptHint 恆 null）
      expect(SpiritDiagramJudge.judge('早安').promptHint, isNull);
    });

    test('④ 純聊天零誤觸——不命中→prompt 零注入', () async {
      final llm = ScriptedLLMClient([
        '今天天氣不錯，適合曬太陽。[[TASK_DONE]]',
      ]);
      await _loopWith(llm).run(
        systemPrompt: '你是測試助手。',
        userMessage: '今天天氣不錯啊，適合曬太陽',
        maxTurns: 5,
      );
      expect(llm.sawSpiritHint, isFalse,
          reason: '純聊天零提權——Blue 令：平常聊天不能被硬來');
      expect(llm.sawDiagramToolBoost, isFalse);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
