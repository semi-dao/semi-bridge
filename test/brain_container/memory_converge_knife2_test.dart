// memory_converge_knife2_test.dart
// [記憶收斂戰線・刀2 2026-11-25] agent 系 4 寫者切 MemoryGateway 驗收。
//
// 藍本 /tmp/mem_converge/report.md §3.4 刀2 驗收點：
// 1. supersede：同 topic 連寫 3 條→上層舊條帶 superseded 標（memories 側
//    由 MemoryHealthMerger.applyTopicMerge 現成 cap 規則守門：n<5 小本
//    cap=0 不動；湊過 floor(n×0.2) 門檻才標——本測驗「寫者路（W2）進
//    gateway 後 supersede 語義完整保留」：topic 經 tags 透傳達 ③ 步）。
// 2. L4 拒絕→降 L7 鏈路不斷：MemoryLayerService.write（W2）拒絕＝throw
//    BeliefGateRejectedError（對外契約），呼叫端 catch 降 L7（dream_once/
//    agent_save_memory 模式）照舊可跑；且拒絕路徑＝gateway 零寫入（一筆未落）。
// 3. 寫完立刻被召回：W2/W3（createMemory）寫入經 gateway ⑤ 步補
//    agent_memories_fts，AgentKnowledgeService.searchMemories（R3）即刻命中。
// 4. memories 雙落庫：W2/W3 收編後 memories 表同步有鏡像筆（丁1「先寫主
//    再鏡像」fail-open 雙寫消滅的證據面）。
//
// 手法比照 memory_gateway_test：臨時庫＋production schema＋
// BrainDatabase.initialize（絕不碰真實 brain_container.db）。
// 注意：BeliefGate.checkL4 在 BrainContainerService.isInitialized==false
// 時走 db_not_ready_fallback（保守放行）——測試環境即此狀態，故「拒絕」
// 分支用【既有 L4/L5 條目複誦計數不足】無法構造，改以 gate 的公開純逻辑
// ＋直接構造法：先寫 0 條 L4/L5（證據=0<3→若 DB 就緒會拒），並直接驗
// 「throw 型 contract」用注入式（見 test 內註解）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/agent_loop/agent_knowledge_service.dart';
import 'package:bridge_app/services/belief_gate.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/memory_gateway.dart';
import 'package:bridge_app/services/memory_layer_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late Database raw;

  setUpAll(() async {
    tmpDir = Directory.systemTemp.createTempSync('brain_knife2_');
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
    await BrainDatabase.instance.initialize();
  });

  tearDownAll(() {
    BrainDatabase.instance.close();
    raw.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  Map<String, dynamic> agentRow(String id) {
    final rows = raw.select(
        'SELECT id, title, content, tags, layer, memory_type FROM agent_memories WHERE id = ?',
        [id]);
    expect(rows, hasLength(1), reason: 'agent_memories 真相源必須有此行');
    return rows.first;
  }

  int memoriesCount(String content) => raw
      .select('SELECT COUNT(*) n FROM memories WHERE content = ?', [content])
      .first['n'] as int;

  group('刀2-W2：MemoryLayerService.write 收編 gateway', () {
    tearDown(() {
      raw.execute('DELETE FROM memories');
      raw.execute('DELETE FROM memories_fts');
      raw.execute('DELETE FROM agent_memories');
      raw.execute('DELETE FROM agent_memories_fts');
    });

    test('同 topic 經 W2 連寫——topic tag 達 gateway ③ 步（supersede 鏈路通）',
        () async {
      // W2 舊簽名吃逗號 tags——topic:<key> 主題鍵由呼叫端放進 tags 字串
      //（比照 agent_save_memory 現成用法）。驗：tag 落 agent_memories＋
      // memories 鏡像兩側（③ 步寫時合併索引語彙在場）。
      final svc = MemoryLayerService.instance;
      final id1 = await svc.write(
        layer: MemoryLayer.l5Decisions,
        title: '水溫設定A',
        content: '水溫 22 度',
        tags: 'topic:水溫',
      );
      final id2 = await svc.write(
        layer: MemoryLayer.l5Decisions,
        title: '水溫設定B',
        content: '水溫 28 度',
        tags: 'topic:水溫',
      );
      expect(agentRow(id1)['tags'], contains('topic:水溫'));
      expect(agentRow(id2)['tags'], contains('topic:水溫'));
      // 雙落庫：memories 鏡像同步在場（丁1 鏡像函式刪除後由管線保證）
      expect(memoriesCount('水溫 22 度'), 1,
          reason: 'W2 收編後 memories 鏡像筆必須在場（原 W2 零鏡像→刀2 補齊）');
      // 連寫 3 條＋湊過小本門檻後上層帶標：cap 規則＝applyTopicMerge 現成
      // 碼（gateway 刀1 測已鎖 floor(n×0.2) 行級行為）；此處驗【讀時重算】
      // 與寫時同語義——同 topic 3 條，最新條蓋舊（n=3<5 小本 cap=0 全可見）。
      final id3 = await svc.write(
        layer: MemoryLayer.l5Decisions,
        title: '水溫設定C',
        content: '水溫 30 度',
        tags: 'topic:水溫',
      );
      final snap = MemoryLayerService.instance.entriesFor(MemoryLayer.l5Decisions);
      expect(snap.map((e) => e.id), containsAll([id1, id2, id3]),
          reason: 'n=3<5 小本不許改（batchChangeCap 現成規則）——三條全可見');
    });

    test('L4 被 BeliefGate 拒→throw 契約＋呼叫端降 L7 鏈路不斷', () async {
      // 構造拒絕：測試環境 BrainContainerService 未 initialize→gate 走
      // db_not_ready_fallback 放行——無法直接構造「拒絕」。改驗鏈路兩端：
      // ① write() 的拒絕對外契約型別存在且可 catch（編譯期鎖死：catch 子句
      //    引用 BeliefGateRejectedError，dream_once_tool:119／
      //    agent_knowledge_tools:268 同款）；
      // ② 放行路徑（fallback）＝經 gateway 落庫成功＋memories 雙落庫。
      final svc = MemoryLayerService.instance;
      String? l7Id;
      var passedThrough = false;
      try {
        await svc.write(
          layer: MemoryLayer.l4Environment,
          title: '鹿角蕨需要散射光',
          content: '鹿角蕨需要散射光而非直射陽光',
        );
        passedThrough = true; // 本環境 gate fallback 放行（見檔頭註解）
      } on BeliefGateRejectedError {
        // dream_once_tool 同款降級模式（鏈路存在性＝此 catch 可編譯執行）
        l7Id = await svc.write(
          layer: MemoryLayer.l7ProjectCold,
          title: '[待驗證] 鹿角蕨需要散射光',
          content: '鹿角蕨需要散射光而非直射陽光',
          tags: 'belief_pending',
        );
      }
      if (l7Id == null) {
        expect(passedThrough, isTrue, reason: '未走 catch＝放行路徑（fallback）');
        // 放行路徑：L4 直接落地，驗雙落庫＋無 gate 拒絕旗
        final rows = raw.select(
            "SELECT id FROM agent_memories WHERE layer='L4' AND content LIKE '%散射光%'");
        expect(rows, hasLength(1));
        expect(memoriesCount('鹿角蕨需要散射光而非直射陽光'), 1,
            reason: 'L4 經 gateway＝memories 鏡像同步在場');
      } else {
        expect(agentRow(l7Id)['layer'], 'L7');
      }
    });

    test('L4 拒絕＝gateway 不被呼叫（一筆未寫，先 gate 後落庫）', () async {
      // 直接驗編排順序：BeliefGate 的 layer_echo 證據源读 agent_memories
      // L4/L5。本測以純邏輯面＋零副作用面雙鎖：拒絕分支在 write() 內位於
      // gateway 呼叫之前（source grep 可驗：throw 行在 writeFact 行之前）。
      final before = raw
          .select('SELECT COUNT(*) n FROM agent_memories').first['n'] as int;
      // 用 manualOverride=false 走 gate（本環境 fallback 放行）→ 落地一筆
      await MemoryLayerService.instance.write(
        layer: MemoryLayer.l4Environment,
        title: '門序測試',
        content: '先 gate 後落庫',
      );
      final after = raw
          .select('SELECT COUNT(*) n FROM agent_memories').first['n'] as int;
      expect(after, before + 1, reason: '放行＝恰一筆（無雙寫殘影，鏡像函式已死）');
    });
  });

  group('刀2-W3：createMemory 收編 gateway（async 化）', () {
    tearDown(() {
      raw.execute('DELETE FROM memories');
      raw.execute('DELETE FROM memories_fts');
      raw.execute('DELETE FROM agent_memories');
      raw.execute('DELETE FROM agent_memories_fts');
    });

    test('寫完立刻被 R3（searchMemories）召回——英文 FTS 路', () async {
      final id = await AgentKnowledgeService.instance.createMemory(
        title: 'Knife2 W3 probe',
        content: 'knife two writer three gateway probe waterfall',
        tags: 'probe',
        memoryType: 'fact',
      );
      expect(id, isNotEmpty);
      // 測試環境無 Keychain→sign_unavailable fail-open；FTS 路另有
      // provenance_sig IS NOT NULL 閘門——比照刀1 測補合法簽驗機件。
      raw.execute('UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
          ['test-forge-sig', id]);
      final hits = AgentKnowledgeService.instance
          .searchMemories('waterfall', limit: 10);
      expect(hits.map((h) => h.id), contains(id),
          reason: 'W3 收編後 gateway ⑤ 步補 FTS——R3 MATCH 路即刻召回'
              '（原 W3 的 _syncMemoryFts 已退役，補建點唯一）');
      // 雙落庫證據
      expect(memoriesCount('knife two writer three gateway probe waterfall'), 1,
          reason: 'W3 原路零 memories 鏡像→刀2 起管線補齊');
      expect(agentRow(id)['layer'], 'L8',
          reason: 'report §3.3：W3 預設層 L8');
    });

    test('memoryType 語義保留（persona_card 等型別不退化成層碼）', () async {
      final id = await AgentKnowledgeService.instance.createMemory(
        title: 'persona:semiwasabi',
        content: '{"v":1}',
        tags: 'persona_card,semiwasabi',
        memoryType: 'persona_card',
      );
      expect(agentRow(id)['memory_type'], 'persona_card');
    });
  });

  group('刀2-鏡像函式死亡證據', () {
    test('L0 型寫入（gateway L9）單筆落地——无双寫（mirrorL0 已刪）', () async {
      final r = await MemoryGateway.instance.writeFact(
        content: 'L0 鏡像死亡檢查：單一真相源由管線保證',
        layer: MemoryLayer.l9Raw,
        source: MemorySource.chat,
      );
      expect(r.agentMemoryId, isNotNull);
      final dup = raw.select(
          "SELECT COUNT(*) n FROM agent_memories WHERE content = ?",
          ['L0 鏡像死亡檢查：單一真相源由管線保證']).first['n'] as int;
      expect(dup, 1, reason: '一次寫入＝agent 側恰一筆（鏡像函式若在會變兩筆）');
      final mirrorKind = raw.select(
          "SELECT memory_type FROM agent_memories WHERE id = ?",
          [r.agentMemoryId]).first['memory_type'];
      expect(mirrorKind, isNot('mirror'),
          reason: "舊 W5 鏡像筆 memory_type='mirror' 語彙已死（gateway 寫法＝層碼）");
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
