// wall_room_columns_test.dart
// [2026-12-08 六房欄位化·刀2-5] 選材器＋髒磚閘＋跨欄指紋去重單元測試。
// 規格案卷：作戰室/BRIDGE/此刻牆六房欄位化-v0.md
//   A. 各欄有料：classifyRoomForWall 歸房＋池序保留
//   B. 空欄 fail-open：該房 0 料→hasMaterial=false（欄端骨架磚素材）
//      池全空→六欄全 fail-open（不崩潰）
//   C. 髒磚攔除：tool_call／純日期管線／碎字不落牆
//   D. 跨欄指紋去重：同首段樣板句（檔名不同）全牆只上一次
//   E. 欄寬配比常數：六欄加總=100%（±0.5 容差）
//   F. 決定性：同池同 textCache 兩次呼叫結果一致
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/wall_room_classifier.dart';
import 'package:bridge_app/services/now/wall_room_columns.dart';

Map<String, dynamic> _f(String path,
    {int ts = 1700000000000, String? source, String kind = 'text'}) {
  return {'path': path, 'ts': ts, if (source != null) 'source': source, 'kind': kind};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A. 各欄有料（歸房＋池序）', () {
    test('池項照 classifyRoomForWall 歸欄，順序保留', () {
      final pool = [
        _f('/tmp/journal/日記.md', ts: 5),
        _f('/tmp/plans/計畫草案.md', ts: 4),
        _f('/tmp/reminders/待辦.md', ts: 3),
        _f('/tmp/backup/chat_對話.md', ts: 2),
        _f('/tmp/reflections/反思.md', ts: 1),
        _f('/tmp/docs/文書.txt', ts: 0),
      ];
      final feeds = wallRoomSelect(pool, {
        '/tmp/journal/日記.md': '今天的天氣非常好，出門走走。',
        '/tmp/plans/計畫草案.md': '竹構工坊的計畫草案內容很長。',
        '/tmp/reminders/待辦.md': '記得下午三點要開會討論。',
        '/tmp/backup/chat_對話.md': '這是一段對話的完整紀錄檔。',
        '/tmp/reflections/反思.md': '安靜時刻的反思寫了很長一段。',
        '/tmp/docs/文書.txt': '這是文書檔的內容，寫得夠長。',
      });
      expect(feeds['stream']!.bricks.map((f) => f['path']),
          contains('/tmp/journal/日記.md'));
      expect(feeds['doors']!.bricks.map((f) => f['path']),
          contains('/tmp/plans/計畫草案.md'));
      expect(feeds['pendulums']!.bricks.map((f) => f['path']),
          contains('/tmp/reminders/待辦.md'));
      expect(feeds['heartMind']!.bricks.map((f) => f['path']),
          contains('/tmp/backup/chat_對話.md'));
      expect(feeds['fraile']!.bricks.map((f) => f['path']),
          contains('/tmp/reflections/反思.md'));
      expect(feeds['bridges']!.bricks.map((f) => f['path']),
          contains('/tmp/docs/文書.txt'));
      // 六房全部 hasMaterial
      for (final r in kWallRoomColumns) {
        expect(feeds[r]!.hasMaterial, isTrue, reason: '$r 房應有料');
      }
    });

    test('池序保留（新→舊順序不重排）', () {
      final pool = [
        _f('/vault/diary/隨筆一.md', ts: 3),
        _f('/vault/diary/隨筆二.md', ts: 2),
        _f('/vault/diary/隨筆三.md', ts: 1),
      ];
      final feeds = wallRoomSelect(pool, {
        '/vault/diary/隨筆一.md': '第一篇日記的內容寫得很長。',
        '/vault/diary/隨筆二.md': '第二篇日記的內容寫得很長。',
        '/vault/diary/隨筆三.md': '第三篇日記的內容寫得很長。',
      });
      expect(feeds['stream']!.bricks.length, 3);
      expect(feeds['stream']!.bricks.first['path'], '/vault/diary/隨筆一.md');
      expect(feeds['stream']!.bricks.last['path'], '/vault/diary/隨筆三.md');
    });

    test('手機上傳圖 source=mobile → 水流（渲染期即時歸房）', () {
      final pool = [
        _f('/tmp/upload/IMG_1234.jpg', source: 'mobile', kind: 'image'),
        _f('/tmp/upload/IMG_1235.jpg', kind: 'image'),
      ];
      final feeds = wallRoomSelect(pool, const {});
      expect(feeds['stream']!.bricks.map((f) => f['path']),
          contains('/tmp/upload/IMG_1234.jpg'));
      expect(feeds['bridges']!.bricks.map((f) => f['path']),
          contains('/tmp/upload/IMG_1235.jpg'),
          reason: '無 source 的下載圖→橋');
    });
  });

  group('B. 空欄 fail-open', () {
    test('單房 0 料 → hasMaterial=false（欄端骨架磚）', () {
      final pool = [
        _f('/tmp/journal/日記.md'),
      ];
      final feeds = wallRoomSelect(pool, {
        '/tmp/journal/日記.md': '唯一一篇日記內容寫得夠長。',
      });
      expect(feeds['stream']!.hasMaterial, isTrue);
      for (final r in kWallRoomColumns.where((r) => r != 'stream')) {
        expect(feeds[r]!.hasMaterial, isFalse, reason: '$r 空欄 fail-open');
        expect(feeds[r]!.bricks, isEmpty);
      }
    });

    test('池全空 → 六欄全 fail-open（不崩潰、結構完整）', () {
      final feeds = wallRoomSelect(const [], const {});
      expect(feeds.length, 6);
      for (final r in kWallRoomColumns) {
        expect(feeds[r]!.bricks, isEmpty);
        expect(feeds[r]!.hasMaterial, isFalse);
      }
      // 骨架磚文案常數齊全（fail-open 素材就緒）
      for (final r in kWallRoomColumns) {
        expect((kWallRoomBlurbs[r] ?? '').isNotEmpty, isTrue,
            reason: '$r 骨架磚說明文案不得為空');
        expect((kWallRoomLabels[r] ?? '').isNotEmpty, isTrue,
            reason: '$r 房間顯示名不得為空');
      }
    });

    test('pool 項無 path → 忽略不崩', () {
      final feeds = wallRoomSelect([
        {'ts': 1},
        {'path': '', 'ts': 2},
      ], const {});
      expect(feeds['stream']!.bricks, isEmpty);
      for (final r in kWallRoomColumns) {
        expect(feeds[r]!.hasMaterial, isFalse);
      }
    });
  });

  group('C. 髒磚閘', () {
    test('tool_call 對話殘骸不落牆', () {
      final pool = [
        _f('/tmp/backup/tool_call_chat.md'),
        _f('/tmp/backup/正常對話.md'),
      ];
      final feeds = wallRoomSelect(pool, {
        '/tmp/backup/正常對話.md': '這是一段正常的完整對話紀錄。',
        '/tmp/backup/tool_call_chat.md':
            '使用者傳了 tool_call 參數：{"name":"terminal"}',
      });
      expect(
          feeds['heartMind']!.bricks.map((f) => f['path']),
          isNot(contains('/tmp/backup/tool_call_chat.md')));
      expect(feeds['heartMind']!.bricks.length, 1);
    });

    test('純日期管線磚（| 2026-12-08 無內容）不落牆', () {
      final dirty = wallIsDirtyBrick('/tmp/x.md', ' | 2026-12-08 | ');
      expect(dirty, isTrue, reason: '純日期管線殘骸要攔');
      expect(wallIsDirtyBrick('/tmp/x.md', ' | 2026-12-08 | 12:30 '), isTrue);
      // 有內容的日期條要過
      expect(wallIsDirtyBrick('/tmp/x.md', ' 今天天氣好 2026-12-08 '), isFalse);
    });

    test('碎字磚（<10 字）不落牆', () {
      expect(wallIsDirtyBrick('/tmp/x.md', '2 a'), isTrue);
      expect(wallIsDirtyBrick('/tmp/x.md', 'mem'), isTrue);
      // 案卷規格：長度 <10＝碎字。9 字元（「這是一條正常的標題」）＝邊界
      // 內從嚴攔；10 字元以上放行。
      expect(wallIsDirtyBrick('/tmp/x.md', '這是一條正常的標題'), isTrue,
          reason: '9 字元＝<10 邊界內（規格從嚴）');
      expect(wallIsDirtyBrick('/tmp/x.md', '這是一條很正常的標題。'), isFalse,
          reason: '10 字元＝過');
    });

    test('中文短標題＋乾淨摘錄 → 放行（短標題≠碎字磚）', () {
      final pool = [_f('/tmp/journal/日記.md')];
      final feeds = wallRoomSelect(pool, {
        '/tmp/journal/日記.md': '今天的天氣非常好，出門走走。',
      });
      expect(feeds['stream']!.bricks.length, 1,
          reason: '標題「日記」2 字但摘錄乾淨＝正常磚（真實池常態）');
    });

    test('正文＝純表格管線殘骸 → 攔（摘錄雙判）', () {
      final pool = [
        _f('/tmp/notes/殘骸.md'),
      ];
      final feeds = wallRoomSelect(pool, {
        '/tmp/notes/殘骸.md': '---\ntitle: 表格殘骸\n---\n| 2026-12-08 | |\n| | |',
      });
      expect(feeds['bridges']!.bricks, isEmpty,
          reason: '正文=純日期管線殘骸的磚不落牆');
    });
  });

  group('D. 跨欄內容指紋去重', () {
    test('同首段樣板句（檔名不同）跨欄只上一次', () {
      final template = '---\ntitle: 每日條目\n---\n1.\$1:無變化——發想期持續，不另行調整。';
      final pool = [
        _f('/tmp/now/每日條目_0801.md', ts: 30),
        _f('/tmp/journal/每日條目_0802.md', ts: 20),
        _f('/tmp/notes/每日條目_0803.md', ts: 10),
      ];
      final feeds = wallRoomSelect(pool, {
        '/tmp/now/每日條目_0801.md': template,
        '/tmp/journal/每日條目_0802.md': template,
        '/tmp/notes/每日條目_0803.md': template,
      });
      var total = 0;
      for (final r in kWallRoomColumns) {
        total += feeds[r]!.bricks.length;
      }
      expect(total, 1, reason: '同指紋全牆只上一次（樣板句洗版病根）');
    });

    test('指紋＝前 200 字（同前綴長文＝同指紋；前 200 字後分歧＝不同）', () {
      final a = 'A' * 300 + 'X';
      final b = 'A' * 300 + 'Y';
      final c = 'A' * 199 + 'B' + 'C' * 50;
      expect(wallContentFingerprint(a), equals(wallContentFingerprint(b)),
          reason: '前 200 字相同＝同指紋');
      expect(wallContentFingerprint(a), isNot(equals(wallContentFingerprint(c))),
          reason: '前 200 字內分歧＝不同指紋');
    });

    test('空白/數字不計入指紋（樣板句只有日期差→同指紋）', () {
      final a = '每日條目 2026-12-07 無變化';
      final b = '每日條目 2026-12-08 無變化';
      expect(wallContentFingerprint(a), equals(wallContentFingerprint(b)),
          reason: '只差日期的樣板句＝同指紋（去數字設計）');
    });

    test('同欄同群限額沿用（同群鑰第 3 筆起攔）', () {
      // 內文各含實質差異字（非僅數字差）→ 指紋各異；檔名日期後綴剝除後＝
      // 同群鑰 diary/隨筆 → 限額 2 生效（wallDedupGroupKey 制沿用）。
      final pool = [
        _f('/vault/diary/隨筆_2026-12-01.md', ts: 100),
        _f('/vault/diary/隨筆_2026-12-02.md', ts: 99),
        _f('/vault/diary/隨筆_2026-12-03.md', ts: 98),
        _f('/vault/diary/隨筆_2026-12-04.md', ts: 97),
        _f('/vault/diary/隨筆_2026-12-05.md', ts: 96),
      ];
      final feeds = wallRoomSelect(pool, {
        '/vault/diary/隨筆_2026-12-01.md': '這天去了海邊走走，浪很大，心情很放鬆。',
        '/vault/diary/隨筆_2026-12-02.md': '今天在竹構工坊調整了接點，桿件很穩。',
        '/vault/diary/隨筆_2026-12-03.md': '下午開了長會，討論出三個新的方向。',
        '/vault/diary/隨筆_2026-12-04.md': '晚上讀了一本關於設計的書，很有啟發。',
        '/vault/diary/隨筆_2026-12-05.md': '早上澆花除草，番茄又長高了幾公分。',
      });
      expect(feeds['stream']!.bricks.length, 2,
          reason: '同群（同父目錄＋主幹）限額 2 沿用');
    });
  });

  group('E. 欄寬配比常數', () {
    test('kWallRoomWidths 六欄加總＝100%（±0.5）', () {
      var sum = 0.0;
      for (final r in kWallRoomColumns) {
        expect(kWallRoomWidths[r], isNotNull, reason: '$r 欄配比常數存在');
        sum += kWallRoomWidths[r]!;
      }
      expect((sum - 1.0).abs(), lessThan(0.005));
    });
  });

  group('F. 決定性', () {
    test('同池同 textCache 兩次呼叫＝同結果', () {
      final pool = [
        _f('/tmp/journal/日記A.md', ts: 3),
        _f('/tmp/plans/計畫B.md', ts: 2),
        _f('/tmp/reflections/反思C.md', ts: 1),
      ];
      final tc = {
        '/tmp/journal/日記A.md': '第一篇日記內容寫得很長。',
        '/tmp/plans/計畫B.md': '計畫草案的內容寫得也很長。',
        '/tmp/reflections/反思C.md': '反思的內容也寫得夠長。',
      };
      final r1 = wallRoomSelect(pool, tc);
      final r2 = wallRoomSelect(pool, tc);
      for (final r in kWallRoomColumns) {
        expect(r2[r]!.bricks.map((f) => f['path']).toList(),
            equals(r1[r]!.bricks.map((f) => f['path']).toList()),
            reason: '$r 欄兩次選材一致');
      }
    });
  });

  group('wallItemExt', () {
    test('path 後綴直取（大小寫／多段路徑／無點）', () {
      expect(wallItemExt({'path': '/tmp/a/b/photo.JPG'}), 'jpg');
      expect(wallItemExt({'path': '/tmp/notes.md'}), 'md');
      expect(wallItemExt({'path': '/tmp/noext'}), '');
      // .hidden＝dotfile（lastIndexOf('.')==0 → 無後綴）
      expect(wallItemExt({'path': '/tmp/.hidden'}), '');
    });
  });
}
