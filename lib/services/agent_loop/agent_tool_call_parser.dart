/// Agent Loop — Tool Call 解析器
///
/// 從 LLM 回覆中提取 tool call JSON。
/// 格式：`<<<tool_call>>>{...json...}<<<tool_call_end>>>`
/// 與 brain pipeline L3 prompt-based JSON 模式一致。
///
/// 安全設計：
/// - 分隔符轉義防注入（使用者訊息裡的分隔符會被替換）
/// - JSON 解析用 safeJsonParse（try-catch + strict=false）
/// - 沒有 tool call 的回覆 = 自然結束（LLM 自主決定完成）

import 'dart:convert';
import 'agent_tool.dart';

class AgentToolCallParser {
  static const String _startMarker = '<<<tool_call>>>';
  static const String _endMarker = '<<<tool_call_end>>>';

  // 寬鬆正則：容忍 LLM 輸出 <<<tool_call>> (2個>) 或 <<<tool_call>>> (3個>)
  // 也容忍 tool_call 和 > 之間有空白
  static final RegExp _startPattern = RegExp(r'<<<tool_call\s*>>+');
  static final RegExp _endPattern = RegExp(r'<<<tool_call_end\s*>>+');

  // ── [格式雙修 2026-11-27 Blue 令] 寬鬆變體（病歷：2026-11-27 第六輪實測
  // 18:50-18:58，Blue 代操出題「分析 Agent loop 系統的依賴關係」）──
  // 症狀：6 輪 LLM 有 3 次格式失敗——模型打出 `<<compass_read>>{...}` 或
  // `<<tool_call>>{"name":"工具名稱"}` 殘缺/變體格式。模型自述：它的「成功呼叫」
  // 用過 `compass_read>>` 無前導<<——差異只在 JSON 內容與結尾標記。
  // 寬鬆規則（全部寫在這裡當病歷，僅第二通道，嚴格格式行為不動）：
  // ① 無前導 << 的 `工具名>>` 起手——0~2 個前導 `<` 均可，且 marker 內可以是
  //    實際工具名（snake_case，≥3 字元）取代 tool_call 字面（模型逐字模仿
  //    few-shot 時會把模板的佔位位置填工具名）。向後強制紧跟 `{`（lookahead）
  //    才認可——防文章/程式片段裡的裸 `>>` 誤觸。
  // ② 結尾缺 end marker 但 JSON 完整時嘗試配對救援——從起手 `{` 起做大括號
  //    平衡掃描（_matchBrace，字串內不算），掃描到平衡即視為一個完整呼叫，
  //    等同補上 end marker。大括號不均衡（真截斷）不救——交給截斷重試路徑。
  // ③ name 若是模板佔位符字面（「工具名稱」/「工具名」）——照樣 parse 出來
  //    （不吞掉），讓 AgentLoop 在工具註冊查找失敗分支給出教學型錯誤
  //    （見 agent_loop.dart「未註冊工具」分支：明確拒絕＋教它把「工具名稱」
  //    換成真實工具名）。病例：actionTrail 見 tool:"工具名稱" ok:false 一筆——
  //    模型把 few-shot 範例的佔位符原樣抄出。
  static final RegExp _looseStartPattern = RegExp(
    r'<{0,2}(?:tool_call|[a-z][a-z0-9_]{2,})\s*>>+\s*(?=\{)',
    caseSensitive: false,
  );

  /// 從 LLM 回覆中解析出所有 tool call
  /// 如果沒有 tool call = 回傳空 list（代表 LLM 自主結束）
  /// [格式雙修 2026-11-27] 雙通道：先嚴格 marker 配對（原行為不動），
  /// 再對嚴格通道未consumed的區段跑寬鬆掃描（規則①②③見上方病歷）。
  static List<AgentToolCall> parse(String llmOutput) {
    final text = _stripThink(llmOutput);
    final calls = <AgentToolCall>[];
    // 嚴格通道已吃掉的位區間（寬鬆掃描跳過，防重複計數）
    final consumed = <List<int>>[];

    int searchStart = 0;
    while (true) {
      final startMatch = _startPattern.firstMatch(text.substring(searchStart));
      if (startMatch == null) break;

      final jsonStart = searchStart + startMatch.end;
      final endMatch = _endPattern.firstMatch(text.substring(jsonStart));
      if (endMatch == null) {
        // 有頭無尾＝截斷——此區段之後交給寬鬆掃描（救援或截斷偵測接手）
        consumed.add([searchStart, text.length]);
        break;
      }

      final jsonEnd = jsonStart + endMatch.start;
      consumed.add([searchStart, jsonStart + endMatch.end]);
      final jsonStr = text.substring(jsonStart, jsonEnd).trim();
      final call = _parseSingle(jsonStr);
      if (call != null) {
        calls.add(call);
      }

      searchStart = jsonStart + endMatch.end;
    }

    // ── 寬鬆通道（[格式雙修 2026-11-27] 規則①②）──
    for (final m in _looseStartPattern.allMatches(text)) {
      if (consumed.any((r) => m.start < r[1] && m.end > r[0])) continue;
      final jsonStart = text.indexOf('{', m.end);
      if (jsonStart < 0) continue;
      // 先試正規 end marker（寬鬆起手＋正規結尾的混合體）
      final endMatch = _endPattern.firstMatch(text.substring(jsonStart));
      String? jsonStr;
      int blockEnd;
      if (endMatch != null) {
        jsonStr = text.substring(jsonStart, jsonStart + endMatch.start).trim();
        blockEnd = jsonStart + endMatch.end;
      } else {
        // 規則②：缺 end marker——大括號平衡救援
        jsonStr = _matchBrace(text, jsonStart);
        if (jsonStr == null) continue; // 不均衡＝真截斷，不救
        blockEnd = jsonStart + jsonStr.length;
      }
      consumed.add([m.start, blockEnd]);
      final call = _parseSingle(jsonStr);
      if (call != null) calls.add(call);
    }

    return calls;
  }

  /// [格式雙修 2026-11-27] 大括號平衡掃描：s[start] 起找第一個 `{`，
  /// 跟蹤深度（字串內的括號不算、\" 跳脫處理），深度回零即完整 JSON。
  /// 回傳平衡到的 JSON 子字串；掃到字串尾仍不均衡＝回傳 null（真截斷）。
  static String? _matchBrace(String s, int start) {
    final open = s.indexOf('{', start);
    if (open < 0) return null;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = open; i < s.length; i++) {
      final ch = s[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return s.substring(open, i + 1);
      }
    }
    return null;
  }

  /// 判斷 LLM 回覆是否包含 tool call
  /// [格式雙修 2026-11-27] 寬鬆起手也算（能解析出來的都是 tool call）
  static bool hasToolCall(String llmOutput) {
    return _startPattern.hasMatch(llmOutput) ||
        _looseStartPattern.hasMatch(_stripThink(llmOutput));
  }

  /// [教練 Agent 2026-08-16 使用者 抓包] 判斷是否有「被截斷的 tool call」——
  /// 有 start marker 但沒有配對的 end marker。
  /// 這種情況代表串流中途斷掉（截斷、超時、斷線），
  /// 不是 LLM 自主結束——AgentLoop 必須重試而不是退出。
  /// [格式雙修 2026-11-27] 寬鬆通道同步：`工具名>>{...}` 缺 end marker 但
  /// 大括號平衡（救得回）= 完整呼叫不算截斷（否則 parse 救回、截斷偵測
  /// 卻红旗，兩通道打架會誤入重試路徑）；大括號不均衡仍算截斷。
  static bool hasTruncatedToolCall(String llmOutput) {
    final text = _stripThink(llmOutput);
    var searchStart = 0;
    while (true) {
      final startMatch = _startPattern.firstMatch(text.substring(searchStart));
      if (startMatch == null) break;
      final jsonStart = searchStart + startMatch.end;
      final rest = text.substring(jsonStart);
      final endMatch = _endPattern.firstMatch(rest);
      if (endMatch == null) return true; // 有頭無尾 = 截斷
      searchStart = jsonStart + endMatch.end;
    }
    // 寬鬆起手（未被嚴格區段吃掉者）：平衡救援成功=完整，失敗=截斷
    for (final m in _looseStartPattern.allMatches(text)) {
      final jsonStart = text.indexOf('{', m.end);
      if (jsonStart < 0) continue;
      final endMatch = _endPattern.firstMatch(text.substring(jsonStart));
      if (endMatch != null) continue; // 有正規結尾 = 完整
      if (_matchBrace(text, jsonStart) == null) return true; // 不均衡 = 截斷
    }
    // [11-28 21:52 病例] 殘缺起手信號：文字尾部懸掛「疑似 tool call 起手
    // 的化石」——`<` 開頭的 delimiter 碎片（1~3 個 <）後面跟著疑似工具名
    // 或雜訊，且後方沒有配對 JSON 大括號、沒有 end marker。
    // 病例原文尾巴：'鹿角蕨：\n<< generate_image 抑制 garbage emit'
    // （串流中途斷在 delimiter 附近+雜訊 token 混入）。舊判定對這形狀
    // 回 false → 誤判「自主結束」→ 任務靜默死掉。
    // 保守條件（防誤殺）：只看文字最後 120 字元，且必須是「結尾懸掛」
    // 形狀（後面再無任何完整 tool call）。
    final tail = text.length > 120 ? text.substring(text.length - 120) : text;
    final danglingDelimiter = RegExp(
      r'<{1,3}\s*[a-z_][a-z0-9_]*[^\n]*$',
      caseSensitive: false,
    );
    // 尾巴內沒有任何完整 end marker 或 JSON 物件，但有懸掛 delimiter 化石
    final hasEnd = _endPattern.hasMatch(tail) || tail.contains('{');
    if (!hasEnd && danglingDelimiter.hasMatch(tail)) {
      // 再防一手：整段文字已有完整呼叫的話，尾巴的 < 可能只是普通文字
      if (parse(llmOutput).isEmpty) return true;
    }
    return false;
  }

  /// [修智慧選模 2026-11-27] 偵測「格式崩潰的工具呼叫意圖」——
  /// 模型明顯想呼叫工具（提到 compass_read 等工具名／「呼叫工具」語意／
  /// 懸空期待句式）但輸出裡沒有任何可解析的 <tool_call> 區塊。
  /// 病例（Blue 抓包 2026-11-27）：本地無 tool-call 模型輸出殘缺
  /// compass_read 文字——舊行為被當「自主結束」+ nudge 死循環。
  /// 新行為：引擎偵測到此訊號 → 重試一次附精確格式範例 → 再失敗如實回報。
  static bool hasMalformedToolCallIntent(String llmOutput) {
    final text = extractText(llmOutput);
    if (text.trim().isEmpty) return false;
    // 已有完整可解析 tool call 區段的不算崩潰（走正常路徑）
    // [格式雙修 2026-11-27] 從「嚴格 marker 存在」改判「解析得出任何呼叫」
    // ——寬鬆通道（無前導<<起手／缺 end marker 大括號救援）救回來的同樣
    // 走正常執行路徑，不該再被當格式崩潰。
    if (parse(llmOutput).isNotEmpty) return false;
    // 意圖訊號 1：文字裡出現自家工具名（殘缺呼叫的化石證據）
    final toolNameMention = RegExp(
      r'\b(compass_read|compass_toolseek|memory_write|memory_search|'
      r'read_app_log|context_recall|web_search|web_extract|screen_capture|'
      r'generate_image|delegate_subagent|read_file|terminal)\b',
      caseSensitive: false,
    ).hasMatch(text);
    // 意圖訊號 2：崩潰的工具呼叫骨架（JSON 碎片 + tool_call 殘字）
    final brokenSkeleton = RegExp(
      r'tool_call\s*>|<tool_call>|tool_call_end|'
      r"""["']name["']\s*:\s*["'][a-z_]+["'].{0,80}["']args["']""",
      caseSensitive: false,
    ).hasMatch(llmOutput);
    return toolNameMention || brokenSkeleton;
  }

  /// [教練 Agent 2026-08-16] 判斷回覆是否以「懸空期待」結尾——
  /// 例如「重跑一次：」「接下來執行」等，後面應該要有 tool call 卻沒有。
  /// 這是 LLM 打算繼續但串流被斷的另一種病徵。
  static bool endsWithDanglingColon(String llmOutput) {
    final text = extractText(llmOutput).trim();
    if (text.isEmpty) return false;
    return text.endsWith(':') || text.endsWith('：');
  }

  /// [小葵 2026-09-15 Blue 抓包] 判斷回覆是否宣告了行動意圖卻沒行動——
  /// 「我先看現狀再動手。」「接下來我來檢查。」「讓我先查一下。」
  /// 這些句子的語意是「本輪結束後還有工具動作」，若無 tool call
  /// = 說了不做，loop 不應退出。
  static bool endsWithStatedIntent(String llmOutput) {
    final text = extractText(llmOutput).trim();
    if (text.isEmpty) return false;
    // 取結尾最後兩句（最後 60 字元——「下一步：找…」病例顯示 40 會把意圖詞切掉）
    final tail = text.length > 60 ? text.substring(text.length - 60) : text;
    const intentMarkers = [
      '再動手', '先看', '先查', '先檢查', '先確認', '先讀', '先掃',
      '再執行', '再繼續', '接下來我', '馬上來', '這就來', '我來查',
      '我來看', '我來檢查', '我來確認', '我去', '開始動手', '動手做',
      // [小葵 2026-09-15 二輪抓包] 「下一步：找 onGetState 的注入處。」停手——
      // 「找/搜/翻/定位」也是行動動詞。詞表法永遠追不完（capability advisor 教訓），
      // 正解是結構性判斷（任務未完成+無工具=質詢），詞表先補常見漏網。
      '下一步', '接著找', '接著查', '來找', '來搜', '去搜', '去找', '去讀', '去查',
      '搜一下', '查一下', '看一下', '讀一下', '找出来', '找出來', '定位',
    ];
    return intentMarkers.any((m) => tail.contains(m));
  }

  /// 提取 tool call 之外的文字（LLM 可能同時輸出文字 + tool call）
  /// [小葵 2026-10-01 Blue 抓包] `<think>` 思考過程不得洩漏給使用者——
  /// 病例：閒聊對話 assistant 訊息開頭整段 `<think>` 直接顯示。
  /// 完整區塊移除；未閉合（截斷）則 `<think>` 之後全砍（後面都是思考）。
  static String extractText(String llmOutput) {
    // 移除所有 tool call 區塊，保留其餘文字
    String result = _stripThink(llmOutput);
    // [格式雙修 2026-11-27] 寬鬆起手區塊（`工具名>>{...}`）也是 tool call，
    // 其 JSON 不得洩漏給使用者——先嚴格後寬鬆两轮剝除。
    result = _stripStrictBlocks(result);
    result = _stripLooseBlocks(result);
    return result.trim();
  }

  static String _stripStrictBlocks(String result) {
    while (true) {
      final startMatch = _startPattern.firstMatch(result);
      if (startMatch == null) break;
      final afterStart = startMatch.end;
      final endMatch = _endPattern.firstMatch(result.substring(afterStart));
      if (endMatch == null) {
        // 有 start 但沒有 end → 移除 start marker 和之後所有內容
        result = result.substring(0, startMatch.start);
        break;
      }
      result = result.substring(0, startMatch.start) +
          result.substring(afterStart + endMatch.end);
    }
    return result;
  }

  /// [格式雙修 2026-11-27] 剝除寬鬆起手區塊（規則①②同款判定）——
  /// 能解析的 JSON 整塊移除；解析不了（不均衡截斷）只移除 marker 本身，
  /// 留 JSON 給後續流程（崩潰偵測看得到化石證據）。
  static String _stripLooseBlocks(String result) {
    while (true) {
      final m = _looseStartPattern.firstMatch(result);
      if (m == null) break;
      final jsonStart = result.indexOf('{', m.end);
      if (jsonStart < 0) {
        result = result.substring(0, m.start) + result.substring(m.end);
        continue;
      }
      final endMatch = _endPattern.firstMatch(result.substring(jsonStart));
      String? jsonStr;
      int blockEnd;
      if (endMatch != null) {
        jsonStr = result.substring(jsonStart, jsonStart + endMatch.start);
        blockEnd = jsonStart + endMatch.end;
      } else {
        jsonStr = _matchBrace(result, jsonStart);
        blockEnd = jsonStart + (jsonStr?.length ?? 0);
      }
      if (jsonStr != null && safeJsonParse(jsonStr) != null) {
        result = result.substring(0, m.start) + result.substring(blockEnd);
      } else {
        // 解析不了：只移除 marker，保留 JSON 當化石（崩潰偵測看得到）。
        // 每輪至少移除一個 marker，循環必收斂。
        result = result.substring(0, m.start) + result.substring(jsonStart);
      }
    }
    return result;
  }

  /// [小葵 2026-10-01] 剝除思考區塊——`<think>`…`</think>` 是模型的推理過程，
  /// 不是給使用者的回覆。未閉合視為截斷，從 `<think>` 起全部丟棄。
  static final RegExp _thinkBlock =
      RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false);
  static final RegExp _thinkOpen = RegExp(r'<think>', caseSensitive: false);

  static String _stripThink(String s) {
    var out = s.replaceAll(_thinkBlock, '');
    final open = _thinkOpen.firstMatch(out);
    if (open != null) out = out.substring(0, open.start);
    return out;
  }

  /// 轉義使用者訊息中的分隔符（防注入）
  /// 在把使用者訊息組進 prompt 前呼叫
  static String sanitize(String userMessage) {
    return userMessage
        .replaceAll(_startMarker, '[已過濾]')
        .replaceAll(_endMarker, '[已過濾]');
  }

  static AgentToolCall? _parseSingle(String jsonStr) {
    // [DGX 2026-12-01 轉義救援] 模型照抄範例時可能把 JSON 連轉義一起抄
    // （病例：q38n 發出 {\"name\":...}——引號前帶反斜線）。jsonDecode 對
    // 這種字串的行為：整串以 { 開頭時 decode 出的字串值是 `\"name\"` 鍵失敗
    // → parse null → 誤判「格式崩潰」。救援：decode 失敗時把 `\"` → `"`
    // （僅在字串看來是被雙重轉義時）再試一次。通用所有模型——任何
    // 「照抄範例連 escape 一起抄」的行為都吃這條路。
    Map<String, dynamic>? json = _tryDecode(jsonStr);
    if (json == null) {
      final unescaped = jsonStr
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\')
          .replaceAll(r'\/', '/');
      if (unescaped != jsonStr) {
        json = _tryDecode(unescaped);
      }
    }
    if (json == null) return null;
    try {
      final name = json['name']?.toString() ?? '';
      if (name.isEmpty) return null;
      final args = (json['args'] as Map<String, dynamic>?) ?? {};
      return AgentToolCall(name: name, args: args);
    } catch (_) {
      // JSON 解析失敗 = LLM 格式錯誤，跳過這個 call
      // AgentLoop 引擎會看到空 list = 當作自然結束
      return null;
    }
  }

  /// [DGX 2026-12-01] 解碼嘗試——回 Map 或 null
  static Map<String, dynamic>? _tryDecode(String s) {
    try {
      final r = jsonDecode(s);
      if (r is Map<String, dynamic>) return r;
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// 安全 JSON 解析（與 brain pipeline safeJsonParse 一致）
Map<String, dynamic>? safeJsonParse(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  try {
    final result = jsonDecode(text);
    if (result is Map<String, dynamic>) return result;
    return null;
  } catch (_) {
    // 嘗試提取 JSON 片段（LLM 可能包在 markdown code fence 裡）
    final jsonMatch = RegExp(r'\{[\s\S]*\}').firstMatch(text);
    if (jsonMatch != null) {
      try {
        final result = jsonDecode(jsonMatch.group(0)!);
        if (result is Map<String, dynamic>) return result;
      } catch (_) {}
    }
    return null;
  }
}
