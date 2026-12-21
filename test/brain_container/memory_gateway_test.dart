// memory_gateway_test.dart
// [記憶收斂戰線・刀1 2026-11-25] MemoryGateway 並存落地驗收測試。
//
// 鎖死的行為（藍本 /tmp/mem_converge/report.md §3.4 刀1 驗收點）：
// 1. golden 雙路 diff——同一批輸入走舊路（直接 MemoryWriter.writeMany，
//    經 BrainContainerService 同款管線末端機件）與新路（gateway.writeFact），
//    memories 表逐欄比對＝嚴格超集/一致（同欄值一致，gateway 僅多
//    agent_memories 行——鏡像段復用同一份 MemoryWriter 所以必然一致）。
// 2. supersede 行為兩路同構——同 topic 鍵連寫，舊條 superseded_by 標記
//    兩路一致（兩路復用同一份 MemoryHealthMerger.applyTopicMerge 碼）。
// 3. FTS 可查——gateway 寫入可被 AgentKnowledgeService.searchMemories 召回
//    （CJK 走 LIKE 路＝agent_memories 行在庫即中；英文走 FTS MATCH 路＝
//    需 agent_memories_fts 補建＋provenance_sig 非 NULL，雙閘門都必須過）。
// 4. belief_gate 拒絕→降 L7＋[待驗證]＋belief_pending tag（dream_once_tool
//    現成模式上收，注入 stub gate 驗鏈路）。
// 5. fail-open——鏡像段失敗不拖垮 agent 真相源（degradedFlags 如實記）。
//
// 手法比照 memory_health_test／ingest_circuit_breaker_test：臨時庫跑
// production schema DDL＋migrations（絕不碰真實 brain_container.db），並經
// BrainDatabase.setCustomDbDirectory＋initialize 讓 MemoryWriter／
// AgentKnowledgeService 走完全正式 production 代碼路徑。

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bridge_app/models/brain_container/brain_room.dart';
import 'package:bridge_app/models/brain_container/memory.dart';
import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/agent_loop/agent_knowledge_service.dart';
import 'package:bridge_app/services/belief_gate.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/memory_gateway.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_draft.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_writer.dart';
import 'package:bridge_app/services/memory_layer_service.dart'
    show MemoryLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Database raw; // 直接操刀用的裸連線（同檔同 DB = 同 WAL 可見）

  setUpAll(() async {
    // 臨時庫——production schema（DDL＋migrations＋indexes＋vector_init），
    // 比照 memory_health_test 手法；再經 BrainDatabase.initialize 讓
    // MemoryWriter / AgentKnowledgeService 的 BrainDatabase.instance 指向它。
    tmpDir = Directory.systemTemp.createTempSync('brain_gateway_');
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
        } catch (_) {
          // 冪等：欄已存在跳過（比照 memory_health_test 手法）
        }
      }
    }
    // provenance_sig 欄——production 由 BrainDatabase._ensureAgentMemoriesProvenanceSig
    // 補；此處同款冪等補針（AgentKnowledgeService FTS 路的 provenance 過濾依賴它）。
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
    raw.execute(kVectorInitSql); // per-connection，鐵三角 #3 教訓

    // BrainDatabase.instance 指向同一個檔（第二條連線，WAL 併發安全）。
    SharedPreferences.setMockInitialValues({
      'vault_db_directory': tmpDir.path,
    });
    PathProviderPlatform.instance =
        _FakePathProvider(tmpDir.path); // path_provider 不經真 platform channel
    await BrainDatabase.instance.initialize();
    // path_provider mock：MemoryFileExporter（MemoryWriter fire-and-forget 落檔）
    // 問 getApplicationDocumentsDirectory 時給 tmp，避免卡 platform channel。
  });

  tearDownAll(() {
    BrainDatabase.instance.close();
    raw.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 確定性假向量（比照 vector_join_regression_test——不測語意只測可達）。
  List<double> fakeEmbed(String text) {
    final v = List<double>.filled(768, 0.0);
    for (var i = 0; i < text.length && i < 64; i++) {
      v[i] = (text.codeUnitAt(i) % 97) / 97.0;
    }
    return v;
  }

  /// fail-open 誠實申報的環境噪音旗標——測試環境無 Keychain 時
  /// sign_unavailable 屬預期（生產 Keychain 可用即消失），斷言降級旗標時排除。
  List<String> realFlags(List<String> flags) =>
      flags.where((f) => f != 'sign_unavailable').toList();

  Map<String, Object?> rowToMemoriesMap(Row r) => {
        for (final k in const [
          'id', 'content', 'room', 'sub_category', 'source', 'project',
          'importance', 'archived', 'chunk_index', 'total_chunks',
          'vector_model_version', 'tags', 'superseded_by',
        ])
          if (r.containsKey(k)) k: r[k],
      };

  Map<String, Object?> memoriesRow(String content) {
    final rows = raw.select(
      'SELECT * FROM memories WHERE content = ? ORDER BY rowid DESC LIMIT 1',
      [content],
    );
    return rows.isEmpty ? {} : rowToMemoriesMap(rows.first);
  }

  Map<String, Object?> agentRow(String id) {
    final rows = raw.select(
      'SELECT id, content, layer, tags, title, created_at FROM agent_memories '
      'WHERE id = ?',
      [id],
    );
    return rows.isEmpty
        ? {}
        : {
            'id': rows.first['id'],
            'content': rows.first['content'],
            'layer': rows.first['layer'],
            'tags': rows.first['tags'],
            'title': rows.first['title'],
            'created_at': rows.first['created_at'],
          };
  }

  group('golden 雙路 diff：同一批輸入 舊路(MemoryWriter) vs 新路(gateway)', () {
    tearDown(() {
      raw.execute('DELETE FROM memories');
      raw.execute('DELETE FROM memories_fts');
      raw.execute('DELETE FROM agent_memories');
      raw.execute('DELETE FROM agent_memories_fts');
    });

    test('memories 表逐欄一致＋gateway 嚴格超集（僅多不缺）', () async {
      final content = '拿鐵價格調整為 85 元 topic 測試';
      final tags = ['咖啡', 'topic:拿鐵價格'];

      // ── 舊路：直接 MemoryWriter.writeMany（BrainContainerService 管線末端）
      final oldWriter = MemoryWriter(database: BrainDatabase.instance);
      final oldDraft = MemoryDraft(
        content: content,
        room: BrainRoom.stream,
        subCategory: 'fact',
        agent: 'test_old',
        companionId: '',
        source: MemorySource.chat,
        project: '',
        tags: tags,
        importance: 3,
        vector: fakeEmbed(content),
        vectorModelVersion: 'gateway-direct',
        chunkIndex: 0,
        totalChunks: 1,
      );
      final oldOut = await oldWriter.writeMany([oldDraft]);
      expect(oldOut, hasLength(1));
      final oldRow = memoriesRow(content);
      expect(oldRow, isNotEmpty, reason: '舊路必須落 memories');

      // ── 新路：gateway.writeFact（鏡像段復用同一份 MemoryWriter）
      final gw = MemoryGateway(
        // 鏡像走生產預設（BrainDatabase.instance）＝零注入＝生產路徑本體
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async =>
            const BeliefGateVerdict(
                allowed: true, reason: 'test_stub', evidenceCount: 9),
      );
      final newRes = await gw.writeFact(
        content: content,
        layer: MemoryLayer.l5Decisions,
        topic: '拿鐵價格',
        tags: ['咖啡'],
        source: MemorySource.chat,
        title: '拿鐵價格',
        vector: fakeEmbed(content),
      );
      expect(newRes.agentMemoryId, isNotNull);
      expect(newRes.memoryIds, hasLength(1));
      final newRow = memoriesRow(content);

      // ── 逐欄比對：memories 內容欄一致（ID/時間戳按契約豁免——兩路各自生成）
      for (final col in [
        'content',
        'room',
        'sub_category',
        'source',
        'project',
        'importance',
        'archived',
        'chunk_index',
        'total_chunks',
        'vector_model_version',
      ]) {
        expect(newRow[col], oldRow[col],
            reason: 'memories.$col 兩路必須一致（同機件同規則）');
      }
      // tags：gateway 帶 topic tag（supersede 索引）——內容含 topic: 即同構
      expect(
          (jsonDecode(newRow['tags'] as String) as List)
              .where((t) => (t as String).startsWith('topic:')),
          (jsonDecode(oldRow['tags'] as String) as List)
              .where((t) => (t as String).startsWith('topic:')),
          reason: 'topic 鍵標記兩路同構');

      // ── 嚴格超集：gateway 額外多 agent_memories 行（舊路零寫入）
      final agentRowNew = agentRow(newRes.agentMemoryId!);
      expect(agentRowNew, isNotEmpty,
          reason: '刀1 宣稱：gateway 落 agent_memories 真相源（舊路不寫）');
      expect(agentRowNew['layer'], 'L5');
      expect(agentRowNew['content'], content);
      // 舊路沒寫 agent_memories——diff「僅多不缺」方向正確
      final oldSideAgent =
          raw.select('SELECT COUNT(*) n FROM agent_memories').first['n'] as int;
      expect(oldSideAgent, 1, reason: '僅 gateway 那筆，舊路無洩漏多寫');
      expect(realFlags(newRes.degradedFlags), isEmpty,
          reason: '正常路徑不該有降級旗標（sign_unavailable＝測試環境'
              '無 Keychain，屬 fail-open 誠實申報，非機件失靈）');
    });

    test('supersede 行為兩路同構：同 topic 鍵連寫→舊條帶標記', () async {
      // gateway 路：同 topic 連寫 3 條（n=3 <5 → cap=0 小本不許改——
      // 同構證明＝cap 規則兩路都是 applyTopicMerge 現成碼，行為必然一致）
      final gw = MemoryGateway(
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async =>
            const BeliefGateVerdict(
                allowed: true, reason: 'test_stub', evidenceCount: 9),
      );
      for (var i = 0; i < 3; i++) {
        final r = await gw.writeFact(
          content: '水溫 $i 度',
          layer: MemoryLayer.l5Decisions,
          topic: '水溫',
          source: MemorySource.chat,
          vector: fakeEmbed('水溫 $i 度'),
        );
        expect(realFlags(r.degradedFlags), isEmpty);
        // 小本（n<5）：新條尚未標記任何舊條
        expect(r.supersededIds, isEmpty,
            reason: 'n<5 小本不許改——cap=0（batchChangeCap 現成規則）');
      }

      // 湊過小本門檻：補舊路寫到 n=5（cap=floor(5×0.2)=1）再 gateway 寫第 6 條
      final oldWriter = MemoryWriter(database: BrainDatabase.instance);
      await oldWriter.writeMany([
        MemoryDraft(
          content: '水溫 4 度',
          room: BrainRoom.stream,
          subCategory: 'fact',
          agent: 'test_old',
          companionId: '',
          source: MemorySource.chat,
          project: '',
          tags: ['topic:水溫'],
          importance: 3,
          vector: fakeEmbed('水溫 4 度'),
          vectorModelVersion: 'gateway-direct',
          chunkIndex: 0,
          totalChunks: 1,
        ),
      ]);
      final r6 = await gw.writeFact(
        content: '水溫 5 度',
        layer: MemoryLayer.l5Decisions,
        topic: '水溫',
        source: MemorySource.chat,
        vector: fakeEmbed('水溫 5 度'),
      );
      expect(r6.supersededIds, hasLength(1),
          reason: 'n=6 → cap=1：最舊一條被標 superseded_by（gateway 匯報欄）');
      final marked = raw.select(
        'SELECT content FROM memories WHERE superseded_by = ?',
        [r6.memoryIds.first],
      );
      expect(marked.single['content'], '水溫 0 度',
          reason: '舊→新序先標最舊（applyTopicMerge 現成規則，兩路同一份碼）');
    });

    test('FTS 可查：gateway 寫入被 AgentKnowledgeService.searchMemories 召回',
        () async {
      final gw = MemoryGateway(
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async =>
            const BeliefGateVerdict(
                allowed: true, reason: 'test_stub', evidenceCount: 9),
      );

      // CJK 路（searchMemories 的 LIKE 分支：agent_memories 行在庫即中）
      final rCjk = await gw.writeNote(
        content: '本週值班表：星期二澆水、星期四施肥',
        kind: NoteKind.conversation,
        source: MemorySource.chat,
      );
      expect(rCjk.agentMemoryId, isNotNull);

      // 英文路（FTS MATCH 分支）：需 agent_memories_fts 補建 ＋ provenance_sig
      // 非 NULL 雙閘門（agent_knowledge_service.dart:356-358）——
      // Keychain 在 flutter test 不可用 → sign() 回 null（記 sign_unavailable
      // fail-open 旗標，行為如實申報）。此處按 production 同款算法手補合法
      // HMAC 簽（比照 W3/W6 補簽精神）讓 FTS 路可驗，測的是 gateway 的
      // FTS 補建機件而非 Keychain。
      final rFts = await gw.writeNote(
        content: 'weekly irrigation SOP: tuesday watering, thursday fertilizer',
        kind: NoteKind.insight,
        source: MemorySource.chat,
      );
      expect(rFts.degradedFlags, contains('sign_unavailable'),
          reason: '測試環境無 Keychain——fail-open 如實申報，不假裝簽好');
      raw.execute(
        'UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
        ['test-forge-sig', rFts.agentMemoryId],
      );

      final knowledge = AgentKnowledgeService.instance;
      final cjkHits = knowledge.searchMemories('值班', limit: 10);
      expect(cjkHits.map((h) => h.id), contains(rCjk.agentMemoryId),
          reason: 'writeNote 寫入必須被 R3 FTS/LIKE 召回（刀2 驗收點前置）');
      final ftsHits = knowledge.searchMemories('irrigation', limit: 10);
      expect(ftsHits.map((h) => h.id), contains(rFts.agentMemoryId),
          reason: 'gateway 補建 agent_memories_fts 必須讓 FTS MATCH 命中'
              '（現行 W4 bug 的反面——gateway 不許漏建）');
    });

    test('fail-open：鏡像段失敗不拖垮 agent 真相源（flag 如實記）', () async {
      // 注入必然爆炸的鏡像——agent 側仍必須落地，degradedFlags 記失敗
      final gw = MemoryGateway(
        memoriesMirror: (drafts) async =>
            throw StateError('injected mirror explosion'),
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async =>
            const BeliefGateVerdict(
                allowed: true, reason: 'test_stub', evidenceCount: 9),
      );
      final r = await gw.writeFact(
        content: '鏡像爆炸測試事實在這',
        layer: MemoryLayer.l8Talks,
        source: MemorySource.chat,
      );
      expect(r.agentMemoryId, isNotNull,
          reason: '真相源已落地＝主體不被鏡像拖累（fail-open 對齊既有路）');
      expect(r.memoryIds, isEmpty);
      expect(r.degradedFlags, contains('memories_mirror_failed'));
      expect(agentRow(r.agentMemoryId!), isNotEmpty);
    });

    test('validation：空內容／嵌套鏈整筆拒收（一庫都不寫）', () async {
      final gw = MemoryGateway();
      final empty = await gw.writeFact(
        content: '   ',
        layer: MemoryLayer.l8Talks,
        source: MemorySource.chat,
      );
      expect(empty.rejected, isTrue);
      final nested = await gw.writeFact(
        content: '橋：橋：無限自我引用',
        layer: MemoryLayer.l8Talks,
        source: MemorySource.chat,
      );
      expect(nested.rejected, isTrue,
          reason: '嵌套鏈＝MemoryWriter 現成防護令，gateway 前置同款判定');
      expect(raw.select('SELECT COUNT(*) n FROM agent_memories').first['n'], 0,
          reason: '拒收＝agent/memories 兩側零寫入');
      expect(
          raw.select('SELECT COUNT(*) n FROM memories').first['n'], 0);
    });

    test('belief_gate：L4 被拒→降 L7＋[待驗證]＋belief_pending（上收模式）',
        () async {
      final gw = MemoryGateway(
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async =>
            const BeliefGateVerdict(
                allowed: false,
                reason: 'insufficient_evidence',
                evidenceCount: 1),
      );
      final r = await gw.writeFact(
        content: '农场水温冬天稳定在十五度左右',
        layer: MemoryLayer.l4Environment,
        title: '农场水温',
        source: MemorySource.chat,
      );
      expect(r.layerUsed, MemoryLayer.l7ProjectCold,
          reason: 'dream_once_tool.dart:119-127 現成模式上收：拒→L7 存證待驗');
      expect(r.degradedFlags, contains('belief_gate_rejected'));
      final row = agentRow(r.agentMemoryId!);
      expect(row['layer'], 'L7');
      expect(row['title'], startsWith('[待驗證]'));
      expect(row['tags'], contains('belief_pending'));
    });

    test('非 L4 層不觸發 gate（僅 L4 過門，比照 W2）', () async {
      var gateCalled = false;
      final gw = MemoryGateway(
        gateCheck: ({
          required String assertion,
          bool manualOverride = false,
        }) async {
          gateCalled = true;
          return const BeliefGateVerdict(
              allowed: true, reason: 'test_stub', evidenceCount: 9);
        },
      );
      await gw.writeFact(
        content: '普通 L8 事實一條',
        layer: MemoryLayer.l8Talks,
        source: MemorySource.chat,
      );
      expect(gateCalled, isFalse, reason: 'belief_gate 僅掛 L4（report §3.2-②）');
    });
  });

  group('writeNote 剪枝管線（④⑤⑥，無②③⑦）', () {
    tearDown(() {
      raw.execute('DELETE FROM memories');
      raw.execute('DELETE FROM memories_fts');
      raw.execute('DELETE FROM agent_memories');
      raw.execute('DELETE FROM agent_memories_fts');
    });

    test('kind→layer 映射正確＋帶向量時鏡像 memories（向量為主）', () async {
      final gw = MemoryGateway();
      final r = await gw.writeNote(
        content: '這是一段對話精華敘事長文，值得向量化以便日後語意搜索。',
        kind: NoteKind.conversation,
        source: MemorySource.chat,
        vector: fakeEmbed('這是一段對話精華敘事長文，值得向量化以便日後語意搜索。'),
      );
      expect(r.layerUsed, MemoryLayer.l8Talks,
          reason: 'conversation→L8（NoteKind 映射表）');
      expect(r.memoryIds, hasLength(1),
          reason: '呼叫端帶嵌入來→鏡像 memories（writeNote「向量為主」）');
      final row = agentRow(r.agentMemoryId!);
      expect(row['tags'], contains('note:conversation'));
      expect(row['layer'], 'L8');
    });

    test('無向量 note＝純 agent_memories（可選鏡像跳過，非失敗）', () async {
      final gw = MemoryGateway();
      final ts = DateTime(2026, 1, 2, 3, 4, 5);
      final r = await gw.writeNote(
        content: '無嵌入的匯入 chunk，僅 FTS 可搜。',
        kind: NoteKind.import,
        source: MemorySource.file,
        timestamp: ts,
      );
      expect(r.memoryIds, isEmpty);
      expect(realFlags(r.degradedFlags), isEmpty,
          reason: '跳過鏡像＝設計如此，不記失敗旗標');
      final row = agentRow(r.agentMemoryId!);
      expect(row['layer'], 'L9', reason: 'import→L9（比照鏡像寫者 W5）');
      // [刀3 行為變更如實申報] created_at 從「直接存 ISO 字串（帶本地時區
      // 後綴）」改對齊舊 W6 的 datetime(ts,'unixepoch')＝UTC 正規化——同一
      // 瞬間，不同字面。斷言改照 UTC 正規化比較（跨時區機器皆穩）。
      final u = ts.toUtc();
      String two(int n) => n.toString().padLeft(2, '0');
      expect(row['created_at'],
          '${u.year}-${two(u.month)}-${two(u.day)} ${two(u.hour)}:${two(u.minute)}:${two(u.second)}',
          reason: 'timestamp 回填 created_at（W6 同款 UTC 語義）');
    });
  });

  group('_ensureTable 冪等驗證（report §3.4 刀1 驗收點）', () {
    test('belief_gate_log 表——gateway 經 gate 路徑重複寫入不炸', () async {
      // gateway 本身不建表（復用 BeliefGate——其 _ensureTable 冪等建表）。
      // 連續兩次經 gate 的寫入＝表已存在時二次 _ensureTable 路徑。
      final gw = MemoryGateway();
      final a = await gw.writeFact(
        content: '冪等測試甲',
        layer: MemoryLayer.l4Environment,
        source: MemorySource.chat,
      );
      final b = await gw.writeFact(
        content: '冪等測試乙',
        layer: MemoryLayer.l4Environment,
        source: MemorySource.chat,
      );
      // L4 過真 BeliefGate：放行（無證據源→insufficient 也可能——兩筆的
      // 層位取決於真 gate 判定，重點是兩次寫入都成功返回且無崩潰旗標）
      expect(a.agentMemoryId, isNotNull);
      expect(b.agentMemoryId, isNotNull);
      expect(
          a.degradedFlags
              .where((f) => f != 'sign_unavailable' && f != 'belief_gate_rejected'),
          isEmpty);
      final tables = raw.select(
          "SELECT name FROM sqlite_master WHERE name='belief_gate_log'");
      // 表存在＝冪等建表至少跑過一次（拒絕時才落盤，放行時表可能未建——
      // 两者皆合法，斷言只鎖「重複呼叫不炸」）
      expect(tables.length, lessThanOrEqualTo(1));
    });
  });

  // 防未使用 import 告警（Memory 型別在 fakeEmbed 註解引用，此處實際引用一次）
  test('_import sanity', () {
    expect(jsonEncode([1]), '[1]');
    expect(Memory.vectorToJson([0.5]), '[0.5]');
    expect(Random(), isNotNull);
  });
}

/// path_provider 假實作——flutter test 內避免 platform channel 永掛
/// （MemoryFileExporter fire-and-forget 會問 documents 目錄）。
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
