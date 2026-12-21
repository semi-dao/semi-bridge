// sop_run_tool_test.dart
// [SOP.md 刀② 60分檔 2026-12-10] sop_run 工具測試——切片4 前置
//
// 覆蓋：folder_path 容錯、解析失敗誠實報、接縫未綁誠實報、
// 三件套接線後一輪執行到 gate 停車＋拍板卡開出。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/compass/decision_card_store.dart';
import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:bridge_app/services/sop/sop_run_tool.dart';
import 'package:bridge_app/services/sop/sop_runner.dart';

import 'sop_runner_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixtureRoot = '${Directory.current.path}/test/fixtures/sop';

  late Directory tmp;

  setUp(() async {
    final dbDir = await Directory.systemTemp.createTemp('sop_run_db');
    await DecisionCardStore.instance.reopenForTest('${dbDir.path}/dc.db');

    tmp = await Directory.systemTemp.createTemp('sop_run_tool');
    await copyDir(
        Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
    await File('${tmp.path}/sop/run.yaml').delete();
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  SopRunTool newTool({SopUnitSeam? seam}) {
    return SopRunTool(
      seam: SopRunToolSeam(
        unitSeam: seam,
        graphFor: (c) => EntityGraphService.withSqliteCanvasStore(
          memoryStore: MemoryStore(),
          doorStore: ProjectDoorStore(),
          assetStore: DigitalAssetRegistryStore(),
        ),
      ),
    );
  }

  test('folder_path 空值誠實報', () async {
    final r = await newTool().execute({});
    expect(r.success, isFalse);
    expect(r.content, contains('folder_path'));
  });

  test('非 SOP 資料夾解析失敗誠實報（不裝成功）', () async {
    final ghost = '${tmp.path}/ghost';
    final r = await newTool().execute({'folder_path': ghost});
    expect(r.success, isFalse);
    expect(r.content, contains('SOP 解析'));
  });

  test('接縫未綁（unitSeam=null）誠實報', () async {
    final tool = SopRunTool(
      seam: SopRunToolSeam(
        unitSeam: null,
        graphFor: (c) => throw StateError('不該走到'),
      ),
    );
    final r = await tool.execute({'folder_path': '${tmp.path}/sop'});
    expect(r.success, isFalse);
    expect(r.content, contains('未接線'));
  });

  test('一輪執行到 gate 停車＋拍板卡開出＋trail/state 落檔', () async {
    final calls = <String>[];
    final tool = SopRunTool(
      seam: SopRunToolSeam(
        unitSeam: _RecordingSeam(calls),
        graphFor: (c) => EntityGraphService.withSqliteCanvasStore(
          memoryStore: MemoryStore(),
          doorStore: ProjectDoorStore(),
          assetStore: DigitalAssetRegistryStore(),
        ),
      ),
    );

    final r = await tool.execute({'folder_path': '${tmp.path}/sop'});
    expect(r.success, isTrue, reason: '工具回報成功（跑一輪到停車點）');
    expect(r.content, contains('停在拍板 gate'));
    expect(r.content, contains('signoff'));
    expect(calls, ['prepare', 'pack'], reason: 'gate 前兩單元執行');

    // 拍板卡開了（DecisionCardStore 既有通道）
    final unresolved = DecisionCardStore.instance.unresolvedCards();
    expect(unresolved.length, 1);
    expect(unresolved.first.title, contains('SOP 拍板'));

    // trail 針孔落檔（signoff !）
    final trails = await File('${tmp.path}/sop/trails.log').readAsLines();
    expect(trails.last, matches(RegExp(r'^\S+ signoff !$')));

    // run.yaml 狀態欄落檔
    final yaml = await File('${tmp.path}/sop/run.yaml').readAsLines();
    final m = {
      for (final l in yaml)
        if (l.contains(':')) l.split(':')[0].trim(): l.split(':')[1].trim(),
    };
    expect(m['status'], 'paused_at_gate');
    expect(m['current_unit'], 'signoff');
  });
}

/// 記錄呼叫的假接縫（全成功）。
class _RecordingSeam extends SopUnitSeam {
  final List<String> calls;
  _RecordingSeam(this.calls);

  @override
  String get seamName => 'RecordingSeam';

  @override
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs = const {},
  }) async {
    calls.add(unit.id);
    return SopUnitRunResult(
      unitId: unit.id,
      success: true,
      symbol: '+',
      output: '${unit.id} 產出',
    );
  }
}
