/// [獨白洩漏根治 2026-11-28 Blue 令] 內部思考獨白偵測器——共用元件
///
/// 病例（2026-11-28 09:43 開光 Q1 考題）：「畫一張圖給我看：記憶系統跟
/// 羅盤之間是怎麼互相依賴的」——查證做對（compass_read、grade=2），
/// 但最終 assistant 泡泡是純英文內部獨白「Hmm, looking at the format
/// examples in the system prompt... I'll emit it as a single block.
/// That matches the 鐵律 example format...」——思考過程沒剝掉就出站。
///
/// 設計原則（Blue 令：僅偵測「過程自語」不是所有英文）：
/// - 白話中文回覆、正常英文交付句都不得誤殺——只有「過程自語」
///   （第一人稱思考推进語＋內部術語引用）的組合特徵才算獨白。
/// - 判定採雙訊號計數：過程語（procedural）× 內部術語（internal terms）。
///   單獨一類訊號不定罪（英文交付句常合法出現 I'll / 工具名）。
///
/// 兩個出站閘門共用本偵測器：
/// 1. ApiService reasoning fallback（content 空退回 reasoning 時的品質閘）
/// 2. AgentLoop 終局回覆出口（命中→退回重生成一次→再命中→剝除獨白段）
library;

class MonologueGuard {
  MonologueGuard._();

  /// 過程自語語彙——英文第一人稱「思考推进」句式（非交付句式）。
  /// 刻意不含一般動詞 delivery 句（"I'll send you the file" 只算 1 個
  /// procedural，定罪還需內部術語加成，見 [looksLikeMonologue]）。
  static final RegExp _procedural = RegExp(
    r"\b(Hmm\b|Let me\b|Let's\b|Wait\b|Okay,|OK, so|"
    r"First,? I\b|Now I\b|I'll\b|I will\b|I need to\b|I should\b|"
    r"I'm going to\b|I'm (?:not sure|thinking|wondering)|Looking at\b)",
    caseSensitive: false,
  );

  /// 內部術語——不該出現在給人看的交付文字裡的引擎詞彙。
  static final RegExp _internalTerms = RegExp(
    r"(format examples?|system prompt|system reminder|few[- ]?shot|"
    r"tool[_\s]?call|<<\s*tool_call|slot_invoke|canvas_add_diagram|"
    r"TASK_DONE|鐵律|〔系統提醒〕|thinking block|think tag|actionTrail|"
    r"\bemit\b|the instructions (?:say|tell|require)|my instructions\b)",
    caseSensitive: false,
  );

  /// 開頭特偵測——獨白幾乎總以過程語起手（Hmm,/Let me/Wait,/OK so...）。
  static final RegExp _headOpener = RegExp(
    r"^\s*(Hmm\b|Hmm,|Well,|Let me\b|Let's\b|Wait,?|Okay,|OK, so|"
    r"So,? I(?:'| wil| sho| nee)|I(?:'l| wil)\b)",
    caseSensitive: false,
  );

  static (int procedural, int terms) signalCounts(String s) {
    final p = _procedural.allMatches(s).length;
    final t = _internalTerms.allMatches(s).length;
    return (p, t);
  }

  /// 獨白定罪規則（寧放不漏殺交付句）：
  /// - 過程語≥2 且 內部術語≥1（本病例：Hmm + I'll + format examples/
  ///   system prompt/鐵律/emit）
  /// - 或過程語≥3（純思考碎碎念，不必提到內部術語）
  /// - 或內部術語≥3（整段在講引擎機制）
  /// - 或：開頭即過程語起手 且 內部術語≥2（病例句式「Hmm, looking at the
  ///   format examples...」即使過程語計數低也定罪）
  static bool looksLikeMonologue(String s) {
    final t0 = s.trim();
    if (t0.isEmpty) return false;
    final (p, t) = signalCounts(t0);
    if (p >= 2 && t >= 1) return true;
    if (p >= 3) return true;
    if (t >= 3) return true;
    final head = t0.length > 80 ? t0.substring(0, 80) : t0;
    if (_headOpener.hasMatch(head) && t >= 2) return true;
    return false;
  }

  /// 段級判定——剝除用：該段是不是獨白段。
  static bool _isMonologueParagraph(String para) {
    final (p, t) = signalCounts(para);
    if (p >= 2 || t >= 2) return true;
    if (p >= 1 && t >= 1) return true;
    return false;
  }

  /// [思考節奏 2026-11-28 Blue 令] 獨白→線索：從被攔截的獨白抽一句
  /// 中文「動作線索」（動詞＋受詞，≤20字），走 stageDetail 狀態列通道
  /// 廣播——使用者看到「正在核對回覆格式」而不是英文獨白全文。
  /// Hermes 金標準分寸：進行中只播一句話狀態，不播思考過程。
  /// 抽不到回 null（呼叫端不硬凹，退回既有話術）。
  ///
  /// 線索本地化表——[語言跟隨引擎 2026-11-28] 內部獨白/動作線索與回覆
  /// 同語言：zh 結果經本表映射出 en 版（key=中文線索原文）。
  static const Map<String, String> _clueEn = {
    '正在核對回覆格式': 'Checking the reply format',
    '正在規劃下一步動作': 'Planning the next step',
    '在組織回覆內容': 'Composing the reply',
    '正在查看手邊的資料': 'Reviewing the data at hand',
    '正在等工具結果': 'Waiting for tool results',
    '正在整理下一步': 'Sorting out the next step',
    // [線索覆蓋補滿 2026-11-29] 八條新增——對應 _extractClueZh 規則 7-14
    //（攔截場景常見英文獨白：重試/查詢/錯誤/等使用者/調整做法/最終交付/參數/重寫）。
    '正在重試工具呼叫': 'Retrying the tool call',
    '正在查詢相關資料': 'Searching the relevant data',
    '正在處理工具錯誤': 'Handling the tool error',
    '正在等待使用者回應': 'Waiting for the user reply',
    '正在調整執行做法': 'Adjusting the approach',
    '正在準備最終交付': 'Preparing the final delivery',
    '正在核對工具參數': 'Checking the tool parameters',
    '正在重寫提示內容': 'Rewriting the prompt',
  };

  /// 依語言本地化線索（zh 原樣；en 查表，查不到維持原文 fail-open）。
  static String localizeClue(String zhClue, String? language) {
    if (language != 'en') return zhClue;
    return _clueEn[zhClue] ?? zhClue;
  }

  /// 規則表依「獨白在幹嘛」映射：核對格式／規劃動作／組織回覆／
  /// 查看資料／整理思路／等工具結果。僅供攔截後顯示用，
  /// 不參與定罪——定罪仍歸 [looksLikeMonologue]。
  /// [language]：[語言跟隨引擎 2026-11-28] 傳入本對話回覆語言時，
  /// 線索與回覆同語言（內部獨白同步）。
  static String? extractClue(String s, {String? language}) {
    final zh = _extractClueZh(s);
    return zh == null ? null : localizeClue(zh, language);
  }

  static String? _extractClueZh(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    // 1. 在核對輸出格式（引用格式範例／system prompt／鐵律）
    if (RegExp(r"(format|system prompt|few[- ]?shot|鐵律|the instructions|my instructions)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在核對回覆格式';
    }
    // 2. 在規劃下一步動作（構建工具呼叫／盤點要用的工具）
    if (RegExp(r"(tool[_\s]?call|slot_invoke|canvas_add_diagram|tools? (?:i )?(?:need|to use|available))",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在規劃下一步動作';
    }
    // 3. 在組織回覆內容（討論怎麼輸出／emit／TASK_DONE）
    if (RegExp(r"(\bemit\b|task_done|actiontrail|thinking block|think tag)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '在組織回覆內容';
    }
    // 4. 在查看查到的資料（過程起手＋查看類動詞）
    if (RegExp(r"(?:let me|let's|i(?:'l| will| need to| should)|first,? i|looking at|now i)\s+(?:\w+\s+){0,3}?(check|look|see|review|verify|read)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在查看手邊的資料';
    }
    // 5. 在等工具結果（Wait 起手思考）
    if (RegExp(r"^\s*wait\b", caseSensitive: false).hasMatch(t) ||
        RegExp(r"(waiting|wait for)\s+(?:the\s+)?(?:tool|result)",
                caseSensitive: false)
            .hasMatch(t)) {
      return '正在等工具結果';
    }
    // 6. 在整理思路（純碎碎念：plan/decide/figure out/think/wonder）
    if (RegExp(r"(?:let me|let's|i(?:'l| will| need to| should)|first,? i|i'm (?:thinking|wondering))\D{0,30}?(plan|decide|figure out|think|wonder|going to)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在整理下一步';
    }
    // [線索覆蓋補滿 2026-11-29] 規則 7-14：既有 6 條規則漏掉的英文起手
    // 場景——重試/查詢/報錯/等使用者/換做法/最終交付/對參數/重寫提示。
    // 放在 1-6 之後：先讓舊規則吃掉的句子零回歸，只接住原本回 null 的句子。
    // 7. 在重試工具呼叫（retry / try again / once more）
    if (RegExp(r"(\bretry\b|retrying|try (?:it|that|again)|once more)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在重試工具呼叫';
    }
    // 8. 在查詢相關資料（search / query / look up / grep）
    if (RegExp(r"(\bsearch(?:ing|ed)?\b|\bquer(?:y|ying)\b|look(?:ing)? up|\bgrep\b)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在查詢相關資料';
    }
    // 9. 在處理工具錯誤（error / failed / exception）
    if (RegExp(r"(\berrors?\b|\bfail(?:ed|ure)?\b|\bexception\b)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在處理工具錯誤';
    }
    // 10. 在等使用者回應（ask / wait for the user）
    if (RegExp(r"((?:ask|wait(?:ing)? for|need (?:to hear )?from)\s+the\s+user)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在等待使用者回應';
    }
    // 11. 在調整執行做法（換做法：different approach / instead / do it differently）
    if (RegExp(r"((?:different|another|new)\s+(?:approach|way)|\binstead\b|do (?:it|this) differently|change (?:the|my|this) (?:way|approach|method))",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在調整執行做法';
    }
    // 12. 在準備最終交付（final answer/response / wrap up / deliver）
    if (RegExp(r"(final (?:answer|response|reply|version|deliver)|wrap(?:ping)? up|\bdeliver(?:ing|y)?\b)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在準備最終交付';
    }
    // 13. 在核對工具參數（params / arguments——引擎詞彙，交付句不該出現）
    if (RegExp(r"(\bparams?\b|\bparameters?\b|\barguments?\b)",
            caseSensitive: false)
        .hasMatch(t)) {
      return '正在核對工具參數';
    }
    // 14. 在重寫提示內容（rewrite / rephrase the prompt wording）
    if (RegExp(r"(rewrit|rephras|reword|rework)", caseSensitive: false)
        .hasMatch(t)) {
      return '正在重寫提示內容';
    }
    return null;
  }

  /// 剝除獨白段、留交付句——按自然段（空行分隔）逐段判定，
  /// 命中獨白特徵的段整段剝除。全剝光則回傳空字串（呼叫端決定誠實話術）。
  static String stripMonologue(String s) {
    final paras = s.split(RegExp(r'\n\s*\n'));
    final kept = paras.where((p) => p.trim().isEmpty || !_isMonologueParagraph(p));
    final result = kept.join('\n\n').trim();
    // 剝完若只剩一行且該行仍是獨白（單段結構），視同剝光
    if (result.isNotEmpty && looksLikeMonologue(result) &&
        _isMonologueParagraph(result)) {
      return '';
    }
    return result;
  }
}
