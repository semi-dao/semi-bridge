// memory_converge_knife3_test.dart
// [記憶收斂戰線・刀3 2026-11-26] 匯入系 W6/W7 切 MemoryGateway.writeNote＋
// W7 補簽章驗收（藍本 /tmp/mem_converge/report.md §3.4 刀3 驗收點）。
//
// 鎖死的行為：
// 1. **W7 補簽章＝本刀真 bug（report §R-4）**：舊路完全沒簽 → 檢索端
//    provenance_sig IS NOT NULL 過濾（agent_knowledge_service:360 /
//    memory_layer_service:300 / hybrid_search:814）把增量匯入記憶全部擋掉。
//    對照測試：red＝無簽條目（模擬舊 W7 直寫）召回零命中；green＝新 W7
//    經 writeNote 同步簽章後即刻召回（補簽前紅、補簽後綠）。
// 2. W7 經 importTopLevelMemories 端到端：memory_type='hermes_memory'
//    語彙保留（指紋去重鍵零漂移）、冪等重跑不膨脹、啟動稽核
//    auditAndQuarantine 零隔離（真 HMAC 過驗＝簽章格式正確，非亂湊欄位）。
// 3. W6 writeNote 管線參數兌現：kind:import + timestamp 時間回填
//    （created_at=來源時刻 UTC）+ title/memoryType 覆寫 + 簽章。
//    marker 寫入轉 gateway（report §3.3 W6 行）＝marker 有章。
// 4. writeNote 剪枝管線＝筆記類不過 belief_gate（注入 gate 探針零觸發）。
//
// 手法比照 knife2：臨時庫＋production schema＋BrainDatabase.initialize
// （絕不碰真實 brain_container.db）。差異：本測启用
// FlutterSecureStorage.setMockInitialValues → **簽章真實執行**（刀1/刀2
// 測環境無 Keychain 走 sign_unavailable fail-open；本刀主旨就是簽章，
// 必須讓 sign() 真跑）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/belief_gate.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart';
import 'package:bridge_app/services/brain_container/memory_gateway.dart';
import 'package:bridge_app/services/brain_container/memory_provenance_service.dart';
import 'package:bridge_app/services/hermes_incremental_update_service.dart';
import 'package:bridge_app/services/hermes_lossless_importer.dart';
import 'package:bridge_app/services/memory_layer_service.dart';
import 'package:bridge_app/services/search/memory_search_facade.dart'; // [刀4] R1 砍除→facade layer 路

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Directory hermesHome;
  late Database raw;

  setUpAll(() async {
    tmpDir = Directory.systemTemp.createTempSync('brain_knife3_');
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
    // 本刀主旨＝簽章：給一個 in-memory Keychain（TestFlutterSecureStorage
    // Platform），讓 MemoryProvenanceService.sign() 真跑 HMAC。
    FlutterSecureStorage.setMockInitialValues({});
    await MemoryProvenanceService.instance.ensureReady();
    expect(MemoryProvenanceService.instance.isVerifyReady, isTrue,
        reason: '簽章機件必須就緒（本測的 green 全建立在真 HMAC 上）');
    await BrainDatabase.instance.initialize();

    // hermes 家目錄（W1b 讀 MEMORY.md／USER.md）
    hermesHome = Directory('${tmpDir.path}/hermes')..createSync();
    Directory('${hermesHome.path}/memories').createSync();
  });

  tearDownAll(() {
    BrainDatabase.instance.close();
    raw.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  tearDown(() {
    raw.execute('DELETE FROM memories');
    raw.execute('DELETE FROM memories_fts');
    raw.execute('DELETE FROM agent_memories');
    raw.execute('DELETE FROM agent_memories_fts');
  });

  Map<String, dynamic> agentRow(String id) {
    final rows = raw.select(
        'SELECT id, title, content, tags, layer, memory_type, created_at, '
        'owner_companion_id, provenance_sig, is_archived, embedding, '
        'embed_model_version FROM agent_memories WHERE id = ?',
        [id]);
    expect(rows, hasLength(1), reason: 'agent_memories 真相源必須有此行');
    return rows.first;
  }

  bool ftsIndexed(String id) {
    final rows = raw.select(
        'SELECT f.rowid FROM agent_memories_fts f '
        'JOIN agent_memories m ON m.rowid = f.rowid WHERE m.id = ?',
        [id]);
    return rows.isNotEmpty;
  }

  // ═══════════════════════════════════════════════════════════════════
  group('刀3-W7：增量匯入補簽章（report §R-4 真 bug——補簽前紅補簽後綠）', () {
    late Directory w7Home;

    setUp(() {
      w7Home = Directory('${tmpDir.path}/hermes_w7')..createSync();
      Directory('${w7Home.path}/memories').createSync();
      File('${w7Home.path}/memories/MEMORY.md').writeAsStringSync(
        'incremental waterfall probe delta one\n§\n'
        '第二條 增量記憶 內容\n§\n'
        'incremental waterfall probe delta three',
      );
    });

    test('green：新 W7 經 writeNote——簽章在場＋即刻被 provenance 閘門放行召回',
        () async {
      final svc = HermesIncrementalUpdateService(hermesHome: w7Home.path);
      final (written, dup) = await svc.importTopLevelMemories();
      expect(written, 3);
      expect(dup, 0);

      final rows = raw.select(
        "SELECT id, title, memory_type, layer, created_at FROM agent_memories "
        "WHERE memory_type = 'hermes_memory' ORDER BY rowid",
      );
      expect(rows, hasLength(3));
      expect(rows[0]['title'], 'Hermes記憶 1',
          reason: 'title 覆寫透傳（編號語義＝去重鍵零漂移）');
      expect(rows[1]['layer'], 'L9',
          reason: 'NoteKind.import→L9（gateway 映射表）');

      for (final r in rows) {
        // 本刀主旨：簽章欄必須有值（舊路 grep 零命中的實錘反面對照）
        final sig = raw.select(
                'SELECT provenance_sig FROM agent_memories WHERE id = ?',
                [r['id']])
            .first['provenance_sig'] as String?;
        expect(sig, isNotNull,
            reason: 'W7 補簽＝本刀修的真 bug（report §R-4）');
        // 真 HMAC 可驗（非亂湊欄位）：簽章格式對齊 sign(id,title,owner) 規範
        final owner = raw.select(
                'SELECT owner_companion_id FROM agent_memories WHERE id = ?',
                [r['id']])
            .first['owner_companion_id'] as String? ??
            '';
        expect(
            MemoryProvenanceService.instance
                .verify(r['id'] as String, r['title'] as String, owner, sig),
            isTrue,
            reason: '簽章必須過 verify（格式＝HMAC(id|title|owner)）');
        expect(ftsIndexed(r['id'] as String), isTrue,
            reason: 'gateway ⑤ 步逐筆補 FTS（舊全庫 rebuild 退役）');
      }

      // 召回閘門：FTS 路（無 owner 過濾＋provenance 閘門——正是舊 W7
      // 被擋的那道）即刻命中。⚠ [刀4 改寫] 原走 R1
      // MemoryLayerService.search（殭屍入口，刀4 已砍）——改走統一入口
      // facade 的分層承接路（layer:'L9'＋同款 provenance 閘門＋欄級
      // 可見性過濾，語義等價：斷言对象本就是 L9 增量匯入條目）。
      final hits = (await MemorySearchFacade.instance
              .search(query: 'waterfall', layer: 'L9', limit: 10))
          .memoryHits
          .map((e) => e.id.replaceFirst('agent:', ''))
          .toList();
      expect(
          hits,
          containsAll([rows[0]['id'], rows[2]['id']]),
          reason: '補簽後 provenance 閘門通過——增量匯入記憶不再隱形');
    });

    test('red 對照：無簽條目（模擬舊 W7 直寫）FTS 在場卻召回零命中', () async {
      // 精確重現舊 W7 寫法：直寫 INSERT、provenance_sig 欄不碰。
      // （差異申報：舊 W7 連 layer 都不寫＝NULL，會同時被 R1 層過濾擋掉，
      //  更隱形；此處刻意給 L9 隔離出「provenance 閘門」這單一變因。）
      raw.execute(
        'INSERT INTO agent_memories '
        '(id, title, content, tags, memory_type, layer, created_at, is_archived, '
        "owner_companion_id) VALUES ('mem_hmem_old_1', 'Hermes記憶 舊', "
        "'incremental waterfall probe delta legacy', '[\"hermes\"]', "
        "'hermes_memory', 'L9', datetime('now'), 0, '')",
      );
      raw.execute(
        'INSERT INTO agent_memories_fts(rowid, title, content, tags) '
        'SELECT rowid, title, content, tags FROM agent_memories',
      );
      expect(ftsIndexed('mem_hmem_old_1'), isTrue,
          reason: '紅隊前提＝FTS 索引在場（排除「漏建」混淆變因，'
              '證明擋召回的是 provenance 閘門本身）');
      // [刀4 改寫] R1 砍除→facade 分層承接路（同款 provenance 閘門）
      final hits = (await MemorySearchFacade.instance
              .search(query: 'waterfall', layer: 'L9', limit: 10))
          .memoryHits
          .map((e) => e.id.replaceFirst('agent:', ''))
          .toList();
      expect(hits, isNot(contains('mem_hmem_old_1')),
          reason: '無簽＝召回全擋（本刀修的真 bug 的「紅」側證據）');
      // 啟動稽核同款處置：無章條目被隔離（is_archived=1，非刪除）
      final quarantined =
          await MemoryProvenanceService.instance.auditAndQuarantine();
      expect(quarantined, greaterThanOrEqualTo(1),
          reason: '無簽條目啟動稽核隔離（紅側的第二道閘門證據）');
      expect(raw.select("SELECT is_archived FROM agent_memories "
              "WHERE id='mem_hmem_old_1'").first['is_archived'], 1);
    });

    test('red→green 啟動稽核對照：舊寫法被隔離、新寫法倖存', () async {
      // 舊寫法一條（無簽）
      raw.execute(
        'INSERT INTO agent_memories '
        "(id, title, content, memory_type, created_at, is_archived, "
        "owner_companion_id) VALUES ('mem_hmem_old_2', '舊無簽', "
        "'legacy unsigned row', 'hermes_memory', datetime('now'), 0, '')",
      );
      // 新寫法一條（經 writeNote）
      final r = await MemoryGateway.instance.writeNote(
        content: 'gateway signed row survives audit',
        kind: NoteKind.import,
        owner: '',
        source: MemorySource.file,
        memoryType: 'hermes_memory',
        mirror: false,
      );
      expect(r.agentMemoryId, isNotNull);
      final quarantined =
          await MemoryProvenanceService.instance.auditAndQuarantine();
      expect(quarantined, greaterThanOrEqualTo(1));
      expect(agentRow('mem_hmem_old_2')['is_archived'], 1,
          reason: '無簽＝稽核隔離（啟動後增量記憶隱形的第二道閘門）');
      expect(agentRow(r.agentMemoryId!)['is_archived'], 0,
          reason: '補簽後通過稽核——不再隱形');
    });

    test('冪等：重跑指紋攔下全部重複（不膨脹）', () async {
      final svc = HermesIncrementalUpdateService(hermesHome: w7Home.path);
      final (w1, _) = await svc.importTopLevelMemories();
      final (w2, dup2) = await svc.importTopLevelMemories();
      expect(w1, 3);
      expect(w2, 0);
      expect(dup2, 3);
      final n = raw.select(
              "SELECT COUNT(*) c FROM agent_memories WHERE memory_type='hermes_memory'")
          .first['c'] as int;
      expect(n, 3);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  group('刀3-W6：writeNote(kind:import, timestamp:)＋marker 轉 gateway', () {
    test('writeNote 時間回填精確性：created_at＝來源 timestamp（UTC）',
        () async {
      final srcTs = 1732200000; // 2024-11-21T14:40:00Z
      final r = await MemoryGateway.instance.writeNote(
        content: 'lossless session body alpha',
        kind: NoteKind.import,
        owner: 'cmp_test_w6',
        source: MemorySource.file,
        timestamp: DateTime.fromMillisecondsSinceEpoch(srcTs * 1000),
        title: '某 session 標題',
        memoryType: 'hermes_conversation',
        mirror: false,
      );
      expect(r.agentMemoryId, isNotNull);
      final row = agentRow(r.agentMemoryId!);
      expect(row['memory_type'], 'hermes_conversation',
          reason: 'memoryType 覆寫——917 去重鍵/v19 歸屬語彙零漂移');
      expect(row['title'], '某 session 標題',
          reason: 'title 覆寫透傳（session title 不被 derive 覆蓋）');
      expect(row['layer'], 'L9');
      expect(row['created_at'], '2024-11-21 14:40:00',
          reason: 'datetime(ts,unixepoch) UTC 語義＝舊 W6 同款（report '
              '刀3 驗收點「增量匯入時間回填正確（created_at 對照來源 timestamp）」）');
      expect(row['provenance_sig'], isNotNull,
          reason: 'W6 經 gateway 簽章（⑥ 同步簽＋UPDATE 寫法——從舊 '
              '「INSERT 欄內直嵌」對齊報告範本）');
    });

    test('端到端：importer run——marker 有章＋isAlreadyImported 冪等', () async {
      final jsonl = File('${tmpDir.path}/conv.jsonl');
      String line(Map<String, dynamic> m) => jsonEncode(m);
      final ts = '1732200000.0';
      jsonl.writeAsStringSync([
        line({
          'session_id': 'sessAAAA1111',
          'role': 'user',
          'content': '問一下 waterfall 相關',
          'timestamp': ts,
          'session_title': '測試 session 一'
        }),
        line({
          'session_id': 'sessAAAA1111',
          'role': 'assistant',
          'content': 'x' * 60 + ' 關於 waterfall 的長回答內容要在五十個字以上才充實',
          'timestamp': ts
        }),
      ].join('\n'));

      // EmbeddingService 未初始化（測試環境無模型）→ embedBatch 拋→
      // vectors 全 null → session 筆寫入自然跳過（if v==null continue，
      // 舊路同款）；但 **marker 必經 gateway**（report「marker 寫入轉
      // gateway 內部」）——marker 有章＝啟動稽核不再隔離它＝冪等雙保險修復。
      final importer = HermesLosslessImporter(
        database: BrainDatabase.instance,
        embedder: EmbeddingService.instance,
        companionId: 'cmp_test_w6',
      );
      final report = await importer.run(source: jsonl);
      expect(report.skipped, isFalse);
      // marker 簽章是 gateway ⑥ 步 async（INSERT 同步落地、UPDATE 補章在
      // 微任務隊）——讓 in-flight 簽章落地再斷言
      await Future.delayed(const Duration(milliseconds: 50));

      final markers = raw.select(
          "SELECT id, provenance_sig FROM agent_memories "
          "WHERE memory_type = 'import_marker' AND owner_companion_id = 'cmp_test_w6'");
      expect(markers, hasLength(1));
      expect(markers.first['provenance_sig'], isNotNull,
          reason: 'marker 舊路完全沒簽（本測順路治）——現經 writeNote 補章');
      expect(importer.isAlreadyImported(), isTrue,
          reason: 'marker 可見（未被稽核隔離前 is_archived=0）＝冪等第一保險');

      // 重跑＝跳過（不膨脹）
      final report2 = await importer.run(source: jsonl);
      expect(report2.skipped, isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════
  group('刀3-writeNote 管線剪枝：筆記類不過 belief_gate', () {
    test('gate 探針：writeNote 零觸發 vs writeFact(L4) 觸發', () async {
      var gateCalls = 0;
      final gw = MemoryGateway(gateCheck: ({required String assertion, bool manualOverride = false}) async {
        gateCalls++;
        return const BeliefGateVerdict(
            allowed: true, reason: 'test_stub', evidenceCount: 3);
      });
      await gw.writeNote(
        content: 'note kind never visits the gate',
        kind: NoteKind.conversation,
        source: MemorySource.chat,
        mirror: false,
      );
      expect(gateCalls, 0,
          reason: 'report §3.2：writeNote＝同管線剪枝，無 ②belief_gate');
      await gw.writeFact(
        content: 'fact L4 does visit the gate',
        layer: MemoryLayer.l4Environment,
        source: MemorySource.chat,
      );
      expect(gateCalls, 1, reason: '對照組：writeFact L4 照常過 gate');
    });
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
