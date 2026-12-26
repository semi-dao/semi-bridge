// dormant_tools_test.dart
// [幽靈收編第一步 2026-12-26 工具面止血] 三項驗收鎖：
//
// (a) 六組零流量工具默認不出現在配備清單（topToolsFor／active／toPromptSection）
// (b) 顯式喚醒後出現（tool_help 點名／topToolsFor includeDormant）
// (c) 指引文案不含 compass_toolseek 指令＋原生 schema 型別讀 paramSpecs
//
// 帳本證據：causal_ledger 12-10→12-26 共 973 筆，六組工具 0 筆。
// 鐵則：handler 不刪——每組都要驗 get() 拿得到、execute 可呼叫。

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/tool_seek_tool.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';

void main() {
  AgentToolRegistry build() => AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );

  /// 六組代表工具（每組取一把＋自修補系兩把全驗）。
  const ghostSamples = [
    'app_look', // 開光系
    'swarm_open', // 蜂群系
    'decision_propose', // 決策卡
    'video_download', // 多媒體系
    'patch_source_file', // 自修補系
    'restart_app', // 自修補系
  ];

  /// 有流量的兄弟工具——不得被誤標休眠。
  const liveSiblings = [
    'ui_get_state', // 1 筆（12-10）
    'ui_navigate', // 1 筆（12-10）
    'read_source_file', // 2 筆
    'run_terminal', // 28 筆
    'read_app_log', // 有流量
    'web_search',
    'tool_help',
    'compass_toolseek',
  ];

  group('(a) 六組幽靈默認不進配備清單', () {
    test('DormantToolGroups 六組齊備、與帳本零流量名單一致', () {
      expect(DormantToolGroups.groups.keys, [
        '開光系',
        '蜂群系',
        '決策卡',
        '瀏覽器系',
        '多媒體系',
        '自修補系',
      ]);
      expect(DormantToolGroups.names, containsAll(ghostSamples));
      // 3（開光）+7（蜂群）+3（決策卡）+3（瀏覽器）+5（多媒體）+2（自修補）
      expect(DormantToolGroups.names.length, 23);
      // 活工具不在休眠表
      for (final n in liveSiblings) {
        expect(DormantToolGroups.names, isNot(contains(n)),
            reason: '$n 有帳本流量，不得標休眠');
      }
    });

    test('withDefaults 後：六組全部 isDormant，active 列表不含', () {
      final registry = build();
      for (final n in ghostSamples) {
        expect(registry.has(n), isTrue, reason: '$n handler 必須保留');
        expect(registry.isDormant(n), isTrue, reason: '$n 應標休眠');
        expect(registry.active.map((t) => t.name), isNot(contains(n)));
        expect(registry.dormantTools.map((t) => t.name), contains(n));
      }
      // 瀏覽器系：沒接線時本來就不在 registry（條件死）——標記安靜跳過不炸
      expect(registry.isDormant('browser_navigate'),
          registry.has('browser_navigate'));
    });

    test('活工具不被誤標：active 列表仍含', () {
      final registry = build();
      for (final n in liveSiblings) {
        expect(registry.active.map((t) => t.name), contains(n),
            reason: '$n 必須活躍');
        expect(registry.isDormant(n), isFalse);
      }
    });

    test('topToolsFor 默認只從活躍面選——窮舉多個意圖都不含幽靈', () async {
      final registry = build();
      final seek = CompassToolSeekTool(registry);
      final intents = [
        '看看 App 畫面',
        '開蜂群作戰',
        '提案決策卡',
        '下載影片並轉錄音訊',
        '修改程式碼並重啟 App',
        '放一個節點到畫布',
        '查記憶',
        '搜尋網路',
      ];
      for (final intent in intents) {
        final kit = await seek.topToolsFor(intent);
        for (final t in kit) {
          expect(registry.isDormant(t.name), isFalse,
              reason: '意圖「$intent」配備到休眠工具 ${t.name}');
        }
      }
    });

    test('all 長度不變（handler 全保留）＝active + dormant', () {
      final registry = build();
      expect(registry.all.length, registry.active.length + registry.dormantTools.length);
      expect(registry.all.length, greaterThanOrEqualTo(12));
    });
  });

  group('(b) 顯式喚醒後出現', () {
    test('tool_help 點名休眠工具 → 回完整用法＋喚醒＋進 active', () async {
      final registry = build();
      final help = registry.get('tool_help')!;
      expect(registry.isDormant('decision_propose'), isTrue);

      final r = await help.execute({'tool_name': 'decision_propose'});
      expect(r.success, isTrue);
      expect(r.content, contains('### decision_propose'));
      expect(r.content, contains('已為你喚醒'));
      expect(registry.isDormant('decision_propose'), isFalse);
      expect(registry.active.map((t) => t.name), contains('decision_propose'));
    });

    test('tool_help 清單文案：活躍全列＋休眠另標一行（不假裝不存在）', () async {
      final registry = build();
      final help = registry.get('tool_help')!;
      final r = await help.execute({'tool_name': ''});
      expect(r.success, isFalse);
      expect(r.content, contains('web_search'));
      expect(r.content, contains('休眠'));
      expect(r.content, contains('restart_app'));
    });

    test('topToolsFor(includeDormant: true) 可選到休眠工具並喚醒', () async {
      final registry = build();
      final seek = CompassToolSeekTool(registry);
      final kit = await seek.topToolsFor('restart_app 重新啟動 App',
          includeDormant: true);
      expect(kit, isNotEmpty);
      // 關鍵字 fallback／向量任一命中：restart_app 必在 top1（名稱逐字匹配）
      expect(kit.first.name, 'restart_app');
      expect(registry.isDormant('restart_app'), isFalse);
    });

    test('喚醒後 toPromptSection 列出它', () async {
      final registry = build();
      expect(registry.toPromptSection(), isNot(contains('restart_app')));
      registry.wakeDormant('restart_app');
      expect(registry.toPromptSection(), contains('restart_app'));
    });
  });

  group('(c) 誠實指引＋原生 schema 型別', () {
    test('toPromptSection 不含 compass_toolseek 指令、不含已拔除 canvas_place', () {
      final prompt = build().toPromptSection();
      expect(prompt, isNot(contains('先呼叫 compass_toolseek')));
      expect(prompt, isNot(contains('你不預載工具清單')));
      expect(prompt, isNot(contains('常用快捷')));
      expect(prompt, isNot(contains('canvas_place')));
      expect(prompt, contains('〔需要工具〕'));
      expect(prompt, contains('tool_help'));
    });

    test('buildNativeToolSchema：型別讀 paramSpecs（number 不再硬寫 string）', () {
      final registry = build();
      final addNode = registry.get('canvas_add_node');
      if (addNode == null) {
        // 沒接 mcpCanvasExecutor 的測試環境——用本地假工具驗映射
        final t = _TypedTool();
        final schema = AgentLoop.buildNativeToolSchema([t]);
        final props = schema.first['function']['parameters']['properties']
            as Map<String, dynamic>;
        expect(props['x']['type'], 'number');
        expect(props['flag']['type'], 'boolean');
        expect(props['label']['type'], 'string'); // 預設
        expect(
          schema.first['function']['parameters']['required'],
          ['label'],
        );
        return;
      }
      final schema = AgentLoop.buildNativeToolSchema([addNode]);
      final props = schema.first['function']['parameters']['properties']
          as Map<String, dynamic>;
      expect(props['x']['type'], 'number');
      expect(props['y']['type'], 'number');
      expect(props['title']['type'], 'string');
    });

    test('AgentToolParamSpec.type 預設 string（既有工具零改動）', () {
      const ps = AgentToolParamSpec(name: 'q', description: 'd');
      expect(ps.jsonType, 'string');
    });
  });

  group('handler 保留證據（每組 get() 拿得到、execute 不炸）', () {
    test('六組代表工具 execute 回 AgentToolResult（成功或誠實失敗，不 throw）',
        () async {
      final registry = build();
      for (final n in ghostSamples) {
        final tool = registry.get(n);
        expect(tool, isNotNull, reason: '$n handler 遺失');
        final r = await tool!.execute(const {});
        expect(r, isA<AgentToolResult>(), reason: '$n execute 未回結果');
        // 沒帶必填參數 → 誠實失敗（寧紅字不假成功），不是 throw
        expect(r.content, isNotEmpty);
      }
    });
  });
}

class _TypedTool extends AgentTool {
  @override
  String get name => 'typed_probe';

  @override
  String get description => '型別映射探針';

  @override
  List<AgentToolParamSpec> get paramSpecs => const [
        AgentToolParamSpec(name: 'label', description: 'l', required: true),
        AgentToolParamSpec(name: 'x', description: 'x', type: 'number'),
        AgentToolParamSpec(name: 'flag', description: 'f', type: 'boolean'),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async =>
      AgentToolResult.success('ok');
}
