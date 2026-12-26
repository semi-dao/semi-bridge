// watchdog_retreat_cross_check.dart
// [E6 2026-12-26 案卷：看門狗退哨補強] 看門狗退哨交叉裁判（純邏輯，可單元測）
//
// 病例（2026-12-25 偵察定讞）：send_chat 空轉 78 分鐘——幽靈迴路每 30 秒
// 寫一筆 BudgetLedger（LLM call 全 ok）但對話零產出。chat_controller 看門狗
// 的退哨條件是「ledger 有新 LLM 條目＝合法長輪→自我繳械」，被這形態完美繞過：
// 有帳、無產出、看門狗 78 分鐘零咬合。
//
// E6：退哨前多問一句——「ledger 有帳」且「對話有真產出」才算合法長輪。
// 有帳但零產出 ≥ 窗口 → 不退哨，看門狗留守，倒數到咬（咬合走既有
// _watchdogBite 路徑，不新發通道）。
// 抽成 top-level 純函數是為了行為可測（比照 repeat_prompt_guard.dart 先例）：
// 零 Flutter 依賴、輸入全由呼叫端餵、無時鐘副作用。
library;

/// E6 逃生門開關——false＝退回 HEAD 原退哨行為（ledger 有帳即退哨）。
/// 誤殺長任務時一鍵退回；正常態保持 true。
const bool kWatchdogLedgerCrossCheck = true;

/// 「對話零產出」判準的窗口：看門狗檢查週期 30 秒 × 2（工單建議對齊）。
/// 零產出滿此窗口才判「不退哨」——剛發完 LLM call、回覆還在路上的正常
/// 節奏（30 秒內）不會被咬。
const Duration kWatchdogZeroOutputWindow = Duration(seconds: 60);

/// 看門狗退哨判決結果。
enum WatchdogRetreatVerdict {
  /// 退哨（合法長輪：ledger 有帳且對話有真產出，或交叉裁判關閉）。
  retreat,

  /// 不退哨——ledger 有帳但對話零真產出 ≥ 窗口（病例形態），留守倒數到咬。
  hold,

  /// ledger 讀不到／例外——fail-open 照舊退哨（寧可漏抓不可誤殺，既有語意）。
  failOpen,
}

/// 看門狗退哨交叉裁判（E6 核心，純函數）。
///
/// 輸入：
/// - [crossCheckEnabled]：開關（正常傳 kWatchdogLedgerCrossCheck）。
/// - [hasNewLlmEntry]：本輪開始後 ledger 有無新 LLM 條目（既有判準，呼叫端算好）。
/// - [lastRealAssistantAt]：對話最後一則「真產出」assistant 訊息時間戳；
///   本輪開始後無真產出則傳 null。
/// - [turnStartAt]：本輪開始時間。
/// - [now]：現在時間（呼叫端餵，測試可控）。
/// - [zeroOutputWindow]：零產出窗口（預設 kWatchdogZeroOutputWindow）。
///
/// 判決：
/// - 無新 LLM 條目 → 不適用退哨（呼叫端照舊走咬路徑）；本函數回 retreat
///   僅代表「交叉裁判不攔」，呼叫端仍依既有 hasNewLlm 分支決定。
/// - 有新 LLM 條目：
///   - 開關 off → retreat（HEAD 原行為）。
///   - 本輪有真產出（lastRealAssistantAt 在 turnStartAt 之後）→ retreat。
///   - 零真產出且已滿窗口 → hold（不退哨）。
/// - 任何例外 → failOpen（呼叫端照舊退哨）。
WatchdogRetreatVerdict watchdogRetreatVerdict({
  required bool crossCheckEnabled,
  required bool hasNewLlmEntry,
  required DateTime? lastRealAssistantAt,
  required DateTime turnStartAt,
  required DateTime now,
  Duration zeroOutputWindow = kWatchdogZeroOutputWindow,
}) {
  if (!hasNewLlmEntry) {
    // 沒帳＝既有「LLM 從未被呼叫」路徑，輪不到交叉裁判——照舊。
    return WatchdogRetreatVerdict.retreat;
  }
  if (!crossCheckEnabled) {
    // 逃生門：退回 HEAD 原行為（有帳即退哨）。
    return WatchdogRetreatVerdict.retreat;
  }
  final produced = lastRealAssistantAt != null &&
      lastRealAssistantAt.isAfter(turnStartAt);
  if (produced) {
    // 有帳有產出＝合法長輪（工具鏈在跑、階段泡泡有吐）→ 退哨不誤咬。
    return WatchdogRetreatVerdict.retreat;
  }
  final silent = now.difference(turnStartAt);
  if (silent >= zeroOutputWindow) {
    // 病例形態：有帳、零真產出、已滿窗口 → 不退哨，留守倒數到咬。
    return WatchdogRetreatVerdict.hold;
  }
  // 有帳、零產出但未滿窗口——回覆可能還在路上，先不咬。
  return WatchdogRetreatVerdict.retreat;
}

/// 不算「對話產出」的 assistant 訊息 kind（過程/系統訊息，非真回覆）。
///
/// - `loop_observation_chain`：Agent Loop 觀察泡泡（空轉體也會持續吐——
///   若把它算產出，病例又多一條繞過路）。
/// - `squad_error`：_appendSystemError 的紅字（看門狗自己的咬合紅字也算
///   這 kind，不算產出）。
const Set<String> kWatchdogNonOutputKinds = {
  'loop_observation_chain',
  'squad_error',
};

/// 從對話訊息時間戳清單挑出最後一則「真產出」assistant 訊息時間。
///
/// [assistantEntries]：(timestamp, metadataKind) 配對，呼叫端從
/// conversation.messages 撈 role=='assistant' 而來（順序不限）。
/// 排除 [kWatchdogNonOutputKinds] 的訊息；回傳最晚的真產出時間，沒有則 null。
DateTime? lastRealAssistantOutput(
    Iterable<(DateTime at, String? kind)> assistantEntries) {
  DateTime? latest;
  for (final (at, kind) in assistantEntries) {
    if (kind != null && kWatchdogNonOutputKinds.contains(kind)) continue;
    if (latest == null || at.isAfter(latest)) latest = at;
  }
  return latest;
}
