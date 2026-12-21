// [2026-12-09 md5 鏡像池層去重·根治刀] wallHashDedup 回歸鎖（四條）：
//   (a) 同 hash 鏡像留一——同內容不同路徑（備份目錄/工作區 sync 副本）
//       只留池序第一筆（池序新→舊＝留最新），其餘剔除
//   (b) fail-open——無 hash/null/空字串的項一律保留（hash 覆蓋率未滿，
//       缺指紋≠重複，不能吞素材）
//   (c) 欄位缺失不炸——池項完全沒有 'hash' 鍵＝全保留零丟失
//   (d) 混合確定性——有 hash 無 hash 交錯輸入兩次恆同輸出（零隨機源）
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/now_wall_panel.dart';

void main() {
  Map<String, dynamic> item(
    String path, {
    String? hash,
    int ts = 0,
    String kind = 'text',
  }) {
    final m = <String, dynamic>{'path': path, 'ts': ts, 'kind': kind};
    if (hash != null) m['hash'] = hash;
    return m;
  }

  group('[md5 鏡像池層去重] wallHashDedup', () {
    test('(a) 同 hash 鏡像留一：留池序第一筆（最新），舊鏡像剔除', () {
      final pool = [
        // 池序＝新→舊：工作區正本（ts 最新）在前，備份目錄鏡像在後
        item('/vault/work/隨筆.md', hash: 'abc123', ts: 3000),
        item('/vault/backup/隨筆.md', hash: 'abc123', ts: 1000),
        item('/vault/other/無關.md', hash: 'def456', ts: 2000),
      ];
      final out = wallHashDedup(pool);
      expect(out.length, 2, reason: '同 hash 只留一筆，無關檔不受影響');
      expect(out.first['path'], '/vault/work/隨筆.md',
          reason: '留池序第一筆＝最新的正本上牆');
      expect(out[1]['path'], '/vault/other/無關.md');
    });

    test('(a2) 同 hash 多鏡像群＋不同 hash 群互不干擾；保序（子序列）', () {
      final pool = [
        item('/w/a1.jpg', hash: 'h1', ts: 90),
        item('/b/b1.jpg', hash: 'h1', ts: 50),
        item('/w/c1.jpg', hash: 'h2', ts: 80),
        item('/b/d1.jpg', hash: 'h1', ts: 40),
        item('/w/e1.jpg', hash: 'h2', ts: 70),
        item('/w/f1.jpg', hash: 'h3', ts: 60),
      ];
      final out = wallHashDedup(pool);
      expect(out.map((f) => f['path']).toList(),
          ['/w/a1.jpg', '/w/c1.jpg', '/w/f1.jpg'],
          reason: 'h1 留第一筆、h2 留第一筆、h3 唯一；順序＝輸入子序列');
    });

    test('(b) fail-open：hash null 值／空字串一律保留', () {
      final pool = [
        item('/w/x.md', ts: 100), // 'hash' 鍵完全不存在
        <String, dynamic>{'path': '/w/xn.md', 'hash': null, 'ts': 100}, // 明確 null 值
        item('/w/y.md', hash: '', ts: 99),
        item('/w/z.md', hash: '   ', ts: 98), // 純空白 trim 後＝空
        item('/w/real.md', hash: 'hh', ts: 97),
        item('/w/real2.md', hash: 'hh', ts: 96),
      ];
      final out = wallHashDedup(pool);
      expect(out.length, 5, reason: '缺欄/null/空/空白＝無指紋全保留；同 hh 只留一');
      expect(out.map((f) => f['path']).toList(),
          ['/w/x.md', '/w/xn.md', '/w/y.md', '/w/z.md', '/w/real.md']);
    });

    test('(c) hash 欄完全缺失不炸：全保留（含圖磚項）', () {
      final pool = [
        item('/w/a.md', ts: 100),
        item('/w/b.md', ts: 99),
        item('/w/c.jpg', ts: 98, kind: 'image'),
      ];
      final out = wallHashDedup(pool);
      expect(out.length, 3, reason: '沒有 hash 欄的池（舊呼叫端/未 join）零丟失');
      expect(out.map((f) => f['path']).toList(),
          ['/w/a.md', '/w/b.md', '/w/c.jpg']);
    });

    test('(c2) hash 欄型別髒值（非 String）不炸：fail-open 保留', () {
      final pool = [
        <String, dynamic>{'path': '/w/a.md', 'hash': 123, 'ts': 1},
        <String, dynamic>{'path': '/w/b.md', 'hash': true, 'ts': 2},
        <String, dynamic>{'path': '/w/c.md', 'hash': 0.5, 'ts': 3},
      ];
      final out = wallHashDedup(pool);
      expect(out.length, 3, reason: '髒型別視為無指紋，絕不 throw 炸牆');
    });

    test('(d) 混合交錯確定性：兩次呼叫恆同輸出', () {
      final pool = [
        item('/w/1.md', hash: 'aa', ts: 100),
        item('/w/2.md', ts: 99), // 無 hash
        item('/w/3.md', hash: 'aa', ts: 98),
        item('/w/4.md', hash: null, ts: 97),
        item('/w/5.md', hash: 'bb', ts: 96),
        item('/w/6.md', hash: 'bb', ts: 95),
        item('/w/7.jpg', hash: 'aa', ts: 94, kind: 'image'),
        item('/w/8.md', ts: 93), // 無 hash
      ];
      final out1 = wallHashDedup(pool);
      final out2 = wallHashDedup(pool);
      expect(out1, equals(out2), reason: '零隨機源：同輸入恆同輸出');
      // 期望：1(aa首留)/2(無hash留)/4(null留)/5(bb首留)/8(無hash留)＝5 筆
      expect(out1.map((f) => f['path']).toList(),
          ['/w/1.md', '/w/2.md', '/w/4.md', '/w/5.md', '/w/8.md']);
    });

    test('(d2) 圖片鏡像同樣吃刀（hash 去重不看 kind）', () {
      final pool = [
        item('/w/photo.jpg', hash: 'img1', ts: 100, kind: 'image'),
        item('/backup/photo.jpg', hash: 'img1', ts: 10, kind: 'image'),
      ];
      final out = wallHashDedup(pool);
      expect(out.length, 1, reason: '圖磚鏡像＝既有文字指紋去重的逃逸面，這刀補上');
      expect(out.first['path'], '/w/photo.jpg');
    });

    test('空池＝空輸出', () {
      expect(wallHashDedup(const []), isEmpty);
    });
  });
}
