/// [intent-ack 2026-12-05 Blue 令] 意圖句續跑閘門——純函數偵測器
///
/// 病例（Q3.8n）：「查 plugin 端視窗建立細節」宣示後吐 stop——agent 宣告了
/// 動作卻零工具呼叫就收尾，把系統的病轉嫁成使用者的勞動（手打「繼續」）。
/// 教義：說了就要有做，跑不動老實說。使用者不當推進器。
///
/// 規格真相源：作戰室/BRIDGE/intent-ack-continuation-規格-v1.md
/// （端無關契約，與 Hermes 端 agent_runtime_helpers.py 同規格——兩端詞表
/// 保持同步，改動須同步改規格。）
///
/// 觸發條件（全部成立才攔）：
/// 1. 全迴路零工具呼叫（有任一 tool 結果 → 不攔，模型已在做事）
/// 2. 回覆文字 ≤ 1200 字元
/// 3. 含 future-ack 語彙（宣告未來動作）：
///    - zh-TW：我(馬上|立刻|先|來|將|會|去|接下來|接著)、接下來我、接著我、讓我
///    - EN：I'll / I will / let me / I can do that
/// 4. 含動作動詞：查/查看/檢查/搜尋/搜索/找/讀/執行/跑/測試/修正/修改/重啟/
///    分析/盤點/掃描/檢視/審視/回報/摘要/研究/調查/確認
///    （EN: check/inspect/scan/run/test/fix/debug/search/analyze/review/read…）
///
/// 不攔（防誤傷）：總結型（「任務全部完成」）、提問型（「你想用哪個版本？」）、
/// 已完成敘述（「我剛才已經檢查過」）、有任何工具結果的回合——前三者由
/// 「無 future-ack」自然排除；已完成敘述的「我剛才/我已經」不命中 future-ack
/// 詞表（「我」後必須緊接時間助詞）。
///
/// 本類是純函數（無 IO）——單測直接餵字串，冪等可重放。
library;

/// 偵測結論。
class IntentAckVerdict {
  /// 是否攔截（注入合成 nudge 續跑）。
  final bool shouldNudge;
  /// 命中的動作動詞（nudge 文案點名用；未命中為 null）。
  final String? action;
  const IntentAckVerdict({required this.shouldNudge, this.action});
  const IntentAckVerdict.no() : shouldNudge = false, action = null;
}

class IntentAckGate {
  IntentAckGate._();

  /// 規格 §二：回覆 ≤ 1200 字元才攔（長回覆=真任務報告，不攔）。
  static const int maxReplyLength = 1200;

  /// 規格 §二：單回合上限 2 次（防無限迴圈）。
  static const int perTurnNudgeCap = 2;

  /// 合成訊息標記 key——攔截注入的 nudge 必帶，落檔/長期記憶前過濾。
  static const String syntheticMark = '_synthetic';

  /// future-ack 語彙（zh-TW）。「我」後緊接時間/意向助詞＝宣告未來動作。
  /// 「我剛才/我已經」（已完成敘述）不命中——已/剛不在詞表。
  static final RegExp _futureAckZh = RegExp(
      r'(我(?:馬上|立刻|先|來|將|會|去|接下來|接著)|接下來我|接著我|讓我)');

  /// future-ack 語彙（EN）。
  static final RegExp _futureAckEn = RegExp(
      r"\b(i['’]ll|i will|let me|i can do that|i can help with that)\b",
      caseSensitive: false);

  /// 動作動詞（zh-TW）——與規格 §二逐字同步。
  static const List<String> actionVerbsZh = [
    '查', '查看', '檢查', '搜尋', '搜索', '找', '讀', '執行', '跑', '測試',
    '修正', '修改', '重啟', '分析', '盤點', '掃描', '檢視', '審視', '回報',
    '摘要', '研究', '調查', '確認',
  ];

  /// 動作動詞（EN，小寫比對）——與規格 §二同步（analyz 涵蓋 analyze/analyzing）。
  static const List<String> actionVerbsEn = [
    'check', 'inspect', 'scan', 'run', 'test', 'fix', 'debug', 'search',
    'analyz', 'review', 'read', 'open', 'look into', 'look at', 'explore',
    'find', 'summarize', 'report back', 'investigate',
  ];

  /// 偵測（純函數）：[reply] 收尾輪文字；[toolCallCount] 全迴路工具呼叫數
  /// （>0 一律不攔——規格條件 1）。回傳是否攔截＋命中動詞。
  static IntentAckVerdict evaluate({
    required String reply,
    int toolCallCount = 0,
    int maxReplyChars = maxReplyLength,
  }) {
    if (toolCallCount > 0) return const IntentAckVerdict.no();
    final text = reply.trim();
    if (text.isEmpty || text.length > maxReplyChars) {
      return const IntentAckVerdict.no();
    }
    // 條件 3：future-ack
    final hasFutureAck =
        _futureAckZh.hasMatch(text) || _futureAckEn.hasMatch(text);
    if (!hasFutureAck) return const IntentAckVerdict.no();
    // 條件 4：動作動詞（回傳第一個命中的動詞，nudge 點名用）
    for (final v in actionVerbsZh) {
      if (text.contains(v)) {
        return IntentAckVerdict(shouldNudge: true, action: v);
      }
    }
    final lower = text.toLowerCase();
    for (final v in actionVerbsEn) {
      if (lower.contains(v)) {
        return IntentAckVerdict(shouldNudge: true, action: v);
      }
    }
    return const IntentAckVerdict.no();
  }

  /// 合成 nudge 文案。規格 §二原句：
  /// 「你剛剛說要去〔動作〕，但還沒有實際執行。現在執行，或明確回報無法執行」
  /// ＋App 慣例（二選一路徑＋工具呼叫格式＋[[TASK_DONE]]，與結構性續跑
  /// nudge 同骨架）。[attempt] 第幾次（≥2 換強措辭——僵局喚醒慣例）。
  static String nudgeText({String? action, int attempt = 1}) {
    final act = action ?? '執行';
    if (attempt >= 2) {
      return '〔最後提醒〕這是第 $attempt 次偵測到你「宣告要去$act」卻沒有實際執行。'
          '再這樣下去本輪會被視為僵局結束，任務停在這裡。'
          '立刻二選一：① 現在執行——輸出工具呼叫 '
          '（<<<tool_call>>>{"name":"工具名稱","args":{...}}<<<tool_call_end>>>）；'
          '② 明確回報無法執行——說清楚做不到的原因，結尾 [[TASK_DONE]]。'
          '沒有第三個選項。〕';
    }
    return '〔系統提醒〕你剛剛說要去$act，但還沒有實際執行（這一輪零工具呼叫）。'
        '現在執行，或明確回報無法執行。二選一：'
        '① 輸出工具呼叫 '
        '（<<<tool_call>>>{"name":"工具名稱","args":{...}}<<<tool_call_end>>>）；'
        '② 說清楚做不到的原因，結尾 [[TASK_DONE]]。'
        '不要用「我接下來會…」的宣告代替行動。〕';
  }

  /// 訊息是否為合成 nudge（標記 [syntheticMark] 為 true）。
  static bool isSynthetic(Map<String, dynamic> message) =>
      message[syntheticMark] == true;

  /// 過濾器：剔除合成 nudge 訊息（落檔 conversations.json 前必過——
  /// 規格鐵則：合成訊息不進長期記憶、不上 UI）。
  static List<Map<String, dynamic>> stripSynthetic(
      List<Map<String, dynamic>> messages) {
    return messages.where((m) => !isSynthetic(m)).toList();
  }
}
