// sop_tools.dart
// [SOP.md 渲染器 刀⓪ 2026-12-10] sop_render agent 工具
//
// 入口鐵則（案卷紅線3「新入口走既有匯入」）：不開新 UI 按鈕——
// 走既有 AgentToolRegistry 工具通道（同 skill_search/skill_load 模式），
// agent 對話裡說「把 ~/xxx 渲染成 SOP 畫布」即可觸發。
//
// 工具行為：SopFolderParser.parse（唯讀解碼）→ SopCanvasRenderer.render
// （setCanvasProps/addRelation 正規寫入通道）→ 回報數字（宣稱附證據）。
// 解析失敗誠實報錯（寧紅字不假成功），附 warnings。

import '../agent_loop/agent_tool.dart';
import '../entity_graph/entity_graph_service.dart';
import 'sop_canvas_renderer.dart';
import 'sop_contract.dart';

/// sop_render——把 SOP.md 資料夾渲染成共視畫布（30分檔：看得見）。
class SopRenderTool extends AgentTool {
  final EntityGraphService Function() graphFactory;

  SopRenderTool({required this.graphFactory});

  @override
  String get name => 'sop_render';

  @override
  String get description =>
      '把一個 SOP.md 資料夾渲染成共視畫布（DAG 節點＋連線＋gate 拍板芯片＋'
      'trails 足跡狀態）。資料夾需含 .sop.md master 契約（或退化形單一 .md '
      '步驟文件）；trails.log/run.yaml/sop-workspace.yaml 有則自動讀。'
      '冪等：同資料夾重跑＝更新不重複。'
      '注意：只是「看得見」（渲染），不自動執行單元。';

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

    // 1. 唯讀解析（失敗誠實報，不裝成功）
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

    // 2. 正規寫入通道渲染
    try {
      final renderer = SopCanvasRenderer(graph: graphFactory());
      final report = await renderer.render(contract);
      final buf = StringBuffer();
      buf.writeln('SOP「${contract.name}」已渲染到畫布「'
          '${SopCanvasRenderer.canvasTitlePrefix}${contract.name}」：');
      buf.writeln('節點 ${report.nodesCreated + report.nodesUpdated}'
          '（新建 ${report.nodesCreated}、更新 ${report.nodesUpdated}）、'
          '連線 ${report.connectionsCreated}。');
      if (report.unmatchedInputs.isNotEmpty) {
        buf.writeln('未對上上游的 input（近似映射殘渣，誠實呈現）：'
            '${report.unmatchedInputs.join('、')}');
      }
      if (report.orphanTrailUnits.isNotEmpty) {
        buf.writeln('trails 有但契約沒有的 unit：'
            '${report.orphanTrailUnits.join('、')}');
      }
      if (contract.warnings.isNotEmpty) {
        buf.writeln('解析警告：${contract.warnings.join('；')}');
      }
      return AgentToolResult.success(buf.toString());
    } catch (e) {
      return AgentToolResult.failure('渲染失敗：$e', toolName: name);
    }
  }
}
