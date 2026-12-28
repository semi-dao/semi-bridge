// memory_converge_knife4_test.dart
// [記憶收斂戰線・刀4（壓軸）2026-11-26] 舊路封存＋檢索統一驗收。
//
// 藍本 /tmp/mem_converge/report.md 刀4 節＋風險表，驗收點：
// 1. 前置A schema：from_v20_to_v21 補欄（superseded_by/expires_at）——
//    PRAGMA 對帳。
// 2. 前置B backfill：存量同 topic 鍵補標（隱藏非刪除）＋冪等（重跑
//    marked=0、標記不重複不改寫）＋讀取端欄級過濾生效（facade 召回
//    不吃被蓋存量）。
// 3. W8 停寫：MemoryStore.add 空轉（prefs 清單只減不增）。
// 4. MCP 收編：gateway manageMemoryUpdate 三路（archived/tags/title）
//    原地管理、命中判定如實。
// 5. 檢索統一：facade search＝hybrid 轉接（零注入軌）＋注入軌
//    workingInjection 經 facade 口徑端到端（寫入→注入 prompt 段）。
//
// 手法比照 memory_gateway_test：臨時庫＋production schema＋
// BrainDatabase.initialize（絕不碰真實 brain_container.db）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/memory_gateway.dart';
import 'package:bridge_app/services/brain_container/memory_supersede_backfill.dart';
import 'package:bridge_app/services/memory_layer_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/search/memory_search_facade.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Database raw;

  setUpAll(() async {
    tmpDir = Directory.systemTemp.createTempSync('brain_knife4_');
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
    // provenance_sig 欄——production 由 BrainDatabase._ensureAgent-
    // MemoriesProvenanceSig 補；fresh 庫（brain_meta 空＝首建路徑）走不到
    // ensure，比照刀1/刀2 測同款冪等補針。
    final cols = raw.select('PRAGMA table_info(agent_memories)');
    if (!cols.any((c) => c['name'] == 'provenance_sig')) {
      raw.execute('ALTER TABLE agent_memories ADD COLUMN provenance_sig TEXT');
    }
    raw.execute(kVectorInitSql);

    SharedPreferences.setMockInitialValues({'vault_db_directory': tmpDir.path});
    PathProviderPlatform.instance = _FakePathProvider(tmpDir.path);
    await BrainDatabase.instance.initialize();
  });

  tearDownAll(() {
    raw.dispose();
    tmpDir.deleteSync(recursive: true);
  });

  /// 直接种一筆存量 agent_memories（繞過 gateway——模擬舊寫者遺留）。
  void seedLegacy({
    required String id,
    required String content,
    String tags = '',
    String createdAt = '2026-01-01 00:00:00',
    String layer = 'L8',
    String memoryType = 'legacy',
  }) {
    raw.execute(
      'INSERT INTO agent_memories (id, title, content, tags, memory_type, '
      "layer, is_archived, owner_companion_id, created_at) "
      "VALUES (?, ?, ?, ?, ?, ?, 0, 'shared', ?)",
      [id, content, content, tags, memoryType, layer, createdAt],
    );
    raw.execute(
      'INSERT INTO agent_memories_fts(rowid, title, content, tags) '
      'SELECT rowid, title, content, tags FROM agent_memories WHERE id = ?',
      [id],
    );
  }

  group('刀4 前置A：schema 補欄', () {
    test('v21 migration 鍵存在且補兩欄＋索引', () {
      final steps = brainMigrations['from_v20_to_v21'];
      expect(steps, isNotNull, reason: 'v20→v21 migration 必須註冊');
      expect(steps!.join('\n'), contains('superseded_by'));
      expect(steps.join('\n'), contains('expires_at'));
      final cols = raw.select('PRAGMA table_info(agent_memories)')
          .map((c) => c['name'] as String)
          .toSet();
      expect(cols, containsAll(['superseded_by', 'expires_at']),
          reason: 'production schema 路（migration 全跑）兩欄就緒');
      // [小葵 2026-12-28] 原鎖死 '21'——v22（星系治理 asset_index.ghost_at）落地即紅。
      // knife4 要保證的是「v21 補欄已在鏈上且版本不低於 21」，不是永遠停在 21。
      expect(int.parse(kBrainSchemaVersion), greaterThanOrEqualTo(21),
          reason: '刀4 v21 補欄在鏈上；後續 migration 只往上加');
    });
  });

  group('刀4 前置B：存量 backfill（冪等＋讀端過濾）', () {
    setUp(() {
      raw.execute('DELETE FROM agent_memories');
      // external-content FTS：DELETE 基表不會清索引——rebuild 對帳
      //（'delete all' 是 contentless 表專用，external-content 表會炸）。
      raw.execute('INSERT INTO agent_memories_fts(agent_memories_fts) '
          "VALUES('rebuild')");
    });

    test('同 topic 存量≥6 條 → backfill 補標最舊 cap 條（隱藏非刪除）', () {
      // 6 條同 topic（n=6 → cap=floor(6×0.2)=1）：最舊 1 條該被標
      for (var i = 0; i < 6; i++) {
        seedLegacy(
          id: 'mem_bf_$i',
          content: '水位感測器校正值第 $i 版',
          tags: 'topic:水位校正',
          createdAt: '2026-01-0${i + 1} 00:00:00',
        );
      }
      final r1 = MemorySupersedeBackfill.instance.runIfNeeded(raw);
      expect(r1.skipped, isNull, reason: '表與欄就緒——不跳過');
      expect(r1.scanned, 6);
      expect(r1.marked, 1, reason: 'n=6 cap=1：最舊一條補標');
      final marked = raw.select(
          'SELECT id FROM agent_memories WHERE superseded_by IS NOT NULL');
      expect(marked.single['id'], 'mem_bf_0',
          reason: '被標的＝最舊條，指向最新條');
      // 鐵律：資料本體不動（隱藏非刪除）
      expect(
          raw.select('SELECT COUNT(*) c FROM agent_memories').first['c'], 6);

      // 冪等：重跑不重複標、不改寫
      final r2 = MemorySupersedeBackfill.instance.runIfNeeded(raw);
      expect(r2.marked, 0, reason: '冪等——UPDATE 帶 IS NULL 防重');
      expect(r2.scanned, 6);
      final marked2 = raw.select(
          'SELECT id, superseded_by FROM agent_memories '
          'WHERE superseded_by IS NOT NULL');
      expect(marked2.length, 1);
      expect(marked2.first['superseded_by'], 'mem_bf_5',
          reason: '重跑不改寫既有標記目標');
    });

    test('小本（n<5）cap=0 → 存量零補標（與讀時重算同語義）', () {
      for (var i = 0; i < 4; i++) {
        seedLegacy(
          id: 'mem_small_$i',
          content: '小本主題 $i',
          tags: 'topic:小本',
          createdAt: '2026-02-0${i + 1} 00:00:00',
        );
      }
      final r = MemorySupersedeBackfill.instance.runIfNeeded(raw);
      expect(r.marked, 0, reason: 'n=4 <5 → 小本不許改');
    });

    test('until 後綴存量 → expires_at 回填＋冪等', () {
      seedLegacy(
        id: 'mem_until_1',
        content: ' temporary 佈署安排 · until 2020-01-01',
      );
      final r1 = MemorySupersedeBackfill.instance.runIfNeeded(raw);
      expect(r1.expiresFilled, 1);
      final r2 = MemorySupersedeBackfill.instance.runIfNeeded(raw);
      expect(r2.expiresFilled, 0, reason: 'expires_at 回填冪等');
      final row = raw.select(
          "SELECT expires_at FROM agent_memories WHERE id='mem_until_1'")
          .first;
      expect(row['expires_at'], isNotNull);
    });

    test('補標後讀取端欄級過濾生效——facade 分層路不吃被蓋存量', () async {
      for (var i = 0; i < 6; i++) {
        seedLegacy(
          id: 'mem_vis_$i',
          content: '探針讀取端過濾 $i',
          tags: 'topic:探針',
          createdAt: '2026-03-0${i + 1} 00:00:00',
        );
      }
      // 全部補（偽造）簽——排除 provenance 閘門干擾變因，
      // 讓「不吃 mem_vis_0」純粹由 superseded_by 欄級過濾造成。
      raw.execute(
          "UPDATE agent_memories SET provenance_sig = 'test-forge-sig'");
      MemorySupersedeBackfill.instance.runIfNeeded(raw);
      final hits = (await MemorySearchFacade.instance.search(
        query: '探針讀取端過濾',
        layer: 'L8',
        limit: 20,
      ))
          .memoryHits
          .map((e) => e.id.replaceFirst('agent:', ''))
          .toList();
      expect(hits, contains('mem_vis_5'),
          reason: '前提：最新條正常召回（排除「整路全空」假陽性）');
      expect(hits, isNot(contains('mem_vis_0')),
          reason: '被欄位標記的最舊存量不再從欄級過濾路召回（隱藏非刪除）');
    });
  });

  group('刀4 W8：prefs 停寫', () {
    test('MemoryStore.add 封存——prefs 清單只減不增', () async {
      SharedPreferences.setMockInitialValues({'bridge_memories': ['舊條目']});
      // ignore: deprecated_member_use_from_same_package（測的就是封存行為）
      await MemoryStore.add('刀4 之後不該進 prefs 的新條目');
      final all = await MemoryStore.getAll();
      expect(all, ['舊條目'], reason: '寫端已停——清單內容原封不動');
      expect(all, isNot(contains('刀4 之後不該進 prefs 的新條目')));
    });

    test('DB 在場時 facade 召回不碰 prefs（幽靈副本非召回源）', () async {
      SharedPreferences.setMockInitialValues({
        'bridge_memories': ['prefs幽靈條目刀4'],
      });
      // BrainDatabase 已 initialize（setUpAll）＝權威來源在場
      final hits =
          await MemorySearchFacade.instance.searchMemories('prefs幽靈條目刀4');
      expect(hits, isEmpty,
          reason: 'DB 是權威來源——查無即空，不回頭撈 prefs 幽靈副本');
    });
  });

  group('刀4 MCP 收編：gateway manageMemoryUpdate', () {
    setUp(() {
      raw.execute('DELETE FROM memories');
    });

    void seedMemory(String id, String content) {
      raw.execute(
        'INSERT INTO memories (id, content, room, sub_category, agent, '
        "companion_id, source, project, tags, importance, created_at, "
        'updated_at, access_count, archived, chunk_index, total_chunks) '
        "VALUES (?, ?, 'stream', 't', 'test', '', 'idea', '', '[]', 3, "
        'strftime(\'%s\',\'now\')*1000, strftime(\'%s\',\'now\')*1000, 0, 0, 0, 1)',
        [id, content],
      );
    }

    test('archived/tags/title 三路原地管理＋命中判定', () {
      seedMemory('mem_mcp_1', '星系節點封存測試');
      expect(
          MemoryGateway.instance
              .manageMemoryUpdate(id: 'mem_mcp_1', archived: true),
          isTrue);
      expect(
          raw.select("SELECT archived FROM memories WHERE id='mem_mcp_1'")
              .first['archived'],
          1,
          reason: '封存＝archived 旗標，列本體不動（鐵律）');
      expect(
          MemoryGateway.instance
              .manageMemoryUpdate(id: 'mem_mcp_1', tags: ['a', 'b']),
          isTrue);
      expect(
          raw.select("SELECT tags FROM memories WHERE id='mem_mcp_1'")
              .first['tags'],
          '["a","b"]',
          reason: 'tags JSON 原格式寫回（同舊 MCP 旁路語義）');
      expect(
          MemoryGateway.instance
              .manageMemoryUpdate(id: 'mem_mcp_1', title: '改名'),
          isTrue,
          reason: 'memories 表無 title 欄＝殭屍分支靜默跳過（回傳仍如實'
              '命中判定）——誠實申報見 gateway 註解');
      expect(
          MemoryGateway.instance.manageMemoryUpdate(id: 'mem_ghost_404'),
          isFalse,
          reason: 'id 不存在＝如實回傳未命中');
      expect(
          raw.select('SELECT COUNT(*) c FROM memories').first['c'], 1,
          reason: '管理寫全程零新增列');
    });
  });

  group('刀4 檢索統一：facade 注入軌端到端', () {
    setUp(() {
      raw.execute('DELETE FROM agent_memories');
      // external-content FTS：DELETE 基表不會清索引——rebuild 對帳
      //（'delete all' 是 contentless 表專用，external-content 表會炸）。
      raw.execute('INSERT INTO agent_memories_fts(agent_memories_fts) '
          "VALUES('rebuild')");
    });

    test('寫入（gateway）→ facade.workingInjection() → prompt 段一條龍',
        () async {
      final r = await MemoryGateway.instance.writeFact(
        content: '刀4 端到端：注入軌收口到 facade 後這條要進 prompt',
        layer: MemoryLayer.l2Identity,
        source: MemorySource.chat,
        tags: ['刀4端到端'],
      );
      expect(r.agentMemoryId, isNotNull);
      // 測試環境無 Keychain→sign_unavailable fail-open（比照刀1/刀2 測
      // 既有慣例：補合法驗得過的偽造簽解 provenance 閘門這個干擾變因，
      // 本測要驗的是 layer 路本身）。
      raw.execute(
          'UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
          ['test-forge-sig', r.agentMemoryId]);
      final (section, overCap) =
          MemorySearchFacade.instance.workingInjection();
      expect(section, contains('刀4 端到端：注入軌收口到 facade 後這條要進 prompt'),
          reason: '注入軌經 facade 口徑——寫入後工作域條目進 prompt 段');
      expect(overCap, isEmpty);
    });

    test('facade.search(layer:) 分層承接路召回簽章條目', () async {
      final r = await MemoryGateway.instance.writeFact(
        content: '分層承接路召回測試刀4',
        layer: MemoryLayer.l5Decisions,
        source: MemorySource.chat,
      );
      expect(r.agentMemoryId, isNotNull, reason: 'gateway 落庫成功');
      // 同款鑲空 provenance 閘門（Keychain 在測試環境缺席，比照刀測慣例）
      raw.execute(
          'UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
          ['test-forge-sig', r.agentMemoryId]);
      final hits = (await MemorySearchFacade.instance.search(
        query: '分層承接路召回測試刀4',
        layer: 'L5',
        limit: 10,
      ))
          .memoryHits;
      expect(hits.map((e) => e.id),
          contains('agent:${r.agentMemoryId}'),
          reason: 'R1 砍除後分層需求由 facade layer 路完成（同款閘門）');
    });
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}
