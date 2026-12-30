// html_text_extractor_test.dart
// [2026-12-28 tavily-browse] 共用去標籤工具的單元測試
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/bridge_adapters/html_text_extractor.dart';

void main() {
  const dirtyHtml = '''
<!DOCTYPE html>
<html>
<head><title>標題不該出現</title><meta charset="utf-8"></head>
<body>
  <nav><a href="/">首頁</a> <a href="/x">導覽列不該出現</a></nav>
  <header><h1>頁首橫幅不該出現</h1></header>
  <script>
    var evil = "SCRIPT_CONTENT_SHOULD_NOT_LEAK";
    document.write("<p>假標籤</p>");
  </script>
  <style>.cls { color: red; } /* CSS_CONTENT_SHOULD_NOT_LEAK */</style>
  <main>
    <h2>宜蘭 &amp; 花蓮天氣</h2>
    <p>今天&nbsp;氣溫 18&deg;C &mdash; 多雲時晴 &#21488;灣 &#x5929;氣。</p>
    <p>第二段   有   很多   空白
       和換行。</p>
    <!-- 註解不該出現 -->
    <noscript>NOSCRIPT_SHOULD_NOT_LEAK</noscript>
  </main>
  <footer>頁腳版權不該出現</footer>
</body>
</html>
''';

  group('extractMainText——去標籤', () {
    test('script/style/nav/header/footer/head/註解內容全剝除', () {
      final out = extractMainText(dirtyHtml);
      expect(out, isNot(contains('SCRIPT_CONTENT_SHOULD_NOT_LEAK')));
      expect(out, isNot(contains('CSS_CONTENT_SHOULD_NOT_LEAK')));
      expect(out, isNot(contains('導覽列不該出現')));
      expect(out, isNot(contains('頁首橫幅不該出現')));
      expect(out, isNot(contains('頁腳版權不該出現')));
      expect(out, isNot(contains('標題不該出現')));
      expect(out, isNot(contains('NOSCRIPT_SHOULD_NOT_LEAK')));
      expect(out, isNot(contains('註解不該出現')));
      expect(out, isNot(contains('document.write')));
    });

    test('輸出無任何 HTML 標籤', () {
      final out = extractMainText(dirtyHtml);
      expect(out, isNot(contains('<')));
      expect(out, isNot(contains('>')));
    });

    test('主文保留', () {
      final out = extractMainText(dirtyHtml);
      expect(out, contains('宜蘭'));
      expect(out, contains('花蓮天氣'));
      expect(out, contains('第二段'));
    });

    test('HTML entity 已解（具名/十進位/十六進位/nbsp）', () {
      final out = extractMainText(dirtyHtml);
      expect(out, contains('宜蘭 & 花蓮天氣'));
      expect(out, contains('18°C'));
      expect(out, contains('—'));
      expect(out, contains('台灣')); // &#21488;灣
      expect(out, contains('天氣')); // &#x5929;氣
      expect(out, isNot(contains('&amp;')));
      expect(out, isNot(contains('&nbsp;')));
      expect(out, isNot(contains('&#')));
    });

    test('空白壓縮：連續空白壓一、空行不疊', () {
      final out = extractMainText(dirtyHtml);
      expect(out, isNot(contains('  ')));
      expect(out, isNot(contains('\n\n')));
      expect(out, isNot(contains('\u00a0')));
    });

    test('maxChars 截斷生效，長度 ≤ maxChars', () {
      final long = '<p>${'字' * 5000}</p>';
      final out = extractMainText(long, maxChars: 600);
      expect(out.length, lessThanOrEqualTo(600));
      expect(out.length, 600);
    });

    test('maxChars=0 不截', () {
      final out = extractMainText('<p>${'a' * 1000}</p>', maxChars: 0);
      expect(out.length, 1000);
    });

    test('空字串 / 純標籤 → 空字串', () {
      expect(extractMainText(''), '');
      expect(extractMainText('<div><br></div>'), '');
      expect(extractMainText('<script>only js</script>'), '');
    });

    test('區塊標籤轉換行（段落邊界保留）', () {
      final out = extractMainText('<p>甲</p><p>乙</p><div>丙</div>');
      expect(out, '甲\n乙\n丙');
    });

    test('未閉合 script（截斷 HTML）剝到結尾', () {
      final out = extractMainText('<p>主文</p><script>var x = 1; if (a<b) {');
      expect(out, '主文');
    });

    test('br 轉換行', () {
      expect(extractMainText('行一<br>行二<br/>行三'), '行一\n行二\n行三');
    });
  });

  group('decodeHtmlEntities', () {
    test('數值 entity 超範圍不炸（回 U+FFFD）', () {
      expect(decodeHtmlEntities('&#999999999;'), '\uFFFD');
      expect(decodeHtmlEntities('&#x110000;'), '\uFFFD'); // > 0x10FFFF
      expect(decodeHtmlEntities('&#xD800;'), '\uFFFD'); // 代理區
      expect(decodeHtmlEntities('&#xZZ;'), '&#xZZ;'); // 非數值原樣
    });

    test('無 & 直接回傳', () {
      expect(decodeHtmlEntities('純文字'), '純文字');
    });

    test('未知 entity 原樣保留', () {
      expect(decodeHtmlEntities('&unknown;'), '&unknown;');
    });

    test('常用具名 entity', () {
      expect(decodeHtmlEntities('&lt;p&gt;&quot;x&quot;&copy;'), '<p>"x"©');
    });
  });
}
