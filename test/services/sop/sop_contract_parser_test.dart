// sop_contract_parser_test.dart
// [SOP.md 渲染器 刀⓪] 契約解析器測試——fixtures/sop/ 真資料夾
//
// 覆蓋：
//   1. master 契約形（.sop.md + units/ + trails.log + run.yaml + workspace.yaml）
//   2. 退化形（單一 .md 步驟標題）
//   3. trails 五符號 + 最新足跡覆蓋
//   4. gate human_signoff 解析
//   5. 錯誤路徑（資料夾不存在、無 .md）throw 不假成功
import 'dart:io';

import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixtureRoot =
      '${Directory.current.path}/test/fixtures/sop';

  group('SopFolderParser — master 契約形', () {
    test('shipping fixture：5 units、gate、trails、run.yaml、triggers', () async {
      final c = await SopFolderParser.parse('$fixtureRoot/shipping');

      expect(c.name, '出貨驗收流程');
      expect(c.masterFileName, '出貨驗收.sop.md');
      expect(c.units.length, 5, reason: 'prepare/pack/signoff/ship/archive');

      final ids = c.units.map((u) => u.id).toList();
      expect(ids, ['prepare', 'pack', 'signoff', 'ship', 'archive']);

      // gate: human_signoff 只在 signoff
      final signoff = c.units.firstWhere((u) => u.id == 'signoff');
      expect(signoff.gate, 'human_signoff');
      expect(signoff.hasHumanSignoff, isTrue);
      expect(
        c.units.where((u) => u.hasHumanSignoff).length,
        1,
        reason: '只有 signoff 有 gate',
      );

      // inputs/outputs 產物名鏈
      expect(signoff.inputs, ['已包裝箱']);
      expect(c.units.firstWhere((u) => u.id == 'pack').outputs, ['已包裝箱']);

      // trails 五符號
      // [12-16] fixture trails.log 被 *.log gitignore 擋在版控外——
      // 12-10 跑整合測試時 writeGate 直接 append 到正本污染了歷史樣本
      // （多出兩行 12-10 signoff !）。已重寫回 5 行；此處鎖死行數＝
      // fixture 正本被污染時本測試立刻紅，不讓髒檔 silently 過關。
      expect(c.trails.length, 5,
          reason: 'trails.log 是 fixture 正本（gitignore 外），污染即紅');
      final byUnit = c.latestTrailByUnit();
      expect(byUnit['prepare'], '+');
      expect(byUnit['pack'], '+');
      expect(byUnit['signoff'], '-');
      expect(byUnit['ship'], 'x');
      expect(byUnit['archive'], '~');

      // run.yaml 極簡鍵值
      expect(c.runState?['status'], 'interrupted');
      expect(c.runState?['current_unit'], 'signoff');

      // sop-workspace.yaml triggers（100分原料唯讀帶過）
      expect(c.triggers, containsAll(['出貨', '簽核']));

      // 誠實：無警告（fixture 是乾淨樣本）
      expect(c.warnings, isEmpty);
    });

    test('master 段落標題不帶 title 時 fallback id 當 title', () async {
      final dir = await Directory.systemTemp.createTemp('sop_parse');
      await File('${dir.path}/x.sop.md').writeAsString('''
---
name: t
---

### only-id
- outputs: a
''');
      final c = await SopFolderParser.parse(dir.path);
      expect(c.units.single.id, 'only-id');
      expect(c.units.single.title, 'only-id');
      await dir.delete(recursive: true);
    });
  });

  group('SopFolderParser — 退化形', () {
    test('bead-order fixture：## 步驟 N： → step-N 節點', () async {
      final c = await SopFolderParser.parse('$fixtureRoot/bead-order');

      expect(c.name, '拼豆訂單.md'); // 無 frontmatter name → 檔名
      expect(c.units.length, 3);

      final ids = c.units.map((u) => u.id).toList();
      expect(ids, ['step-1', 'step-2', 'step-3']);

      expect(c.units[0].title, '確認圖案');
      expect(c.units[0].inputs, ['客戶圖片']);
      expect(c.units[0].outputs, ['格子圖']);

      // gate 在退化形也解析
      expect(c.units[2].gate, 'human_signoff');

      // 無 trails.log → 空足跡
      expect(c.trails, isEmpty);
    });
  });

  group('SopFolderParser — 錯誤路徑（寧紅字不假成功）', () {
    test('資料夾不存在 → SopParseException', () async {
      await expectLater(
        SopFolderParser.parse('/tmp/no_such_sop_folder_xyz'),
        throwsA(isA<SopParseException>()),
      );
    });

    test('無任何 .md → SopParseException', () async {
      final dir = await Directory.systemTemp.createTemp('sop_empty');
      await File('${dir.path}/readme.txt').writeAsString('not markdown');
      await expectLater(
        SopFolderParser.parse(dir.path),
        throwsA(isA<SopParseException>()),
      );
      await dir.delete(recursive: true);
    });

    test('trails.log 壞行 → 警告不炸', () async {
      final dir = await Directory.systemTemp.createTemp('sop_badtrail');
      await File('${dir.path}/x.sop.md').writeAsString('''
---
name: t
---

### a
- outputs: o
''');
      await File('${dir.path}/trails.log').writeAsString('''
garbage line without symbol
a +
''');
      final c = await SopFolderParser.parse(dir.path);
      expect(c.warnings.length, 1);
      expect(c.warnings.single, contains('trails.log L1'));
      expect(c.latestTrailByUnit()['a'], '+');
      await dir.delete(recursive: true);
    });
  });

  group('SopFolderParser — trails 語意', () {
    test('同 unit 多筆足跡取最新（後蓋前）', () async {
      final dir = await Directory.systemTemp.createTemp('sop_multi');
      await File('${dir.path}/x.sop.md').writeAsString('''
---
name: t
---

### a
- outputs: o
''');
      await File('${dir.path}/trails.log').writeAsString('''
2026-12-01T09:00:00 a +
2026-12-02T09:00:00 a -
''');
      final c = await SopFolderParser.parse(dir.path);
      expect(c.latestTrailByUnit()['a'], '-');
      await dir.delete(recursive: true);
    });

    test('trail 符號 ! 與無時間戳容錯', () async {
      final dir = await Directory.systemTemp.createTemp('sop_bang');
      await File('${dir.path}/x.sop.md').writeAsString('''
---
name: t
---

### a
### b
''');
      await File('${dir.path}/trails.log').writeAsString('''
a !
b +
''');
      final c = await SopFolderParser.parse(dir.path);
      expect(c.latestTrailByUnit()['a'], '!');
      expect(c.latestTrailByUnit()['b'], '+');
      await dir.delete(recursive: true);
    });
  });
}
