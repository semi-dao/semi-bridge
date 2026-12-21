// concept_extraction_hook_test.dart
// [清單1-P3 2026-12-10 Task 3.3] 增量鈁子整合測試。
//
// 鎖死的行為（任務卡④：增量鈁子失敗不阻入庫）：
// 1. MemoryWriter.writeMany 正常入庫（COMMIT 完成、memories 表有行）
//    ＋ concept_extract 鈁子被觸發（fire-and-forget、不阻塞）。
// 2. 蜂兵端點全斷（DGX 不在場）→ 抽取失敗只記帳，記憶照樣在庫。
// 3. 記帳表 concept_extraction_log 誠實記成敗。
// 4. 內容過短的記憶 → 鈁子靜默跳過（不記帳、不抽）。
//
// 手法比照 memory_gateway_test：臨時庫 production schema，絕不碰真庫。

import 'dart:io';

import 'package:bridge_app/models/brain_container/brain_room.dart';
import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_draft.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Database raw;

  setUpAll(() async {
    tmpDir = Directory.systemTemp.createTempSync('concept_hook_');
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
    for (final stmt in brainCreateIndexStatements) {
      raw.execute(stmt);
    }
    raw.execute(kVectorInitSql);

    SharedPreferences.setMockInitialValues({
      'vault_db_directory': tmpDir.path,
    });
    PathProviderPlatform.instance = _FakePathProvider(tmpDir.path);
    await BrainDatabase.instance.initialize();
  });

  tearDownAll(() {
    BrainDatabase.instance.close();
    raw.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  MemoryDraft draftOf(String content) => MemoryDraft(
        content: content,
        room: BrainRoom.stream,
        subCategory: 'note',
        agent: 'test_agent',
        companionId: '',
        source: MemorySource.chat,
        project: '',
        tags: const [],
        importance: 3,
        vector: const [],
        vectorModelVersion: '',
        chunkIndex: 0,
        totalChunks: 1,
      );

  test('④-1 蜂兵全斷：入庫照常完成＋抽取失敗誠實記帳（不阻入庫）', () async {
    // 不注入任何假蜂兵——ConceptExtractor 走 fallback 階梯，測試環境
    // 18400 不通（若本機剛好有 DGX 隧道也無妨：抽取成功一樣不阻入庫，
    // 斷言只鎖「記憶在庫＋鈁子不炸＋有記帳」）。
    final writer = MemoryWriter(database: BrainDatabase.instance);

    final mem = (await writer.writeMany([
      draftOf('這是一段關於魚菜共生系統與番茄概念關係的測試記憶，長度足以觸發抽取。'),
    ])).first;

    // 入庫完成＝COMMIT 已走（writeMany 返回即事實）
    final rows =
        raw.select('SELECT id, content FROM memories WHERE id = ?', [mem.id]);
    expect(rows, hasLength(1));
    expect(rows.first['content'], contains('魚菜共生'));

    // 給 fire-and-forget 鈁子時間跑（微任務排隊 + 端點階梯探測）
    await Future<void>.delayed(const Duration(seconds: 3));

    // 記帳表存在（鈁子有跑）——不管 ok 值（蜂兵在不在場都合法）
    final logTables = raw.select(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='concept_extraction_log'");
    expect(logTables, isNotEmpty, reason: '增量鈁子應建 concept_extraction_log 記帳表');

    // 記憶還在庫（鈁子絕不能反噬入庫）
    final stillThere =
        raw.select('SELECT COUNT(*) AS c FROM memories WHERE id = ?', [mem.id]);
    expect(stillThere.first['c'], 1);
  });

  test('④-2 內容過短：鈁子靜默跳過（不炸、不阻）', () async {
    final writer = MemoryWriter(database: BrainDatabase.instance);

    final mem = (await writer.writeMany([
      draftOf('短'),
    ])).first;

    // 入庫照常
    final rows =
        raw.select('SELECT COUNT(*) AS c FROM memories WHERE id = ?', [mem.id]);
    expect(rows.first['c'], 1);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    // 過短不入記帳（<20 字靜默跳過）
    final log = raw.select(
        'SELECT COUNT(*) AS c FROM concept_extraction_log WHERE source_id = ?',
        [mem.id]);
    expect(log.first['c'], 0, reason: '過短記憶不應進抽取記帳');
  });

  test('④-3 鈁子觸發可觀測：記帳表記了源 id（鏈路接通）', () async {
    final writer = MemoryWriter(database: BrainDatabase.instance);

    final mem = (await writer.writeMany([
      draftOf('另一段概念密集的測試筆記：生命樹、夢境、蜂群協作之間的關係網絡描述。'),
    ])).first;

    // 等鈁子完整走完（端點階梯探測 + 記帳）
    await Future<void>.delayed(const Duration(seconds: 5));

    final log = raw.select(
        'SELECT source_id, ok FROM concept_extraction_log WHERE source_id = ?',
        [mem.id]);
    // 若蜂兵不在場（常態測試環境）→ ok=0 誠實記失敗；
    // 若本機剛好 DGX 在場 → ok=1。兩者皆合法，斷言只鎖「有記」。
    expect(log, isNotEmpty, reason: '增量鈁子應對入庫記憶記帳（成敗都記）');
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
