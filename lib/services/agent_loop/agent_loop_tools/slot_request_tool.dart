/// 🧭 slot_request — 向羅盤精靈要工具（插槽行為化 v2，Blue 拍板 2026-11-26③）
///
/// 「agent 先理解語意→向羅盤精靈要工具→精靈看全部卡挑對的丟」——
/// 本工具是 agent 端的那一句「要」：agent 帶上想做的事（need），
/// 精靈（SlotSpirit.match）掃全部卡（skill 目錄＋插槽 registry，
/// 停用卡經 disabledSkillNames 排除）挑對的，把可用摘要回傳進下一輪 context。
///
/// 帶錯工具下一輪學習：slot_invoke 失敗時自行 recordFeedback（在
/// slot_invoke_tool 內），本工具的失敗（要不到武器）也記一條。

import '../agent_tool.dart';
import '../../skills/skill_catalog.dart';
import '../../slots/slot_registry.dart';
import '../../slots/slot_spirit.dart';

class SlotRequestTool extends AgentTool {
  /// 注入點（測試用；null＝走 SlotRegistry/SkillCatalog 現成正道）
  final SlotRegistry? registry;
  final SkillCatalog? catalog;

  SlotRequestTool({this.registry, this.catalog});

  @override
  String get name => 'slot_request';

  @override
  String get description =>
      '向羅盤精靈要工具：帶上你想做的事（need，一句白話），'
      '精靈掃描全部已掛載的武器卡（技能／網頁插槽）語意匹配後，'
      '把選中工具的可用摘要丟給你（含怎么用與本地/需雲端標記）。'
      '不知道用什麼工具時先問精靈，不要亂猜工具名。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'need',
          description: '你想做的事，一句白話（例：「把這段文字做成圖表」）',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final need = args['need']?.toString().trim() ?? '';
    if (need.isEmpty) {
      return AgentToolResult.failure('need 參數為空——告訴精靈你想做什麼。',
          toolName: name);
    }
    final cards = SlotSpirit.match(
      need: need,
      registry: registry,
      catalog: catalog,
    );
    if (cards.isEmpty) {
      return AgentToolResult.success(
        '精靈掃完了：目前軍火庫裡沒有對「$need」的卡。'
        '可用路徑：①換個說法再問一次 ②既有工具直接做 ③跟使用者說「'
        '這個能力還沒掛載」（插槽管理頁可新增）。',
      );
    }
    final lines = cards.map((c) => c.summaryLine).join('\n');
    // [pstack 借鑑 2026-12-29] 流程卡帶使用指引：先 skill_load 走流程，
    // 流程中引用的原則再按需 skill_load——不一次灌全文。
    final hasPlaybook = cards.any((c) => c.isPlaybook);
    final playbookTip = hasPlaybook
        ? '\n〔流程卡〕先 skill_load 流程卡照步驟走；步驟提到的原則或工具'
            '再用 skill_load／slot_request 按需取，不要一次全載。'
        : '';
    return AgentToolResult.success(
      '羅盤精靈為你遞上 ${cards.length} 張武器卡：\n$lines\n'
      '選一張用；不合用就換說法再 slot_request 問。$playbookTip',
      metadata: {
        'cards': cards.map((c) => c.name).toList(),
        if (hasPlaybook) 'playbooks': cards.where((c) => c.isPlaybook).map((c) => c.name).toList(),
      },
    );
  }
}
