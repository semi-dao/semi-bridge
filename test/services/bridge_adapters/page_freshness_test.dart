// page_freshness_test.dart
// [2026-12-28 page-freshness] detectFreshness 純函數單元測試
// ——病例：活體考卷 E3 問「今天宜蘭天氣」，Bing 回了 PChome 轉載 07/01 舊聞，
//   回抓 verified:true 卻沒抽日期，模型分不出新舊照抄「高溫 34℃」。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/bridge_adapters/page_freshness.dart';

void main() {
  // 固定「現在」：2026-12-28 20:00 台北（UTC+8）——所有相對日期/stale 判定都對這點算
  final now = DateTime.utc(2026, 12, 28, 12, 0, 0); // = 2026-12-28 20:00 +08:00

  group('detectFreshness——JSON-LD datePublished', () {
    test('ISO 8601（無時區，當本地）→ 抽到 publishedAt、source=jsonld', () {
      const html =
          '<script type="application/ld+json">{"@context":"https://schema.org",'
          '"@type":"NewsArticle","headline":"t","datePublished":"2026-07-01T08:30:00",'
          '"dateModified":"2026-07-01T09:00:00"}</script><body>x</body>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 7, 1, 8, 30));
      expect(f.rawDate, '2026-07-01T08:30:00');
      expect(f.source, 'jsonld');
      expect(f.stale, isTrue); // 07-01 → 12-28 遠超過 7 天
    });

    test('帶時區 +08:00 → 轉成正確時刻', () {
      const html =
          '<script type="application/ld+json">{"datePublished":"2026-12-27T18:00:00+08:00"}</script>';
      final f = detectFreshness(html, now: now);
      // 12-27 18:00 +08 = 12-27 10:00Z；now=12-28 12:00Z → 差 26 小時 → 1 天 → 不 stale
      expect(f.publishedAt, DateTime.utc(2026, 12, 27, 10, 0));
      expect(f.stale, isFalse);
    });

    test('帶 Z（UTC）→ 轉成正確時刻', () {
      const html = '{"datePublished":"2026-12-20T00:00:00Z"}';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 12, 20));
      expect(f.stale, isTrue); // 8 天前 > 7
    });

    test('datePublished 優先於 dateModified（舊文新改仍是舊文）', () {
      const html =
          '{"dateModified":"2026-12-28T10:00:00Z","datePublished":"2026-07-01T00:00:00Z"}';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 7, 1));
      expect(f.source, 'jsonld');
    });

    test('壞 JSON（多段、未閉合、尾逗號）不炸——regex 直抽仍拿得到', () {
      const html =
          '<script type="application/ld+json">{"@type":"NewsArticle",'
          '"datePublished":"2026-07-01T08:30:00+08:00",,}</script>'
          '<script type="application/ld+json">{"@type":"Organization",}</script>'
          '<p>{ "datePublished": "not a date" }</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNotNull);
      expect(f.source, 'jsonld');
    });

    test('datePublished 值是垃圾（非日期）→ 往下一層找，不炸', () {
      const html =
          '{"datePublished":"${"\$"}{publishedAt}"}'
          '<meta property="article:published_time" content="2026-12-27T08:00:00+08:00">';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 12, 27, 0, 0));
      expect(f.source, 'meta');
    });
  });

  group('detectFreshness——<time>', () {
    test('<time datetime="..."> → 抽到、source=time', () {
      const html =
          '<article><h1>新聞</h1><time datetime="2026-12-26T09:00:00+08:00">2026-12-26</time>'
          '<p>內文</p></article>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 12, 26, 1, 0));
      expect(f.rawDate, '2026-12-26T09:00:00+08:00');
      expect(f.source, 'time');
      expect(f.stale, isFalse); // 2 天
    });

    test('<time> 無 datetime 屬性、內文是日期 → 抽內文', () {
      const html = '<time>2026-12-25</time>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 12, 25));
      expect(f.source, 'time');
    });

    test('<time> 內文是「3 小時前」→ 相對日期也吃', () {
      const html = '<time>3小時前</time>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, now.subtract(const Duration(hours: 3)));
      expect(f.source, 'time');
      expect(f.stale, isFalse);
    });

    test('<time> 空殼 → 不收、往下一層', () {
      const html =
          '<time datetime=""></time><meta name="pubdate" content="2026-07-01">';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 7, 1));
      expect(f.source, 'meta');
    });
  });

  group('detectFreshness——meta 標籤', () {
    test('og:updated_time → source=meta', () {
      const html =
          '<meta property="og:updated_time" content="2026-12-27T12:00:00+08:00">';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 12, 27, 4, 0));
      expect(f.source, 'meta');
    });

    test('name=publishdate（大小寫不同、屬性順序不同）→ 吃', () {
      const html =
          '<meta content="2026-07-01T00:00:00+08:00" name="publishdate">';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime.utc(2026, 6, 30, 16, 0));
      expect(f.source, 'meta');
    });

    test('meta 優先序：article:published_time > og:updated_time > pubdate', () {
      const html =
          '<meta name="pubdate" content="2026-01-01">'
          '<meta property="og:updated_time" content="2026-02-02">'
          '<meta property="article:published_time" content="2026-03-03">';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 3, 3));
    });
  });

  group('detectFreshness——中文／相對日期', () {
    test('「今天」→ 當天 00:00（需 now）', () {
      const html = '<span class="date">發布於 今天</span>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNotNull);
      expect(f.source, 'text');
      expect(f.stale, isFalse);
      // 以 now 的本地日曆天計——這裡 now 是 UTC noon，本地日可能不同，只驚一天內
      expect(now.difference(f.publishedAt!).inDays, lessThanOrEqualTo(1));
    });

    test('正文裡的「今天」不是日期（「宜蘭今天多雲」）→ 不誤收', () {
      const html = '<h1>宜蘭今天天氣</h1><p>宜蘭今天多雲時晴 18°C</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNull);
      expect(f.source, 'none');
    });

    test('「3小時前」→ now-3h', () {
      const html = '<p>3小時前</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, now.subtract(const Duration(hours: 3)));
      expect(f.rawDate, '3小時前');
      expect(f.source, 'text');
      expect(f.stale, isFalse);
    });

    test('「25分鐘前」→ now-25min', () {
      const html = '<span>25分鐘前</span>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, now.subtract(const Duration(minutes: 25)));
    });

    test('「昨天」→ 前一天', () {
      const html = '<p>更新時間：昨天</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNotNull);
      expect(f.stale, isFalse);
    });

    test('「2026年7月1日」→ stale:true（相對 2026-12-28）', () {
      const html = '<p>2026年7月1日 上午9點</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 7, 1));
      expect(f.rawDate, '2026年7月1日');
      expect(f.source, 'text');
      expect(f.stale, isTrue);
    });

    test('「民國115年12月20日」→ 西元 2026-12-20', () {
      const html = '<span>民國115年12月20日</span>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 12, 20));
      expect(f.stale, isTrue); // 12-20 → 12-28 = 8 天 > 7 → stale
    });

    test('YYYY-MM-DD 純文字 → 吃', () {
      const html = '<p>發布日期：2026-12-27</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 12, 27));
      expect(f.source, 'text');
    });

    test('「M/D」純文字無年 → 不收（歧義太大）', () {
      const html = '<p>更新於 7/1</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNull);
      expect(f.source, 'none');
      expect(f.stale, isFalse);
    });

    test('「今天」但沒給 now → 用 DateTime.now() 仍能定（不炸）', () {
      const html = '<p>刊登於 今天</p>';
      final f = detectFreshness(html);
      expect(f.publishedAt, isNotNull);
      expect(f.stale, isFalse);
    });
  });

  group('detectFreshness——抽取順序（拿到就停）', () {
    test('JSON-LD 優先於 <time> 優先於 meta 優先於文字', () {
      const html =
          '<meta property="article:published_time" content="2026-01-01">'
          '<time datetime="2026-02-02">x</time>'
          '<script type="application/ld+json">{"datePublished":"2026-03-03"}</script>'
          '<p>2026年4月4日</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 3, 3));
      expect(f.source, 'jsonld');
    });

    test('JSON-LD 沒日期 → 退到 <time>', () {
      const html =
          '<script type="application/ld+json">{"@type":"Thing"}</script>'
          '<time datetime="2026-02-02">x</time>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 2, 2));
      expect(f.source, 'time');
    });

    test('前兩層沒日期 → 退到 meta', () {
      const html =
          '<time></time><meta property="og:updated_time" content="2026-05-05">'
          '<p>2026年4月4日</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 5, 5));
      expect(f.source, 'meta');
    });

    test('結構層全空 → 退到文字層', () {
      const html = '<p>2026年4月4日</p>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 4, 4));
      expect(f.source, 'text');
    });
  });

  group('detectFreshness——無日期／邊界', () {
    test('完全無日期 → publishedAt null、stale false、source none', () {
      const html = '<html><body><p>宜蘭今天多雲時晴 18°C</p></body></html>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, isNull);
      expect(f.rawDate, isNull);
      expect(f.source, 'none');
      expect(f.stale, isFalse);
    });

    test('空字串／純垃圾 → none', () {
      expect(detectFreshness('', now: now).source, 'none');
      expect(
        detectFreshness('<html><body></body></html>', now: now).source,
        'none',
      );
      expect(detectFreshness('^^^^<>', now: now).source, 'none');
    });

    test('stale 門檻：第 7 天不 stale、第 8 天 stale（>7）', () {
      final html7 =
          '<time datetime="${now.subtract(const Duration(days: 7)).toIso8601String()}"></time>';
      final html8 =
          '<time datetime="${now.subtract(const Duration(days: 8)).toIso8601String()}"></time>';
      expect(detectFreshness(html7, now: now).stale, isFalse);
      expect(detectFreshness(html8, now: now).stale, isTrue);
    });

    test('未來日期（時鐘歪）→ publishedAt 有值、stale false（不丟例外、不取絕對值）', () {
      const html = '<time datetime="2027-01-15"></time>';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2027, 1, 15));
      expect(f.stale, isFalse);
    });

    test('超大 HTML（30 萬字，日期在最前面）→ 不炸、拿得到', () {
      final html =
          '<script type="application/ld+json">{"datePublished":"2026-07-01"}</script>'
          '${'x' * 300000}';
      final f = detectFreshness(html, now: now);
      expect(f.publishedAt, DateTime(2026, 7, 1));
      expect(f.stale, isTrue);
    });
  });
}
