// sop_pipeline_integration_test.dart
// [SOP.md 刀② 60分檔 2026-12-10] 三件套端到端——切片3 整合驗收
//
// SopRunner（序盤）＋SopGateFlow（拍板卡）＋SopWriteGate（針孔寫入）
// 全接線跑一輪：trail 落檔、run.yaml 狀態欄輪替、gate 停車。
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
import 'package:bridge_app/services/sop/sop_write_gate.dart';

import 'sop_runner_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixtureRoot = '${Directory.current.path}/test/fixtures/sop';

  late EntityGraphService graph;
  late Directory tmp;
  late SopContract contract;
  late SopWriteGate writeGate;
  final fieldNotes = <String>[];

  setUp(() async {
    graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
    final dbDir = await Directory.systemTemp.createTemp('sop_pipe_db');
    await DecisionCardStore.instance.reopenForTest('${dbDir.path}/dc.db');

    tmp = await Directory.systemTemp.createTemp('sop_pipe');
    await copyDir(
        Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
    await File('${tmp.path}/sop/run.yaml').delete();
    contract = await SopFolderParser.parse('${tmp.path}/sop');

    fieldNotes.clear();
    writeGate = SopWriteGate(
      fieldNotesHook: (root, note) async => fieldNotes.add(note),
    );
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  test('端到端：runner→gate 停車→針孔 trail+run.yaml 落檔＋Field Notes 鉤', () async {
    final flow = SopGateFlow(store: DecisionCardStore.instance);
    final runner = SopRunner(
      seam: FakeSeam(),
      onGatePause: (c, u) async => flow.openGateCard(c, u),
      trailSink: writeGate.appendTrail,
      stateSink: (root, {status, currentUnit}) =>
          writeGate.updateRunState(root, status: status, currentUnit: currentUnit),
    );

    // 第一輪：跑到 signoff gate 停車
    final outcome1 = await runner.runUnits(contract, graph);
    expect(outcome1.status, 'paused_at_gate');
    expect(outcome1.pausedAtUnitId, 'signoff');

    // trail 落檔：fixture 既有 5 行歷史＋本輪 prepare +、pack +、signoff !
    final trails =
        await File('${tmp.path}/sop/trails.log').readAsLines();
    expect(trails, hasLength(8), reason: '既有 5＋本輪 3');
    expect(trails[5], matches(RegExp(r'^\S+ prepare \+$')));
    expect(trails[6], matches(RegExp(r'^\S+ pack \+$')));
    expect(trails[7], matches(RegExp(r'^\S+ signoff !$')),
        reason: 'gate 停車＝灰記 !');

    // run.yaml：paused_at_gate + current_unit=signoff（針孔狀態欄）
    final yaml1 = await File('${tmp.path}/sop/run.yaml').readAsLines();
    final yamlMap = {
      for (final l in yaml1)
        if (l.contains(':')) l.split(':')[0].trim(): l.split(':')[1].trim(),
    };
    expect(yamlMap['status'], 'paused_at_gate');
    expect(yamlMap['current_unit'], 'signoff');

    // Field Notes 鉤：trail 每筆一記＋run.yaml 每筆一記
    expect(fieldNotes.where((n) => n.contains('trails.log')).length, 3);
    expect(fieldNotes.where((n) => n.contains('run.yaml')).length,
        greaterThanOrEqualTo(3), reason: 'running+current_unit 輪替+paused');

    // 拍板卡開了且可查（既有 decision_cards 通道）
    expect(unresolvedCount(DecisionCardStore.instance), 1);

    // 白名單外零污染：資料夾裡除了 fixture 原有檔＋白名單兩檔，無新檔
    final names = Directory('${tmp.path}/sop')
        .listSync()
        .map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last)
        .toSet()
        .difference({
      '出貨驗收.sop.md',
      'sop-workspace.yaml',
      'trails.log',
      'run.yaml',
      'units'
    });
    expect(names, isEmpty, reason: '針孔之外零寫入');
  });

  test('端到端續跑：拍板通過→第二輪跑完→done 狀態欄', () async {
    final flow = SopGateFlow(store: DecisionCardStore.instance);
    final runner = SopRunner(
      seam: FakeSeam(),
      onGatePause: (c, u) async => flow.openGateCard(c, u),
      trailSink: writeGate.appendTrail,
      stateSink: (root, {status, currentUnit}) => writeGate.updateRunState(
          root, status: status, currentUnit: currentUnit),
    );

    // 第一輪停車
    await runner.runUnits(contract, graph);

    // 拍板通過（卡 resolved）
    final card = flow.pendingCardFor(contract, 'signoff')!;
    DecisionCardStore.instance.markDecided(card.id, 'opt_1');
    DecisionCardStore.instance.closeResolved(card.id, note: '通過');

    // 第二輪續跑（gateDecider 讀卡判定——signoff 之後照跑）
    final runner2 = SopRunner(
      seam: FakeSeam(),
      gateDecider: (c, u) async =>
          flow.gateDecisionFor(c, u.id) ?? false,
      trailSink: writeGate.appendTrail,
      stateSink: (root, {status, currentUnit}) => writeGate.updateRunState(
          root, status: status, currentUnit: currentUnit),
    );
    // 注意：第二輪契約要重解析（run.yaml 已變 paused_at_gate）
    final contract2 = await SopFolderParser.parse('${tmp.path}/sop');
    final outcome2 = await runner2.runUnits(contract2, graph);

    expect(outcome2.status, 'complete');

    // trail 全落：本輪 signoff +、ship +、archive +
    final trails =
        await File('${tmp.path}/sop/trails.log').readAsLines();
    expect(trails, hasLength(11), reason: '5歷史＋3第一輪＋3第二輪');
    expect(trails[8], matches(RegExp(r'^\S+ signoff \+$')));
    expect(trails[9], matches(RegExp(r'^\S+ ship \+$')));
    expect(trails[10], matches(RegExp(r'^\S+ archive \+$')));

    // run.yaml：done
    final yaml2 = await File('${tmp.path}/sop/run.yaml').readAsString();
    expect(yaml2, contains('status: done'));
  });
}

int unresolvedCount(DecisionCardStore store) =>
    store.unresolvedCards().length;
