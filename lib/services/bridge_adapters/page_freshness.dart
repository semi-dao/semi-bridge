// page_freshness.dart
// [2026-12-28 page-freshness] 網頁「新舊」偵測——從 HTML 抽發布日期，判 stale（>7 天）。
//
// 病例（活體考卷 E3 2026-12-28）：問「今天宜蘭天氣」，搜尋回了 PChome 轉載氣象署
// **07/01** 的舊聞；回抓原頁 verified:true 但**沒抽日期**，模型分不出新舊照抄
// 「高溫 34℃」（12 月不可能）。這刀讓證據鏈每筆結果多帶 publishedAt/stale，
// 模型看得到「這篇是半年前的」。
//
// 設計：純函數、零依賴（只吃 String 吐 PageFreshness），可單元測試、可被任何
// adapter 複用。不解析 DOM／不 json 解整塊（頁面常有多段壞 JSON）——regex 直抽。
//
// 抽取順序（拿到就停）：
//   a. JSON-LD `"datePublished"`（優先 datePublished；只拿得到 dateModified 才用它）
//   b. `<time datetime="...">` 或 `<time>` 內文
//   c. meta：article:published_time > og:updated_time > pubdate/publishdate
//   d. 中文／相對日期字串：今天|昨日|昨天|N小時前|N分鐘前|YYYY年M月D日|民國N年M月D日
//      |YYYY-MM-DD|YYYY/MM/DD。「今天／N前」需 [now] 才能定；純 M/D 沒年→不收（歧義太大）。
//
// 解析：DateTime.tryParse（ISO 8601 含 Z / +08:00）→ 失敗再試 yyyy年MM月dd日 族。
// 任何輸入都不丟例外——回抓的是外部任意網頁，髒輸入只准回 source:'none'。

/// 頁面新舊判定結果。
class PageFreshness {
  const PageFreshness({
    this.publishedAt,
    this.rawDate,
    required this.source,
    this.now,
  });

  /// 發布時刻；抽不到＝null。
  final DateTime? publishedAt;

  /// 原字串（除錯／證據卡顯示用）；抽不到＝null。
  final String? rawDate;

  /// 來源層：jsonld | time | meta | text | none。
  final String source;

  /// 判定用的「現在」（stale 計算基準）。null＝getter 現算 DateTime.now()。
  final DateTime? now;

  /// 是否過期：距今 **超過 7 天**（>7，第 7 天整不算）。沒日期＝false（不亂標）。
  /// 未來日期（時鐘歪）→ difference 負數 → false，不丟例外、不取絕對值。
  bool get stale {
    final p = publishedAt;
    if (p == null) return false;
    final n = now ?? DateTime.now();
    return n.difference(p).inDays > 7;
  }
}

/// 從 [html] 抽發布日期。
///
/// [now]：「今天／N 前／stale」的基準；省略＝DateTime.now()（測試一律注入）。
PageFreshness detectFreshness(String html, {DateTime? now}) {
  if (html.isEmpty) return const PageFreshness(source: 'none');
  final n = now ?? DateTime.now();

  // ── a. JSON-LD datePublished ──
  // 只认 key 後緊接冒號＋雙引號值；不禁整塊 json 解（壞 JSON 常見）。
  final ld = _firstDateIn(html, RegExp(r'"datePublished"\s*:\s*"([^"]+)"'), n);
  if (ld != null) {
    return PageFreshness(
      publishedAt: ld.$1,
      rawDate: ld.$2,
      source: 'jsonld',
      now: n,
    );
  }
  // 只拿得到 dateModified 才用它（舊文新改仍是舊文——datePublished 永遠優先）
  final ldm = _firstDateIn(html, RegExp(r'"dateModified"\s*:\s*"([^"]+)"'), n);
  if (ldm != null) {
    return PageFreshness(
      publishedAt: ldm.$1,
      rawDate: ldm.$2,
      source: 'jsonld',
      now: n,
    );
  }

  // ── b. <time datetime="..."> 或 <time> 內文 ──
  final timeTags = RegExp(
    r'<time\b([^>]*)>(.*?)</time\s*>',
    dotAll: true,
    caseSensitive: false,
  );
  for (final m in timeTags.allMatches(html)) {
    final attrs = m.group(1) ?? '';
    final dt = _datetimeAttr.firstMatch(attrs)?.group(1);
    if (dt != null && dt.trim().isNotEmpty) {
      final parsed = _parseDate(dt.trim(), n);
      if (parsed != null) {
        return PageFreshness(
          publishedAt: parsed.$1,
          rawDate: parsed.$2,
          source: 'time',
          now: n,
        );
      }
    }
    final inner = (m.group(2) ?? '').replaceAll(RegExp(r'<[^>]+>'), ' ').trim();
    if (inner.isNotEmpty) {
      final parsed = _parseDate(inner, n);
      if (parsed != null) {
        return PageFreshness(
          publishedAt: parsed.$1,
          rawDate: parsed.$2,
          source: 'time',
          now: n,
        );
      }
    }
  }

  // ── c. meta 標籤（優先序固定，先中先贏） ──
  const metaKeys = [
    'article:published_time',
    'og:updated_time',
    'pubdate',
    'publishdate',
  ];
  for (final key in metaKeys) {
    for (final re in _metaRegexes(key)) {
      final content = re.firstMatch(html)?.group(1)?.trim();
      if (content == null || content.isEmpty) continue;
      final parsed = _parseDate(content, n);
      if (parsed != null) {
        return PageFreshness(
          publishedAt: parsed.$1,
          rawDate: parsed.$2,
          source: 'meta',
          now: n,
        );
      }
    }
  }

  // ── d. 中文／相對日期字串 ──
  // 先剝標籤（避免屬性值誤中）；只在前 20000 字找（日期通常在頂部；防超大頁）。
  final text = html.length > 20000 ? html.substring(0, 20000) : html;
  final plain = _stripTags(text);
  final hit = _firstTextDate(plain, n);
  if (hit != null) {
    return PageFreshness(
      publishedAt: hit.$1,
      rawDate: hit.$2,
      source: 'text',
      now: n,
    );
  }

  return PageFreshness(source: 'none', now: n);
}

// ─────────────────────────────────────────────────────────
// 內部工具
// ─────────────────────────────────────────────────────────

/// `<time datetime="...">` 屬性抽取。獨立成 top-level：Dart 單引號字串內 `["\']`
/// 的跳脫易錯，集中一處。
final RegExp _datetimeAttr = RegExp(
  'datetime\\s*=\\s*["\']([^"\']+)["\']',
  caseSensitive: false,
);

/// meta 標籤 regex 工廠——同一 key 兩種屬性順序（content 在前／在後）各一條。
List<RegExp> _metaRegexes(String key) {
  final k = RegExp.escape(key);
  return [
    RegExp(
      '<meta\\b[^>]*\\b(?:property|name)\\s*=\\s*["\']$k["\']'
      '[^>]*\\bcontent\\s*=\\s*["\']([^"\']+)["\']',
      caseSensitive: false,
      dotAll: true,
    ),
    RegExp(
      '<meta\\b[^>]*\\bcontent\\s*=\\s*["\']([^"\']+)["\']'
      '[^>]*\\b(?:property|name)\\s*=\\s*["\']$k["\']',
      caseSensitive: false,
      dotAll: true,
    ),
  ];
}

/// 用 [re] 掃整段 html，第一個「能解析成日期」的 group(1) 回 (DateTime, raw)。
/// 第一個值是垃圾（"${publishedAt}" 之類）就繼續找下一個——不讓壞值擋住後面的好值。
(DateTime, String)? _firstDateIn(String html, RegExp re, DateTime now) {
  for (final m in re.allMatches(html)) {
    final raw = m.group(1)?.trim();
    if (raw == null || raw.isEmpty) continue;
    final parsed = _parseDate(raw, now);
    if (parsed != null) return parsed;
  }
  return null;
}

/// 把候選字串解析成日期。ISO 先走 DateTime.tryParse（含 Z/+08:00），失敗再試中文族。
(DateTime, String)? _parseDate(String s, DateTime now) {
  final v = s.trim();
  if (v.isEmpty) return null;

  // ISO 8601 / yyyy-MM-dd / yyyy/MM/dd（tryParse 吃 2026-07-01、2026-07-01 08:30 不吃）
  final iso = DateTime.tryParse(v);
  if (iso != null) return (iso, v);

  // 帶時間的「YYYY-MM-DD HH:mm(:ss)」——tryParse 吃 T 不吃空格，補一刀
  final sp = RegExp(
    r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
  );
  final m = sp.firstMatch(v);
  if (m != null) {
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final h = int.tryParse(m.group(4) ?? '') ?? 0;
    final mi = int.tryParse(m.group(5) ?? '') ?? 0;
    final sec = int.tryParse(m.group(6) ?? '') ?? 0;
    final dt = _safeLocal(y, mo, d, h, mi, sec);
    if (dt != null) return (dt, v);
  }

  // 中文年月日：2026年7月1日 / 民國115年12月20日 / 115年12月20日（民國=西元-1911）
  final zh = RegExp(r'(民國)?(\d{2,4})年(\d{1,2})月(\d{1,2})日');
  final zm = zh.firstMatch(v);
  if (zm != null) {
    var y = int.parse(zm.group(2)!);
    if (zm.group(1) != null || y < 1000) y += 1911;
    final dt = _safeLocal(y, int.parse(zm.group(3)!), int.parse(zm.group(4)!));
    if (dt != null) return (dt, zm.group(0)!);
  }

  // 相對：N小時前 / N分鐘前 / N 天前 / N日前
  final rel = RegExp(r'(\d{1,3})\s*(小時|分鐘|分|天|日)\s*前');
  final rm = rel.firstMatch(v);
  if (rm != null) {
    final n = int.parse(rm.group(1)!);
    final unit = rm.group(2)!;
    final dur = switch (unit) {
      '小時' => Duration(hours: n),
      '分鐘' || '分' => Duration(minutes: n),
      _ => Duration(days: n),
    };
    return (now.subtract(dur), rm.group(0)!);
  }

  // 今天 / 昨日 / 昨天（對 now 的「本地日曆天」算）
  final today = DateTime(now.year, now.month, now.day);
  if (v.contains('今天')) return (today, '今天');
  if (v.contains('昨日') || v.contains('昨天')) {
    return (
      today.subtract(const Duration(days: 1)),
      v.contains('昨日') ? '昨日' : '昨天',
    );
  }

  // 純 M/D 沒年 → 刻意不收（歧義太大，算沒日期）
  return null;
}

/// 純文字層：在去標籤後的 [plain] 找第一個中文／相對日期。
(DateTime, String)? _firstTextDate(String plain, DateTime now) {
  // 年月日優先（比相對日期明確）
  final zh = RegExp(r'(民國)?(\d{2,4})年(\d{1,2})月(\d{1,2})日');
  for (final m in zh.allMatches(plain)) {
    var y = int.parse(m.group(2)!);
    if (m.group(1) != null || y < 1000) y += 1911;
    final dt = _safeLocal(y, int.parse(m.group(3)!), int.parse(m.group(4)!));
    if (dt != null) return (dt, m.group(0)!);
  }
  final ymd = RegExp(r'(?<!\d)(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?!\d)');
  for (final m in ymd.allMatches(plain)) {
    final dt = _safeLocal(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
    if (dt != null) return (dt, m.group(0)!);
  }
  final rel = RegExp(r'(\d{1,3})\s*(小時|分鐘|分|天|日)\s*前');
  final rm = rel.firstMatch(plain);
  if (rm != null) {
    final n = int.parse(rm.group(1)!);
    final unit = rm.group(2)!;
    final dur = switch (unit) {
      '小時' => Duration(hours: n),
      '分鐘' || '分' => Duration(minutes: n),
      _ => Duration(days: n),
    };
    return (now.subtract(dur), rm.group(0)!);
  }
  final today = DateTime(now.year, now.month, now.day);
  // 「今天／昨天」在正文裡到處都是（「宜蘭今天多雲」）——只收有日期語境的：
  // 前面緊鄰 發布/出版/更新/刊/日期/於/: 等詞，或前面是行首/標點（獨立時間戳）。
  final tm = RegExp(
    r'(?:發布|出版|更新|刊登|刊出|日期|於|時間|:|：|\n|^[^一-鿿]{0,6})\s*(今天|昨日|昨天)',
  ).firstMatch(plain);
  if (tm != null) {
    final w = tm.group(1)!;
    return (w == '今天' ? today : today.subtract(const Duration(days: 1)), w);
  }
  return null;
}

/// 建 DateTime 並擋掉 2 月 30 日之類的溢位（DateTime 建構子會默默進位）。
DateTime? _safeLocal(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) {
  if (y < 1900 || y > 2200) return null;
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  final dt = DateTime(y, mo, d, h, mi, s);
  if (dt.year != y || dt.month != mo || dt.day != d) return null;
  return dt;
}

String _stripTags(String s) {
  var out = s.replaceAll(
    RegExp(
      r'<(script|style)\b[^>]*>.*?</\1\s*>',
      dotAll: true,
      caseSensitive: false,
    ),
    ' ',
  );
  out = out.replaceAll(RegExp(r'<[^>]+>'), ' ');
  out = out.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ' ');
  return out;
}
