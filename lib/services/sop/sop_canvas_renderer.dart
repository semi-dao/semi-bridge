// sop_canvas_renderer.dart
// [SOP.md 渲染器 刀⓪ 2026-12-10] SOP 契約 → 畫布節點/連線渲染映射
//
// 映射規則（案卷刀① 30分檔「看得見」）：
//   unit → 畫布節點（tool 型，SOP 契約唯讀鏡像）
//   inputs/outputs 產物名媒合 → depends 連線（上游 output == 下游 input）
//   gate: human_signoff → params.sopGate='human_signoff'（拍板芯片樣式標記）
//   trails +/−/x/~ → params.sopTrail（x=紅字視覺狀態、−=暗、~冷卻、!灰記）
//
// 寫入走既有通道（紅線：不建平行真相源）：
//   EntityGraphService.setCanvasProps + addRelation（同 hermes_task_migration
//   正規管線）＋ CanvasStore.create 建專屬畫布。渲染器本身不擁有狀態。
//
// 冪等錨點：params.sopRootPath + params.sopUnitId——重跑=UPDATE 位置，
// 不新建第二份鏡像（照 hermesJobId 錨點模式）。

import 'package:bridge_app/models/entity_graph/canvas_props.dart'; // CanvasEntry
import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/canvas_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/sop/sop_contract.dart';

/// SOP 渲染結果（數字誠實呈現——宣稱附證據）。
class SopRenderReport {
  final String sopName;
  final String canvasId;
  final int nodesCreated;
  final int nodesUpdated;
  final int connectionsCreated;
  /// 想連但對不上上游 output 的 input（誠實呈現——近似映射的殘渣）
  final List<String> unmatchedInputs;
  /// trails.log 裡出現但契約裡沒有的 unitId
  final List<String> orphanTrailUnits;

  const SopRenderReport({
    required this.sopName,
    required this.canvasId,
    required this.nodesCreated,
    required this.nodesUpdated,
    required this.connectionsCreated,
    this.unmatchedInputs = const [],
    this.orphanTrailUnits = const [],
  });

  Map<String, dynamic> toJson() => {
        'sopName': sopName,
        'canvasId': canvasId,
        'nodesCreated': nodesCreated,
        'nodesUpdated': nodesUpdated,
        'connectionsCreated': connectionsCreated,
        if (unmatchedInputs.isNotEmpty) 'unmatchedInputs': unmatchedInputs,
        if (orphanTrailUnits.isNotEmpty) 'orphanTrailUnits': orphanTrailUnits,
      };

  @override
  String toString() =>
      'SopRenderReport("$sopName", 新建 $nodesCreated、更新 $nodesUpdated、'
      '連線 $connectionsCreated、未對上 input ${unmatchedInputs.length})';
}

/// 60/100 分架構佔位——執行/觸發層介面（刀②以後實作）。
///
/// 三層一次設計好不分段補債（Blue 12-07 令）：
///   30分（刀⓪，本檔已做）：看得見——契約→畫布渲染
///   60分（刀②A）：跑得動——agent 讀契約照 units 執行、gate 停下開拍板卡、
///                跑完 append trail＋更新 run.yaml
///   100分（刀②B）：習慣在——triggers 命中自動提議、續跑卡自動浮現
abstract class SopExecutionEngine {
  /// 60分：按契約 units 拓撲序執行。遇 human_signoff 停下（回傳暫停點）。
  /// 刀⓪ 未實作。
  Future<SopRunOutcome> runUnits(
    SopContract contract,
    EntityGraphService graph, {
    void Function(String unitId, String status)? onProgress,
  });

  /// 60分：跑完 append trails.log＋更新 run.yaml（走既有寫入通道）。
  /// 刀⓪ 未實作。
  Future<void> appendTrail(String sopRootPath, String unitId, String symbol);

  /// 100分：條件式隱性觸發——triggers 關鍵字命中時提議啟動。
  /// 刀⓪ 未實作。
  Future<bool> shouldProposeStart(String sopRootPath, String userInput);
}

/// 60分執行結果（佔位值）。
class SopRunOutcome {
  final String status; // complete | paused_at_gate | failed
  final String? pausedAtUnitId;
  const SopRunOutcome({required this.status, this.pausedAtUnitId});
}

/// 刀⓪ 的顯式佔位引擎：呼叫即 throw（誠實——不假成功）。
class UnimplementedSopExecutionEngine extends SopExecutionEngine {
  @override
  Future<SopRunOutcome> runUnits(
    SopContract contract,
    EntityGraphService graph, {
    void Function(String unitId, String status)? onProgress,
  }) async {
    throw UnimplementedError(
        '[SOP 刀⓪] 執行層未實作——60分檔（刀②A）才接手。渲染器只有「看得見」。');
  }

  @override
  Future<void> appendTrail(String sopRootPath, String unitId, String symbol) async {
    throw UnimplementedError(
        '[SOP 刀⓪] trail 寫回未實作——60分檔（刀②A）才接手。');
  }

  @override
  Future<bool> shouldProposeStart(String sopRootPath, String userInput) async {
    throw UnimplementedError(
        '[SOP 刀⓪] 觸發層未實作——100分檔（刀②B）才接手。');
  }
}

/// SOP 渲染器（唯讀契約 → 畫布）。
class SopCanvasRenderer {
  final EntityGraphService graph;

  /// SOP 專屬畫布標題前綴（冪等錨點：按標題找回同一張畫布）
  static const String canvasTitlePrefix = 'SOP：';

  SopCanvasRenderer({required this.graph});

  /// 渲染一份契約到專屬畫布（冪等：sopRootPath+unitId 錨點，UPDATE 不新建）。
  Future<SopRenderReport> render(SopContract contract) async {
    final canvasId = await _ensureCanvas(contract);

    // trails 最新符號（x=紅字 / −=暗 / ~=冷卻 / !=灰記 / +=正常呼吸）
    final trailByUnit = contract.latestTrailByUnit();

    var created = 0;
    var updated = 0;
    final existing = await _findSopNodes(contract.rootPath);
    final existingById = {for (final e in existing) e.entity.id: e};

    final nodeIdByUnit = <String, String>{};
    final unmatchedInputs = <String>[];

    for (var i = 0; i < contract.units.length; i++) {
      final u = contract.units[i];
      final nodeId = _nodeIdFor(contract.rootPath, u.id);
      nodeIdByUnit[u.id] = nodeId;

      final trail = trailByUnit[u.id];
      final params = <String, dynamic>{
        'title': u.title,
        'label': u.title,
        'sopRootPath': contract.rootPath,
        'sopUnitId': u.id,
        'sopName': contract.name,
        if (u.file != null) 'sopUnitFile': u.file,
        if (u.inputs.isNotEmpty) 'sopInputs': u.inputs.join(', '),
        if (u.outputs.isNotEmpty) 'sopOutputs': u.outputs.join(', '),
        // 拍板芯片樣式標記（NodeWidget 讀 params.sopGate）
        if (u.hasHumanSignoff) 'sopGate': 'human_signoff',
        // trail 足跡（NodeWidget 讀 params.sopTrail）
        'sopTrail': trail,
        // 60/100 分原料：triggers 原樣帶過（唯讀）
        'sopRunStatus': contract.runState?['status'],
      };

      final visual = _visualStateFor(trail);

      if (existingById.containsKey(nodeId)) {
        // 冪等 UPDATE（保留使用者手動拖後的位置）。
        // 合併語意：新 params 覆蓋同名鍵；gate 這種「拿掉就該消失」的鍵，
        // 由「舊有新無的 sop* 鍵移除」沖掉（單一真相源：資料夾才是真相）。
        final old = existingById[nodeId]!;
        final oldKeys = old.props.params.keys.toSet();
        final newKeys = params.keys.toSet();
        final merged = Map<String, dynamic>.from(old.props.params)..addAll(params);
        // 舊有、新無的 sop* 鍵＝契約裡已消失 → 移除（非 sop* 鍵不動，防誤刪使用者資料）
        for (final k in oldKeys.difference(newKeys)) {
          if (k.startsWith('sop')) merged.remove(k);
        }
        await graph.setCanvasProps(
          nodeId,
          old.props.copyWith(params: merged, visualState: visual),
        );
        updated++;
      } else {
        final (x, y) = _layoutFor(i);
        await graph.setCanvasProps(
          nodeId,
          CanvasProps(
            x: x,
            y: y,
            canvasId: canvasId,
            nodeType: WorkflowNodeType.tool,
            visualState: visual,
            params: params,
            ports: const [
              PortDef(name: 'input', dataType: PortDataType.any, isOutput: false),
              PortDef(name: 'output', dataType: PortDataType.text, isOutput: true),
            ],
          ),
        );
        created++;
      }
    }

    // ── 連線：input 產物名 → 上游 output 產物名 ────────────────
    final outputOwners = <String, String>{}; // 產物名 → unitId
    for (final u in contract.units) {
      for (final o in u.outputs) {
        outputOwners[o] = u.id;
      }
    }

    final wantPairs = <({String from, String to, String via})>[];
    for (final u in contract.units) {
      for (final inp in u.inputs) {
        final from = outputOwners[inp];
        if (from == null) {
          unmatchedInputs.add('${u.id}:$inp');
          continue;
        }
        wantPairs.add((from: from, to: u.id, via: inp));
      }
    }

    // 既有連線（冪等：不重複建）
    final existingRels = <({String s, String t})>{};
    for (final e in existing) {
      for (final r in await graph.getRelations(e.entity.id)) {
        existingRels.add((s: r.sourceId, t: r.targetId));
      }
    }

    var connections = 0;
    for (final p in wantPairs) {
      final fromNodeId = nodeIdByUnit[p.from]!;
      final toNodeId = nodeIdByUnit[p.to]!;
      if (existingRels.contains((s: fromNodeId, t: toNodeId))) continue;
      await graph.addRelation(EntityRelation(
        sourceId: fromNodeId,
        targetId: toNodeId,
        type: RelationType.depends,
        dataType: PortDataType.text,
        sourcePort: 'output',
        targetPort: 'input',
      ));
      connections++;
    }

    // trails 有、契約無（誠實帶回）
    final orphanTrailUnits = trailByUnit.keys
        .where((id) => !nodeIdByUnit.containsKey(id))
        .toList();

    return SopRenderReport(
      sopName: contract.name,
      canvasId: canvasId,
      nodesCreated: created,
      nodesUpdated: updated,
      connectionsCreated: connections,
      unmatchedInputs: unmatchedInputs,
      orphanTrailUnits: orphanTrailUnits,
    );
  }

  // ═══════════════ 內部 ═══════════════

  /// trail 符號 → 節點視覺狀態（x=blocked 紅、−=idle 暗處理、+=active、~!=idle）
  static CanvasVisualState _visualStateFor(String? trail) {
    switch (trail) {
      case 'x':
        return CanvasVisualState.blocked; // 紅字硬封頂
      case '-':
        return CanvasVisualState.idle; // 暗態（30分檔：靠 idle+params 給 UI 判讀）
      case '+':
        return CanvasVisualState.done; // 正呼吸（有足跡=做過）
      default:
        return CanvasVisualState.idle; // 無足跡 / ~ 冷卻 / ! 灰記
    }
  }

  static (double, double) _layoutFor(int index) {
    // 縱向鏈佈局（SOP 是線性流程為主；DAG 分叉自然錯開 x）
    return (120.0, 60.0 + index * 130.0);
  }

  static String _nodeIdFor(String rootPath, String unitId) {
    final slug = rootPath
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .hashCode
        .toRadixString(36);
    return 'sop-$slug-$unitId';
  }

  Future<String> _ensureCanvas(SopContract contract) async {
    final title = '$canvasTitlePrefix${contract.name}';
    final all = await CanvasStore.getAll();
    final hit = all.where((c) => c.title == title).firstOrNull;
    if (hit != null) return hit.id;
    final canvas = await CanvasStore.create(title: title);
    return canvas.id;
  }

  Future<List<CanvasEntry>> _findSopNodes(String rootPath) async {
    final entries = await graph.getCanvasNodes(canvasId: null);
    return entries
        .where((e) =>
            e.props.nodeType == WorkflowNodeType.tool &&
            e.props.params['sopRootPath'] == rootPath)
        .toList();
  }
}
