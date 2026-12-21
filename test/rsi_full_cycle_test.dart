// RSI 遞迴自我成長全鏈一輪驗收：emit→digest→lesson卡→activeLessons→prompt注入
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/growth/growth_ledger.dart';
import 'package:bridge_app/services/growth/growth_engine.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    LifeTreeStore.dbPathOverride = '/tmp/rsi_cycle_tree.db';
    GrowthLedger.dbPathOverride = '/tmp/rsi_cycle_ledger.db';
    GrowthLedger.instance.initialize();
    for (final f in ['/tmp/rsi_cycle_tree.db', '/tmp/rsi_cycle_ledger.db']) {
      if (File(f).existsSync()) File(f).deleteSync();
    }
  });
  test('全鏈：失敗事件→消化→教訓卡→activeLessons→prompt 注入', () {
    // 0) 明確 initialize（fail-open 語意：未啟動=未啟用）
    GrowthLedger.instance.initialize();
    // 1) emit 5 筆同工具失敗（門檻=5）
    for (var i = 0; i < 5; i++) {
      GrowthLedger.instance.emit(
        sourceOrgan: 'test_scout',
        sourceRef: 'case_$i',
        kind: 'tool_failure',
        payload: {'tool': 'canvas_add_diagram', 'n': i},
      );
    }
    final pending = GrowthLedger.instance.undigested(kind: 'tool_failure');
    expect(pending.length, 5, reason: 'emit 落帳');
    // 2) 消化
    final actions = GrowthEngine.instance.digestTick();
    expect(actions, greaterThan(0), reason: '消化輪有動作');
    // 3) 教訓卡存在且 decision=maintain（自動裁決）
    final dreams = LifeTreeStore.instance.recentDreams(limit: 20);
    final lesson = dreams.firstWhere(
      (d) => d.conclusion.contains('canvas_add_diagram'),
      orElse: () => throw StateError('教訓卡沒長出來'),
    );
    expect(lesson.decision, 'maintain');
    // 4) activeLessons 帶上它（夢的藥注入通道）
    final active = LifeTreeStore.instance.activeLessons();
    expect(active.any((d) => d.id == lesson.id), isTrue,
        reason: '教訓卡入 activeLessons（會被 prompt 注入）');
    // 5) prompt builder 真的注入（終點：下一輪模型看得到）
    final prompt = AgentLoopPromptBuilder.build(
      companionPersona: '小橘',
      toolRegistry: AgentToolRegistry(),
    );
    expect(prompt.contains(lesson.conclusion.substring(0, 20)), isTrue,
        reason: '夢的藥段出現在 prompt');
    // 6) 佇列已銷帳（不重複消化）
    expect(GrowthLedger.instance.undigested(kind: 'tool_failure').length, 0);
  });
}
