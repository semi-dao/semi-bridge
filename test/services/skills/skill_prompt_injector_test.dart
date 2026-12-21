// SkillPromptInjector 注入分級測試（插槽輕量化 Task 3 → 插槽行為化 v2 更新）
//
// 【插槽行為化 v2 2026-11-26 Blue 拍板③】雲端注入模式已從「全注」切換為
// 「羅盤精靈工具管家」：有武器卡（skill 目錄或插槽 registry 任一非空）時
// 只注入一句「工具去找羅盤精靈要」，不再注入 top-1 全文/摘要卡。
// 本檔雲端分組照新模式改寫；localMode（本地 4B 無 tool-calling，精靈
// 通道物理不通）維持 1×800 截斷注入原样（相容鐵則②）。
// 舊「全注」路徑保留為 fallback：無任何卡時走 SkillStore/SkillCatalog
// 舊路（本檔「無卡降級」分組鎖住）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/skills/skill_catalog.dart';
import 'package:bridge_app/services/skills/skill_prompt_injector.dart';

void main() {
  late Directory tmp;
  late SkillCatalog catalog;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('skill_injector_test_');
    final skillsDir = Directory('${tmp.path}/skills');
    await Directory('${skillsDir.path}/hermes').create(recursive: true);

    // 高優先級：雲端模式應成為 top-1（完整 body）
    await File('${skillsDir.path}/daily-briefing.md').writeAsString('''---
name: daily-briefing
description: 晨間簡報
trigger_keywords: [晨報, 簡報]
priority: high
---

${'簡報完整步驟。' * 50}
''');
    // 一般：雲端模式只進摘要卡
    await File('${skillsDir.path}/hermes/web-search.md').writeAsString('''---
name: web-search
description: 網路搜尋步驟
trigger_keywords: [搜尋]
---

${'搜尋完整步驟。' * 50}
''');

    catalog = SkillCatalog.test(skillsDir);
    await catalog.reload();
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  group('雲端＝羅盤精靈注入模式（插槽行為化 v2）', () {
    test('有卡時只注入一句『工具去找羅盤精靈要』（非全注）', () {
      final section = SkillPromptInjector.buildSkillSection(
        userMessage: '晨報 搜尋',
        localMode: false,
        catalog: catalog,
      );
      expect(section, isNotNull);
      // 精靈指引在
      expect(section, contains('找羅盤精靈要'));
      expect(section, contains('slot_request'));
      // 全卡清單不在（非全注鐵則）——top-1 body 與摘要卡都不出現
      expect(section, isNot(contains('簡報完整步驟')));
      expect(section, isNot(contains('### daily-briefing')));
      expect(section, isNot(contains('### web-search')));
    });

    test('注入段短（一句指引，非型錄）', () {
      final section = SkillPromptInjector.buildSkillSection(
        userMessage: '晨報',
        catalog: catalog,
      );
      expect(section, isNotNull);
      expect(section!.length, lessThan(600));
    });

    test('任何訊息都給同一句指引（不再按訊息匹配注入）', () {
      final a = SkillPromptInjector.buildSkillSection(
        userMessage: '今天天氣真好',
        catalog: catalog,
      );
      expect(a, isNotNull);
      expect(a, contains('找羅盤精靈要'));
    });
  });

  group('無卡降級（相容鐵則：沒卡時舊路零回歸）', () {
    test('目錄未載＋registry 空 → 走舊路 null（不注入廢話）', () async {
      final emptyDir = await Directory.systemTemp.createTemp('empty_cat_');
      final emptyCatalog = SkillCatalog.test(emptyDir);
      await emptyCatalog.reload(); // 空目錄、isLoaded=true、all 空
      final section = SkillPromptInjector.buildSkillSection(
        userMessage: '晨報 搜尋',
        catalog: emptyCatalog,
      );
      // 沒卡 → promptHint=null → 舊 catalog 路 match 不到（空目錄）→ null
      expect(section, isNull);
      await emptyDir.delete(recursive: true);
    });
  });

  group('localMode（本地 4B）維持現狀——不切精靈模式', () {
    test('只注入 1 個×800 字截斷，且只收高優先級', () {
      final section = SkillPromptInjector.buildSkillSection(
        userMessage: '晨報 搜尋',
        localMode: true,
        catalog: catalog,
      );
      expect(section, isNotNull);
      // 本地不切精靈（4B 無 tool-calling，精靈通道物理不通）
      expect(section, isNot(contains('找羅盤精靈要')));
      // 只收 high priority → daily-briefing
      expect(section, contains('daily-briefing'));
      expect(section, isNot(contains('web-search')));
      // 截斷至 800 字
      expect(section!.length, lessThan(1200));
    });
  });
}
