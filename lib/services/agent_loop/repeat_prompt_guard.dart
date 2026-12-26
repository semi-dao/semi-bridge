// repeat_prompt_guard.dart
// [急救刀 E1+E2 2026-12-25 Blue 令] 無主迴路空轉的兩道新閘（純邏輯，可單元測）
//
// 病例（2026-12-25 偵察定讞）：send_chat 任務在無主迴路空轉 78 分鐘——
// 同 promptHash（22858832）重發 10 次零戒心（既有 consecutiveSameTool 只看
// 「工具名＋參數」，同 prompt 但工具參數有微差就全部放過）；單 run 亦無
// 任何牆鐘閘，hardMaxTurns=100000 形同虛設。
//
// E1：run 內同 promptHash 計數器——第 3 次出現注入換策略 nudge、
//     第 5 次誠實 return（比照 agent_loop :2040 同工具空轉閘的語意分級）。
// E2：單 run 牆鐘保險絲——每輪開頭查 stopwatch，超閘一句人話收場，
//     已完成部分保留（比照 T10④ timeout 收場不丟工作）。
//
// hash 與 BudgetLedger._hash 同算法（同檔註解：promptHash 為重複偵測用）。
// 抽成純類而非直接長在 _runInner 內，是為了行為可測——純函數零依賴。
library;

/// 同 prompt 雜湊重複偵測器（E1）——單 run 生命週期，一 run 一實例。
class RepeatPromptCounter {
  /// 閾值（具名常數）：同一 hash 在本 run 內第 N 次出現的動作分級。
  /// 第 3 次＝注入換策略 nudge；第 5 次＝誠實 return。
  static const int nudgeAtOccurrence = 3;
  static const int stopAtOccurrence = 5;

  final Map<String, int> _counts = {};

  /// 本 run 累積觀察到的 hash 筆數（純觀測，給日誌/測試用）
  int get observations => _counts.values.fold(0, (a, b) => a + b);

  /// 登记一次「本 run 又送了這個 prompt 雜湊」，回傳這是第幾次出現。
  int record(String hash) {
    final n = (_counts[hash] ?? 0) + 1;
    _counts[hash] = n;
    return n;
  }

  /// 該 hash 目前出現次數（不登記，純查詢）
  int countOf(String hash) => _counts[hash] ?? 0;

  /// 第 [nudgeAtOccurrence] 次出現時要注入的換策略 nudge 文案。
  static String nudgeText(int occurrence) =>
      '〔系統提醒〕同樣的話你已經說了 $occurrence 遍——重發相同的提示不會'
      '得到新答案。換個做法：換工具、換切入點，或直接根據目前收集到的'
      '資訊回覆使用者。';

  /// 第 [stopAtOccurrence] 次出現時的收場話術（真 return，人話）。
  /// doneStepsLine 非 null 時附上「已完成的工作」清單（不丟失進度）。
  static String stopReply(int occurrence, {String? doneStepsLine}) =>
      '我在同一個地方繞了 $occurrence 次，每一次送出去的問題都一模一樣'
      '——再繼續只是原地空轉，先停下來。'
      '${doneStepsLine != null ? '\n\n【已完成的工作】\n$doneStepsLine' : ''}'
      '\n\n以上進展都還在——換個問法或告訴我下一步，我就能繼續。';
}

/// 單 run 牆鐘保險絲（E2）——超閘判準純函數（stopwatch 由呼叫端提供）。
class WallClockFuse {
  /// 預設閘：單 run 總耗時 15 分鐘（具名常數，可被 config 覆寫）。
  static const Duration defaultBudget = Duration(minutes: 15);

  /// 超閘與否（恰好等於閘值不算超——「> budget」語意）。
  static bool exceeded(Duration elapsed, Duration budget) => elapsed > budget;

  /// 剩餘預算（K1 工具中途 timeout 用）——elapsed 已達閘值時回 0（立即到期）。
  static Duration remaining(Duration elapsed, Duration budget) {
    final left = budget - elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  /// 超閘收場話術——一句人話＋已完成部分保留（不丟擲）。
  static String stopReply(Duration budget, {String? doneStepsLine}) =>
      '這個任務已經跑了超過 ${budget.inMinutes} 分鐘，我先把目前的進展告訴你'
      '——不讓它繼續無止境跑下去。'
      '${doneStepsLine != null ? '\n\n【已完成的工作】\n$doneStepsLine' : ''}'
      '\n\n以上進展都還在——你說個方向，我接著跑。';
}

/// [補刀 K1 2026-12-26] 工具執行路徑上的牆鐘保險絲話術——與 E2 同款人話
/// 收場格式（一句白話＋【已完成的工作】＋「進展都還在」），只換「卡在哪」
/// 的一句，meta 標記同為 wall_clock_fuse（UI 可知是牆鐘閘收的）。
/// 病例：E2 只守輪開頭——20:11:37 開跑、20:26 進長工具（elapsed 14:23
/// 未超閘放行）、工具跑 7 分鐘撐爆預算、下輪邊界才咬＝「保險絲遲到
/// 7 分鐘」。K1 補兩個檢查點：工具執行「前」查＋工具執行「期間」以剩餘
/// 預算為 timeout 上限（到期不拋棄、走同一個人話收場）。
class WallClockFuseToolStop {
  /// 檢查點①工具執行「前」攔截——run 預算已超，這個工具不執行。
  static String beforeToolReply(Duration budget, {String? doneStepsLine}) =>
      '這個任務已經跑了超過 ${budget.inMinutes} 分鐘，這一步我不做了，'
      '先把目前的進展告訴你——不讓它繼續無止境跑下去。'
      '${doneStepsLine != null ? '\n\n【已完成的工作】\n$doneStepsLine' : ''}'
      '\n\n以上進展都還在——你說個方向，我接著跑。';

  /// 檢查點②工具執行「中」到期——工具沒跑完，已完成的工作不丟失。
  /// [toolName] 未跑完的工具名；[toolElapsed] 該工具已吃掉的牆鐘。
  static String midToolReply(Duration budget,
          {String? doneStepsLine, String? toolName, Duration? toolElapsed}) =>
      '這個任務已經跑了超過 ${budget.inMinutes} 分鐘，我在「${toolName ?? '這一步'}」'
      '做到一半時先停下來——先把目前的進展告訴你。'
      '${doneStepsLine != null ? '\n\n【已完成的工作】\n$doneStepsLine' : ''}'
      '${toolName != null ? '\n\n（「$toolName」這一步沒跑完：已花 ${_fmtDur(toolElapsed)}，未計入上方已完成清單。）' : ''}'
      '\n\n以上進展都還在——你說個方向，我接著跑。';

  /// Duration 人話格式（m 分 s 秒）——與 agent_loop 日誌慣例同款。
  static String _fmtDur(Duration? d) {
    if (d == null) return '—';
    return '${d.inMinutes} 分 ${d.inSeconds % 60} 秒';
  }
}
