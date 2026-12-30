// slot_spirit_playbook_test.dart
// [pstack 借鑑 2026-12-29 Blue 拍板 A] 流程卡（playbook）樣本驗收：
// ① 精靈辨識 category=playbook 的短 skill → kind=playbook，排武器卡前面
// ② slot_request 回傳帶流程卡使用指引＋metadata.playbooks
// ③ A/B 量測：同一任務「精靈給流程卡→按需 load」vs「top-1 全文注入」
//    的 prompt 字元數——A 案要的數字在這裡出。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/slot_request_tool.dart';
import 'package:bridge_app/services/skills/skill_catalog.dart';
import 'package:bridge_app/services/skills/skill_prompt_injector.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';
import 'package:bridge_app/services/slots/slot_spirit.dart';

void main() {
  late Directory tmp;
  late SkillCatalog catalog;

  /// fixtures：3 份流程卡＋1 份長武器 skill（模擬現況 top-1 全文注入）
  final fixtureRoot = Directory('test/fixtures/playbook_skills');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('playbook_ab_');
    // 複製 fixtures 進 tmp，再補一份「長」武器 skill 當對照組
    await Process.run('cp', ['-R', fixtureRoot.path, '${tmp.path}/playbook']);
    File('${tmp.path}/diagnose-bugs.md').writeAsStringSync('---\n'
          'name: diagnose-bugs\n'
          'description: 診斷 bug 的完整程序（對照組：長文）\n'
          'trigger_keywords:\n  - bug\n  - 修復\n'
          'priority: high\n'
          '---\n\n# Diagnose Bugs\n\n'
          '${List.filled(40, '這是長 skill 的第 N 段落，模擬現況全文注入的 token 成本。' * 3).join('\n\n')}');
    catalog = SkillCatalog.test(tmp);
    await catalog.reload();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('🧭 流程卡辨識', () {
    test('category=playbook 的 skill → kind=playbook 且排首位', () {
      final cards = SlotSpirit.match(
        need: '這裡有個 bug 要修，先重現再找根因',
        catalog: catalog,
        registry: SlotRegistry.test(tmp),
      );
      expect(cards, isNotEmpty);
      expect(cards.first.isPlaybook, isTrue,
          reason: '流程卡要排第一個遞出');
      expect(cards.first.channel, 'skill');
      expect(cards.where((c) => !c.isPlaybook), isNotEmpty,
          reason: '對照組長 skill 仍是武器卡');
    });

    test('summaryLine 流程卡帶〔流程〕標籤', () {
      final cards = SlotSpirit.match(
        need: '這個 bug 壞了要修復',
        catalog: catalog,
        registry: SlotRegistry.test(tmp),
      );
      final pb = cards.firstWhere((c) => c.isPlaybook);
      expect(pb.summaryLine, contains('〔流程〕'));
      expect(pb.summaryLine, contains('skill_load("${pb.name}")'));
    });

    test('無觸發詞的任務不會硬塞流程卡', () {
      final cards = SlotSpirit.match(
        need: '幫我把這段文字做成圖表',
        catalog: catalog,
        registry: SlotRegistry.test(tmp),
      );
      expect(cards.where((c) => c.isPlaybook), isEmpty);
    });
  });

  group('📡 slot_request 回傳', () {
    test('帶流程卡時附使用指引＋metadata.playbooks', () async {
      final r = await SlotRequestTool(catalog: catalog)
          .execute({'need': '有個 bug 要修復，先重現'});
      expect(r.content, contains('〔流程卡〕'));
      expect(r.content, contains('先 skill_load 流程卡照步驟走'));
      final pbs = (r.metadata?['playbooks'] as List?) ?? const [];
      expect(pbs, isNotEmpty);
      expect(r.metadata?['cards'], contains(pbs.first));
    });

    test('無流程卡時零回歸：無指引、無 playbooks 鍵', () async {
      final r = await SlotRequestTool(catalog: catalog)
          .execute({'need': '畫圖表'});
      expect(r.content, isNot(contains('〔流程卡〕')));
      expect(r.metadata, anyOf(isNull, isNot(containsPair('playbooks', anything))));
    });
  });

  group('📏 A/B token 量測（A 案要的數字）', () {
    test('三條路徑對照——印出字元數，誠實標出現況已是 hint 模式', () async {
      const task = '這個 bug 壞了，修復它並找根因';

      // ── 路徑 ①（本地 4B 模式）：800 字截斷全文注入——唯一真「全文」路 ──
      final localSection = SkillPromptInjector.buildSkillSection(
        userMessage: task,
        catalog: catalog,
        localMode: true,
      );
      final localChars = localSection?.length ?? 0;

      // ── 路徑 ②（雲端現況）：hint 一句＋agent 自己 slot_request ──
      //    buildSkillSection 非 localMode 已走 promptHint（一句），
      //    之後 agent 用 slot_request 拿摘要卡、再 skill_load 本體。
      final hintOnly = SlotSpirit.promptHint(catalog: catalog) ?? '';
      final cloudSection = SkillPromptInjector.buildSkillSection(
        userMessage: task,
        catalog: catalog,
      );
      expect(cloudSection, hintOnly,
          reason: '現況雲端路徑＝精靈一句 hint（實證，非宣稱）');

      // ── 路徑 ② 完整：hint＋slot_request（流程卡在前）＋skill_load 流程卡 ──
      final req = await SlotRequestTool(catalog: catalog)
          .execute({'need': task});
      final pbs = (req.metadata?['playbooks'] as List?) ?? const [];
      expect(pbs, isNotEmpty, reason: 'A 路徑必須拿到流程卡');
      final entry = catalog.find(pbs.first as String)!;
      final body = await catalog.loadBody(entry);
      final cloudFlowChars = hintOnly.length + req.content.length + body.length;

      // ── 路徑 ③（若 agent 照舊習慣 skill_load 對照組長 skill）──
      final longEntry = catalog.find('diagnose-bugs')!;
      final longBody = await catalog.loadBody(longEntry);

      // ignore: avoid_print
      print('┌─ A/B 量測 ─────────────────────────────────────');
      // ignore: avoid_print
      print('│ 任務：「$task」');
      // ignore: avoid_print
      print('│ ① 本地 4B：800 字截斷全文注入     $localChars 字元');
      // ignore: avoid_print
      print('│ ② 雲端現況＋流程卡（hint+req+body） $cloudFlowChars 字元'
          '  ← 本次 A 案');
      // ignore: avoid_print
      print('│    ├ hint 一句        ${hintOnly.length} 字元');
      // ignore: avoid_print
      print('│    ├ slot_request 回  ${req.content.length} 字元');
      // ignore: avoid_print
      print('│    └ 流程卡 body      ${body.length} 字元（${entry.name}）');
      // ignore: avoid_print
      print('│ ③ 舊習慣：skill_load 長 skill    ${longBody.length} 字元'
          '（diagnose-bugs 對照）');
      // ignore: avoid_print
      print('│ 流程卡 vs 長 skill body：'
          '${((1 - body.length / longBody.length) * 100).toStringAsFixed(1)}% 更短');
      // ignore: avoid_print
      print('└────────────────────────────────────────────────');

      // 流程卡本體必須短（pstack 紀律：<1.5KB）
      expect(body.length, lessThan(1500),
          reason: '流程卡要短，才能「先給流程、原則按需載」');
      // 對照組長 skill 必須真的長（否則量測沒意義）
      expect(longBody.length, greaterThan(body.length * 2),
          reason: '對照組長 skill 應至少是流程卡 2 倍');
    });
  });
}
