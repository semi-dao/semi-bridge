// html_text_extractor.dart
// [2026-12-28 tavily-browse] 共用「去標籤取主文」工具——TavilyBrowseAdapter
// 與 web_search 證據鏈（以及後續 local browser adapter）回抓原頁後共用。
//
// 設計：純函式、零依賴（只吃 String 吐 String），可單元測試、可被任何
// adapter 複用。不解析 DOM（不引入 html 套件）——正則剝標籤對「取前 N 字
// 當證據摘錄」已足夠；目標是誠實呈現原頁有沒有可讀文字，不是渲染。
//
// 步驟：
//   1. 剝 <script>/<style>/<noscript>/<svg>/<template> 整塊（內容不屬於主文）
//   2. 剝 <nav>/<header>/<footer>/<aside>/<form> 整塊（導覽/版位，非主文）
//   3. 剝 <head>（若還在）與所有 HTML 註解
//   4. 剝剩餘標籤；區塊標籤轉換行、<br> 轉換行
//   5. 解 HTML entity（常用具名＋數值 &#NN; / &#xHH;）
//   6. 壓空白（連續空白壓一、超過一個空行壓一）→ 截 maxChars

/// 從 HTML 取主文純文字。
///
/// [html]：原頁 HTML（或片段）。[maxChars]：回傳上限（預設 600），
/// 0 或負數＝不截。
/// 回傳：已去標籤、已解 entity、已壓空白的純文字；無可讀文字回 ''。
String extractMainText(String html, {int maxChars = 600}) {
  if (html.isEmpty) return '';
  var s = html;

  // 1. 非主文區塊整塊剝除（內容一併丟掉——script 內的 JS 不是主文）
  s = s.replaceAll(
    RegExp(
      r'<(script|style|noscript|svg|template)\b[^>]*>.*?</\1\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    ' ',
  );
  // 未閉合的 script（截斷的 HTML）——剝到結尾，避免 JS 洩入主文
  s = s.replaceAll(
    RegExp(r'<script\b[^>]*>.*$', caseSensitive: false, dotAll: true),
    ' ',
  );
  // 2. 版位區塊整塊剝除（nav/header/footer/aside/form）
  s = s.replaceAll(
    RegExp(
      r'<(nav|header|footer|aside|form)\b[^>]*>.*?</\1\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    ' ',
  );
  // 3. head（若尚在）與註解、CDATA
  s = s.replaceAll(
    RegExp(r'<head\b[^>]*>.*?</head\s*>', caseSensitive: false, dotAll: true),
    ' ',
  );
  s = s.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ' ');
  s = s.replaceAll(RegExp(r'<!\[CDATA\[.*?\]\]>', dotAll: true), ' ');
  // 4a. 區塊級標籤 → 換行（保留段落邊界，避免句子黏成一團）
  s = s.replaceAll(
    RegExp(
      r'</?(?:p|div|section|article|main|li|ul|ol|h[1-6]|tr|td|th|table|'
      r'blockquote|pre|figure|figcaption|dd|dt|dl|address|details|summary|'
      r'hr)\b[^>]*>',
      caseSensitive: false,
    ),
    '\n',
  );
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  // 4b. 其餘標籤全剝
  s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');

  // 5. 解 HTML entity
  s = decodeHtmlEntities(s);

  // 6. 壓空白
  s = s
      .replaceAll('\u00a0', ' ') // nbsp
      .replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ')
      .replaceAll(RegExp(r' *\n *'), '\n')
      .replaceAll(RegExp(r'\n{2,}'), '\n')
      .trim();

  if (maxChars > 0 && s.length > maxChars) {
    s = s.substring(0, maxChars);
  }
  return s;
}

/// 解 HTML entity——常用具名＋十進位/十六進位數值。未知的 entity 原樣保留。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  var s = input;
  s = s.replaceAllMapped(
    RegExp(r'&#x([0-9a-fA-F]+);'),
    (m) => _codePointToString(int.tryParse(m.group(1)!, radix: 16)),
  );
  s = s.replaceAllMapped(
    RegExp(r'&#(\d+);'),
    (m) => _codePointToString(int.tryParse(m.group(1)!)),
  );
  for (final entry in _namedEntities.entries) {
    s = s.replaceAll(entry.key, entry.value);
  }
  return s;
}

/// 數值 entity → 字元。非數值／超出 Unicode 範圍（>0x10FFFF）／代理區
/// (0xD800–0xDFFF) → U+FFFD（replacement char），絕不丟例外——
/// 回抓的是外部任意網頁，髒輸入不得炸 adapter。
String _codePointToString(int? cp) {
  if (cp == null) return '\uFFFD';
  if (cp < 0 || cp > 0x10FFFF) return '\uFFFD';
  if (cp >= 0xD800 && cp <= 0xDFFF) return '\uFFFD';
  return String.fromCharCode(cp);
}

/// 常用具名 entity（表夠用就好——目標是可讀摘錄，不是完整 HTML 規範實作）
const Map<String, String> _namedEntities = {
  '&amp;': '&',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&apos;': "'",
  '&nbsp;': ' ',
  '&#39;': "'",
  '&copy;': '©',
  '&reg;': '®',
  '&trade;': '™',
  '&mdash;': '—',
  '&ndash;': '–',
  '&hellip;': '…',
  '&laquo;': '«',
  '&raquo;': '»',
  '&ldquo;': '“',
  '&rdquo;': '”',
  '&lsquo;': '‘',
  '&rsquo;': '’',
  '&middot;': '·',
  '&bull;': '•',
  '&deg;': '°',
  '&euro;': '€',
  '&pound;': '£',
  '&yen;': '¥',
  '&times;': '×',
  '&divide;': '÷',
  '&para;': '§',
  '&larr;': '←',
  '&rarr;': '→',
  '&uarr;': '↑',
  '&darr;': '↓',
  '&alpha;': 'α',
  '&beta;': 'β',
  '&gamma;': 'γ',
  '&delta;': 'δ',
  '&lambda;': 'λ',
  '&mu;': 'μ',
  '&pi;': 'π',
  '&sigma;': 'σ',
  '&omega;': 'ω',
  '&hearts;': '♥',
  '&iexcl;': '¡',
  '&cent;': '¢',
  '&sect;': '§',
  '&permil;': '‰',
  '&prime;': '′',
  '&Prime;': '″',
  '&frac12;': '½',
  '&frac14;': '¼',
  '&frac34;': '¾',
  '&sup2;': '²',
  '&sup3;': '³',
  '&micro;': 'µ',
  '&dagger;': '†',
  '&Dagger;': '‡',
  '&oline;': '‾',
  '&frasl;': '⁄',
  '&infin;': '∞',
  '&ne;': '≠',
  '&le;': '≤',
  '&ge;': '≥',
};
