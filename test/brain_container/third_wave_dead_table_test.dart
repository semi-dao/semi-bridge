// third_wave_dead_table_test.dart
// [總體檢第三波 2026-11-25] 乙1/乙2/乙6 死表清雷回歸測試
//
// 鎖死的行為：
// 乙1 intentions 表激活：
//   1. IntentionStore.upsert → intentions 表落一筆（欄位對映正確）
//   2. 狀態推進 → INSERT OR REPLACE 冪等（三歩推進同一筆，不增生）
//   3. acted/cancelled 時 resolved_at 非 null；open/confirmed 為 null
//   4. restore() 只撈未閉環（open/confirmed），歷史留表不載回
//   5. IntentionRouter.handleMove 宣告/確認/完成全程寫表（真 Router 走全鏈）
//   6. 跨「重開 app」= 新 store 從表接回未閉環意圖
// 乙2 subdivision_events：
//   7. 統計 SQL（subdivisionStatsQuery）對 production schema 可執行，
//      按房間 GROUP BY、COUNT + MAX(created_at) 正確
//   8. subdivisionStatsFromRows 純函數對映
// 乙6 wiki_links 圖邊：
//   9. 相連資產 SQL（VaultService.connectedAssetsQuery）對 production
//      schema 可執行：雙向一跳、排自環、排封存對端、方向標籤 out/in 正確、
//      limit 生效
//
// 手法比照 contradiction_resolution_test：raw sqlite3 開臨時庫跑
// brain_schema_sql 的 production DDL 本體，絕不碰真實 brain_container.db。

import 'dart:io';
import 'dart:math';

import 'package:bridge_app/models/intention_record.dart';
import 'package:bridge_app/models/transurfing_brain.dart';
import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/growth/room_growth_updater.dart';
import 'package:bridge_app/services/brain_pipeline/brain_container.dart';
import 'package:bridge_app/services/brain_pipeline/intention_router.dart';
import 'package:bridge_app/services/brain_pipeline/intention_store.dart';
import 'package:bridge_app/services/vault/vault_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// 測試用 no-op BrainContainer（intention_router 的寫入走 store，
/// container 只是既有 memories 旁路，本測試不斷言它）。
class _NoopContainer implements BrainContainer {
  @override
  Future<void> recordAction(
          {required String intentionId, String? actionSummary}) async {}
  @override
  Future<void> recordConfirmation(
          {required String intentionId, String? userReply}) async {}
  @override
  Future<void> recordIntention(
      {required String userMessage, String? contextSnapshot}) async {}
  @override
  Future<List<String>> searchRecent(
      {required String query, int limit = 5}) async =>
      [];
}

void main() {
  late Database db;

  setUp(() {
    final tmp = File(
      '${Directory.systemTemp.path}/third_wave_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 32)}.db',
    );
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync();
    });
    db = sqlite3.open(tmp.path);
    // 與 BrainDatabase.initialize 同款流程：建表 → migration → 索引
    for (final stmt in brainCreateTableStatements) {
      db.execute(stmt);
    }
    for (final entry in brainMigrations.entries) {
      for (final stmt in entry.value) {
        try {
          db.execute(stmt);
        } catch (_) {
          // 冪等：欄位已存在則跳過
        }
      }
    }
    for (final stmt in brainCreateIndexStatements) {
      db.execute(stmt);
    }
  });

  tearDown(() => db.dispose());

  // ════════════════ 乙1 intentions 表 ════════════════

  group('乙1 IntentionStore ↔ intentions 表', () {
    late IntentionStore store;

    setUp(() => store = IntentionStore.forTesting(db));

    test('upsert 落表——欄位對映正確', () async {
      final rec = IntentionRecord.create(
        userMessage: '我要開始每天跑步',
        contextSnapshot: 'move=reflect',
        now: DateTime.utc(2026, 11, 25),
      );
      await store.upsert(rec);

      final rows = db.select('SELECT * FROM intentions');
      expect(rows.length, 1);
      final row = rows.first;
      expect(row['id'], rec.id);
      expect(row['title'], '我要開始每天跑步');
      expect(row['description'], 'move=reflect');
      expect(row['status'], 'open');
      expect(row['created_at'], rec.createdAtMs);
      expect(row['resolved_at'], isNull); // open → 未閉環
    });

    test('狀態推進冪等——同 id 只一筆，acted 時 resolved_at 落表', () async {
      final t0 = DateTime.utc(2026, 11, 25);
      var rec = IntentionRecord.create(userMessage: '我決定學吉他', now: t0);
      await store.upsert(rec);

      rec = rec.confirm('好', now: t0.add(const Duration(hours: 1)));
      await store.upsert(rec);
      expect(db.select('SELECT * FROM intentions').length, 1);
      expect(
          db.select('SELECT status FROM intentions').first['status'],
          'confirmed');
      expect(db.select('SELECT resolved_at FROM intentions').first['resolved_at'],
          isNull); // confirmed 仍未閉環

      rec = rec.markActed('练了一小时', now: t0.add(const Duration(days: 2)));
      await store.upsert(rec);
      expect(db.select('SELECT * FROM intentions').length, 1);
      final row = db.select('SELECT * FROM intentions').first;
      expect(row['status'], 'acted');
      expect(row['resolved_at'], rec.updatedAtMs); // 閉環時間落表
    });

    test('restore 只撈未閉環意圖，acted/cancelled 留表不載回（不刪資料）',
        () async {
      final t0 = DateTime.utc(2026, 11, 25);
      final open = IntentionRecord.create(userMessage: '宣告A', now: t0);
      final confirmed = IntentionRecord.create(
              userMessage: '宣告B', now: t0.add(const Duration(minutes: 1)))
          .confirm('ok', now: t0.add(const Duration(minutes: 2)));
      final acted = IntentionRecord.create(
              userMessage: '宣告C', now: t0.add(const Duration(minutes: 3)))
          .markActed('done', now: t0.add(const Duration(minutes: 4)));
      final cancelled = IntentionRecord.create(
              userMessage: '宣告D', now: t0.add(const Duration(minutes: 5)))
          .cancel(now: t0.add(const Duration(minutes: 6)));

      for (final r in [open, confirmed, acted, cancelled]) {
        await store.upsert(r);
      }
      expect(db.select('SELECT * FROM intentions').length, 4); // 資料永不刪

      final restored = await store.restore();
      expect(restored.map((r) => r.userMessage).toSet(), {'宣告A', '宣告B'});
      // 由舊到新排序（IntentionRouter「取最近一筆」語意靠順序）
      expect(restored.first.userMessage, '宣告A');
      final b = restored.firstWhere((r) => r.userMessage == '宣告B');
      expect(b.isConfirmed, true);
      expect(b.confirmationReply, 'ok'); // question 欄還原
    });

    test('真 IntentionRouter 閉環全程寫表（宣告→確認→完成=同一筆 acted）',
        () async {
      final router = IntentionRouter(_NoopContainer(), store: store);

      final r1 = await router.handleMove(
        message: '我要做每日复盘',
        pipelineMove: RecommendedMove.answerDirectly,
      );
      expect(r1.move, RecommendedMove.declareIntention);
      expect(db.select('SELECT * FROM intentions').length, 1);
      expect(db.select('SELECT status FROM intentions').first['status'],
          'open');

      await router.handleMove(
        message: '確認',
        pipelineMove: RecommendedMove.answerDirectly,
      );
      expect(db.select('SELECT * FROM intentions').length, 1); // 不增生
      expect(db.select('SELECT status FROM intentions').first['status'],
          'confirmed');

      final r3 = await router.handleMove(
        message: '做完了',
        pipelineMove: RecommendedMove.answerDirectly,
      );
      expect(r3.move, RecommendedMove.recordWaterAction);
      final row = db.select('SELECT * FROM intentions').first;
      expect(row['status'], 'acted');
      expect(row['resolved_at'], isNotNull);
    });

    test('跨重開恢復：新 Router 從表接回未閉環意圖並可繼續閉環', () async {
      // 「上一個 session」宣告了一條未確認的意圖
      final router1 = IntentionRouter(_NoopContainer(),
          store: IntentionStore.forTesting(db));
      await router1.handleMove(
        message: '我承諾每天澆水',
        pipelineMove: RecommendedMove.answerDirectly,
      );

      // 「重開 app」= 全新 Router（記憶體清空），啟動恢復應撈回
      final router2 = IntentionRouter(_NoopContainer(),
          store: IntentionStore.forTesting(db));
      expect(router2.intentions, isEmpty); // 載入前記憶體是空的
      await router2.handleMove(
        message: '好的', // 確認觸發詞——若沒恢復會找不到 open 意圖而落空
        pipelineMove: RecommendedMove.answerDirectly,
      );
      expect(router2.intentions.length, 1);
      expect(router2.intentions.first.isConfirmed, true);
      expect(db.select('SELECT status FROM intentions').first['status'],
          'confirmed');
    });
  });

  // ════════════════ 乙2 subdivision_events ════════════════

  group('乙2 subdivision_events 統計讀取端', () {
    void insertEvent(String room, int memoriesAfter, int createdAt) {
      db.execute(
        'INSERT INTO subdivision_events '
        '(id, room, reason, memories_before, memories_after, new_sub_categories, created_at) '
        'VALUES (?, ?, ?, ?, ?, NULL, ?)',
        [
          'evt_${room}_$createdAt',
          room,
          'auto_threshold',
          memoriesAfter - 1,
          memoriesAfter,
          createdAt
        ],
      );
    }

    test('production schema 上統計 SQL 可執行且語意正確', () {
      insertEvent('garden', 20, 1000);
      insertEvent('garden', 40, 3000);
      insertEvent('work', 20, 2000);

      final rows = db.select(RoomGrowthUpdater.subdivisionStatsQuery);
      final stats = RoomGrowthUpdater.subdivisionStatsFromRows(rows);
      expect(stats['garden']!.eventCount, 2);
      expect(stats['garden']!.latestEventAt, 3000);
      expect(stats['work']!.eventCount, 1);
      expect(stats['work']!.latestEventAt, 2000);
      expect(stats['kitchen'], isNull); // 無事件房間不在 map
    });

    test('空表 → 空統計（展示端降級為純「N 條記憶」，優雅不死）', () {
      final rows = db.select(RoomGrowthUpdater.subdivisionStatsQuery);
      expect(RoomGrowthUpdater.subdivisionStatsFromRows(rows), isEmpty);
    });

    test('subdivisionStatsFromRows 對映（hasEvents 語意、null room 跳過）',
        () {
      final stats = RoomGrowthUpdater.subdivisionStatsFromRows([
        {'room': 'a', 'event_count': 3, 'latest_at': 999},
        {'room': 'b', 'event_count': 0, 'latest_at': null},
        {'room': null, 'event_count': 1, 'latest_at': 1},
      ]);
      expect(stats.length, 2);
      expect(stats['a']!.hasEvents, true);
      expect(stats['b']!.hasEvents, false);
    });
  });

  // ════════════════ 乙6 wiki_links 圖邊 ════════════════

  group('乙6 wiki_links 相連資產漫遊 SQL', () {
    // 參數順序與 VaultService.getConnectedAssets 一致：memoryId ×5, limit
    ResultSet query(String id, [int limit = 10]) => db.select(
          VaultService.connectedAssetsQuery,
          [id, id, id, id, id, limit],
        );

    void insertMemory(String id, String content,
        {String room = 'garden', bool archived = false}) {
      db.execute(
        'INSERT INTO memories (id, content, room, sub_category, agent, '
        "source, tags, importance, created_at, updated_at, archived) "
        "VALUES (?, ?, ?, '', 'test', 'chat', '[]', 3, 1, 1, ?)",
        [id, content, room, archived ? 1 : 0],
      );
    }

    void insertLink(String source, String target) {
      db.execute(
        'INSERT INTO wiki_links (id, source_memory, target_memory, link_text, created_at) '
        'VALUES (?, ?, ?, ?, 1)',
        ['${source}_$target', source, target, target],
      );
    }

    test('雙向一跳——出向+入向都列入，方向標籤正確', () {
      insertMemory('A', '資產A');
      insertMemory('B', '資產B');
      insertMemory('C', '資產C');
      insertLink('A', 'B'); // A → B（A 的 out）
      insertLink('C', 'A'); // C → A（A 的 in）

      final rows = query('A');
      expect(rows.length, 2);
      final byPeer = {
        for (final r in rows) r['peer_id'] as String: r['dir'] as String
      };
      expect(byPeer, {'B': 'out', 'C': 'in'});
      // 對端標籤/房間欄位就緒（UI 直接可显示）
      final b = rows.firstWhere((r) => r['peer_id'] == 'B');
      expect(b['peer_content'], '資產B');
      expect(b['peer_room'], 'garden');
    });

    test('排除自環與已封存對端', () {
      insertMemory('A', '資產A');
      insertMemory('D', '封存資產', archived: true);
      insertLink('A', 'A'); // 自環（parser 會避，SQL 端也要擋）
      insertLink('A', 'D'); // 對端已封存

      expect(query('A'), isEmpty);
    });

    test('無邊條目 → 空清單（UI 相連資產區塊整體隱藏）', () {
      insertMemory('lonely', '孤島');
      expect(query('lonely'), isEmpty);
    });

    test('limit 生效', () {
      insertMemory('hub', '中心');
      for (var i = 0; i < 15; i++) {
        insertMemory('p$i', '對端$i');
        insertLink('hub', 'p$i');
      }
      expect(query('hub', 5).length, 5);
    });
  });
}
