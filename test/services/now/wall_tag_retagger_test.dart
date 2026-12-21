// wall_tag_retagger_test.dart
// [2026-12-18 Blue 令·標籤驅動此刻牆·刀1] 重貼引擎純邏輯回歸鎖。
// 三項鎖定（Blue 拍板規格）：
//   ① 洗舊系統詞保留自訂詞（使用者標籤永不動）
//   ② 程式碼優先於房規則（.dart 放日記路徑也貼「程式碼」）
//   ③ 灰區回 null（灰區副檔名＋規則無命中＝未歸屬）
// 另鎖：灰區清單判定 isGrayZoneItem × 牆吃標籤 wallItemRoom（刀3 咽喉點）。
// 零 DB 零 IO——純函數直測。
import 'package:bridge_app/services/now/wall_room_columns.dart';
import 'package:bridge_app/services/now/wall_tag_retagger.dart';
import 'package:bridge_app/services/now/wall_tag_vocabulary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('retagSystemWordFor 系統詞判定', () {
    test('第7類副檔名→程式碼（優先於房規則）', () {
      // .dart 落在日記路徑——程式碼規則先命中，不受路徑語意影響
      expect(
        retagSystemWordFor(
            path: '/farm/日記/2026-12-18/daily.dart',
            lowerExtWithDot: '.dart'),
        kCodeTagWord,
      );
      expect(
        retagSystemWordFor(path: '/anything/x.py', lowerExtWithDot: '.py'),
        kCodeTagWord,
      );
      expect(
        retagSystemWordFor(path: '/a/b/config.json', lowerExtWithDot: '.json'),
        kCodeTagWord,
      );
    });

    test('路徑語意房規則→六欄詞', () {
      expect(
        retagSystemWordFor(
            path: '/farm/反思/quiet-time.md', lowerExtWithDot: '.md'),
        '靈魂',
      );
      expect(
        retagSystemWordFor(
            path: '/farm/計畫/溫室提案.md', lowerExtWithDot: '.md'),
        '門',
      );
      expect(
        retagSystemWordFor(
            path: '/farm/日記/12-18.md', lowerExtWithDot: '.md'),
        '水流',
      );
    });

    test('灰區副檔名＋規則無命中→null（未歸屬）', () {
      // classifyRoomForWall 的 html 規則命中會先定房（例 bamboo→門）；
      // 這裡用「路徑完全無房語意線索」的灰區副檔名情境。
      // 註：現行 classifyRoomForWall 對 html 有 bridges 兜底——所以灰區
      // 判定實際由「已有標籤」端把關（歸屬前 tags 無系統詞＝灰區）。
      // systemTagFor 直接注入 roomOf=null 模擬「規則認不出」：
      expect(
        retagSystemWordFor(path: '/weird/data.csv', lowerExtWithDot: '.csv'),
        isNotNull, // csv 有兜底房＝有詞（現行為誠實）
      );
      // 词表層：roomOf=null 且非第7類＝null（灰區）
      expect(
        systemTagFor(lowerExt: '.html', roomOf: null),
        isNull,
      );
    });
  });

  group('retagMergeTags 洗舊貼新', () {
    test('洗舊系統詞、保留自訂詞', () {
      final out = retagMergeTags(
        existing: ['橋', '-images', '我的笔记', '程式碼'],
        systemWord: '門',
      );
      // 舊系統詞「橋」「程式碼」被洗掉；自訂詞原序保留；新詞「門」補在最後
      expect(out, ['-images', '我的笔记', '門']);
    });

    test('系統詞=null（灰區）只洗舊不貼新', () {
      final out = retagMergeTags(
        existing: ['水流', 'photo', 'bridge_media'],
        systemWord: null,
      );
      expect(out, ['photo', 'bridge_media']);
    });

    test('無變動冪等（同系統詞不重複加）', () {
      final out = retagMergeTags(existing: ['custom', '門'], systemWord: '門');
      expect(out, ['custom', '門']);
    });
  });

  group('isGrayZoneItem 灰區清單判定（刀2 UI 用）', () {
    test('灰區副檔名＋無系統詞＝灰區', () {
      expect(
        WallTagRetagger.isGrayZoneItem(
            path: '/vault/report.xlsx', tags: const ['bridge_media']),
        isTrue,
      );
    });
    test('已被歸屬（tags 含系統詞）＝不再是灰區', () {
      expect(
        WallTagRetagger.isGrayZoneItem(
            path: '/vault/report.xlsx', tags: const ['門']),
        isFalse,
      );
      expect(
        WallTagRetagger.isGrayZoneItem(
            path: '/vault/report.xlsx', tags: const ['程式碼']),
        isFalse,
      );
    });
    test('只有自訂詞≠歸屬完成（灰區身分不變，仍進清單）', () {
      expect(
        WallTagRetagger.isGrayZoneItem(
            path: '/vault/report.xlsx', tags: const ['我的筆記']),
        isTrue,
      );
    });
    test('第7類副檔名永不進灰區', () {
      expect(
        WallTagRetagger.isGrayZoneItem(
            path: '/vault/tool.html', tags: const ['程式碼']),
        isFalse,
      );
    });
  });

  group('wallItemRoom 牆吃標籤（刀3 咽喉點）', () {
    test('tags 含系統詞→直接定房（優先於路徑規則）', () {
      // 路徑會 fallback 到 bridges，但標籤「水流」優先
      expect(
        wallItemRoom({'path': '/a/b/x.md', 'tags': ['水流']}),
        'stream',
      );
      expect(
        wallItemRoom({'path': '/a/b/y.png', 'tags': ['門', 'custom']}),
        'doors',
      );
    });
    test('「程式碼」詞→不落牆（null）', () {
      expect(
        wallItemRoom({'path': '/a/b/x.dart', 'tags': ['程式碼']}),
        isNull,
      );
      // 程式碼＋自訂詞並存也永不進牆（第7類身分清單）
      expect(
        wallItemRoom({'path': '/a/b/x.dart', 'tags': ['custom', '程式碼']}),
        isNull,
      );
    });
    test('未歸屬灰區（無系統詞＋灰區副檔名）→暫不進牆', () {
      expect(wallItemRoom({'path': '/a/b/data.csv'}), isNull);
      expect(wallItemRoom({'path': '/a/b/data.csv', 'tags': []}), isNull);
    });
    test('灰區副檔名無系統詞（含只有自訂詞）→暫不進牆（灰區身分不分自訂詞）', () {
      // 與 isGrayZoneItem 同口徑：歸屬完成＝貼上系統詞（六欄詞/程式碼）；
      // 自訂詞不改變灰區身分，檔仍留在灰區清單直到貼上系統詞。
      expect(
        wallItemRoom({'path': '/farm/計畫/report.xlsx', 'tags': ['我的']}),
        isNull,
      );
      // 貼上系統詞＝歸房進牆（即離灰區清單）
      expect(
        wallItemRoom({'path': '/farm/計畫/report.xlsx', 'tags': ['門']}),
        'doors',
      );
    });
    test('tags 缺失→fallback 路徑規則（現行為不破壞）', () {
      expect(
        wallItemRoom({'path': '/farm/反思/quiet.md'}),
        'fraile',
      );
    });
    test('wallRoomSelect：程式碼詞磚跳過不落牆＋灰區未歸屬跳過', () {
      final feeds = wallRoomSelect([
        {'path': '/farm/代碼/main.dart', 'tags': ['程式碼']},
        {'path': '/farm/雜/data.glb'},
        {'path': '/farm/日記/1218.md', 'tags': ['水流']},
      ], const {});
      final total = feeds.values
          .fold<int>(0, (n, e) => n + e.bricks.length);
      expect(total, 1); // 只有標籤定房的水流磚上牆
      expect(feeds['stream']!.bricks.length, 1);
    });
    test('確定性：同池重算恆同輸出', () {
      final pool = [
        {'path': '/farm/日記/a.md', 'tags': ['水流']},
        {'path': '/farm/計畫/b.md'},
        {'path': '/farm/雜/x.csv'},
      ];
      final r1 = wallRoomSelect(pool, const {});
      final r2 = wallRoomSelect(pool, const {});
      for (final k in r1.keys) {
        expect(r1[k]!.bricks.length, r2[k]!.bricks.length);
      }
    });
  });
}
