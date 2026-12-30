// memory_intent_classifier.dart
// [向量庫補完計劃 §A1 2026-12-19] 對話意圖分類器——規則式，免嵌入免模型。
//
// 案卷：/Volumes/DATA/農場資料庫/Blue資料區/作戰室/BRIDGE/向量庫補完計劃-v1.md §A1
// 定位：注入前先分意圖（純 Dart 線索詞規則，零 I/O、零網路、確定性）：
//   · 事實類 fact              → 近鄰單發（現行 search() 路徑不動）
//   · 決策史類 decision_history → 未來接 A3 軌跡查詢（現在先打標籤）
//   · 盲區類 blind_spot        → 未來接 A4 空白偵測（現在先打標籤）
//
// 優先級：盲區 > 決策史 > 事實（預設）。两類高強信號同時命中時取盲區
// （「我當時怎麼說的，有沒有別的我漏掉的？」——漏了什麼的訴求較強）。
//
// 禁碰面：本檔不依賴任何 service 單例，純函式可單測。

/// 對話意圖枚舉（[value] 與 facade 回傳物件的 intent 欄位一致）。
enum MemoryIntent {
  /// 問事實——預設意圖，現行近鄰單發路徑。
  fact('fact'),

  /// 問決策史——「我們之前怎麼決定的」「為什麼選 X」「當時怎麼說的」。
  decisionHistory('decision_history'),

  /// 問盲區——「有沒有遺漏」「還有什麼」「我漏了什麼」。
  blindSpot('blind_spot');

  const MemoryIntent(this.value);

  /// 對外標籤字串（facade 回傳物件的 intent 欄位用此值）。
  final String value;

  static MemoryIntent fromValue(String v) => MemoryIntent.values.firstWhere(
        (e) => e.value == v,
        orElse: () => MemoryIntent.fact,
      );
}

/// 規則式意圖分類器（[A1] v0）。
class MemoryIntentClassifier {
  const MemoryIntentClassifier();

  // ── 線索詞表（正字：繁简並容，防簡體輸入漏接）──────────────────

  /// 漏族動詞：漏/遺漏/遺落/錯過。
  static const String _missVerb = r'漏|遺漏|遗漏|遺落|错过|錯過';

  /// 「還有什麼/還有哪些」補集詢問族（繁简「還/还有」＋什麼/什么/哪些）。
  static const String _elseWhat = r'還(?:[有沒没])?\s*(?:什麼|哪些)|还有(?:[有沒没])?\s*(?:什么|哪些)';

  /// 時間回溯副詞：之前/先前/當初/上次/當時/那回。
  static const String _backTime =
      r'之前|先前|從前|当初|當初|上次|上回|當時|当时|那個時候|那个时候|那回';

  /// 決策動詞：決定/選/挑/拍板/定案/怎麼定/怎麼辦/怎麼說。
  static const String _decideVerb =
      r'決定|决定|(?:怎麼|怎么)(?:選|挑|定|辦|說|講|想)|選了|选了|挑了|拍板|定案|为啥|為什麼|为什么';

  // ── 編譯好的規則表 ──────────────────────────────────────────────

  /// 盲區類規則：漏族字族＋補集詢問族＋盲區語彙直接出現。
  static final List<RegExp> _blindSpotPatterns = [
    // 「漏了什麼/漏掉哪些/錯過什麼」——漏族動詞直接接補集疑問詞
    RegExp('(?:$_missVerb)(?:了|掉|過|过)?\\s*(?:什麼|什么|哪些|啥)'),
    // 「有沒有漏」「是不是漏了」——漏族出現在有無句式尾端
    RegExp('有没有\\s*(?:$_missVerb)|有沒有\\s*(?:$_missVerb)|(?:$_missVerb)了?吗|(?:$_missVerb)了嗎|(?:$_missVerb)呢'),
    // 「還有(沒有)什麼/還有哪些」——問補集而非近鄰
    RegExp(_elseWhat),
    // 盲區語彙直接出現
    RegExp(r'盲區|盲點|盲点'),
    // 英語補集詢問
    RegExp(r'\b(?:what\s+else|anything\s+else|am\s+i\s+missing)\b',
        caseSensitive: false),
  ];

  /// 決策史類規則：歷史決策語彙。
  static final List<RegExp> _decisionHistoryPatterns = [
    // 「之前/當初/上次/當時」＋（近距離）＋「決定/選/怎麼辦/怎麼說」
    RegExp('(?:$_backTime)[^。？?！!，,]{0,14}(?:$_decideVerb)'),
    // 「（我們）之前怎麼定的」「當初為什麼選它」——倒裝
    RegExp('(?:$_decideVerb)[^。？?！!，,]{0,10}(?:$_backTime)'),
    // 直接決策回溯語（不需時間前綴）：怎麼決定/為什麼選/為什麼要選
    RegExp(r'(?:怎麼|怎么)決定|(?:為什麼|为什么|为啥)\s*(?:要|會|会)?\s*(?:選|选|挑)'),
    // 「當時怎麼說的/那時怎麼講的」——回溯舊結論
    RegExp('(?:當時|当时|那時|那时)\\s*(?:是)?(?:怎麼|怎么)(?:說|講|想)'),
    // 「重溫舊結論」「當初的結論」
    RegExp('(?:当初|當初|之前|以前)的?結論'),
    // 英語決策回溯
    RegExp(
        r'\b(?:how\s+did\s+we\s+decide|why\s+did\s+we\s+choose|why\s+we\s+chose|previous\s+decision)\b',
        caseSensitive: false),
  ];

  /// 分類一句話 → 意圖。空字串/噪声一律預設事實類。
  MemoryIntent classify(String query) {
    final q = query.trim();
    if (q.isEmpty) return MemoryIntent.fact;
    for (final p in _blindSpotPatterns) {
      if (p.hasMatch(q)) return MemoryIntent.blindSpot;
    }
    for (final p in _decisionHistoryPatterns) {
      if (p.hasMatch(q)) return MemoryIntent.decisionHistory;
    }
    return MemoryIntent.fact;
  }
}

/// 帶意圖標籤的檢索結果（[A1] 過渡態回傳物件）。
///
/// 過渡態說明：A3（軌跡查詢）/A4（空白偵測）服務未落地前，
/// decision_history / blind_spot 的召回內容＝現行 search() 原體，
/// 只多掛 intent 標籤——下游（未來接 A3/A4 的呼叫端）據標籤換策略，
/// 現在先讓標籤在執行鏈上流動（同刀4「facade 收流」哲學）。
class IntentAwareSearchResult {
  /// 意圖標籤：'fact' / 'decision_history' / 'blind_spot'。
  final String intent;

  /// 分類器原始枚舉。
  final MemoryIntent intentEnum;

  /// 召回結果（過渡態＝現行 search() 原體不動）。
  final Object results;

  /// 召回所使用的查詢原文（供下游 A3/A4 服務復用）。
  final String query;

  const IntentAwareSearchResult({
    required this.intent,
    required this.intentEnum,
    required this.results,
    required this.query,
  });

  bool get isFact => intentEnum == MemoryIntent.fact;
  bool get isDecisionHistory => intentEnum == MemoryIntent.decisionHistory;
  bool get isBlindSpot => intentEnum == MemoryIntent.blindSpot;
}
