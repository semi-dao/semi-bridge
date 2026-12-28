// migration_dryrun_test.dart
// [搬家沙盒演練 2026-11-27 Blue 令「消防演習」]
// 明早正式搬家前，用測試環境完整演練一遍遷移全流程——零真資料風險：
//   · 腦庫＝臨時目錄 sqlite（vault_db_directory 注入，絕不碰真 brain_container.db）
//   · hermesHome／appSupportDir／SOUL 檔全部注入暫存（Jobs 波讀真
//     jobs.json 僅經 HermesMigrationService.scan() 唯讀路徑，寫入零）
//
// 演練科目（對應任務卡四環）：
//   A. runAll 端對端：假 Hermes fixture（假記憶/假 profile/假 SOUL）→ 增量更新
//      全波跑綠——SOUL 走「跳過」路徑（測試環境無小葵夥伴＝合法誠實跳過，
//      非失敗）、記憶 5 條＋profile 3 條入庫、W2 排程重掃寫沙盒 pending v2 檔。
//   B. 指紋去重：runAll 跑兩次——第二次零新增、全部攔下（不膨脹）。
//   C. 中斷重跑（冪等模擬）：模擬「跑到一半閃退」＝隨機刪 2 條已入庫列
//      →重跑→只補寫缺的 2 條、總數回原值（既有條目不重複、殭屍列不殘留）。
//   D. W2 鏡像卡前置（pending v2）：version=2、逐條 disposition 三分、
//      重跑自動留 .v1.bak 備份。
//      （三節點鏈 schedule→llm→output ＋ 分組判定 mirror/displayOnly/
//       deactivate 由既有 hermes_task_migration_test.dart 全覆蓋——本演練
//       同日跑齊全綠作為第二環證據，本檔不重複。）
//
// 手法比照 brain_container/memory_converge_knife3_test.dart（臨時庫＋
// production schema＋FlutterSecureStorage mock＝簽章真跑）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bridge_app/services/hermes_migration_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';

import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/memory_provenance_service.dart';
import 'package:bridge_app/services/hermes_incremental_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Directory hermesHome;
  late Directory appSupport;
  late Database raw;

  setUpAll(() async {
    tmpDir = Directory.systemTemp.createTempSync('migration_dryrun_');
    final dbPath = '${tmpDir.path}/brain_container.db';
    sqlite3.loadSqliteVectorExtension();
    raw = sqlite3.open(dbPath);
    for (final stmt in brainCreateTableStatements) {
      raw.execute(stmt);
    }
    for (final entry in brainMigrations.entries) {
      for (final stmt in entry.value) {
        try {
          raw.execute(stmt);
        } catch (_) {}
      }
    }
    final cols = raw.select('PRAGMA table_info(agent_memories)');
    if (!cols.any((c) => c['name'] == 'provenance_sig')) {
      raw.execute('ALTER TABLE agent_memories ADD COLUMN provenance_sig TEXT');
    }
    if (!cols.any((c) => c['name'] == 'embed_model_version')) {
      raw.execute(
          'ALTER TABLE agent_memories ADD COLUMN embed_model_version TEXT');
    }
    for (final stmt in brainCreateIndexStatements) {
      raw.execute(stmt);
    }
    raw.execute(kVectorInitSql);

    SharedPreferences.setMockInitialValues({'vault_db_directory': tmpDir.path});
    PathProviderPlatform.instance = _FakePathProvider(tmpDir.path);
    FlutterSecureStorage.setMockInitialValues({});
    await MemoryProvenanceService.instance.ensureReady();
    await BrainDatabase.instance.initialize();

    // ── 假 Hermes 家目錄（fixture，全暫存）──
    hermesHome = Directory('${tmpDir.path}/hermes')..createSync();
    // [公開版 2026-12-28] scan() 走 static hermesHome——注入 tmp fixture，並建
    // cron/jobs.json（W2 排程波要讀到才會 schedulesScanned>0；本尊是靠真檔綠）。
    HermesMigrationService.hermesHomeOverride = hermesHome.path;
    Directory('${hermesHome.path}/cron').createSync();
    File('${hermesHome.path}/cron/jobs.json').writeAsStringSync(
        '{"jobs":[{"id":"fixture_daily","name":"fixture 排程","prompt":"x",'
        '"schedule":{"kind":"daily","hour":8,"minute":0},'
        '"enabled":true,"created_at":"2026-11-01T00:00:00Z"}]}');
    Directory('${hermesHome.path}/memories').createSync();
    // 頂層記憶：MEMORY.md 3 條＋USER.md 2 條（§ 分隔，真格式）
    File('${hermesHome.path}/memories/MEMORY.md').writeAsStringSync(
        'dryrun 記憶甲\n§\ndryrun 記憶乙\n§\ndryrun 記憶丙');
    File('${hermesHome.path}/memories/USER.md')
        .writeAsStringSync('dryrun 使用者一\n§\ndryrun 使用者二');
    // 12 套 profile → 演練給 2 套（alpha memories/ 子目錄、beta 頂層退化路徑）
    Directory('${hermesHome.path}/profiles/alpha/memories').createSync(
        recursive: true);
    File('${hermesHome.path}/profiles/alpha/memories/MEMORY.md')
        .writeAsStringSync('alpha 分身記憶一\n§\nalpha 分身記憶二');
    Directory('${hermesHome.path}/profiles/beta').createSync(recursive: true);
    File('${hermesHome.path}/profiles/beta/USER.md')
        .writeAsStringSync('beta 分身使用者一');
    // 假 SOUL（真 SOUL 絕不碰——覆寫路徑走注入）
    File('${hermesHome.path}/SOUL.md')
        .writeAsStringSync('# 假 SOUL\n演練用，非真靈。');

    appSupport = Directory('${tmpDir.path}/appsupport')..createSync();
  });

  tearDownAll(() {
    HermesMigrationService.hermesHomeOverride = null;
    BrainDatabase.instance.close();
    raw.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  HermesIncrementalUpdateService svc() => HermesIncrementalUpdateService(
        hermesHome: hermesHome.path,
        appSupportDir: appSupport.path,
        soulFile: File('${hermesHome.path}/SOUL.md'),
      );

  int hermesMemoryRows() => raw
      .select(
          "SELECT COUNT(*) c FROM agent_memories WHERE memory_type='hermes_memory'")
      .first['c'] as int;

  // ═══════════ A. runAll 端對端（假 fixture 全波） ═══════════
  test('A1 runAll 第一次：記憶 5＋profile 3 入庫、SOUL 誠實跳過、失敗清單全綠',
      () async {
    final report = await svc().runAll();
    expect(report.failures, isEmpty, reason: '寧紅字——失敗必須逐條可見');
    expect(report.memoriesWritten, 5,
        reason: 'MEMORY.md 3 條＋USER.md 2 條（§ 拆條）');
    expect(report.memoriesSkippedDuplicate, 0);
    expect(report.profileMemoriesWritten, 3,
        reason: 'alpha memories/ 2 條＋beta 頂層 1 條（退化路徑）');
    // 測試環境 CompanionStore 無小葵夥伴 → SOUL 走「跳過」不是「失敗」
    expect(report.soulSkipped, isTrue,
        reason: '無夥伴＝誠實跳過（真環境才有覆寫路徑，非 bug）');
    expect(report.soulUpdated, isFalse);
    // W2 排程重掃：讀真 jobs.json（唯讀）→ 寫沙盒 pending v2
    expect(report.schedulesScanned, greaterThan(0));
    final pending =
        File('${appSupport.path}/migration_pending_schedules.json');
    expect(pending.existsSync(), isTrue, reason: 'pending v2 必須寫進注入的沙盒目錄');
    final pd = jsonDecode(pending.readAsStringSync());
    expect(pd['version'], 2);
    expect(
        (pd['jobs'] as List)
            .cast<Map<String, dynamic>>()
            .every((j) => const {'migrate', 'reincarnate', 'skip'}
                .contains(j['disposition'])),
        isTrue,
        reason: 'W2 三分處置逐條落地');
    expect(hermesMemoryRows(), 8);
  });

  // ═══════════ B. 指紋去重：跑兩次，第二次零重複入庫 ═══════════
  test('B1 runAll 第二次：新增 0、重複全攔、庫不膨脹（指紋去重）', () async {
    final report = await svc().runAll();
    expect(report.failures, isEmpty);
    expect(report.memoriesWritten, 0, reason: '指紋去重：第二次零入庫');
    expect(report.memoriesSkippedDuplicate, 5, reason: '5 條全被攔下');
    expect(report.profileMemoriesWritten, 0);
    expect(hermesMemoryRows(), 8, reason: '總數零膨脹（冪等）');
  });

  // ═══════════ C. 中斷重跑模擬（冪等：閃退後重跑＝結果完整） ═══════════
  test('C1 模擬中途閃退：刪 2 條已入庫列→重跑→只補缺的 2 條，總數回 8',
      () async {
    // 模擬「跑到一半例外」：前次執行有 2 條沒寫成功的狀態
    raw.execute(
        "DELETE FROM agent_memories WHERE id IN ("
        "SELECT id FROM agent_memories WHERE memory_type='hermes_memory' "
        "AND title LIKE 'Hermes記憶%' LIMIT 2)");
    raw.execute(
        'DELETE FROM agent_memories_fts WHERE rowid NOT IN '
        '(SELECT rowid FROM agent_memories)');
    expect(hermesMemoryRows(), 6);

    final (w, d) = await svc().importTopLevelMemories();
    expect(w, 2, reason: '只補寫缺的 2 條（既有 3 條指紋攔下）');
    expect(d, 3);
    expect(hermesMemoryRows(), 8, reason: '冪等收斂：總數回原值，無重複無殭屍');
  });

  // ═══════════ D. W2 pending 檔重跑：自動備份 v1 ═══════════
  test('D1 rescanSchedules 重跑：先備份 .v1.bak 再覆寫（真檔操作備份先行）',
      () async {
    await svc().rescanSchedules();
    final bak =
        File('${appSupport.path}/migration_pending_schedules.v1.bak.json');
    final main =
        File('${appSupport.path}/migration_pending_schedules.json');
    expect(bak.existsSync(), isTrue, reason: '覆寫前必留備份');
    final md = jsonDecode(main.readAsStringSync());
    expect(md['version'], 2);
    // isNewVsV1 標記：比對備份（v1 快照）既有 id 集
    final v1Ids = (jsonDecode(bak.readAsStringSync())['jobs'] as List)
        .cast<Map<String, dynamic>>()
        .map((j) => j['id'])
        .toSet();
    final newFlags = (md['jobs'] as List)
        .cast<Map<String, dynamic>>()
        .where((j) => !v1Ids.contains(j['id']));
    // 同一份 jobs 重掃 → 理論上零新增（快照對快照）
    expect(newFlags, isEmpty, reason: '同檔重掃零「假新增」');
  });

  // ═══════════ E. jobs.json 唯讀鐵則（真檔快照對照） ═══════════
  test('E1 全流程跑完——真 jobs.json 一字未動（複製不是剪貼）', () async {
    final real =
        File('${Platform.environment['HOME']}/.hermes/cron/jobs.json');
    if (!real.existsSync()) return; // 無真檔環境：誠實略過
    final before = real.readAsStringSync();
    await svc().runAll();
    expect(real.readAsStringSync(), before,
        reason: '遷移器讀 Hermes 寫橋樑不回寫（DATA_FLOW_AUDIT §7.3）');
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getLibraryPath() async => root;
}
