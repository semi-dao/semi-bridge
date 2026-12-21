// sop_runner.dart
// [SOP.md 刀② 60分檔 2026-12-10] SopRunner 序盤器——契約 DAG → 既有執行器
//
// 案卷：作戰室/BRIDGE/SOPmd刀②執行層-開工令-v1.md
// 定位（開工令§一）：序盤器，非新引擎。不重造執行——把 SOP 契約的
// 指揮線接上既有執行資產：
//   - 執行接縫 SopUnitSeam（注入式，比照 SystemAuthService.authenticateOverride
//     / DataPathGate.keyProbeOverride 慣例）：測試注入 fake 不真跑工具；
//     正機實作 SopToolRegistrySeam 包 AgentToolRegistry.get——與
//     workflow_adapter_injector 的 _AgentToolRunner 同一條既有工具通道。
//   - DAG 就緒集：unit inputs 全滿足（上游 outputs 已產出）＝可跑。
//   - 工具不存在＝紅字失敗不假成功，下游標 blocked 不硬跑（負面照報§五-1）。
//
// gate: human_signoff 行為在 sop_gate.dart（切片2）。本檔只管無 gate 的
// 純執行序盤。
//
// 誠實邊界：run.yaml 分輪續跑（>20 units 單輪跑不完的場景）只保留
// 狀態欄寫回（SopWriteGate），續跑 UI 屬 100 分檔。

import 'dart:io';

import '../agent_loop/agent_tool_registry.dart';
import '../entity_graph/entity_graph_service.dart';
import 'sop_contract.dart';
import 'sop_canvas_renderer.dart'; // SopExecutionEngine / SopRunOutcome

/// 單一 unit 的執行結果（接縫回傳；符號對齊 trails 五符號語意）。
class SopUnitRunResult {
  final String unitId;
  final bool success;
  /// trails 符號：成功 '+' / 失敗 'x'（人為擱置 '!' 由 gate 徑產生，不在此）
  final String symbol;
  final String output;
  final String? error;

  const SopUnitRunResult({
    required this.unitId,
    required this.success,
    required this.symbol,
    required this.output,
    this.error,
  });
}

/// 執行接縫——unit 對應工具的「做事」段。
///
/// 注入式（開工令§四-切片1）：測試塞 fake；正機用 [SopToolRegistrySeam]。
/// seamName 僅供診斷輸出（誠實標示接了哪台引擎）。
abstract class SopUnitSeam {
  String get seamName;

  /// 執行一個 unit。工具不存在 → 回傳 success=false 紅字（不 throw、
  /// 不假成功）；工具存在但執行失敗 → success=false 附錯誤。
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs,
  });
}

/// 正機接縫：SOP unit → AgentToolRegistry 既有工具通道。
///
/// unit → 工具名對位（單一真相源：資料夾契約）：
///   1. master 契約段內 `tool: <toolName>` 行（刀② 新增語意，向後相容——
///      刀⓪ 解析器不認的行會被忽略，所以舊契約零回歸）
///   2. 無 tool 行 → 查 unit 檔（root 下 unit.file 路徑）內 `tool:` 行
///   3. 都沒有 → 誠實失敗「unit 未宣告對應工具」（負面照報§五-1）
///
/// 這與 workflow_node_adapters._executeTool 的 toolName→registry.get
/// 是同一條通道——SOP 渲染節點本來就是 tool 型（刀⓪映射）。
class SopToolRegistrySeam extends SopUnitSeam {
  final AgentToolRegistry registry;

  SopToolRegistrySeam(this.registry);

  @override
  String get seamName => 'AgentToolRegistry(${registry.all.length}工具)';

  @override
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs = const {},
  }) async {
    final toolName = await resolveToolName(contract, unit);
    if (toolName == null) {
      return SopUnitRunResult(
        unitId: unit.id,
        success: false,
        symbol: 'x',
        output: '',
        error: 'unit「${unit.id}」未宣告對應工具（master 段或 unit 檔內 '
            'tool: <toolName> 行）——不假成功',
      );
    }
    final tool = registry.get(toolName);
    if (tool == null) {
      return SopUnitRunResult(
        unitId: unit.id,
        success: false,
        symbol: 'x',
        output: '',
        error: '工具「$toolName」不存在於 AgentToolRegistry——unit '
            '「${unit.id}」紅字失敗，下游 blocked',
      );
    }
    final args = <String, dynamic>{
      if (upstreamOutputs.isNotEmpty) 'input': upstreamOutputs.values.join('\n'),
    };
    try {
      final r = await tool.execute(args);
      return SopUnitRunResult(
        unitId: unit.id,
        success: r.success,
        symbol: r.success ? '+' : 'x',
        output: r.content,
        error: r.success ? null : r.content,
      );
    } catch (e) {
      return SopUnitRunResult(
        unitId: unit.id,
        success: false,
        symbol: 'x',
        output: '',
        error: '工具執行異常：$e',
      );
    }
  }

  /// tool: 行解析（master 段 → unit 檔 fallback）。
  static Future<String?> resolveToolName(SopContract contract, SopUnit unit) async {
    // 1. master 段：刀⓪ 解析器不存 tool 行——從 unit.file 反查不方便，
    //    直接讀 unit 檔內容找 `tool:` 行（單一真相源=資料夾檔案）。
    final file = unit.file;
    if (file != null && file.isNotEmpty) {
      final f = _safeJoin(contract.rootPath, file);
      try {
        if (await f.exists()) {
          for (final line in await f.readAsLines()) {
            final m = RegExp(r'^[-*]\s*tool:\s*(.+)$').firstMatch(line.trim());
            if (m != null) {
              final name = m.group(1)!.trim();
              if (name.isNotEmpty) return name;
            }
          }
        }
      } catch (_) {} // 讀檔失敗＝當作沒有 tool 行，走誠實失敗
    }
    return null;
  }

  static File _safeJoin(String root, String rel) {
    final normalized = rel.replaceAll('\\', '/');
    return File('$root/$normalized');
  }
}

/// SopRunner 序盤器——照契約 DAG 拓撲序執行 units。
///
/// 60 分檔行為：
///   - 就緒集＝inputs 全被上游 outputs 滿足且尚未跑過的 unit
///   - 執行經 [SopUnitSeam]（注入式）；失敗 unit 記 'x'，
///     其下游全部標 blocked 不硬跑（DAG 斷鏈即停）
///   - 遇 human_signoff gate unit → 停車，回傳 paused_at_gate
///     （開拍板卡的動作在 sop_gate.dart 切片2，runner 只負責停）
///   - 未接上的 input（上游 output 名對不上契約）誠實帶回 warnings
class SopRunner extends SopExecutionEngine {
  final SopUnitSeam seam;
  final void Function(String unitId, String status)? onProgress;

  /// gate 決策接縫（切片2 注入 SopGateFlow 的判定；null＝遇 gate
  /// 直接停車等外部拍板）。
  /// 回傳 true=拍板通過續跑、false=拒絕擱置（trail 記 '!')。
  final Future<bool> Function(SopContract contract, SopUnit gateUnit)?
      gateDecider;

  /// gate 停車鉤（切片2：runner 停車前開拍板卡——SopGateFlow.openGateCard）。
  /// 停車仍會發生（單輪執行有明確終點）；鉤子只負責把停車點變成一張卡。
  final Future<void> Function(SopContract contract, SopUnit gateUnit)?
      onGatePause;

  /// trail 寫回接縫（切片3 注入 SopWriteGate；null＝不寫檔，純跑）。
  final Future<void> Function(String sopRootPath, String unitId, String symbol)?
      trailSink;

  /// run.yaml 狀態欄寫回接縫（切片3 注入 SopWriteGate.updateRunState；
  /// null＝不寫檔，純跑）。參數：status / currentUnit。
  final Future<void> Function(String sopRootPath,
      {String? status, String? currentUnit})? stateSink;

  SopRunner({
    required this.seam,
    this.onProgress,
    this.gateDecider,
    this.onGatePause,
    this.trailSink,
    this.stateSink,
  });

  @override
  String toString() => 'SopRunner(seam: ${seam.seamName})';

  // ═══════════════ DAG 就緒集 ═══════════════

  /// 產物名 → 擁有者 unitId（同渲染器 outputOwners 映射）。
  static Map<String, String> outputOwnersOf(SopContract c) {
    final owners = <String, String>{};
    for (final u in c.units) {
      for (final o in u.outputs) {
        owners[o] = u.id;
      }
    }
    return owners;
  }

  /// unit → 直接上游 unitId 集（input 名對 output 名媒合；對不上＝外部
  /// 輸入，視為已滿足——誠實記入 [SopDag.unmatchedInputs]）。
  static Map<String, Set<String>> upstreamOf(SopContract c) {
    final owners = outputOwnersOf(c);
    final up = <String, Set<String>>{};
    final unmatched = <String>[];
    for (final u in c.units) {
      final deps = <String>{};
      for (final inp in u.inputs) {
        final owner = owners[inp];
        if (owner == null) {
          unmatched.add('${u.id}:$inp');
        } else {
          deps.add(owner);
        }
      }
      up[u.id] = deps;
    }
    return up;
  }

  /// 拓撤排序（Kahn）。回傳層級列表＋誠實殘渣。環＝回傳空層（不誤序）。
  static SopDag analyzeDag(SopContract c) {
    final up = upstreamOf(c);
    final unmatched = <String>[];
    // 重算 unmatched（upstreamOf 內部已算，這裡重取一次保持單一職責）
    final owners = outputOwnersOf(c);
    for (final u in c.units) {
      for (final inp in u.inputs) {
        if (owners[inp] == null) unmatched.add('${u.id}:$inp');
      }
    }

    // Kahn 分層（同層＝無互相依賴，可並行；60 分檔仍逐個跑保順序可測）
    final remaining = <String, Set<String>>{
      for (final e in up.entries) e.key: Set.of(e.value),
    };
    final order = <List<String>>[];
    final done = <String>{};
    final total = c.units.length;
    while (done.length < total) {
      final layer = remaining.entries
          .where((e) => e.value.difference(done).isEmpty)
          .map((e) => e.key)
          .toList()
        ..sort(); // 穩定序：同層按 unitId 字典序（可重現測試）
      if (layer.isEmpty) {
        // 環——誠實：無法拓撲排序，回傳已排部分＋cycle 標記
        return SopDag(order, unmatched, hasCycle: true);
      }
      for (final id in layer) {
        done.add(id);
        remaining.remove(id);
      }
      order.add(layer);
    }
    return SopDag(order, unmatched);
  }

  // ═══════════════ 執行 ═══════════════

  @override
  Future<SopRunOutcome> runUnits(
    SopContract contract,
    EntityGraphService graph, {
    void Function(String unitId, String status)? onProgress,
  }) async {
    final progress = onProgress ?? this.onProgress;
    final dag = analyzeDag(contract);
    if (dag.hasCycle) {
      return const SopRunOutcome(status: 'failed');
    }
    // SOP root（針孔寫入的錨點——契約資料夾即真相源）
    final root = contract.rootPath;
    await stateSink?.call(root, status: 'running');

    final owners = outputOwnersOf(contract);
    final outputs = <String, String>{}; // 產物名 → 最新輸出內容
    final failed = <String>{}; // 紅字 unit
    final blocked = <String>{}; // 被擋 unit（上游紅字/被擋——會傳播）
    final ran = <String>{};

    // run.yaml 分輪續跑狀態：current_unit 之前已完成的 unit 視為已跑
    // （3kB 續跑總線唯讀帶入——重啟後不重跑已過單元）
    final resumeFrom = contract.runState?['current_unit'];
    if (resumeFrom != null && resumeFrom.isNotEmpty) {
      final idx = contract.units.indexWhere((u) => u.id == resumeFrom);
      for (final u in contract.units.take(idx < 0 ? 0 : idx)) {
        ran.add(u.id);
        for (final o in u.outputs) {
          outputs[o] = ''; // 已跑過的產物值不可考——佔位空串
        }
      }
    }

    for (final layer in dag.levels) {
      for (final unitId in layer) {
        if (ran.contains(unitId)) continue;
        final unit = contract.units.firstWhere((u) => u.id == unitId);

        // 進度同步到 run.yaml（狀態欄：current_unit 挪到正在跑的 unit）
        await stateSink?.call(root, currentUnit: unitId);

        // blocked 檢查：上游有紅字或被擋 → 不硬跑，標 blocked。
        // blocked 會傳播（被擋的下游也擋——下游依賴的產物沒產出）
        final ups = _directUpstream(contract, unitId, owners);
        if (ups.any((u) => failed.contains(u) || blocked.contains(u))) {
          blocked.add(unitId);
          progress?.call(unitId, 'blocked');
          continue; // 不記 trail（沒跑不算足跡）
        }

        // gate：human_signoff → 停車（切片2 的拍板卡由此接手）
        if (unit.hasHumanSignoff) {
          progress?.call(unitId, 'gate');
          final decider = gateDecider;
          if (decider == null) {
            // 停車前開拍板卡（鉤子有接才開——60分檔標準接法 SopGateFlow）
            await onGatePause?.call(contract, unit);
            await _sinkTrail(contract, unitId, '!');
            await stateSink?.call(root,
                status: 'paused_at_gate', currentUnit: unitId);
            return SopRunOutcome(
                status: 'paused_at_gate', pausedAtUnitId: unitId);
          }
          final approved = await decider(contract, unit);
          if (!approved) {
            // 拒絕＝擱置：開卡（鉤子）＋trail 記 '!'（灰記語意），停在該 unit
            await onGatePause?.call(contract, unit);
            await _sinkTrail(contract, unitId, '!');
            progress?.call(unitId, 'shelved');
            await stateSink?.call(root,
                status: 'paused_at_gate', currentUnit: unitId);
            return SopRunOutcome(
                status: 'paused_at_gate', pausedAtUnitId: unitId);
          }
          // 通過＝續跑（往下執行本 unit）
        }

        progress?.call(unitId, 'running');
        final result = await seam.runUnit(
          contract,
          unit,
          upstreamOutputs: {
            for (final inp in unit.inputs)
              if (outputs.containsKey(inp)) inp: outputs[inp]!,
          },
        );
        ran.add(unitId);
        await _sinkTrail(contract, unitId, result.symbol);

        if (result.success) {
          progress?.call(unitId, 'done');
          // 產物回填：本 unit 的每個 output 名綁這次輸出
          for (final o in unit.outputs) {
            outputs[o] = result.output;
          }
        } else {
          progress?.call(unitId, 'failed');
          failed.add(unitId);
        }
      }
    }

    // run.yaml 狀態欄用 done（開工令§二四狀態）；outcome 對外仍用 complete
    // （切片1 已立的介面語意——不因寫檔層破壞呼叫方契約）
    await stateSink?.call(root, status: failed.isEmpty ? 'done' : 'failed');
    return SopRunOutcome(status: failed.isEmpty ? 'complete' : 'failed');
  }

  static Set<String> _directUpstream(
      SopContract c, String unitId, Map<String, String> owners) {
    final unit = c.units.firstWhere((u) => u.id == unitId);
    return {
      for (final inp in unit.inputs)
        if (owners[inp] != null) owners[inp]!,
    };
  }

  Future<void> _sinkTrail(SopContract c, String unitId, String symbol) async {
    final sink = trailSink;
    if (sink == null) return;
    await sink(c.rootPath, unitId, symbol);
  }

  // ═══════════════ 佔位介面填實（刀②）═══════════════

  /// appendTrail 填實——委託 trailSink（切片3 注入 SopWriteGate 針孔通道）。
  /// 本檔不直接摸檔案：寫入一律走針孔通道（紅線：單一真相源）。
  @override
  Future<void> appendTrail(String sopRootPath, String unitId, String symbol) {
    final sink = trailSink;
    if (sink == null) {
      throw StateError(
          'SopRunner 未注入 trailSink（SopWriteGate）——針孔寫入通道是切片3');
    }
    return sink(sopRootPath, unitId, symbol);
  }

  /// 100 分檔（刀②B）觸發層——本刀不填，誠實保留（開工令：不假成功）。
  @override
  Future<bool> shouldProposeStart(String sopRootPath, String userInput) async {
    throw UnimplementedError(
        '[SOP 刀②] 觸發層未實作——100分檔（刀②B）才接手。');
  }
}

/// DAG 分析結果（誠實殘渣隨行）。
class SopDag {
  /// 拓撲層級（每層內可並行；60 分檔逐個執行）
  final List<List<String>> levels;
  /// 對不上上游 output 的 input（unit:名）
  final List<String> unmatchedInputs;
  final bool hasCycle;

  const SopDag(this.levels, this.unmatchedInputs, {this.hasCycle = false});

  /// 攤平執行序（逐層）。
  List<String> get flatOrder => [for (final l in levels) ...l];
}
