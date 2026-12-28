// 匯入器 test harness——CLI 驅動 App 內部邏輯唯一正解（dart run 在 flutter 專案內 SDK 汙染）
// 跑法：
//   dry-run：flutter test test/tools/run_agency_import_test.dart --plain-name "匯入器"
//   真匯入：AGENCY_IMPORT_LIVE=1 flutter test test/tools/run_agency_import_test.dart --plain-name "匯入器"
// BRIDGE_APP_HOME 指向 App 資料根目錄（含 skills/ 與 slots/）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/skills/skill_agency_importer.dart';
import 'package:bridge_app/services/skills/skill_catalog.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // [環境守衛 2026-11-25 測試清雷隊] 本檔是 CLI 驅動 harness（見檔頭跑法說明），
  // 非回歸測試：需要 BRIDGE_APP_HOME 指向 App 資料根目錄才有意義。
  // 全量 flutter test 環境下未設 → skip 並印原因，不误报红。
  final home = Platform.environment['BRIDGE_APP_HOME'];
  final homeSkip = home == null
      ? '環境守衛：CLI harness，需設 BRIDGE_APP_HOME（App 資料根目錄）才執行'
      : false;
  if (home == null) {
    // ignore: avoid_print
    print('[run_agency_import] ⏭ $homeSkip');
  }

  test('匯入器', () async {
    final live = Platform.environment['AGENCY_IMPORT_LIVE'] == '1';
    final source = Platform.environment['AGENCY_IMPORT_SOURCE'] ??
        '${Platform.environment['HOME']}/.hermes/plugins/agency-agents-router/data/agents.json';
    // 公開版 2026-12-28：來源 JSON 是開發機 Hermes plugin 資料，CI 無此物 → skip 非 fail。
    // （原守衛只印訊息沒 return——「skip 了但 body 照跑」祖傳坑第三例）
    if (!File(source).existsSync()) {
      markTestSkipped('來源 JSON 不存在（$source）——CLI harness 專屬');
      return;
    }

    final registry = SlotRegistry.test(Directory('$home/slots'));
    await registry.ensureLoaded();
    final catalog = SkillCatalog.test(Directory('$home/skills'));

    final importer = SkillAgencyImporter(
      skillsDir: Directory('$home/skills'),
      registry: registry,
      catalog: catalog,
    );
    final result = await importer.importFromJson(source, dryRun: !live);
    // RESULT 標記讓 CLI 抓輸出
    print('RESULT ${live ? "LIVE" : "DRY-RUN"} '
        'total=${result.total} green=${result.green} yellow=${result.yellow} '
        'red=${result.red} imported=${result.imported} '
        'skippedExisting=${result.skippedExisting} '
        'errors=${result.errors.length}');
    expect(result.errors, isEmpty, reason: result.errors.take(3).join('; '));
  }, skip: homeSkip, timeout: const Timeout(Duration(minutes: 10)));
}
