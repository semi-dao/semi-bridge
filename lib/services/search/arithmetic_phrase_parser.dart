// arithmetic_phrase_parser.dart
// [向量庫補完計劃 §C3 2026-12-21 Blue 拍板] 人話直連算術解析——純函數。
//
// 智慧搜尋框直接打「像竹構的工法，但不要溫室，偏向建築結構」→
// 規則解析自動拆 A/B/C 三段，送 SemanticArithmeticService.arithmeticSearch。
//
// 連接詞表（Blue 定案，本檔＝真相源）：
//   減去（B 槽）：不要、去掉、除了、少了、拿掉、減去、不用、除外
//   加上（C 槽）：偏向、更接近、像是、加上、近似、類似、靠向、等同
//
// 解析規則（Blue 逐字）：先找減去詞（最長匹配優先，詞後到下一個
// 標點/連接詞的片段=B）；再找加上詞（詞後片段=C）；剩餘主句=A。
// 三段齊全才算算術式成功；缺任一段＝非算術（回 null，UI 無聲走現行搜尋）。

/// 減去詞表（B 槽）——真相源，單測與 UI 共用。
const List<String> kArithmeticMinusConnectors = [
  '不要',
  '去掉',
  '除了',
  '少了',
  '拿掉',
  '減去',
  '不用',
  '除外',
];

/// 加上詞表（C 槽）——真相源，單測與 UI 共用。
const List<String> kArithmeticPlusConnectors = [
  '偏向',
  '更接近',
  '像是',
  '加上',
  '近似',
  '類似',
  '靠向',
  '等同',
];

/// 切段標點（中英文常見者）。
const String _kDelimiters = '，。；！？、：,.;:!?「」『』()（）\n\t';

/// 連接詞前的連接字（「，但不要」的「但」之類，屬於連接詞短語的一部分）。
const String _kLinkingChars = '但並而且再則可就是不過還';

/// 一次成功的算術解析結果（A−B＋C 三段皆非空）。
class ArithmeticParse {
  final String a; // 主句（像什麼）
  final String b; // 減去段（不要什麼）
  final String c; // 加上段（偏向什麼）

  const ArithmeticParse({required this.a, required this.b, required this.c});

  @override
  String toString() => 'ArithmeticParse(a: $a, b: $b, c: $c)';
}

/// 人話算術句解析：成功回 [ArithmeticParse]，非算術回 null。
///
/// 演算：
///   1. 找減去詞：全句掃描，位置優先；同位置最長匹配優先
///      （「減去」優於「去」、「除外」優於「除」類競合）。
///      詞後到下一個標點或另一個連接詞起點之前的片段＝B。
///   2. 在 B 段之前的文字裡找加上詞：詞後到標點之前的片段＝C
///      （「像竹構的工法，偏向建築結構，但不要溫室」這種
///      加上詞在減去詞前段的句子也能拆）；若 B 前找不到，
///      再往 B 之後找。
///   3. 全句減掉 B 段與 C 段（含連接詞本身）＝A（標點殘留自動清）。
///   4. A/B/C 任一段空字＝非算術 → null。
ArithmeticParse? parseArithmeticPhrase(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;

  // 1) 找減去詞（位置優先、同位置最長匹配優先）
  final minus = _findConnector(
    text,
    kArithmeticMinusConnectors,
    0,
    text.length,
  );
  if (minus == null) return null;

  // B＝減去詞後到下一個標點/連接詞（加上詞或另一個減去詞）之前
  final bEnd = _segmentEnd(text, minus.end);
  // 加上詞起点若落在 B 段內 → B 在那個連接詞前收刀（比照規則「詞後到
  // 下一個標點/連接詞的片段」）
  final plusInTail = _findConnector(
    text,
    kArithmeticPlusConnectors,
    minus.end,
    bEnd,
  );
  final bSliceEnd = plusInTail?.start ?? bEnd;
  final b = text.substring(minus.end, bSliceEnd).trim();

  // 2) 找加上詞：全句掃描（位置優先、同位置最長匹配優先）。
  //    注意：不加「B 段之前優先」的捷徑——「像…但不要…偏向…」的
  //    「像是」族加上詞若出現在減去詞之前（像竹構的工法），它只是
  //    比較句式的一部分，屬於 A；C 一律取最早的加上詞出現點。
  final plus = _findConnector(text, kArithmeticPlusConnectors, 0, text.length);
  if (plus == null) return null;
  final cEnd = _segmentEnd(text, plus.end);
  final c = text.substring(plus.end, cEnd).trim();

  // 3) A＝全句扣掉 C 段與 B 段（含連接詞），清殘留標點
  final spans = <List<int>>[
    [minus.start, bSliceEnd], // B 段含詞
    [plus.start, cEnd], // C 段含詞
  ];
  // 向前吸連字（「，但不要溫室」——「但」屬連接詞短語，不留在 A 尾）
  for (final s in spans) {
    while (s[0] > 0 && _kLinkingChars.contains(text[s[0] - 1])) {
      s[0]--;
    }
  }
  final buf = StringBuffer();
  var cursor = 0;
  spans.sort((x, y) => x[0].compareTo(y[0]));
  for (final s in spans) {
    final lo = s[0].clamp(0, text.length);
    final hi = s[1].clamp(0, text.length);
    if (lo > cursor) buf.write(text.substring(cursor, lo));
    if (hi > cursor) cursor = hi;
  }
  if (cursor < text.length) buf.write(text.substring(cursor));
  final a = _stripPunct(buf.toString());

  // 4) 三段齊全才算算術
  if (a.isEmpty || b.isEmpty || c.isEmpty) return null;
  return ArithmeticParse(a: a, b: b, c: c);
}

class _Found {
  final int start;
  final int end;
  const _Found(this.start, this.end);
}

/// 在 text[from..to) 找 connectors 最早出現者；同一起點取最長詞。
/// 回傳詞本身的 start/end（end＝詞尾之後）。
_Found? _findConnector(String text, List<String> connectors, int from, int to) {
  _Found? best;
  for (final w in connectors) {
    var i = text.indexOf(w, from);
    while (i >= 0 && i < to) {
      final end = i + w.length;
      if (best == null ||
          i < best.start ||
          (i == best.start && end > best.end)) {
        best = _Found(i, end);
      }
      i = text.indexOf(w, i + 1);
    }
  }
  return best;
}

/// 從 [start] 起，段尾＝下一個標點位置（無標點则到句尾）。
int _segmentEnd(String text, int start) {
  for (var i = start; i < text.length; i++) {
    if (_kDelimiters.contains(text[i])) return i;
  }
  return text.length;
}

String _stripPunct(String s) {
  final buf = StringBuffer();
  for (final ch in s.split('')) {
    if (!_kDelimiters.contains(ch)) buf.write(ch);
  }
  return buf.toString().trim();
}
