// 桌面此刻牆組裝層回歸鎖（2026-12-02 Blue 版面令）
//
// 鎖 buildDominoWallContent 的核心紀律（桌面比照手機端的「比照」本身）：
// hero=最新圖、文字磚真內容、補圖輪轉同頁不重複、VAULT 縮圖不與牆面圖重複、
// 第一頁 isFirstChildPage（陀飛輪時計入）。純函數層，零 IO。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/mobile/carousel/domino_engine.dart';
import 'package:bridge_app/services/now/now_wall.dart';

Map<String, dynamic> img(String path, int modified) =>
    {'path': path, 'kind': 'image', 'modified': modified, 'folder': ''};
Map<String, dynamic> txt(String path, int modified) =>
    {'path': path, 'kind': 'text', 'modified': modified, 'folder': ''};

Uint8List fakeBytes(int seed) =>
    Uint8List.fromList(List.generate(8, (i) => (seed + i) % 256));

void main() {
  final slot = DominoEngine.currentSlot();

  group('buildDominoWallContent', () {
    test('hero＝頁內最新圖，文字磚吃頁內最新文字檔', () {
      final pool = [
        img('/a/new.png', 300000),
        txt('/a/note.md', 200000),
        img('/a/old.png', 100000),
      ];
      final cache = {
        '/a/new.png': fakeBytes(1),
        '/a/old.png': fakeBytes(2),
      };
      final c = buildDominoWallContent(
        NowWallInput(
          pool: pool,
          imageCache: cache,
          textCache: {'/a/note.md': '內容为王的第一句。'},
          dreams: const [],
        ),
        0,
        slot,
      );
      expect(c.heroImage, isNotNull);
      expect(c.heroPath, '/a/new.png'); // 最新優先（§8.8b）
      expect(c.quote, contains('內容为王'));
      expect(c.quotePath, '/a/note.md');
    });

    test('同頁圖磚不重複：hero/strip/minis 路徑互異', () {
      final pool = [
        for (var i = 0; i < 10; i++) img('/p/$i.png', 1000000 - i * 1000),
      ];
      final cache = {for (var i = 0; i < 10; i++) '/p/$i.png': fakeBytes(i)};
      final c = buildDominoWallContent(
        NowWallInput(
            pool: pool, imageCache: cache, textCache: const {}, dreams: const []),
        0,
        slot,
      );
      final paths = <String>[
        if (c.heroPath.isNotEmpty) c.heroPath,
        if (c.stripPath.isNotEmpty) c.stripPath,
        ...c.miniPaths,
        if (c.dataThumbPath.isNotEmpty) c.dataThumbPath,
      ];
      expect(paths.toSet().length, paths.length, reason: '一面牆內不得同圖兩磚');
      expect(c.miniPaths.length, lessThanOrEqualTo(2));
    });

    test('第一頁 isFirstChildPage＝true（陀飛輪semimaker時計入牆面）', () {
      final pool = [img('/x/a.png', 1)];
      final cache = {'/x/a.png': fakeBytes(9)};
      final p0 = buildDominoWallContent(
        NowWallInput(
            pool: pool, imageCache: cache, textCache: const {}, dreams: const []),
        0,
        slot,
      );
      final p1 = buildDominoWallContent(
        NowWallInput(
            pool: pool, imageCache: cache, textCache: const {}, dreams: const []),
        1,
        slot,
      );
      expect(p0.isFirstChildPage, isTrue);
      expect(p1.isFirstChildPage, isFalse);
    });

    test('空池不炸：hero null＋資料格仍報 1 頁（誠實不編內容）', () {
      final c = buildDominoWallContent(
        NowWallInput(
            pool: const [],
            imageCache: const {},
            textCache: const {},
            dreams: const []),
        0,
        slot,
      );
      expect(c.heroImage, isNull);
      expect(c.dataValue, '0');
      expect(c.dataLabel, contains('1 頁'));
    });

    test('縮圖未到的圖不佔 hero 假位（誠實：bytes 未到＝跳過）', () {
      final pool = [img('/slow/x.png', 5), img('/fast/y.png', 4)];
      // /slow 尚未落地快取
      final c = buildDominoWallContent(
        NowWallInput(
          pool: pool,
          imageCache: {'/fast/y.png': fakeBytes(7)},
          textCache: const {},
          dreams: const [],
        ),
        0,
        slot,
      );
      expect(c.heroPath, '/fast/y.png'); // 只有真 bytes 的圖才上牆
    });

    test('dreams 直傳（時刻磚夢列與 now_content 同源，組裝層不改寫）', () {
      final dreams = [
        {'conclusion': 'A', 'decision': 'maintain', 'createdAt': 'x'},
        {'conclusion': 'B', 'decision': 'propose', 'createdAt': 'y'},
      ];
      final c = buildDominoWallContent(
        NowWallInput(
            pool: const [],
            imageCache: const {},
            textCache: const {},
            dreams: dreams),
        0,
        slot,
      );
      expect(c.dreams, dreams);
    });
  });

  test('wallPageCount：空池=1頁、5筆=1頁、6筆=2頁', () {
    expect(wallPageCount(const []), 1);
    expect(wallPageCount(List.generate(5, (i) => img('/p$i.png', i))), 1);
    expect(wallPageCount(List.generate(6, (i) => img('/p$i.png', i))), 2);
  });

  test('isSensitiveAssetForWall：黑名單命中攔、一般路徑放', () {
    expect(isSensitiveAssetForWall('/x/身分證_IMG_4260.jpg'), isTrue);
    expect(isSensitiveAssetForWall('/x/passport scan.png'), isTrue);
    expect(isSensitiveAssetForWall('/vault/农场/巡查.png'), isFalse);
  });
}
