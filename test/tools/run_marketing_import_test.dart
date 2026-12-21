// 行銷 skills 匯入 harness——CLI 驅動 App 內部邏輯唯一正解（dart run 在 flutter 專案內 SDK 汙染）
// 跑法（照 run_agency_import_test.dart 模式）：
//   dry-run：BRIDGE_APP_HOME=<App資料根> flutter test test/tools/run_marketing_import_test.dart --plain-name "行銷匯入"
//   真匯入：MARKETING_IMPORT_LIVE=1 同上
// 來源預設 /tmp/skill-install/{kostja,mystical}，可用 MARKETING_IMPORT_SOURCE=dir1,dir2 覆寫
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/skills/skill_agency_importer.dart';
import 'package:bridge_app/services/skills/skill_catalog.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final home = Platform.environment['BRIDGE_APP_HOME'];
  final homeSkip = home == null
      ? '環境守衛：CLI harness，需設 BRIDGE_APP_HOME（App 資料根目錄）才執行'
      : false;
  if (home == null) {
    // ignore: avoid_print
    print('[run_marketing_import] ⏭ $homeSkip');
  }

  test('行銷匯入', () async {
    final live = Platform.environment['MARKETING_IMPORT_LIVE'] == '1';
    final sources = (Platform.environment['MARKETING_IMPORT_SOURCE'] ??
            '/tmp/skill-install/kostja,/tmp/skill-install/mystical')
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final category = '行銷技能';
    final libraryRepo = 'skill://marketing-skills__library';
    final libraryLabel = '行銷技能庫（Marketing Skills）';

    final registry = SlotRegistry.test(Directory('$home/slots'));
    await registry.ensureLoaded();
    final catalog = SkillCatalog.test(Directory('$home/skills'));

    final destDir = Directory('$home/skills/$category');
    await destDir.create(recursive: true);

    final existing = registry.all.map((s) => s.sourceRepo).toSet();

    // 掃描 SKILL.md
    final mdFiles = <({String origin, File file})>[];
    for (final src in sources) {
      final d = Directory(src);
      if (!await d.exists()) {
        // ignore: avoid_print
        print('⚠️ 來源不存在，跳過：$src');
        continue;
      }
      final origin = src.split('/').last;
      for (final e in d.listSync(recursive: true, followLinks: false)) {
        if (e is File && e.path.endsWith('/SKILL.md')) {
          mdFiles.add((origin: origin, file: e));
        }
      }
    }

    final errors = <String>[];
    final findings = <String>[];
    var imported = 0, skipped = 0, green = 0, yellow = 0, red = 0, cards = 0;
    final seen = <String>{};

    for (final entry in mdFiles) {
      try {
        final content = await entry.file.readAsString();
        final nm = RegExp(r'^name:\s*(.+)$', multiLine: true).firstMatch(content);
        final name = nm?.group(1)?.trim();
        if (name == null || name.isEmpty) {
          errors.add('${entry.file.path}：無 frontmatter name——不硬搬');
          continue;
        }
        if (!seen.add(name)) {
          skipped++;
          continue;
        }

        final (verdict, f) = SkillAgencyImporter.scanContent(content);
        if (verdict == 'RED') {
          red++;
          findings.add('🔴 $name：${f.join('；')}');
          continue;
        }
        if (verdict == 'YELLOW') {
          yellow++;
          findings.add('🟡 $name：${f.join('；')}');
        } else {
          green++;
        }

        final flat = '${entry.origin}__$name';
        final dest = File('${destDir.path}/$flat.md');
        if (!await dest.exists()) {
          if (live) await dest.writeAsString(content);
          imported++;
        } else {
          skipped++;
        }

        if (live &&
            !existing.contains(libraryRepo) &&
            imported > 0) {
          final record = await registry.addFromRepo(
            libraryRepo,
            label: libraryLabel,
            category: category,
          );
          await registry.update(
              registry.getById(record.id)!.copyWith(origin: 'marketing-skills'));
          await registry.enableWithPermissions(record.id, const []);
          existing.add(libraryRepo);
          cards++;
        }
      } catch (e) {
        errors.add('${entry.file.path}：$e');
      }
    }

    if (live) await catalog.reload();

    // RESULT 標記讓 CLI 抓輸出
    // ignore: avoid_print
    print('RESULT ${live ? "LIVE" : "DRY-RUN"} '
        'scanned=${mdFiles.length} green=$green yellow=$yellow red=$red '
        'imported=$imported skipped=$skipped cards=$cards');
    if (findings.isNotEmpty) {
      // ignore: avoid_print
      print('非綠明細（前 15）：\n${findings.take(15).join('\n')}');
    }
    if (errors.isNotEmpty) {
      // ignore: avoid_print
      print('錯誤 ${errors.length} 筆（前 10）：\n${errors.take(10).join('\n')}');
    }
  }, skip: homeSkip);
}
