/// [刀二 畫布開案紀律 2026-11-30 Blue 令] 回歸鎖
///
/// 病例（模擬真人測試）：41 顆節點全擠 canvas_id='default'、做完工作
/// 從不存檔（canvases.json 空陣列＝未存檔態）、對話與畫布對話框不同步。
///
/// 鎖三件事：
/// 1. canvas_create / canvas_save 已登記進 AgentToolRegistry（工具面）
/// 2. 兩工具 execute 收據誠實——回傳 canvasId / 缺 canvasId 即紅字
/// 3. system prompt 靜態區含「畫布開案三紀律」段（指令面）
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/mcp_canvas_tools.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';

/// 最小 McpCanvasExecutor——只實作本測試經過的路徑，其餘 noSuchMethod 兜底
/// （照 canvas_diagram_tools_test._FakeExec 樣板）
class _FakeExecutor implements McpCanvasExecutor {
  _FakeExecutor({this.createResult = const {'canvasId': 'canvas-test-1', 'title': 't'},
                 this.saveResult = const {'canvasId': 'canvas-test-2', 'title': 's'}});
  final Map<String, dynamic> createResult;
  final Map<String, dynamic> saveResult;
  String? lastCreateTitle;
  int saveCalls = 0;

  @override
  Future<Map<String, dynamic>> createCanvas(String title) async {
    lastCreateTitle = title;
    return createResult;
  }

  @override
  Future<Map<String, dynamic>> saveCanvas() async {
    saveCalls++;
    return saveResult;
  }

  @override
  noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('刀二 畫布開案紀律 — 工具註冊', () {
    test('canvas_create / canvas_save 在 withDefaults 工具面登記（帶 executor）', () {
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
        mcpCanvasExecutor: _FakeExecutor(),
      );
      expect(registry.has('canvas_create'), isTrue,
          reason: 'canvas_create 未登記——agent 無法開新畫布（41 節點擠 default 病根）');
      expect(registry.has('canvas_save'), isTrue,
          reason: 'canvas_save 未登記——畫布工作不會落 canvases.json');
    });

    test('無 executor 時兩工具不出場（與其餘 canvas 工具同進退）', () {
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      expect(registry.has('canvas_create'), isFalse);
      expect(registry.has('canvas_save'), isFalse);
    });
  });

  group('刀二 畫布開案紀律 — 收據誠實', () {
    test('canvas_create 成功收據含 canvasId＋title，title 空白走預設名', () async {
      final exec = _FakeExecutor();
      final r = await CanvasCreateTool(exec).execute({'title': '  '});
      expect(r.success, isTrue);
      expect(exec.lastCreateTitle, '未命名畫布');
      expect(r.content ?? '', contains('canvas-test-1'));
    });

    test('canvas_create 未回 canvasId＝紅字失敗（不假成功）', () async {
      final exec = _FakeExecutor(createResult: const {'title': 't'});
      final r = await CanvasCreateTool(exec).execute({'title': '案A'});
      expect(r.success, isFalse);
      expect(r.content ?? '', contains('canvasId'));
    });

    test('canvas_save 成功收據含 canvasId；未回 id＝紅字', () async {
      final ok = await CanvasSaveTool(_FakeExecutor()).execute({});
      expect(ok.success, isTrue);
      expect(ok.content ?? '', contains('canvas-test-2'));

      final bad = await CanvasSaveTool(_FakeExecutor(saveResult: const {})).execute({});
      expect(bad.success, isFalse);
    });
  });

  group('刀二 畫布開案三紀律 — prompt 靜態區', () {
    test('system prompt 含「畫布開案三紀律」段與三條指令', () {
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      final prompt = AgentLoopPromptBuilder.build(toolRegistry: registry);
      expect(prompt, contains('畫布開案三紀律'));
      // 三條紀律的動作字（指令式措辭——建議式零約束力病例史）
      expect(prompt, contains('canvas_create'));
      expect(prompt, contains('canvas_save'));
      expect(prompt, contains('canvas_send_chat'));
    });

    test('三紀律段在「你的畫布能力」段之後（閱讀順序=能力→紀律）', () {
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      final prompt = AgentLoopPromptBuilder.build(toolRegistry: registry);
      final ability = prompt.indexOf('你的畫布能力');
      final discipline = prompt.indexOf('畫布開案三紀律');
      expect(ability, greaterThan(-1));
      expect(discipline, greaterThan(ability));
    });
  });

  group('刀一 案卷編號制 — Bundle ID 生成規則', () {
    test('拉丁標題→CASE-MMDD-slug', () {
      final id = makeCanvasCaseId('Relationship Map 2026',
          now: DateTime(2026, 11, 30));
      expect(id, 'CASE-1130-relationship-map-2026');
    });

    test('全非拉丁標題→時間戳後綴（不鑄空 slug）', () {
      final id = makeCanvasCaseId('關係圖', now: DateTime(2026, 11, 30));
      expect(id, startsWith('CASE-1130-x'));
    });

    test('既有案卷碼原样抽取（大写化），無則 null', () {
      expect(extractCanvasCaseId('那包攤開 case-1130-k1-deep'),
          'CASE-1130-K1-DEEP');
      expect(extractCanvasCaseId('普通標題'), isNull);
    });
  });
}
