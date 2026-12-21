// sop_run_tool.dart
// [SOP.md 刀② 60分檔 2026-12-10] sop_run agent 工具——切片4 活體入口
//
// 入口鐵則（案卷紅線3）：不開新 UI——走 AgentToolRegistry 既有通道，
// agent 對話裡說「執行 ~/xxx 的 SOP」即可觸發。
//
// 行為（開工令§一序盤器組裝）：SopRunner＋SopGateFlow（拍板卡）＋
// SopWriteGate（針孔）三件套接線：
//   - 跑到 gate 停車 → 開拍板卡（小橋回報停車點；使用者拍板後續輪再跑）
//   - trail 寫 trails.log（五符號）、狀態寫 run.yaml（針孔白名單）
//   - 工具不存在紅字照報（單元層不假成功）
// 冪等註記：非冪等（會推進執行）——但 run.yaml 續跑語意保證重跑不重複
// 執行已完成單元。

import '../agent_loop/agent_tool.dart';
import '../compass/decision_card_store.dart';
import '../entity_graph/entity_graph_service.dart';
import 'sop_contract.dart';
import 'sop_gate.dart';
import 'sop_runner.dart';
import 'sop_write_gate.dart';

/// sop_run——執行一個 SOP.md 資料夾（序盤器推進到下一個停車點）。
///
/// 「推進一輪」語意：從 run.yaml 記錄的進度起跑，跑到 gate 停車（開拍板
/// 卡）或跑完/失敗為止。重複呼叫＝續跑（不重跑已完成單元）。
class SopRunTool extends AgentTool {
  final SopRunToolSeam seam;

  SopRunTool({required this.seam});

  @override
  String get name => 'sop_run';

  @override
  String get description => '執行一個 SOP.md 資料夾（刀② 序盤器）：從目前'
      '進度起跑，按 DAG 拓撲序逐單元執行，寫足跡（trails.log 五符號）與'
      '狀態（run.yaml），跑到 human_signoff gate 停車並開拍板卡。'
      '重複呼叫＝續跑（不重跑已完成單元；拍板通過後下一輪繼續）。'
      '單元對應工具不存在會誠實紅字，下游標 blocked 不硬跑。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'folder_path',
          description: 'SOP 資料夾絕對路徑（root 目錄，含 .sop.md）',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final raw = args['folder_path'] ?? args['path'] ?? args['folder'] ?? '';
    final folderPath = raw.toString().trim();
    if (folderPath.isEmpty) {
      return AgentToolResult.failure('請提供 folder_path 參數', toolName: name);
    }

    // 1. 唯讀解析
    final SopContract contract;
    try {
      contract = await SopFolderParser.parse(folderPath);
    } on SopParseException catch (e) {
      return AgentToolResult.failure(
          'SOP 解析失敗：${e.message}（確認資料夾含 .sop.md master 或步驟式 .md）',
          toolName: name);
    } catch (e) {
      return AgentToolResult.failure('SOP 解析異常：$e', toolName: name);
    }

    // 2. 三件套接線（gate 拍板卡走既有 DecisionCardStore）
    final gateFlow = SopGateFlow(store: DecisionCardStore.instance);
    final writeGate = SopWriteGate();
    final unitSeam = seam.unitSeam;
    if (unitSeam == null) {
      return AgentToolResult.failure(
          'sop_run 執行接縫未接線（unitSeam=null）——registry 端 attach 遺漏',
          toolName: name);
    }
    final runner = SopRunner(
      seam: unitSeam,
      onProgress: null,
      onGatePause: (c, u) async => gateFlow.openGateCard(c, u),
      gateDecider: (c, u) async => gateFlow.gateDecisionFor(c, u.id) ?? false,
      trailSink: writeGate.appendTrail,
      stateSink: (root, {status, currentUnit}) =>
          writeGate.updateRunState(root, status: status, currentUnit: currentUnit),
    );

    // 3. 跑一輪（跑到停車點）
    try {
      final events = <String>[];
      final outcome = await runner.runUnits(
        contract,
        seam.graphFor(contract),
        onProgress: (unitId, status) => events.add('$unitId:$status'),
      );

      final buf = StringBuffer();
      buf.writeln('SOP「${contract.name}」執行一輪：${_statusText(outcome.status)}');
      if (outcome.pausedAtUnitId != null) {
        buf.writeln('停車在 gate 單元：${outcome.pausedAtUnitId}'
            '（已開拍板卡——拍板通過後再說「執行」即續跑）');
      }
      buf.writeln('事件：${events.join(' → ')}');
      return AgentToolResult.success(buf.toString());
    } catch (e) {
      return AgentToolResult.failure('SOP 執行失敗：$e', toolName: name);
    }
  }

  static String _statusText(String s) => switch (s) {
        'complete' => '跑完（全部單元完成）',
        'paused_at_gate' => '停在拍板 gate',
        'failed' => '失敗（見足跡 x 紅字）',
        _ => s,
      };
}

/// 接縫組裝包——把 runner 需要的依賴（單元執行接縫＋圖服務工廠）打包注入。
///
/// [unitSeam] 可後綁：registry 建構順序上晚於工具清單，註冊端先建工具、
/// registry 出爐後再 `attach`。
class SopRunToolSeam {
  SopUnitSeam? unitSeam;
  final EntityGraphService Function(SopContract contract) graphFor;

  SopRunToolSeam({this.unitSeam, required this.graphFor});

  /// 綁正機執行接縫（registry 出爐後接——工廠模式裡的後接線）。
  void attach(SopUnitSeam seam) => unitSeam = seam;
}
