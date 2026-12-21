// concept_extract_tool.dart
// [清單1-P3 2026-12-10] 概念抽取批次入口——掛 AgentTool（不開新按鈕紅線）。
//
// Agent 對話即可驅動首抽：`concept_extract(action=run, limit=N)` 夜戰分批
// 跑全 vault；`action=coverage` 只看上次記帳統計（零成本）。
//
// 蜂兵調用鏈 = ConceptExtractor.instance（DGX vLLM 18400 階梯，資料主權合法）。

import '../../entity_graph/concept_extractor.dart';
import '../agent_tool.dart';

class ConceptExtractTool extends AgentTool {
  ConceptExtractTool();

  @override
  String get name => 'concept_extract';

  @override
  String get description => '概念抽取：把 vault 文字筆記抽取成概念關係圖'
      '（實體+六型關係，落 EntityRelationStore 進 3D 星系圖譜）。'
      '蜂兵=DGX 本地模型（資料不出本地）。run=跑一批（夜戰分批，每檔間隔抽）、'
      'coverage=看記帳統計。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'action',
          description: 'run=跑一批抽取｜coverage=看抽取記帳統計',
          required: true,
          defaultValue: 'coverage',
        ),
        AgentToolParamSpec(
          name: 'limit',
          description: 'run 時本批最多抽幾檔（夜戰分批限量，預設 10，建議 ≤20）',
          required: false,
          defaultValue: '10',
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final action = (args['action'] ?? 'coverage').toString();
    final limit = int.tryParse(args['limit']?.toString() ?? '10') ?? 10;

    switch (action) {
      case 'run':
        if (limit < 1 || limit > 50) {
          return AgentToolResult.failure(
              'limit 需在 1-50（夜戰分批限量——DGX 免錢但要禮貌）');
        }
        final coverage = await ConceptExtractor.instance.extractVaultBatch(
          limit: limit,
          pauseBetween: const Duration(milliseconds: 500),
        );
        return AgentToolResult.success(
          '概念抽取完成（蜂兵=DGX 本地）。\n$coverage\n'
          '下次再 run 即續抽未處理檔（增量記帳冪等）。',
          metadata: {
            'filesAttempted': coverage.filesAttempted,
            'filesSucceeded': coverage.filesSucceeded,
            'filesFailed': coverage.filesFailed,
            'entitiesExtracted': coverage.entitiesExtracted,
            'relationsExtracted': coverage.relationsExtracted,
            'relationsLowConfidence': coverage.relationsLowConfidence,
          },
        );
      case 'coverage':
        final stats = ConceptExtractor.instance.coverageFromLog();
        return AgentToolResult.success(
          '抽取記帳統計：\n$stats',
          metadata: stats,
        );
      default:
        return AgentToolResult.failure(
            'action 不明：$action（可用：run/coverage）');
    }
  }
}
