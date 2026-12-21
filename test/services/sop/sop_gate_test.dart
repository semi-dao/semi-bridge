// sop_gate_test.dart
// [SOP.md 刀② 60分檔 2026-12-10] gate→DecisionCard 三徑測試——切片2
//
// 覆蓋（開工令§三 + §四驗收「gate 攔斷言」）：
//   1. 停車徑：runner 跑到 gate → 開拍板卡 → paused_at_gate 停在該 unit
//   2. 續跑徑：decider 拍板通過 → gate unit 執行、後續單元照跑
//   3. 擱置徑：decider 拒絕 → 停在該 unit、trail 記 '!'、卡存在
//   4. requireAuth 預設 false（開工令§三：SOP gate 卡非敏感操作）
//   5. 冪等：同 gate 重複停車不重開第二張卡（DecisionCardStore 去重）
//   6. gate 卡走既有 decision_cards 查得到（零平行真相源）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/compass/decision_card_store.dart';
import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:bridge_app/services/sop/sop_gate.dart';
import 'package:bridge_app/services/sop/sop_runner.dart';

import 'sop_runner_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixtureRoot = '${Directory.current.path}/test/fixtures/sop';

  late EntityGraphService graph;
  late DecisionCardStore store;
  late SopGateFlow flow;
  late Directory tmp;
  late SopContract contract;

  setUp(() async {
    graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
    store = DecisionCardStore.instance;
    final dbDir =
        await Directory.systemTemp.createTemp('sop_gate_db');
    await store.reopenForTest('${dbDir.path}/dc.db');
    flow = SopGateFlow(store: store);

    // 乾淨跑副本（剝 run.yaml——fixture 是續跑態）
    tmp = await Directory.systemTemp.createTemp('sop_gate_flow');
    await copyDir(
        Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
    await File('${tmp.path}/sop/run.yaml').delete();
    contract = await SopFolderParser.parse('${tmp.path}/sop');
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  group('SopGateFlow — 停車徑（gate → 拍板卡）', () {
    test('runner 停車 → 開卡 → paused_at_gate 停在 signoff', () async {
      final seam = FakeSeam();
      final opened = <String>[];
      final runner = SopRunner(
        seam: seam,
        onGatePause: (c, u) async {
          opened.add(u.id);
          flow.openGateCard(c, u);
        },
      );

      final outcome = await runner.runUnits(contract, graph);

      expect(outcome.status, 'paused_at_gate');
      expect(outcome.pausedAtUnitId, 'signoff');
      expect(opened, ['signoff'], reason: '停車前開卡鉤被呼叫');

      // 卡已開：同類未結案卡存在
      final card = flow.pendingCardFor(contract, 'signoff');
      expect(card, isNotNull, reason: 'gate 停車開出拍板卡');
      expect(card!.title, contains('SOP 拍板'));
      expect(card.title, contains('主管簽核'));
      expect(card.body, contains('出貨驗收流程'), reason: '卡身帶 SOP 名');
      expect(card.body, contains('已包裝箱'), reason: '上游產物寫進卡');
    });

    test('gate 卡 requireAuth 預設 false（非敏感拍板語意）', () async {
      final gateUnit = contract.units.firstWhere((u) => u.id == 'signoff');
      final card = flow.openGateCard(contract, gateUnit);
      expect(card, isNotNull);
      expect(card!.requireAuth, isFalse,
          reason: '開工令§三：SOP gate 卡預設不過系統認證');
      expect(card.source, 'sop_runner');
    });

    test('冪等：同 gate 停兩次不重開（沿用未結案卡）', () async {
      final gateUnit = contract.units.firstWhere((u) => u.id == 'signoff');
      final c1 = flow.openGateCard(contract, gateUnit);
      final c2 = flow.openGateCard(contract, gateUnit);
      expect(c1, isNotNull);
      expect(c2, isNotNull);
      expect(c2!.id, c1!.id, reason: '同一張卡——DecisionCardStore 去重');
    });

    test('gate 卡走既有 unresolvedCards 查得到（零平行真相源）', () async {
      final gateUnit = contract.units.firstWhere((u) => u.id == 'signoff');
      flow.openGateCard(contract, gateUnit);

      final unresolved = store.unresolvedCards();
      expect(unresolved.length, 1);
      expect(unresolved.first.title, contains('SOP 拍板'));
    });
  });

  group('SopGateFlow — 三徑判定', () {
    test('續跑徑：卡 resolved → gateDecisionFor=true', () async {
      final gateUnit = contract.units.firstWhere((u) => u.id == 'signoff');
      final card = flow.openGateCard(contract, gateUnit)!;

      // 拍板前：null（還沒拍）
      expect(flow.gateDecisionFor(contract, 'signoff'), isNull);

      store.markDecided(card.id, 'opt_1');
      store.closeResolved(card.id, note: '拍板通過續跑');
      expect(flow.gateDecisionFor(contract, 'signoff'), isTrue);
    });

    test('擱置徑：卡 dismissed → gateDecisionFor=false（trail 將記 !）', () async {
      final gateUnit = contract.units.firstWhere((u) => u.id == 'signoff');
      final card = flow.openGateCard(contract, gateUnit)!;

      store.closeDismissed(card.id);
      expect(flow.gateDecisionFor(contract, 'signoff'), isFalse);
    });

    test('續跑徑端到端：decider 通過 → gate unit 執行＋全流程 complete', () async {
      final seam = FakeSeam();
      final runner = SopRunner(
        seam: seam,
        gateDecider: (c, u) async => true, // 拍板通過
      );

      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'complete');
      // 全部 unit 照拓撲序跑完（含 gate unit 本體）
      expect(
          seam.calls, ['prepare', 'pack', 'signoff', 'ship', 'archive']);
    });

    test('擱置徑端到端：decider 拒絕 → 停在 gate unit＋trail 記 !', () async {
      final seam = FakeSeam();
      final trails = <String>[];
      final runner = SopRunner(
        seam: seam,
        gateDecider: (c, u) async => false, // 拒絕
        trailSink: (root, unitId, symbol) async {
          if (unitId == 'signoff') trails.add(symbol);
        },
      );

      final outcome = await runner.runUnits(contract, graph);
      expect(outcome.status, 'paused_at_gate');
      expect(outcome.pausedAtUnitId, 'signoff');
      expect(trails, ['!'], reason: '擱置＝灰記 !（拒絕語意）');
      expect(seam.calls, ['prepare', 'pack'], reason: 'gate unit 不執行');
    });
  });
}
