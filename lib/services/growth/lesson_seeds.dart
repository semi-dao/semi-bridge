// lesson_seeds.dart
// [刀② 2026-11-28 Blue 拍板 A 案] 病例補丁搬家——prompt 裡純粹由歷史病例
// 長出來的硬編碼規則段，搬進 GrowthLedger 教訓卡機制：規則不再是死文本，
// 而是走「夢的藥回灌」通道（LifeTreeStore.activeLessons：7 天效期＋上限
// 3 張＋fail-open）注入每一輪 prompt。過期的教訓變迷信——效期到了由引擎
// （digestTick）或下次啟動重新長卡，等於「最近還撞過這個坑」的續住證明。
//
// 發卡配方（同 growth_engine 消化②⑤模式）：
//   - decision=maintain：自動裁決入 activeLessons 候補
//   - 查重：教訓前 40 字 = lesson key（activeLessons GROUP BY 同款口徑），
//     7 天內已有同教訓 → 跳過（冪等，重啟不重複長卡）
//   - conclusion 前 100 字必須說完規則重點（prompt 端 _clipLesson 上限）
//   - sourceClues 帶病例出處——卡上寫得出「哪年哪月誰抓包的」
//   - fail-open：LifeTreeStore 本身 addDream 失敗回 -1，絕不阻斷啟動

import 'package:flutter/foundation.dart';

import '../life_tree/life_tree_store.dart';

/// 一顆病例種子：一條從歷史病例長出來的行為教訓
class LessonSeed {
  final String conclusion;
  final List<String> sourceClues;
  const LessonSeed({required this.conclusion, this.sourceClues = const []});

  /// 查重鍵——前 40 字（activeLessons/growth_engine 同口徑）
  String get lessonKey =>
      conclusion.length <= 40 ? conclusion : conclusion.substring(0, 40);
}

class LessonSeeds {
  LessonSeeds._();

  /// 試點種子（刀②第一步）：只搬「禁止空回饋確認句」一條，
  /// 驗證注入鏈（seed→activeLessons→prompt）真的通，綠了才續搬。
  /// 後續種子由 seedAll 的冪等機制自然補發，不需要一次到位。
  static const List<LessonSeed> seeds = [
    LessonSeed(
      conclusion: '禁止空回饋確認句：結尾不準加「要不要我再確認／再問你」'
          '這類空泛句——有具體建議就直接講（一條就好），沒有就收在答案'
          '本身；要使用者決定就給具體選項，不是開放式「你想怎麼做」。',
      sourceClues: [
        '病例出處：2026-11-04 Blue 抓包（原 prompt 待決策卡鐵則第5條）',
        '搬遷來源：Harness 刀②病例補丁搬家（試點第一條）',
      ],
    ),
    // [刀②續搬——試點綠燈後補上，逐條對應原 prompt 段落]
    LessonSeed(
      conclusion: '承諾必須同行動：說「我去查／等我一下」就在這一輪直接發工具'
      '呼叫，別只留口頭承諾結束回合；你沒有背景工作，「之後再跟你說」類承諾'
      '永遠不會兌現——要未來追蹤就寫進待決策卡，或明說沒有自動機制。',
      sourceClues: [
        '病例出處：2026-11-04 Blue 抓包（原 決策引導守則 6/7 條）',
        '搬遷來源：Harness 刀②病例補丁搬家（續搬）',
      ],
    ),
    LessonSeed(
      conclusion: '成功必須有證據：工具回紅字＝失敗就如實說，絕不包裝成成功；'
      '寫入類操作要用讀取工具回讀驗證；同一個錯撞兩次就換路、讀懂錯誤訊息；'
      '每句「已完成」都要指得出綠字證據，指不出就寫「未完成＋原因＋下一步」。',
      sourceClues: [
        '病例出處：2026-10-05 提案工具連 8 次紅字卻宣稱已成功提交',
        '搬遷來源：Harness 刀②病例補丁搬家（原 成功驗證鐵則）',
      ],
    ),
    LessonSeed(
      conclusion: '對話衛生：新議題＝開新對話（長對話歷史是每輪 context 負擔，'
      '病例：沿用 194 則舊歷史燒 \$9）；對話標題必須看得出用途，絕不留「未命名」；'
      '測試完主動告知可關閉，保持列表乾淨。',
      sourceClues: [
        '病例出處：2026-09-21 舊對話 context burn 教訓',
        '搬遷來源：Harness 刀②病例補丁搬家（原 對話衛生守則）',
      ],
    ),
  ];

  /// 補發缺少的種子卡（冪等：7 天內已有同 lesson key 就跳過；過期→補新卡
  /// =「最近還撞過這個坑」的續住證明）。回傳本輪新發卡數。
  /// fail-open：任何失敗回已發數，不 throw。
  static int seedAll({DateTime? now}) {
    var issued = 0;
    final t = now ?? DateTime.now();
    try {
    final fresh = LifeTreeStore.instance.recentDreams(limit: 200).where(
        (d) => !d.createdAt.isBefore(t.subtract(const Duration(days: 7))));
    // 查重鍵＝前 40 字；被引用升級的卡 conclusion 帶「[已用於白天·升級] 」
    // 前綴（promoteDraftsReferenced）——一併剝除，否則引用過的卡會被誤判
    // 為新教訓重複長卡（引用＝複驗，不該觸發補發）。
    String strip(String c) => c.startsWith('[已用於白天·升級] ')
        ? c.substring('[已用於白天·升級] '.length)
        : c;
    final existing = fresh
        .map((d) => strip(d.conclusion))
        .map((c) => c.length <= 40 ? c : c.substring(0, 40))
        .toSet();
      for (final s in seeds) {
        if (existing.contains(s.lessonKey)) continue;
        final id = LifeTreeStore.instance.addDream(LifeTreeDream(
          branchType: 'lesson_seed', // 專用通道：不進 activeLessons 候補
          // （不然 4 張種子卡會常駐搶走夢的藥 3 張座位——夢卡被永久擠壓）。
          // 注入走 promptSection 確定性段；decision=maintain 保留語意：
          // 自動裁決、裁決依據=歷史病例（非自評）。
          conclusion: s.conclusion,
          decision: 'maintain',
          sourceClues: s.sourceClues,
          createdAt: t,
        ));
        if (id > 0) issued++;
      }
      if (issued > 0) {
        debugPrint('[Growth] 病例種子卡：本輪補發 $issued 張（lesson seeds）');
      }
    } catch (e) {
      debugPrint('[Growth] seedAll 失敗（fail-open）: $e');
    }
    return issued;
  }

  /// 種子教訓的確定性注入段（static 區）——activeLessons 上限 3 張會被夢卡
  /// 擠掉座位，病例教訓不能靠抽籤上車：此段保證 7 天效期內每輪必達。
  /// [alreadyInjected]：夢的藥段已帶上的 conclusion 前綴，去重防雙重注入。
  static String? promptSection({
    DateTime? now,
    Set<String> alreadyInjected = const {},
  }) {
    final t = now ?? DateTime.now();
    try {
      final seedKeys = {for (final s in seeds) s.lessonKey};
      String key(String c) {
        if (c.startsWith('[已用於白天·升級] ')) {
          c = c.substring('[已用於白天·升級] '.length);
        }
        return c.length <= 40 ? c : c.substring(0, 40);
      }

      final lines = <String>[];
      final seen = <String>{};
      for (final d in LifeTreeStore.instance.recentDreams(limit: 200)) {
        if (d.createdAt.isBefore(t.subtract(const Duration(days: 7)))) continue;
        final k = key(d.conclusion);
        if (!seedKeys.contains(k) || !seen.add(k)) continue;
        if (alreadyInjected.contains(k)) continue;
        final c = d.conclusion;
        lines.add('- ${c.length > 100 ? '${c.substring(0, 100)}…' : c}');
      }
      if (lines.isEmpty) return null;
      return '''
## 病例教訓卡（歷史病例長出來的——7 天效期，沒再撞就自動退場，不是死文本）

${lines.join('\n')}
''';
    } catch (e) {
      debugPrint('[Growth] promptSection 失敗（fail-open）: $e');
      return null;
    }
  }
}
