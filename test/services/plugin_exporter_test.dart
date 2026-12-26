// PluginExporter 測試——匯出↔匯入 round-trip 恆等性（A線 刀 O1 / 提案 §V2）
//
// 核心斷言：exporter 產出的規範形包裹， PluginManifest.parseFile 吃得回去，
// skills 集合恆等、name/version 恆等、certified 經 extensions 往返不丟。
// round-trip 恆等 = 兩套（in/out 咽喉）真正互效力的數學證明。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/plugins/plugin_exporter.dart';
import 'package:bridge_app/services/plugins/plugin_manifest.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';

/// 建一張測試插槽卡
SlotRecord makeRecord({
  String userLabel = 'My Cool Tool',
  bool certified = false,
  List<String> permissions = const [],
  String? origin,
  String? version,
}) {
  return SlotRecord(
    id: 'test-slot-id',
    userLabel: userLabel,
    sourceRepo: 'https://github.com/semidao/my-cool-tool',
    category: '開發技能',
    status: 'running',
    certified: certified,
    permissions: permissions,
    version: version,
    origin: origin,
    createdAt: DateTime(2026, 10, 29),
  );
}

/// 準備 skillsDir：拍平命名 `<plugin>__<skill>.md`（PluginSlotService 慣例）
Future<Directory> makeSkillsDir(Directory tmp, String pluginName,
    Map<String, String> skills) async {
  final dir = Directory('${tmp.path}/skills_src');
  await dir.create(recursive: true);
  for (final e in skills.entries) {
    await File('${dir.path}/${pluginName}__${e.key}.md')
        .writeAsString(e.value);
  }
  return dir;
}

const skillAlpha = '''---
name: alpha
description: 第一個 skill
---

# alpha

做點事。
''';

const skillBeta = '''---
name: beta
description: 第二個 skill
---

# beta
''';

void main() {
  late Directory tmp;
  final exporter = PluginExporter();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('plugin_exporter_test_');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('V2 round-trip 恆等性', () {
    test('匯出→再匯入：skills 集合恆等、name/version 恆等', () async {
      final record = makeRecord(
        userLabel: 'My Cool Tool',
        version: '2.3.1',
      );
      final skillsDir =
          await makeSkillsDir(tmp, 'my-cool-tool', {'alpha': skillAlpha, 'beta': skillBeta});
      final out = Directory('${tmp.path}/export_out');
      final report = await exporter.export(record, skillsDir, out);
      expect(report!.exported, 2);
      expect(report.skipped, 0);

      // 規範形包裹結構：plugin.json 在根 + skills/<n>/SKILL.md
      expect(await File('${out.path}/plugin.json').exists(), isTrue);
      expect(
          await File('${out.path}/skills/alpha/SKILL.md').exists(), isTrue);
      expect(await File('${out.path}/skills/beta/SKILL.md').exists(), isTrue);

      // 再匯入（用剛修好的 PluginManifest.parseFile 走真檔案路徑）
      final m = await PluginManifest.parseFile('${out.path}/plugin.json');
      expect(m, isNotNull);
      expect(m!.isSpecForm, isTrue,
          reason: 'schema 應為 agent-plugins.org 1.0.0');
      expect(m.name, 'my-cool-tool');
      expect(m.displayName, 'My Cool Tool');
      expect(m.version, '2.3.1');

      // skills 集合恆等：匯入端的 skills 目錄應還原出 alpha/beta 兩個 skill 子目錄
      final skillsPath = m.skillsDirPath;
      expect(skillsPath, isNotNull);
      final restored = Directory(skillsPath!)
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((f) => f.path.endsWith('SKILL.md'))
          .map((f) => f.parent.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .last)
          .toSet();
      expect(restored, {'alpha', 'beta'});

      // SKILL.md 內容逐字保留
      expect(
          await File('${out.path}/skills/alpha/SKILL.md').readAsString(),
          skillAlpha);
    });

    test('certified/permissions/origin 經 extensions 往返不丟', () async {
      final record = makeRecord(
        userLabel: 'certified-tool',
        certified: true,
        permissions: const ['network', 'file'],
        origin: 'GitHub',
      );
      final skillsDir = await makeSkillsDir(tmp, 'certified-tool', {'alpha': skillAlpha});
      final out = Directory('${tmp.path}/export_out');
      await exporter.export(record, skillsDir, out);

      // extensions 掛在 plugin.json（spec 合法擴充區）
      final decoded =
          jsonDecode(await File('${out.path}/plugin.json').readAsString())
              as Map<String, dynamic>;
      final ext =
          decoded['extensions'][PluginExporter.semidaoExtensionKey] as Map<String, dynamic>;
      expect(ext['certified'], isTrue);
      expect(ext['permissions'], ['network', 'file']);
      expect(ext['origin'], 'GitHub');

      // 再匯入：manifest 核心欄位照樣解析成功（擴充區不擋路），
      // 治理資料仍可從原檔讀回——往返不丟
      final m = await PluginManifest.parseFile('${out.path}/plugin.json');
      expect(m, isNotNull);
      expect(m!.name, 'certified-tool');
      final decoded2 =
          jsonDecode(await File(m.pluginRootPath != ''
                  ? '${m.pluginRootPath}/plugin.json'
                  : '')
              .readAsString()) as Map<String, dynamic>;
      final ext2 = decoded2['extensions']
          [PluginExporter.semidaoExtensionKey] as Map<String, dynamic>;
      expect(ext2['certified'], isTrue);
      expect(ext2['permissions'], ['network', 'file']);
      expect(ext2['origin'], 'GitHub');
    });

    test('certified=false / 無 origin：extensions 仍攜帶 certified+permissions', () async {
      final record = makeRecord(
        userLabel: 'plain-tool',
        permissions: const ['network'],
      );
      final skillsDir = await makeSkillsDir(tmp, 'plain-tool', {'a': skillAlpha});
      final out = Directory('${tmp.path}/export_out');
      await exporter.export(record, skillsDir, out);
      final decoded =
          jsonDecode(await File('${out.path}/plugin.json').readAsString())
              as Map<String, dynamic>;
      final ext = decoded['extensions']
          [PluginExporter.semidaoExtensionKey] as Map<String, dynamic>;
      expect(ext['certified'], isFalse);
      expect(ext['permissions'], ['network']);
      expect(ext.containsKey('origin'), isFalse);
    });
  });

  group('§5.5 slug 化', () {
    test('大寫＋空格 → 小寫連字號', () {
      expect(PluginExporter.slugifyName('My Cool Tool'), 'my-cool-tool');
    });

    test('非法字元（中文/底線/@）→ 去除或取代', () {
      expect(PluginExporter.slugifyName('工具_tool@v1'), 'tool-v1');
    });

    test('連續 -- 與 .. 壓縮、首尾非法段去除', () {
      expect(PluginExporter.slugifyName('--a---b..c--'), 'a-b.c');
      expect(PluginExporter.slugifyName('.start..'), 'start');
    });

    test('超過 64 字元截斷', () {
      final long = 'a' * 100;
      final s = PluginExporter.slugifyName(long);
      expect(s.length, lessThanOrEqualTo(64));
    });

    test('全非法字元 → plugin 保底（永不產出空 name）', () {
      expect(PluginExporter.slugifyName('工具'), 'plugin');
      expect(PluginExporter.slugifyName('---'), 'plugin');
    });

    test('不合規 name 自動 slug 化後，產物通過 PluginManifest §5.5 驗證', () async {
      final record = makeRecord(userLabel: 'My Cool Tool!!');
      final skillsDir =
          await makeSkillsDir(tmp, 'my-cool-tool', {'alpha': skillAlpha});
      final out = Directory('${tmp.path}/export_out');
      final report = await exporter.export(record, skillsDir, out,
          pluginName: PluginExporter.slugifyName('My Cool Tool!!'));
      expect(report, isNotNull);
      expect(PluginManifest.isValidSpecName('my-cool-tool'), isTrue);
      // slug 後的 name 能被規範形閘門吃回去（不拒收）
      final m = await PluginManifest.parseFile('${out.path}/plugin.json');
      expect(m, isNotNull);
      expect(m!.name, 'my-cool-tool');
    });
  });

  group('空 skills 與邊界', () {
    test('空 skills 也能匯出（合法包裹，spec §6.2 缺 skills 不是錯誤）', () async {
      final record = makeRecord(userLabel: 'empty-plugin');
      final emptyDir = Directory('${tmp.path}/skills_empty');
      await emptyDir.create(recursive: true);
      final out = Directory('${tmp.path}/export_out');
      final report = await exporter.export(record, emptyDir, out);
      expect(report, isNotNull);
      expect(report!.exported, 0);

      // 產出的 plugin.json 仍是完整規範形、吃得回去
      final m = await PluginManifest.parseFile('${out.path}/plugin.json');
      expect(m, isNotNull);
      expect(m!.name, 'empty-plugin');
      expect(m.isSpecForm, isTrue);
    });

    test('來源 skills 目錄不存在 → 回 null（呼叫方決定算不算失敗）', () async {
      final record = makeRecord(userLabel: 'ghost');
      final report = await exporter.export(
        record,
        Directory('${tmp.path}/no_such_dir'),
        Directory('${tmp.path}/export_out'),
      );
      expect(report, isNull);
    });

    test('version 未安裝（null）→ fallback 1.0.0', () async {
      final record = makeRecord(userLabel: 'no-version');
      final skillsDir = await makeSkillsDir(tmp, 'no-version', {});
      final out = Directory('${tmp.path}/export_out');
      await exporter.export(record, skillsDir, out);
      final m = await PluginManifest.parseFile('${out.path}/plugin.json');
      expect(m!.version, '1.0.0');
    });
  });
}
