// lesson_seeds_pilot_test.dart
// [刀② 2026-11-28 Blue 拍板 A 案·試點] 病例補丁搬遷的注入鏈斷言——
// seedAll 發卡 → activeLessons（夢的藥通道）→ 下一輪 prompt 真的含該教訓。
// 綠了才續搬其餘條目。跑法：
//   flutter test test/services/growth/lesson_seeds_pilot_test.dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/growth/lesson_seeds.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    LifeTreeStore.dbPathOverride = '/tmp/lesson_seeds_pilot_tree.db';
    if (File('/tmp/lesson_seeds_pilot_tree.db').existsSync()) {
      File('/tmp/lesson_seeds_pilot_tree.db').deleteSync();
    }
  });

  test('試點：seedAll 發出「禁止空回饋確認句」教訓卡', () {
    final issued = LessonSeeds.seedAll();
    expect(issued, greaterThan(0), reason: '新庫必補發種子卡');
    final dreams = LifeTreeStore.instance.recentDreams(limit: 20);
    expect(
      dreams.any((d) => d.conclusion.contains('禁止空回饋確認句') && d.decision == 'maintain'),
      isTrue,
      reason: '種子卡落成且 decision=maintain（自動裁決入候補）',
    );
  });

  test('試點：種子卡走專用通道（不搶夢的藥座位），由 promptSection 確定性注入', () {
    final lessons = LifeTreeStore.instance.activeLessons();
    expect(
      lessons.any((d) => d.conclusion.contains('禁止空回饋確認句')),
      isFalse,
      reason: 'lesson_seed 分支不進 activeLessons——夢的藥 3 張座位留給夢卡',
    );
    final section = LessonSeeds.promptSection();
    expect(section, isNotNull);
    expect(section!, contains('禁止空回饋確認句'),
        reason: 'promptSection 確定性段抓到卡（7 天效期內每輪必達）');
  });

  test('試點：下一輪 prompt 注入斷言——教訓真的出現在 system prompt', () {
    final prompt = AgentLoopPromptBuilder.build(
      toolRegistry: AgentToolRegistry(),
    );
    expect(prompt, contains('病例教訓卡'), reason: '病例教訓卡段必須在');
    expect(prompt, contains('禁止空回饋確認句'),
        reason: '刀②試點終點：搬進教訓卡的規則必須經注入鏈回到模型眼前');
    // 續搬條目同樣經教訓卡通道達模型
    expect(prompt, contains('承諾必須同行動'));
    expect(prompt, contains('成功必須有證據'));
    expect(prompt, contains('對話衛生：新議題＝開新對話'));
    // 原 prompt 死文本段落已刪（病例補丁不再是硬編碼全文）
    expect(prompt.contains('空泛的「要不要我再做一次」句'), isFalse,
        reason: '原第5條全文已從 prompt 移除（搬遷非複製）');
    expect(prompt, isNot(contains('# 成功驗證鐵則')),
        reason: '成功驗證鐵則段已從 prompt 移除');
    expect(prompt, isNot(contains('# 對話衛生守則')),
        reason: '對話衛生守則段已從 prompt 移除');
  });

  test('冪等：再跑 seedAll 不重複長卡', () {
    final before = LifeTreeStore.instance.recentDreams(limit: 50)
        .where((d) => d.conclusion.contains('禁止空回饋確認句'))
        .length;
    final issued = LessonSeeds.seedAll();
    expect(issued, 0, reason: '7 天內同 lesson key → 跳過');
    final after = LifeTreeStore.instance.recentDreams(limit: 50)
        .where((d) => d.conclusion.contains('禁止空回饋確認句'))
        .length;
    expect(after, before);
  });

  test('過期續住：7 天後種子卡過期 → seedAll 補新卡（不永遠閉嘴）', () {
    final old = LifeTreeStore.instance.recentDreams(limit: 50).firstWhere(
        (d) => d.conclusion.contains('禁止空回饋確認句'));
    // 用未來時間呼叫＝既有卡全部過期（createdAt 比 cutoff 舊）
    final issued = LessonSeeds.seedAll(
        now: DateTime.now().add(const Duration(days: 8)));
    expect(issued, greaterThan(0),
        reason: '過期→補新卡＝「最近還撞過這個坑」的續住證明');
    // 清場回正常時間，後續 prompt 注入斷言用新卡
    expect(old.id, isNotNull);
  });
}
