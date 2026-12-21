// sop_runner_test.dart
// [SOP.md 刀② 60分檔 2026-12-10] SopRunner 序盤器測試——切片1
//
// 覆蓋（開工令§四 驗收）：
//   1. 執行順序斷言（DAG 不誤序）——shipping 線性鏈 prepare→pack→signoff
//      →ship→archive；自造鑽石 DAG 驗層級序
//   2. 工具不存在 → 該 unit 紅字失敗（不假成功），下游標 blocked 不硬跑
//   3. 未宣告 tool: 行的 unit → 誠實失敗（負面照報§五-1）
//   4. 執行接縫注入式（fake seam 不真跑工具、可斷言呼叫序）
//   5. run.yaml current_unit 續跑——已過單元不重跑
//   6. 環 DAG → 誠實 failed 不誤序
//   7. shouldProposeStart 仍是 100 分檔佔位（誠實 UnimplementedError）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:bridge_app/services/sop/sop_runner.dart';

/// 假接縫——記錄呼叫序，模擬成功/指定失敗（不真跑任何工具）。
class FakeSeam extends SopUnitSeam {
  @override
  String get seamName => 'FakeSeam';

  final List<String> calls = [];
  final Set<String> failUnits;
  FakeSeam({this.failUnits = const {}});

  @override
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs = const {},
  }) async {
    calls.add(unit.id);
    if (failUnits.contains(unit.id)) {
      return SopUnitRunResult(
        unitId: unit.id,
        success: false,
        symbol: 'x',
        output: '',
        error: '模擬失敗',
      );
    }
    return SopUnitRunResult(
      unitId: unit.id,
      success: true,
      symbol: '+',
      output: '${unit.id} 產出',
    );
  }
}

/// 空 registry 接縫——工具通道裡什麼都沒有（驗「未宣告工具」路徑）。
class EmptySeam extends SopUnitSeam {
  @override
  String get seamName => 'EmptyRegistry';

  final List<String> calls = [];
  final List<String> errors = [];

  @override
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs = const {},
  }) async {
    calls.add(unit.id);
    final r = SopUnitRunResult(
      unitId: unit.id,
      success: false,
      symbol: 'x',
      output: '',
      error: 'unit「${unit.id}」未宣告對應工具——不假成功',
    );
    errors.add(r.error!);
    return r;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixtureRoot = '${Directory.current.path}/test/fixtures/sop';

  late EntityGraphService graph;

  setUp(() async {
    graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
  });

  group('SopRunner — DAG 就緒集與執行順序', () {
    test('shipping 線性鏈：執行到 signoff gate 停車（未注入 decider）', () async {
      // fixture 的 run.yaml 是 interrupted 續跑態（prepare/pack 已跑過）——
      // 乾淨跑法先剝掉 run.yaml（副本，絕不改 fixture 正本）
      final tmp = await Directory.systemTemp.createTemp('sop_fresh');
      await _copyDir(
          Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
      await File('${tmp.path}/sop/run.yaml').delete();
      final contract = await SopFolderParser.parse('${tmp.path}/sop');

      final seam = FakeSeam();
      final runner = SopRunner(seam: seam);

      final outcome = await runner.runUnits(contract, graph);

      expect(outcome.status, 'paused_at_gate');
      expect(outcome.pausedAtUnitId, 'signoff');
      // gate 前的 unit 按拓撲序跑
      expect(seam.calls, ['prepare', 'pack']);
      await tmp.delete(recursive: true);
    });

    test('DAG 分層：鑽石 a→(b,c)→d 層級序正確', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_diamond');
      await File('${tmp.path}/m.sop.md').writeAsString('''
---
name: diamond
---

### a — 開始
- outputs: oa

### b — 左
- inputs: oa
- outputs: ob

### c — 右
- inputs: oa
- outputs: oc

### d — 匯
- inputs: ob, oc
''');
      final contract = await SopFolderParser.parse(tmp.path);
      final dag = SopRunner.analyzeDag(contract);

      expect(dag.hasCycle, isFalse);
      expect(dag.levels.length, 3, reason: 'a / (b,c) / d 三層');
      expect(dag.levels[0], ['a']);
      expect(dag.levels[1], ['b', 'c'], reason: '同層穩定序（字典序）');
      expect(dag.levels[2], ['d']);
      expect(dag.flatOrder, ['a', 'b', 'c', 'd']);
      await tmp.delete(recursive: true);
    });

    test('執行順序不誤序：下游永遠在所有上游之後', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_order');
      await File('${tmp.path}/m.sop.md').writeAsString('''
---
name: order
---

### z1 — 晚跑
- inputs: a_out
- outputs: z_out

### a1 — 早跑
- outputs: a_out

### m1 — 中間
- inputs: a_out
- outputs: m_out

### z2 — 最晚
- inputs: z_out, m_out
''');
      final contract = await SopFolderParser.parse(tmp.path);
      final seam = FakeSeam();
      final runner = SopRunner(seam: seam);

      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'complete');

      final pos = {
        for (var i = 0; i < seam.calls.length; i++) seam.calls[i]: i,
      };
      expect(pos['a1']!, lessThan(pos['m1']!));
      expect(pos['a1']!, lessThan(pos['z1']!));
      expect(pos['m1']!, lessThan(pos['z2']!));
      expect(pos['z1']!, lessThan(pos['z2']!));
      await tmp.delete(recursive: true);
    });
  });

  group('SopRunner — 負面照報（工具不存在／未宣告）', () {
    test('unit 未宣告 tool: 行 → 紅字失敗、下游 blocked 不硬跑', () async {
      // 剝 run.yaml 的乾淨副本（fixture 是續跑態會跳過 prepare）
      final tmp = await Directory.systemTemp.createTemp('sop_nodecl');
      await _copyDir(
          Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
      await File('${tmp.path}/sop/run.yaml').delete();
      final contract = await SopFolderParser.parse('${tmp.path}/sop');

      final seam = EmptySeam();
      final blockedCalls = <String>[];
      final runner = SopRunner(
        seam: seam,
        onProgress: (unitId, status) {
          if (status == 'blocked') blockedCalls.add(unitId);
        },
      );

      final outcome = await runner.runUnits(contract, graph);

      // prepare 沒 tool: 行 → 第一個 unit 就紅字失敗 → 下游全 blocked
      expect(outcome.status, 'failed');
      expect(seam.calls, ['prepare'], reason: '失敗後其餘單元不硬跑');
      expect(blockedCalls, ['pack', 'signoff', 'ship', 'archive'],
          reason: '下游全部標 blocked');
      expect(seam.errors.first, contains('未宣告對應工具'));
      await tmp.delete(recursive: true);
    });

    test('工具執行失敗 → 失敗 unit 後下游 blocked（不硬跑、不假成功）', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_fail');
      await File('${tmp.path}/m.sop.md').writeAsString('''
---
name: failchain
---

### a — ok
- outputs: oa

### b — 爆
- inputs: oa
- outputs: ob

### c — 被擋
- inputs: ob
''');
      final contract = await SopFolderParser.parse(tmp.path);
      final seam = FakeSeam(failUnits: {'b'});
      final blockedCalls = <String>[];
      final runner = SopRunner(
        seam: seam,
        onProgress: (unitId, status) {
          if (status == 'blocked') blockedCalls.add(unitId);
        },
      );

      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'failed');
      expect(seam.calls, ['a', 'b'], reason: 'c 被擋，沒有跑');
      expect(blockedCalls, ['c'], reason: 'c 標 blocked');
      await tmp.delete(recursive: true);
    });

    test('環 DAG → 誠實 failed（不誤序不假成功）', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_cycle');
      await File('${tmp.path}/m.sop.md').writeAsString('''
---
name: cycle
---

### a — 環
- inputs: ob
- outputs: oa

### b — 環
- inputs: oa
- outputs: ob
''');
      final contract = await SopFolderParser.parse(tmp.path);
      final dag = SopRunner.analyzeDag(contract);
      expect(dag.hasCycle, isTrue);

      final seam = FakeSeam();
      final runner = SopRunner(seam: seam);
      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'failed');
      expect(seam.calls, isEmpty);
      await tmp.delete(recursive: true);
    });
  });

  group('SopRunner — 續跑與佔位誠實', () {
    test('run.yaml current_unit 續跑：已過單元不重跑', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_resume');
      await File('${tmp.path}/m.sop.md').writeAsString('''
---
name: resume
---

### a — 已跑
- outputs: oa

### b — 續跑起點
- inputs: oa
- outputs: ob

### c — 尾
- inputs: ob
''');
      await File('${tmp.path}/run.yaml')
          .writeAsString('status: paused\ncurrent_unit: b');
      final contract = await SopFolderParser.parse(tmp.path);
      final seam = FakeSeam();
      final runner = SopRunner(seam: seam);

      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'complete');
      expect(seam.calls, ['b', 'c'],
          reason: 'a 已跑過（current_unit=b 之前）不重跑');
      await tmp.delete(recursive: true);
    });

    test('shouldProposeStart 仍是 100 分檔佔位（誠實 UnimplementedError）', () async {
      final runner = SopRunner(seam: FakeSeam());
      await expectLater(
        runner.shouldProposeStart('/tmp/x', '出貨'),
        throwsA(isA<UnimplementedError>()),
      );
    });

    test('appendTrail 未注入 trailSink → 誠實 StateError（針孔是切片3）', () async {
      final runner = SopRunner(seam: FakeSeam());
      expect(
        () => runner.appendTrail('/tmp/x', 'a', '+'),
        throwsA(isA<StateError>()),
      );
    });
  });
}

Future<void> _copyDir(Directory src, Directory dest) async {
  await dest.create(recursive: true);
  for (final e in src.listSync(followLinks: false)) {
    if (e is File) {
      await File('${dest.path}/${e.uri.pathSegments.last}')
          .writeAsBytes(await e.readAsBytes());
    } else if (e is Directory) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      await _copyDir(e, Directory('${dest.path}/$name'));
    }
  }
}
