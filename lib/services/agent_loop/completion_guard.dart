/// 封頂刀 V1／H1（2026-12-28，Blue「第一階段：讓它誠實」）
///
/// 兩個純函數，零副作用，agent_loop 收工閘呼叫：
///
/// **V1 完成前先驗（needsVerifyBeforeDone）**
/// 病例：00:17 排程題，模型 `canvas_add_node` 後直接 [[TASK_DONE]] 說「排好了」，
/// 沒讀回節點 params——那顆節點 date 是空字串，永遠不會響。
/// 規則：本輪有「推進型」工具成功（寫入/建立/修改），但**最後一次推進之後**
/// 沒有任何「驗證型」動作（讀回/列出/測試/狀態查詢）→ 回 true，呼叫端注入一次
/// 驗證 nudge。只提醒一次；模型仍硬收工就放行（stopReason 標記），不無限攔。
///
/// **H1 卡住會喊（explorationStreak）**
/// 病例：排程題 20 刀每刀都「成功」（ls/find/grep 都有回東西）但零進展，
/// 被看門狗咬。所有工具亮綠燈、任務沒前進——軍醫（只看 success=false）抓不到。
/// 規則：從尾巴往前數「探索型」工具連續刀數，遇到「推進型」歸零。≥ 閘值
/// （預設 6）→ 呼叫端強制收場 nudge：「停下來告訴使用者卡在哪、建議換法」。
///
/// 工具分類靠名稱正則（保守：拿不準的一律算「其他」不觸發）。新增工具要進
/// 分類表時補這裡，附測試。
library;

class ToolIntent {
  static const advance = 'advance'; // 推進：寫入/建立/修改/執行
  static const explore = 'explore'; // 探索：讀/找/查
  static const verify = 'verify';   // 驗證：讀回剛改的東西/跑測試/查狀態
  static const other = 'other';     // 拿不準

  /// 名稱→意圖。順序有意義：verify 先比（get_node_params 是 verify 不是 explore）。
  /// [cmd]：run_terminal 類工具帶指令字串時，看指令不看工具名——
  /// 昨晚 20 刀病例全是 `run_terminal` 跑 find/ls/cat，工具名是「推進型」
  /// 但每刀都是探索，H1 靠這層才抓得到。
  static String of(String toolName, {String? cmd}) {
    final n = toolName.toLowerCase();
    if (_terminalish.hasMatch(n) && cmd != null && cmd.trim().isNotEmpty) {
      return _intentOfShell(cmd.trim());
    }
    if (_verify.hasMatch(n)) return verify;
    if (_advance.hasMatch(n)) return advance;
    if (_explore.hasMatch(n)) return explore;
    return other;
  }

  static final _terminalish = RegExp(r'^(run_terminal|terminal|shell|exec)');

  /// shell 指令意圖：取管線每一段的第一個詞，有一段是推進型就算推進
  /// （`grep x | sort > out.txt` 會寫檔＝推進）；整條都是探索才算探索；
  /// 有重導向/寫入符號一律算推進（保守：會改世界就不能當「卡住」）。
  static String _intentOfShell(String cmd) {
    if (RegExp(r'(?<![2&])>|>>|\btee\b|\brm\b|\bmv\b|\bcp\b|\bmkdir\b|\btouch\b|'
            r'\bsed\s+-i|\bgit\s+(commit|add|push|checkout|reset)\b|\bdart\s+fix\b|\bnpm\s+i\b|\bpip3?\s+install\b|\bcurl\b[^|]*\s-X\b')
        .hasMatch(cmd)) {
      return advance;
    }
    final segments = cmd.split(RegExp(r'\s*[|;&]+\s*|\&\&'));
    for (final seg in segments) {
      final w = seg.trim().split(RegExp(r'\s+')).first.toLowerCase();
      if (w.isEmpty) continue;
      if (_shellAdvance.contains(w)) return advance;
    }
    return explore;
  }

  static const _shellAdvance = {
    'dart', 'flutter', 'python', 'python3', 'node', 'npm', 'make', 'cargo',
    'git', 'open', 'osascript', 'launchctl', 'kill', 'pkill', 'defaults',
    'chmod', 'ln', 'ditto', 'zip', 'unzip', 'swift', 'xcodebuild', 'brew',
  };

  // 驗證型：明確「讀回剛做的東西」或「跑測試」
  static final _verify = RegExp(
      r'^(run_test|flutter_test|test_|get_node_params|canvas_get|verify|check_|'
      r'validate|diff|git_status|git_diff|read_app_log|app_log)');
  // 推進型：會改變世界
  static final _advance = RegExp(
      r'^(write_|patch|edit_|create_|add_node|canvas_add|canvas_connect|'
      r'canvas_remove|remove_node|set_node_params|canvas_update|update_|'
      r'delete_|rename_|move_|run_terminal|terminal|shell|exec|'
      r'canvas_place|send_message|save_|store_|put_)');
  // 探索型：只看不改
  static final _explore = RegExp(
      r'^(read_|ls|list|grep|find|search|compass_seek|compass_read|tool_seek|'
      r'compass_toolseek|tool_help|ui_get_state|get_state|cat|head|tail|'
      r'web_search|web_fetch|fetch|look|inspect|stat|wc|pwd|which)');
}

/// V1：收工前是否缺驗證。
///
/// [turns] 本輪全部已執行回合。[needsAdvanceIfNone]＝本輪零推進時要不要也算
/// 需驗（預設 false：純問答輪不需要驗證）。
typedef GuardTurn = ({String tool, bool success, String? cmd});

bool needsVerifyBeforeDone(List<GuardTurn> turns,
    {bool needsAdvanceIfNone = false}) {
  var lastAdvance = -1;
  var sawVerifyAfter = false;
  for (var i = 0; i < turns.length; i++) {
    final t = turns[i];
    final intent = ToolIntent.of(t.tool, cmd: t.cmd);
    if (t.success && intent == ToolIntent.advance) {
      lastAdvance = i;
      sawVerifyAfter = false;
    } else if (t.success && intent == ToolIntent.verify && lastAdvance >= 0) {
      sawVerifyAfter = true;
    }
  }
  if (lastAdvance < 0) return needsAdvanceIfNone;
  return !sawVerifyAfter;
}

/// H1：尾巴連續探索刀數（遇到推進型歸零）。
int explorationStreak(List<GuardTurn> turns) {
  var streak = 0;
  for (final t in turns.reversed) {
    final intent = ToolIntent.of(t.tool, cmd: t.cmd);
    if (intent == ToolIntent.advance) break;
    if (intent == ToolIntent.explore) streak++;
    // verify/other 不算也不歸零（中性）
  }
  return streak;
}

/// H1 收場 nudge 文案（模型看的人話）。
String stuckNudge(int streak) =>
    '〔系統提醒〕你已經連續 $streak 刀只在探索（讀/找/查），沒有任何實際進展。'
    '這條路大概率不通。現在停下來：用幾句人話告訴使用者「卡在哪裡、試過什麼、'
    '建議換什麼做法」，結尾 [[TASK_DONE]]。不要再呼叫任何探索工具。';

/// V1 驗證 nudge 文案。
String verifyNudge() =>
    '〔系統提醒〕你剛做了建立/修改動作，但還沒讀回來確認結果。'
    '在說「完成／排好了／寫好了」之前，先用一個驗證動作（讀回節點參數、'
    '列出檔案、跑測試、查狀態）確認它真的照你意思落地了。'
    '驗完再給結論，結尾 [[TASK_DONE]]。';
