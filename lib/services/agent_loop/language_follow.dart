/// [語言跟隨引擎 2026-11-28 Blue 令] 偵測＋對話層屬性＋事實注入語句
///
/// 原則（已立案）：
/// - 語言真相源＝使用者訊息（第一則錨定、中途換語言下一輪即時跟隨）。
/// - 語言是「對話層屬性」（Conversation.replyLanguage），不是全域設定。
/// - 每輪注入的是「事實」（本對話回覆語言=X），不是命令——模型跟著事實走，
///   比被命令「你要說中文」更自然（同時間感/出處戳的事實注入法）。
/// - 內部獨白與交付回覆同語言（extractClue 線索同步，見 monologue_guard）。
///
/// fail-open：偵測不出（other）＝維持對話已有設定，預設 zh（零回歸）。
library;

class LanguageFollow {
  LanguageFollow._();

  /// 由訊息文字偵測回覆語言。回傳 'zh' | 'en' | 'other'。
  ///
  /// 保守規則：
  /// - 含 CJK 漢字且漢字佔比不低（排除純英文夾一兩個中文字的loanword）→ zh
  /// - 無漢字、英文字母 ≥4 個 → en
  /// - 其余（Emoji、純數字、日文假名主導、極短句）→ other（不表態）
  static String detect(String text) {
    final t = text.trim();
    if (t.isEmpty) return 'other';
    final cjk = RegExp(r'[\u4e00-\u9fff\u3400-\u4dbf]').allMatches(t).length;
    final kana = RegExp(r'[\u3040-\u30ff]').allMatches(t).length;
    final latin = RegExp(r'[A-Za-z]').allMatches(t).length;
    // 假名主導＝日文（或其他非中英），不表態，維持原設定
    if (kana > 0 && kana > cjk + latin) return 'other';
    // 極短訊息（≤3 字元：嗯嗯/好/OK/emoji）不表態——純靠內容撐不起語言宣告，
    // 交給 resolve 維持對話已存語言（第一則錨定效應靠正經訊息建立）。
    if (t.runes.length <= 3) return 'other';
    if (cjk > 0 && cjk * 4 >= latin) return 'zh';
    if (latin >= 4 && cjk == 0) return 'en';
    return 'other';
  }

  /// 逐輪解析：最新訊息偵測到明確語言 → 即時跟隨（中途換語言下一輪生效）；
  /// 偵測不出（other，如「嗯嗯」/emoji）→ 維持對話已儲存的設定。
  static String resolve({String? stored, required String latestMessage}) {
    final d = detect(latestMessage);
    if (d != 'other') return d;
    return stored ?? 'zh';
  }

  /// 語言的顯示名（事實注入與線索本地化用）
  static String displayName(String code) => switch (code) {
        'en' => 'English',
        'zh' => '繁體中文',
        _ => '繁體中文',
      };

  /// 每輪注入的「語言事實」段——放 system prompt 動態區尾部。
  /// 措辭是陳述事實（不是命令），並內建「中途換語言即時跟隨」的自我更新語意。
  static String factSection(String code) {
    final name = displayName(code);
    return '''
# 本對話語言事實（對話層屬性，非全域設定）

本對話回覆語言=$name。
1. 對使用者交付的一切文字（回覆、圖說、選項、錯誤說明）一律使用$name。
2. 你的內部獨白與動作線索同樣使用$name——思考的語言和說話的語言一致。
3. 這是事實陳述不是臨時指令：$name之外的事實不適用；使用者下一則訊息
   若明顯改用另一種語言，本事實會在下一輪自動更新，你即時跟隨即可。''';
  }
}
