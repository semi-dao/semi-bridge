// [2026-12-08 圖磚三級 fallback 令] 圖磚標題解析器單元鎖：
//   ① 有 vision 判讀 → 判讀第一句截 60 字
//   ② 無判讀 → 白話日期（檔案 modified：M/D 晨／午／午後／晚；夜間只留 M/D）
//   ③ 連日期都沒有 → 空字串（標題不顯示）
// 紅線：原始檔名（如 inspection-record-1796355409250-IMG 5165）在任何分支
// 都不得出現在輸出。文字磚不在此測（已走 fullText 萃取）。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/now/now_wall.dart';

void main() {
  // 2026-12-07 15:30（在地）＝午後窗
  final dec7Afternoon = DateTime(2026, 12, 7, 15, 30);
  int ms(DateTime d) => d.millisecondsSinceEpoch;

  group('wallImageTitle 三級 fallback', () {
    test('① vision 判讀 → 第一句（句號前）', () {
      final t = wallImageTitle('inspection-record-1796355409250-IMG 5165.jpg',
          '溫室裡的竹架上攀著藤蔓，葉面有露水。第二句不該出現。', null);
      expect(t, '溫室裡的竹架上攀著藤蔓，葉面有露水');
      expect(t, isNot(contains('第二句')));
      expect(t, isNot(contains('inspection')));
      expect(t, isNot(contains('IMG')));
    });

    test('① 判讀超過 60 字 → 截 60 字加刪節號', () {
      final long = '一' * 80;
      final t = wallImageTitle('IMG_5165.jpg', long, null);
      expect(t.length, 61); // 60 字＋刪節號
      expect(t.endsWith('…'), isTrue);
    });

    test('① 判讀全標點/空白 → 落到白話日期（誠實不空轉）', () {
      final t = wallImageTitle('IMG 5165.jpg', '   ', ms(dec7Afternoon));
      expect(t, '12/7 午後');
    });

    test('② 無判讀 → 白話日期（modified）', () {
      final t = wallImageTitle(
          'inspection-record-1796355409250-IMG 5165.heic', null,
          ms(DateTime(2026, 12, 7, 6, 10)));
      expect(t, '12/7 晨');
      expect(t, isNot(contains('inspection')));
      expect(t, isNot(contains('IMG')));
      expect(t, isNot(contains('record')));
    });

    test('② 時段四窗：晨/午/午後/晚＋夜間只留日期', () {
      expect(
          wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 5, 0))),
          '12/7 晨');
      expect(
          wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 13, 59))),
          '12/7 午');
      expect(
          wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 16, 0))),
          '12/7 午後');
      expect(
          wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 20, 59))),
          '12/7 晚');
      expect(wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 21, 0))),
          '12/7');
      expect(wallImageTitle('a.jpg', null, ms(DateTime(2026, 12, 7, 2, 0))),
          '12/7');
    });

    test('③ 無判讀＋無日期（null/0/負）→ 空字串', () {
      expect(wallImageTitle('IMG 5165.jpg', null, null), '');
      expect(wallImageTitle('IMG 5165.jpg', null, 0), '');
      expect(wallImageTitle('IMG 5165.jpg', null, -5), '');
    });

    test('③ 全空輸入 → 空字串（原始檔名永不外洩）', () {
      expect(wallImageTitle('inspection-record-1796355409250-IMG 5165', null, null), '');
    });

    test('決定性：同輸入恆同輸出（純函數）', () {
      const file = 'inspection-record-1796355409250-IMG 5165.jpg';
      final a = wallImageTitle(file, null, ms(dec7Afternoon));
      final b = wallImageTitle(file, null, ms(dec7Afternoon));
      expect(a, b);
      expect(a, '12/7 午後');
    });

    test('① 優先於 ②：有判讀就不吃日期', () {
      final t = wallImageTitle(
          'a.jpg', '一隻橘貓在竹桌上打盹。', ms(dec7Afternoon));
      expect(t, '一隻橘貓在竹桌上打盹');
      expect(t, isNot(contains('12/7')));
    });

    test('wallImageModified：modified 優先、ts 後備（測試樁相容）', () {
      expect(wallImageModified({'modified': 100, 'ts': 200}), 100);
      expect(wallImageModified({'ts': 200}), 200);
      expect(wallImageModified({}), isNull);
    });

    test('12-08 metadata 刀：結構頭剝除→葉層名，方括號永不上牆', () {
      const meta = '[資料夾: 01_現況紀錄/照片紀錄/Blue陽台/象耳鹿角蕨子株] '
          '[分類: 植物品種照] [屬性: 爪哇梅奧姆先生/象耳鹿角蕨子株]';
      expect(
          wallImageTitle(
              'inspection-record-1796355409250-IMG 5165', meta, ms(dec7Afternoon)),
          '象耳鹿角蕨子株');
      final t2 = wallImageTitle('x.jpg', '[資料夾: a/b/無名蕨] 一隻橘貓在竹桌上打盹。', ms(dec7Afternoon));
      expect(t2, '一隻橘貓在竹桌上打盹');
      expect(wallImageTitle('x.jpg', meta, null), isNot(contains('[')));
      expect(wallImageTitle('x.jpg', meta, null), isNot(contains('資料夾')));
    });

    test('12-08 嵌名刀：判讀散文內嵌檔名 token 照剝（腦庫實樣）', () {
      // 真實樣本（brain asset_index.content_text 節錄）：檔名嵌在來源頭之後
      const real = '[資料夾: 03_工程施工/Bamboo U] [來源: farm] IMG_5164.JPG '
          '這幅影像展示了一個以竹子為主要材料的結構，視角從下往上拍攝。';
      final t = wallImageTitle(
          'inspection-record-1796355409250-IMG_5164.jpeg', real, null);
      expect(t, '這幅影像展示了一個以竹子為主要材料的結構，視角從下往上拍攝');
      expect(t, isNot(contains('IMG')));
      expect(t, isNot(contains('inspection')));
      expect(t, isNot(contains('.JPG')));
    });
  });
}
