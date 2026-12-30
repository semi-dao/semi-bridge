// slot_spirit.dart
// 🧭 羅盤精靈工具管家 — 插槽行為化 v2（Blue 拍板 2026-11-26）
//
// 拍板原文：「agent 先理解語意→向羅盤精靈要工具→精靈看全部卡挑對的丟
// →prompt 只注入一句『工具去找羅盤精靈要』；帶錯工具下一輪學習」。
//
// 本檔是精靈的全部邏輯（比照 OPTIMIZE 熱檔紀律：chat_controller/
// native_agent_loop 各只留一行 hook，邏輯全收本目錄）：
//   1. [promptHint]     — 注入的唯一一句話（無卡＝null＝不注入，相容鐵則）
//   2. [match]          — 全卡掃描＋語意匹配（複用 SkillMatcher 評分核心：
//                         keyword +1.0 / regex +2.0 / priority 加權）
//   3. [needsCloudForAgent] — 插槽卡燈號判定：4B 無 tool-calling=物理牆，
//                         依賴 agent 工具通道的卡（網頁/插件插槽）標「需雲端」；
//                         skill 卡另有本地被動注入通道（800 字截斷），本地可用。
//   4. [recordFeedback] — 帶錯工具的學習記憶（對齊 use_move 樣板
//                         move_memory_bridge 的 memoryType 記憶模式）。
//
// 武器統稱（Blue 拍板①）：skill 卡＋工具＋招式全部統稱軍火——
// 精靈回傳的摘要涵蓋三通道用法（skill_load / slot_invoke / use_move）。

import 'package:flutter/foundation.dart';

import '../agent_loop/agent_knowledge_service.dart';
import '../skills/skill_catalog.dart';
import '../skills/skill_matcher.dart';
import '../skills/skill_tools.dart';
import 'slot_registry.dart';

/// 精靈挑中的一張武器卡（skill 卡或插槽卡）
class SpiritWeaponCard {
  /// 卡片顯示名（skill name 或插槽 userLabel）
  final String name;

  /// 通道型別：'skill'（skill_load）| 'slot'（slot_invoke）
  final String channel;

  /// [pstack 借鑑 2026-12-29 Blue 拍板 A] 卡的種類：
  /// 'playbook'（流程卡：任務類型分流，<1.5KB 短 skill，先於武器卡遞出）
  /// | 'weapon'（既有 skill/slot 卡，預設）。
  /// 同一張卡可同時是 skill 通道＋playbook 種類——channel 管「怎麼拿」，
  /// kind 管「是什麼」。精靈回傳時 playbook 排前面。
  final String kind;

  /// 一行描述（摘要卡模式同款）
  final String description;

  /// 是否需要雲端（本地 4B 無 tool-calling 的物理牆判定）
  final bool needsCloud;

  const SpiritWeaponCard({
    required this.name,
    required this.channel,
    required this.description,
    required this.needsCloud,
    this.kind = 'weapon',
  });

  bool get isPlaybook => kind == 'playbook';

  /// 注入下一輪 context 的可用摘要（一張卡一行：名字＋描述＋怎麼用）
  String get summaryLine {
    final cloudTag = needsCloud ? '〔需雲端〕' : '〔本地可用〕';
    final kindTag = isPlaybook ? '〔流程〕' : '';
    final usage = channel == 'skill'
        ? '用法：skill_load("$name") 取完整程序'
        : '用法：slot_invoke(slot_name: "$name", instruction: "你的指令")';
    return '· $name$kindTag $cloudTag — $description（$usage）';
  }
}

/// 插槽卡評分暫存（精靈內部用）
class _ScoredSlot {
  final SlotRecord slot;
  final double score;
  const _ScoredSlot(this.slot, this.score);
}

/// 羅盤精靈工具管家——插槽行為化 v2 的神經中樞（純靜態，fail-open 全包）
class SlotSpirit {
  SlotSpirit._();

  /// prompt 注入的唯一一句話（chat 軌雲端分支／派工軌／心跳軌共用）。
  ///
  /// 相容鐵則（Blue 拍板）：**沒卡時不注入**（回傳 null，零回歸）——
  /// SlotRegistry 無卡且 skill 目錄未載入/空＝軍火庫是空的，不注入廢話。
  static String? promptHint({SlotRegistry? registry, SkillCatalog? catalog}) {
    try {
      final reg = registry ?? SlotRegistry.instance;
      final cat = catalog ?? SkillCatalog.instance;
      final hasSlotCards = !reg.isLoaded ? false : !reg.isEmpty;
      final hasSkillCards = cat.isLoaded && cat.all.isNotEmpty;
      if (!hasSlotCards && !hasSkillCards) return null;
      return '''
## 武器（工具／技能／招式）
你的武器不在這清單裡——工具去找羅盤精靈要：slot_request(need: "你想做的事")，精靈看全部卡挑對的丟給你。招式（訓練夥伴錄的操作序列）用 list_moves 查。拿錯工具被回報時，誠實換路——精靈會記住這次帶錯的經驗。
''';
    } catch (_) {
      return null; // fail-open：精靈掛了照常組 prompt（同舊 injector 回 null 語義）
    }
  }

  /// 全卡掃描＋語意匹配——slot_request 的本體。
  ///
  /// 三類武器一次掃：
  ///   skill 卡（SkillCatalog 目錄）→ SkillMatcher.matchEntries 現成評分
  ///   （停用連動：SlotRegistry 非 running 的 skill 卡經 disabledSkillNames 排除）
  ///   插槽卡（SlotRegistry 網頁/插件卡）→ userLabel/分類關鍵字比對
  static List<SpiritWeaponCard> match({
    required String need,
    int maxResults = 3,
    SlotRegistry? registry,
    SkillCatalog? catalog,
  }) {
    final cards = <SpiritWeaponCard>[];
    final reg = registry ?? SlotRegistry.instance;

    // ── skill 卡：複用 SkillMatcher（keyword/regex/priority 同款評分）──
    try {
      final cat = catalog ?? SkillCatalog.instance;
      if (cat.isLoaded) {
        final disabled = SkillTools.disabledSkillNames(reg);
        final hits = SkillMatcher.matchEntries(
          entries:
              cat.all.where((e) => !disabled.contains(e.name)).toList(),
          message: need,
          maxResults: maxResults,
        );
        for (final e in hits) {
          cards.add(SpiritWeaponCard(
            name: e.name,
            channel: 'skill',
            // [pstack 借鑑 2026-12-29] category=playbook 的短 skill 是流程卡：
            // 先於武器卡遞出（任務類型分流），agent 照步驟走、步驟引用
            // 的原則再 skill_load 按需讀。
            kind: e.category == 'playbook' ? 'playbook' : 'weapon',
            description: e.description,
            // skill 卡有本地被動注入通道（localMode 800 字截斷）＝本地可用
            needsCloud: false,
          ));
        }
      }
    } catch (_) {
      // fail-open：目錄沒載入只是少一類武器，不擋精靈
    }

    // ── 插槽卡（網頁/插件）：分數＝label/分類命中數，雲端物理牆如實標 ──
    try {
      if (reg.isLoaded) {
        final lower = need.toLowerCase();
        final scored = <_ScoredSlot>[];
        for (final s in reg.all.where((s) => s.isRunning)) {
          if (s.sourceRepo.startsWith('skill://')) continue; // skill 卡走上面
          double score = 0;
          if (s.userLabel.isNotEmpty && lower.contains(s.userLabel.toLowerCase())) {
            score += 2.0; // 名字命中（regex 級精度同款權重）
          }
          // [第三輪 R3 實測 2026-11-26] 語意匹配雙向：
          // need 包含 category（「內容創作工具」命中「內容創作」）
          // 或 category 的詞素出現在 need（「做圖表」應命中「圖表」在
          // label/category 中的卡——字詞級 substring 比對，2 字以上詞素）
          if (s.category.isNotEmpty &&
              (need.contains(s.category) ||
                  _hasSharedToken(need, '${s.category}${s.userLabel}'))) {
            score += 1.0;
          }
          final repoSlug = extractRepoSlug(s.sourceRepo);
          final repoName = repoSlug.contains('/') ? repoSlug.split('/').last : repoSlug;
          if (repoName.isNotEmpty && lower.contains(repoName.toLowerCase())) {
            score += 1.0;
          }
          if (score > 0) scored.add(_ScoredSlot(s, score));
        }
        scored.sort((a, b) => b.score.compareTo(a.score));
        for (final e in scored.take(maxResults)) {
          cards.add(SpiritWeaponCard(
            name: e.slot.userLabel,
            channel: 'slot',
            description: '${e.slot.category}·網頁插槽（Tier1 WebView 軟通道：'
                '注入指令＋回讀結果）',
            needsCloud: needsCloudForAgent(e.slot),
          ));
        }
      }
    } catch (_) {
      // fail-open
    }

    // [pstack 借鑑 2026-12-29] 流程卡（playbook）先遞：stable sort 保序，
    // 同類內仍照原分數；非 playbook 卡 kind 全是 'weapon'＝零回歸。
    final ordered = [...cards]..sort(
        (a, b) => (b.isPlaybook ? 1 : 0).compareTo(a.isPlaybook ? 1 : 0));
    return ordered.take(maxResults).toList();
  }

  /// 插槽卡燈號判定（Blue 拍板④：本地可用/需雲端）。
  ///
  /// 判定=該卡依賴是否有 tool-calling 需求：
  /// - skill:// 卡 → agent 端走 skill_load/skill_search（本地軌另有被動注入
  ///   天花板）→ 本地可用
  /// - 網頁/插件插槽 → 唯一通道 slot_invoke（tool call）→ 本地 4B 物理牆
  ///   （無 tool-calling）→ 需雲端
  static bool needsCloudForAgent(SlotRecord slot) =>
      !slot.sourceRepo.startsWith('skill://');

  /// 帶錯工具學習——失敗回報寫一條記憶（對齊 move_memory_bridge 樣板：
  /// memoryType=experience，agent_memories 經驗表不跑衰減、embedding 可撈）。
  ///
  /// 回傳是否落地成功（fail-open：寫入失敗不阻斷工具本身）。
  ///
  /// [feedbackWriter] 注入點：SlotInvokeTool 生產路徑會把自己的測試注入口
  /// 原樣轉傳（工具→精靈一條線），故不加 @visibleForTesting；
  /// null＝走 AgentKnowledgeService createMemory 正道
  /// →MemoryGateway writeFact→agent_memories＋向量鏡像。
  static Future<bool> recordFeedback({
    required String toolName,
    required String need,
    required String reason,
    SlotSpiritWriter? feedbackWriter,
  }) async {
    final title = '經驗：向精靈要工具「$need」帶了「$toolName」（失敗）';
    final content = '向羅盤精靈要「$need」時精靈遞了「$toolName」，失敗：$reason\n'
        '下次同類需求要換武器或換說法再問精靈。\n'
        '時間：${DateTime.now().month}/${DateTime.now().day}';
    try {
      final writer = feedbackWriter;
      if (writer != null) {
        await writer(
          title: title,
          content: content,
          tags: 'experience, slot, 工具帶錯, 羅盤精靈',
        );
      } else {
        await AgentKnowledgeService.instance.createMemory(
          title: title,
          content: content,
          tags: 'experience, slot, 工具帶錯, 羅盤精靈',
          memoryType: 'experience',
        );
      }
      return true;
    } catch (e) {
      debugPrint('[SlotSpirit] 帶錯工具記憶寫入失敗（不阻斷）: $e');
      return false;
    }
  }

  /// [第三輪 R3] 字詞級語意共享判定：need 與卡的（category+label）
  /// 有沒有共享 2 字以上的連續字串。中文無空格分詞，用滑窗子字串
  /// （2-4 字窗）對撞——「做圖表」↔「圖表工廠」共享「圖表」命中。
  /// 英文情境由外層 lowercase contains 覆蓋。
  static bool _hasSharedToken(String need, String haystack) {
    final n = need.trim();
    if (n.length < 2) return false;
    for (var len = 4; len >= 2; len--) {
      for (var i = 0; i + len <= n.length; i++) {
        final window = n.substring(i, i + len);
        if (haystack.contains(window)) return true;
      }
    }
    return false;
  }
}

/// 記憶寫入器簽名（注入點用）
typedef SlotSpiritWriter = Future<void> Function({
  required String title,
  required String content,
  required String tags,
});
