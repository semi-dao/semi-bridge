// sop_canvas_renderer_test.dart
// [SOP.md 渲染器 刀⓪] 契約 → 畫布渲染映射測試
//
// 覆蓋（案卷五.驗收 1 的 30分檔形態）：
//   1. fixture SOP 資料夾 → N 節點 M 連線斷言
//   2. gate: human_signoff → params.sopGate 拍板芯片標記
//   3. trails +/−/x 足跡 → 節點視覺狀態映射（x=blocked、−=idle 暗處理）
//   4. 冪等：重跑 render → UPDATE 不新建（節點數不變、connections 不重複）
//   5. 60/100 分佔位介面：呼叫即 UnimplementedError（誠實，不假成功）
import 'dart:io';

import 'package:bridge_app/models/entity_graph/canvas_props.dart'; // CanvasEntry
import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/sop/sop_canvas_renderer.dart';
import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixtureRoot =
      '${Directory.current.path}/test/fixtures/sop';

  late EntityGraphService graph;
  late SopCanvasRenderer renderer;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
    renderer = SopCanvasRenderer(graph: graph);
  });

  Future<List<CanvasEntry>> sopNodes() async {
    final all = await graph.getCanvasNodes(canvasId: null);
    return all
        .where((e) => e.props.params['sopRootPath'] != null)
        .toList();
  }

  group('SopCanvasRenderer — shipping fixture（看得見 30分檔）', () {
    test('渲染 → 5 節點 4 連線的 DAG', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      final report = await renderer.render(contract);

      expect(report.nodesCreated, 5, reason: '五個 unit 各一節點');
      expect(report.nodesUpdated, 0);
      // prepare→pack→signoff→ship→archive 線性鏈＝4 條 depends
      expect(report.connectionsCreated, 4);
      expect(report.unmatchedInputs, isEmpty);
      expect(report.orphanTrailUnits, isEmpty);

      final nodes = await sopNodes();
      expect(nodes.length, 5);

      // 連線存在性：逐條 depends 關係驗證
      final ids = nodes.map((n) => n.entity.id).toSet();
      expect(ids.length, 5);
      final byUnit = {
        for (final n in nodes) n.props.params['sopUnitId'] as String: n,
      };
      expect(byUnit.keys, containsAll(['prepare', 'pack', 'signoff', 'ship', 'archive']));

      final rels = <String>{};
      for (final n in nodes) {
        for (final r in await graph.getRelations(n.entity.id)) {
          if (r.type == RelationType.depends) {
            rels.add('${r.sourceId}->${r.targetId}');
          }
        }
      }
      expect(
        rels,
        containsAll([
          '${byUnit['prepare']!.entity.id}->${byUnit['pack']!.entity.id}',
          '${byUnit['pack']!.entity.id}->${byUnit['signoff']!.entity.id}',
          '${byUnit['signoff']!.entity.id}->${byUnit['ship']!.entity.id}',
          '${byUnit['ship']!.entity.id}->${byUnit['archive']!.entity.id}',
        ]),
      );

      // 節點形態：全部 tool 型（SOP 鏡像唯讀）
      expect(
        nodes.every((n) => n.props.nodeType == WorkflowNodeType.tool),
        isTrue,
      );
    });

    test('gate: human_signoff → sopGate 拍板芯片標記（只有 signoff）', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      await renderer.render(contract);

      final nodes = await sopNodes();
      final gated = nodes
          .where((n) => n.props.params['sopGate'] == 'human_signoff')
          .toList();
      expect(gated.length, 1, reason: '只有 signoff 帶 gate');
      expect(gated.single.props.params['sopUnitId'], 'signoff');
    });

    test('trails 足跡 → 節點狀態映射（x=紅blocked、−=暗idle、+=done）', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      await renderer.render(contract);

      final nodes = await sopNodes();
      final byUnit = {
        for (final n in nodes) n.props.params['sopUnitId'] as String: n,
      };

      // trails.log: prepare + / pack + / signoff - / ship x / archive ~
      expect(byUnit['ship']!.props.visualState, CanvasVisualState.blocked,
          reason: 'x 死路 = 紅字硬封頂');
      expect(byUnit['ship']!.props.params['sopTrail'], 'x');
      expect(byUnit['signoff']!.props.visualState, CanvasVisualState.idle,
          reason: '- 未過 = 暗態');
      expect(byUnit['signoff']!.props.params['sopTrail'], '-');
      expect(byUnit['prepare']!.props.visualState, CanvasVisualState.done,
          reason: '+ 成功足跡');
      expect(byUnit['prepare']!.props.params['sopTrail'], '+');
      // ~ 冷卻：30分檔映射為 idle（誠實近似——刀②才做冷卻倒數）
      expect(byUnit['archive']!.props.params['sopTrail'], '~');
    });

    test('run.yaml 狀態帶入 params.sopRunStatus', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      await renderer.render(contract);
      final nodes = await sopNodes();
      expect(
        nodes.first.props.params['sopRunStatus'],
        'interrupted',
        reason: '3kB 續跑狀態總線唯讀帶過',
      );
    });

    test('冪等：重跑 render → UPDATE 不新建、連線不重複', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      await renderer.render(contract);
      final report2 = await renderer.render(contract);

      expect(report2.nodesCreated, 0, reason: '第二次全走 UPDATE');
      expect(report2.nodesUpdated, 5);
      expect(report2.connectionsCreated, 0, reason: '連線已存在不重複建');

      final nodes = await sopNodes();
      expect(nodes.length, 5, reason: '不會長出第二份鏡像');
    });

    test('改 .sop.md 重掃 → 參數更新（單一真相源：資料夾才是真相）', () async {
      // 用暫存副本（絕不改 fixture 正本）
      final tmp = await Directory.systemTemp.createTemp('sop_rescan');
      await _copyDir(
          Directory('$fixtureRoot/shipping'), Directory('${tmp.path}/sop'));
      final contract =
          await SopFolderParser.parse('${tmp.path}/sop');
      await renderer.render(contract);

      // 改 master：signoff gate 拿掉
      final master = File('${tmp.path}/sop/出貨驗收.sop.md');
      final changed =
          (await master.readAsString()).replaceAll('gate: human_signoff', '');
      await master.writeAsString(changed);

      final contract2 =
          await SopFolderParser.parse('${tmp.path}/sop');
      await renderer.render(contract2);

      final nodes = await sopNodes();
      expect(nodes.length, 5);
      final gated = nodes
          .where((n) => n.props.params['sopGate'] == 'human_signoff');
      expect(gated, isEmpty, reason: 'gate 拿掉後鏡像跟著更新');

      await tmp.delete(recursive: true);
    });
  });

  group('SopCanvasRenderer — 退化形 + 誠實殘渣', () {
    test('bead-order：3 節點、未對上 input 誠實呈現', () async {
      final contract = await SopFolderParser.parse('$fixtureRoot/bead-order');
      final report = await renderer.render(contract);

      expect(report.nodesCreated, 3);
      // step-1 inputs「客戶圖片」與 step-3 inputs「成品」皆無上游 output
      // 對得上 → unmatchedInputs 誠實帶回
      expect(report.unmatchedInputs,
          containsAll(['step-1:客戶圖片', 'step-3:成品']));
      expect(report.unmatchedInputs.length, 2);
      // step-3 gate 解析得到（退化形也有拍板芯片）
      final nodes = await sopNodes();
      expect(
        nodes.where((n) => n.props.params['sopGate'] == 'human_signoff').length,
        1,
      );
    });

    test('orphan trail unit（trails 有、契約無）誠實帶回', () async {
      final tmp = await Directory.systemTemp.createTemp('sop_orphan');
      await File('${tmp.path}/x.sop.md').writeAsString('''
---
name: orphan-test
---

### a
- outputs: o
''');
      await File('${tmp.path}/trails.log').writeAsString('ghost_unit +\na +');
      final contract = await SopFolderParser.parse(tmp.path);
      final report = await renderer.render(contract);

      expect(report.orphanTrailUnits, ['ghost_unit']);
      await tmp.delete(recursive: true);
    });
  });

  group('60/100 分架構佔位（刀②）', () {
    test('執行層佔位：runUnits 呼叫即 UnimplementedError（誠實不假成功）', () async {
      final engine = UnimplementedSopExecutionEngine();
      final contract = await SopFolderParser.parse('$fixtureRoot/shipping');
      await expectLater(
        engine.runUnits(contract, graph),
        throwsA(isA<UnimplementedError>()),
      );
    });

    test('trail 寫回佔位：appendTrail 呼叫即 UnimplementedError', () async {
      final engine = UnimplementedSopExecutionEngine();
      await expectLater(
        engine.appendTrail('/tmp/x', 'a', '+'),
        throwsA(isA<UnimplementedError>()),
      );
    });

    test('觸發層佔位：shouldProposeStart 呼叫即 UnimplementedError', () async {
      final engine = UnimplementedSopExecutionEngine();
      await expectLater(
        engine.shouldProposeStart('/tmp/x', '出貨'),
        throwsA(isA<UnimplementedError>()),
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
      // Directory URI 尾帶斜線 → pathSegments.last 是 ''——取最後非空段才是目錄名
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      await _copyDir(e, Directory('${dest.path}/$name'));
    }
  }
}
