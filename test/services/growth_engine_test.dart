// growth_engine_test.dart
// [RSI P0 2026-11-27 Task 0.1] fork→branch 鏡像回歸鎖。
// 驗證：未鏡像 fork 帳 → 長枝；冪等（重跑不重複）；同教訓查重（v1.1 修訂5）；
// 非 fork 工具不入鏡像；fail-open（LifeTree 掛了不炸呼叫端）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/causal/causal_fork_service.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';
import 'package:bridge_app/services/growth/growth_engine.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';

void main() {
  late Directory tmp;
  late String causalPath;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('growth_engine');
    causalPath = '${tmp.path}/causal_ledger.db';
    LifeTreeStore.dbPathOverride = causalPath; // 同庫（與真環境同規）
    CausalLedger.instance.resetForTest();
    await CausalLedger.instance.initialize(dbPath: causalPath);
  });

  tearDown(() async {
    CausalForkService.onForkRecorded = null;
    CausalLedger.instance.resetForTest();
    LifeTreeStore.instance.dispose();
    LifeTreeStore.dbPathOverride = null;
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  void writeFork(String intervention, {String outcome = '[分叉差異] nodes +1'}) {
    CausalLedger.instance.record(CausalEntry(
      toolName: 'causal_fork',
      intervention: intervention,
      contextDigest: 'L4 狀態分叉：測試',
      observedOutcome: outcome,
      success: true,
      at: DateTime.now(),
    ));
  }

  test('未鏡像 fork 帳 → 鏡像長枝（镜像率脫零）', () {
    writeFork('do: addNode(text, 300, 400)');
    writeFork('do: removeNode(n2)');
    final n = GrowthEngine.instance.mirrorUnmirroredForks();
    expect(n, 2);
    final snap = LifeTreeStore.instance.snapshot();
    expect(snap['thoughtBranches'], 2);
  });

  test('冪等：重跑不重複長枝', () {
    writeFork('do: addNode(text, 1, 2)');
    expect(GrowthEngine.instance.mirrorUnmirroredForks(), 1);
    expect(GrowthEngine.instance.mirrorUnmirroredForks(), 0,
        reason: 'ledgerId 冪等——第二輪零新枝');
    expect(LifeTreeStore.instance.snapshot()['thoughtBranches'], 1);
  });

  test('查重（v1.1 修訂5）：同教訓前綴不重複長枝', () {
    // 兩筆不同 ledger 帳但教訓前 40 字相同 → 只長 1 枝
    writeFork('do: 把 K1 閾值改成每個 companion 獨立');
    writeFork('do: 把 K1 閾值改成每個 companion 獨立');
    final n = GrowthEngine.instance.mirrorUnmirroredForks();
    expect(n, 1, reason: '同教訓不重複長枝');
  });

  test('非 fork 工具不入鏡像', () {
    CausalLedger.instance.record(CausalEntry(
      toolName: 'canvas_add_node',
      intervention: 'do: canvas_add_node',
      contextDigest: 'x',
      observedOutcome: '[成功] ok',
      success: true,
      at: DateTime.now(),
    ));
    expect(GrowthEngine.instance.mirrorUnmirroredForks(), 0);
  });

  test('emit 接縫：run() 記帳後 onForkRecorded 觸發（fail-open 不炸）', () async {
    var fired = 0;
    CausalForkService.onForkRecorded = (_) => fired++;
    final world = {'nodes': <Map<String, dynamic>>[]};
    await CausalForkService.instance.run(
      intervention: 'do: emit test',
      baselineDescription: 'emit 測試',
      getState: () async => world,
      intervene: () async => {
        'nodes': [
          ...world['nodes'] as List,
          {'id': 'emit1'}
        ]
      },
      restore: (_) async {},
    );
    expect(fired, 1);
  });

  test('emit 接縫：鉤子拋炸不影響分叉本體（fail-open）', () async {
    CausalForkService.onForkRecorded =
        (_) => throw StateError('鏡像炸了');
    final world = {'nodes': <Map<String, dynamic>>[]};
    final fd = await CausalForkService.instance.run(
      intervention: 'do: bomb hook',
      baselineDescription: '炸彈鉤子',
      getState: () async => world,
      intervene: () async => {
        'nodes': [
          ...world['nodes'] as List,
          {'id': 'b1'}
        ]
      },
      restore: (_) async {},
    );
    expect(fd.diverged, isTrue, reason: '鏡像失敗不毀分叉');
  });
}
