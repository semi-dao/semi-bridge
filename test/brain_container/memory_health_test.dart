// memory_health_test.dart
// [OPTIMIZE 戰線 W2+W5 合併刀 2026-11-24] 記憶層健康機制單元測試。
//
// 鎖死的行為：
// 1. until 過期語法讀時過濾——含 fail-open 案例：壞日期/±10年窗外→保持可見
// 2. 模型批次變更上限 floor(n×0.2)——n=4→0（小本不許改）、n=5→1
// 3. 同主題鍵（topic: tag）寫時合併 supersede——舊條標 superseded_by、
//    數值互斥舊條另標 integration_result='historical-value'；
//    DB 本體不動（隱藏/標記非刪除）
//
// 手法比照 contradiction_resolution_test：raw sqlite3 開臨時庫跑
// production schema DDL＋migrations＋MemoryHealthMerger 同一份正式程式碼，
// 絕不碰真實 brain_container.db。

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bridge_app/services/brain_container/brain_schema_sql.dart';
import 'package:bridge_app/services/brain_container/memory_health.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('until 過期語法（讀時過濾・fail-open）', () {
    final now = DateTime(2026, 11, 24, 12);

    test('無 until 後綴 → 永不過期（可見）', () {
      expect(MemoryHealth.isExpired('一般記憶內容', now: now), isFalse);
    });

    test('until 已過去 → 過期（隱藏）', () {
      expect(
          MemoryHealth.isExpired('明天開會討論預算 · until 2026-11-23',
              now: now),
          isTrue);
    });

    test('until 在未來 → 可見', () {
      expect(
          MemoryHealth.isExpired('這週值班 · until 2026-11-30', now: now),
          isFalse);
    });

    test('until 當天（00:00 起算）→ 過期', () {
      expect(MemoryHealth.isExpired('今日限定 · until 2026-11-24', now: now),
          isTrue);
    });

    test('★ fail-open：壞日期 → 保持可見', () {
      expect(
          MemoryHealth.isExpired('內容 · until 2026-13-45', now: now), isFalse,
          reason: '解析失敗必須可見——寧多看不可漏看');
      expect(
          MemoryHealth.isExpired('內容 · until not-a-date', now: now), isFalse);
    });

    test('★ fail-open：日期距今超過 ±10 年 → 保持可見', () {
      // 打錯成远古/遙遠未來的「永不過期條目」——不因手誤被隱藏
      expect(MemoryHealth.isExpired('內容 · until 1990-01-01', now: now),
          isFalse, reason: '遠古 typo（>10 年）→ fail-open 可見');
      expect(MemoryHealth.isExpired('內容 · until 2099-01-01', now: now),
          isFalse, reason: '遙遠未來 typo（>10 年）→ fail-open 可見');
    });

    test('±10 年窗口內仍正常判過期（邊界不誤殺）', () {
      expect(
          MemoryHealth.isExpired('內容 · until 2017-01-01', now: now), isTrue,
          reason: '9 年前的真實過期條 → 正常隱藏');
    });

    test('cleanContent 剝 until 後綴；無後綴原樣', () {
      expect(MemoryHealth.cleanContent('水溫記錄 · until 2026-12-01'),
          '水溫記錄');
      expect(MemoryHealth.cleanContent('一般記憶'), '一般記憶');
    });

    test('safeExpiresAt：有效日期→epoch；壞日期/窗外→null（不乱設到期）', () {
      expect(
          MemoryHealth.safeExpiresAt('x · until 2026-12-01', now: now),
          DateTime(2026, 12, 1).millisecondsSinceEpoch);
      expect(MemoryHealth.safeExpiresAt('x · until 壞日期', now: now), isNull);
      expect(MemoryHealth.safeExpiresAt('x · until 1900-01-01', now: now),
          isNull);
      expect(MemoryHealth.safeExpiresAt('無後綴', now: now), isNull);
    });
  });

  group('floor(n×0.2) 模型批次變更上限', () {
    test('小本邊界：n=4 → 0（小本不許模型改）', () {
      expect(MemoryHealth.batchChangeCap(4), 0);
      expect(MemoryHealth.batchChangeCap(0), 0);
    });

    test('n=5 → 1（跨過小本門檻第一格）', () {
      expect(MemoryHealth.batchChangeCap(5), 1);
    });

    test('一般邊界：n=9→1、n=10→2、n=50→10（整數 floor 無浮點誤差）', () {
      expect(MemoryHealth.batchChangeCap(9), 1);
      expect(MemoryHealth.batchChangeCap(10), 2);
      expect(MemoryHealth.batchChangeCap(50), 10);
    });
  });

  group('topic 主題鍵', () {
    test('topic:<key> tag 解析', () {
      expect(
          MemoryHealth.topicKeyFromTags(['住所', 'topic:住所', 'x']), '住所');
      expect(MemoryHealth.topicKeyFromTags(['無鍵']), isNull);
      expect(MemoryHealth.topicKeyFromTags(['topic:']), isNull,
          reason: '空鍵不算主題鍵');
    });
  });

  group('數值互斥矛盾偵測', () {
    test('數字集互斥 → 矛盾（舊條為歷史值）', () {
      expect(
          MemoryHealth.numericContradiction('水溫 22 度', '水溫 28 度'), isTrue);
    });

    test('有共同數字／任一方無數字 → 非互斥', () {
      expect(
          MemoryHealth.numericContradiction('水溫 22 度', '水溫 22 度，比昨天清'),
          isFalse); // 共同數字 22 → 補充敘述，不動舊條
      expect(MemoryHealth.numericContradiction('水溫 22 度', '今天無數字'),
          isFalse);
    });

    test('無數字條目 → 非互斥（純文字補充不動舊條）', () {
      expect(
          MemoryHealth.numericContradiction('住在台北', '搬到台中'), isFalse);
    });
  });

  // ── agent_memories 層讀取端：同主題鍵覆蓋【讀時重算】過濾 ──
  // （0a45f2ed 殘項殲滅：agent_memories 表無 superseded_by 欄，可見性
  // 在讀取瞬間按寫時合併同一規則重算——接進 workingSnapshot 注入路徑）
  group('agent_memories 讀時 topic supersede（同規則重算・隱藏非刪除）', () {
    test('splitTags：逗號分隔 TEXT → tag 清單（空白/空值容錯）', () {
      expect(MemoryHealth.splitTags('a,topic:住所,b'), ['a', 'topic:住所', 'b']);
      expect(MemoryHealth.splitTags(' a , b '), ['a', 'b']);
      expect(MemoryHealth.splitTags(null), isEmpty);
      expect(MemoryHealth.splitTags('  '), isEmpty);
    });

    test('小本（n<5）→ 零隱藏（與寫時合併 batchChangeCap 同律）', () {
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: ['topic:住所', 'topic:住所', 'topic:住所', 'topic:住所'],
        createdAt: ['2026-01-01 00:00:00', '2026-01-02 00:00:00',
            '2026-01-03 00:00:00', '2026-01-04 00:00:00'],
      );
      expect(hidden, isEmpty, reason: 'n=4 <5 → cap=0，小本不許改');
    });

    test('n=6 → 最舊 1 條被最新條蓋過 → 隱藏（cap=floor(6×0.2)=1）', () {
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: List.filled(6, 'topic:水溫'),
        createdAt: [
          '2026-01-01 00:00:00', '2026-01-02 00:00:00', '2026-01-03 00:00:00',
          '2026-01-04 00:00:00', '2026-01-05 00:00:00', '2026-01-06 00:00:00',
        ],
      );
      expect(hidden, {0}, reason: '舊→新序，最舊 cap 條被覆蓋');
    });

    test('列序 DESC 不影響判定（輸入序任意，按 created_at 排序）', () {
      // workingSnapshot 的 SELECT 是 created_at DESC——倒序輸入同結果
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: List.filled(6, 'topic:水溫'),
        createdAt: [
          '2026-01-06 00:00:00', '2026-01-05 00:00:00', '2026-01-04 00:00:00',
          '2026-01-03 00:00:00', '2026-01-02 00:00:00', '2026-01-01 00:00:00',
        ],
      );
      expect(hidden, {5}, reason: 'index 5 才是時間最舊那條');
    });

    test('無 topic: tag 的條目永不参与覆蓋；主題鍵彼此隔離', () {
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: ['無主題', 'topic:A', 'topic:A', 'topic:A', 'topic:A', 'topic:A',
            'topic:A', 'topic:B'],
        createdAt: List.generate(8, (i) => '2026-01-0${i + 1} 00:00:00'),
      );
      // topic:A n=6 → cap=1  hide 最舊 A（index 1）；topic:B n=1 不動；
      // 無主題 index 0 不動
      expect(hidden, {1});
    });

    test('tags 欄 null／亂碼 datetime 容錯（fail-quiet 不炸）', () {
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: [null, 'topic:A', 'topic:A', 'topic:A', 'topic:A', 'topic:A'],
        createdAt: ['', '2026-01-02 00:00:00', '2026-01-03 00:00:00',
            '2026-01-04 00:00:00', '2026-01-05 00:00:00', '2026-01-06 00:00:00'],
      );
      // ''（null 視同最舊）→ index 1（topic:A 最舊）被 hide
      expect(hidden, {1});
    });

    test('n=10 → cap=2（最舊兩條）', () {
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: List.filled(10, 'topic:x'),
        createdAt: List.generate(10, (i) => '2026-01-${(i + 1).toString().padLeft(2, '0')} 00:00:00'),
      );
      expect(hidden, {0, 1});
    });
  });

  // ── DB 級：寫時合併 applyTopicMerge（production 同一份碼・臨時庫）──
  group('寫時合併 applyTopicMerge（同鍵 supersede・DB 本體不動）', () {
    late Database db;

    setUp(() {
      final tmp = File(
        '${Directory.systemTemp.path}/brain_health_test_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 32)}.db',
      );
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync();
      });
      db = sqlite3.open(tmp.path);
      for (final stmt in brainCreateTableStatements) {
        db.execute(stmt);
      }
      for (final entry in brainMigrations.entries) {
        for (final stmt in entry.value) {
          try {
            db.execute(stmt);
          } catch (_) {
            // 冪等：欄位已存在則跳過（同 contradiction_resolution_test 手法）
          }
        }
      }
      for (final stmt in brainCreateIndexStatements) {
        db.execute(stmt);
      }
    });

    tearDown(() => db.dispose());

    void insertMemory(String id, String content, List<String> tags,
        {int? createdAt, String? supersededBy}) {
      db.execute(
        'INSERT INTO memories (id, content, room, sub_category, agent, '
        'companion_id, source, project, tags, importance, created_at, '
        'updated_at, access_count, archived, superseded_by) '
        "VALUES (?, ?, 'stream', 't', 'a', '', 'chat', '', ?, 3, ?, ?, 0, 0, ?)",
        [
          id,
          content,
          jsonEncode(tags),
          createdAt ?? 1000,
          createdAt ?? 1000,
          supersededBy,
        ],
      );
    }

    String? supersededOf(String id) => db.select(
            'SELECT superseded_by FROM memories WHERE id = ?', [id])
        .first['superseded_by'] as String?;

    test('同鍵覆蓋：舊條標 superseded_by=新ID，DB 行仍在（隱藏非刪除）', () {
      insertMemory('old1', '我住台北', ['topic:住所', '住所'], createdAt: 100);
      insertMemory('new1', '我搬到台中了', ['topic:住所'], createdAt: 200);
      // n=2 < 5（小本）→ 上限 0，不動（小本不許模型改）
      final marked = MemoryHealthMerger.applyTopicMerge(
        db,
        topicKey: '住所',
        newMemoryId: 'new1',
        newContent: '我搬到台中了',
        nowMs: 9999,
      );
      expect(marked, 0, reason: '活條目 n=2 <5 → cap=0');
      expect(supersededOf('old1'), isNull);
      // 資料本體必在（隱藏非刪除）
      expect(
          db.select('SELECT content FROM memories WHERE id = ?', ['old1'])
              .single['content'],
          '我住台北');
    });

    test('n≥5 才准覆蓋：6 條活條 → cap=1，最舊那條被標', () {
      for (var i = 0; i < 5; i++) {
        insertMemory('old$i', '水溫 $i 度', ['topic:水溫'], createdAt: 100 + i);
      }
      insertMemory('new1', '水溫 99 度', ['topic:水溫'], createdAt: 999);
      final marked = MemoryHealthMerger.applyTopicMerge(
        db,
        topicKey: '水溫',
        newMemoryId: 'new1',
        newContent: '水溫 99 度',
        nowMs: 9999,
      );
      expect(marked, 1, reason: 'n=6 → floor(6×0.2)=1');
      expect(supersededOf('old0'), 'new1', reason: '舊→新序，最舊先被標');
      expect(supersededOf('old1'), isNull, reason: 'cap=1，只標一條');
      // 被標條目的資料本體仍在（標記非刪除）
      expect(
          db.select('SELECT content FROM memories WHERE id = ?', ['old0'])
              .single['content'],
          '水溫 0 度');
    });

    test('數值互斥 → 舊條 integration_result=historical-value', () {
      for (var i = 0; i < 5; i++) {
        insertMemory('old$i', '水溫 ${10 + i} 度', ['topic:水溫'],
            createdAt: 100 + i);
      }
      insertMemory('new1', '水溫 88 度', ['topic:水溫'], createdAt: 999);
      MemoryHealthMerger.applyTopicMerge(
        db,
        topicKey: '水溫',
        newMemoryId: 'new1',
        newContent: '水溫 88 度',
        nowMs: 9999,
      );
      final row = db.select(
          'SELECT integration_result FROM memories WHERE id = ?',
          ['old0']).single;
      expect(row['integration_result'], 'historical-value');
    });

    test('只掃該主題鍵——別的主題條目一律不動', () {
      insertMemory('other', '別的住所主題', ['topic:别的'], createdAt: 50);
      for (var i = 0; i < 5; i++) {
        insertMemory('old$i', '舊水溫 $i', ['topic:水溫'], createdAt: 100 + i);
      }
      insertMemory('new1', '新水溫', ['topic:水溫'], createdAt: 999);
      MemoryHealthMerger.applyTopicMerge(
        db,
        topicKey: '水溫',
        newMemoryId: 'new1',
        newContent: '新水溫',
        nowMs: 9999,
      );
      expect(supersededOf('other'), isNull);
    });

    test('已被標記的舊條不二度標（冪等）＋cap 上限硬擋', () {
      for (var i = 0; i < 5; i++) {
        insertMemory('old$i', '舊 $i', ['topic:A'], createdAt: 100 + i);
      }
      insertMemory('pre', '已被別條取代', ['topic:A'],
          createdAt: 90, supersededBy: 'someone-else');
      insertMemory('new1', '新條', ['topic:A'], createdAt: 999);
      final marked = MemoryHealthMerger.applyTopicMerge(
        db,
        topicKey: 'A',
        newMemoryId: 'new1',
        newContent: '新條',
        nowMs: 9999,
      );
      // 活條目 = 5 條 old + new1 = 6 → cap=1；pre 已 superseded 不入掃
      expect(marked, 1);
      expect(supersededOf('pre'), 'someone-else', reason: '不二度標');
      expect(supersededOf('old0'), 'new1');
    });
  });
}
