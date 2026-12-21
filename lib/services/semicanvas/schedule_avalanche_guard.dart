// schedule_avalanche_guard.dart
// [OPTIMIZE W4 首刀 2026-11-24] 排程防雪崩純判定層
//
// 移植藍本：/tmp/omb_recon/report.md §2（OpenMausBot server/routines.ts
// 1055–1073 + routine-skips.ts 25–56 + routine-bounds.ts 78–83）。
// 語義鐵則（R1 陷阱）：
// - skip = 「不建立 run、記一筆合併計數」——不是建立 run 再 cancel。
// - 同一原因的重複跳過共用一行（count+1），不是每輪一行（170 分鐘被堵
//   33 次 → 一行 count:33，不是 33 行）。
// - 計時用單調時鐘（Stopwatch 天然免疫睡眠/時鐘跳動），只累計工作時間。
// - 補跑語義：睡眠/被殺期間錯過的 occurrence，醒來只補跑最近一次，
//   更早的直接作廢（記 superseded 計數）——傾瀉補跑是雪崩直接來源。
//
// 本檔全部為純函數/純狀態類別：零 UI、零 IO、零模型依賴，可直接單元測試。
// 副作用（落盤/通知）由呼叫端（ScheduleEngine → AppScheduleEngine）執行。

/// 單調工作時鐘——對應 OpenMausBot 的 RunClock（work/rest 增量累計）。
///
/// Dart [Stopwatch] 基於單調時鐘源，睡眠/系統時鐘調整不誤計。
/// run 進出「等待」態時 [pause]/[resume]（等待不計入工作時間——
/// 永不因等待而殺 run，對應 routine-bounds.ts 的 waiting 不計）。
class RunClock {
  final Stopwatch _sw = Stopwatch()..start();

  /// 暫停期間累計的休息時間（不計入工作時間）
  Duration _restAccum = Duration.zero;

  /// pause 起點的 _sw.elapsed（pause 到 resume 之間的時間要永久排除）
  Duration? _pausedFromSw;

  /// 已累計的實際工作時間（單調、免疫睡眠/時鐘跳動）
  Duration get workElapsed {
    final pausedSpan =
        _pausedFromSw == null ? Duration.zero : _sw.elapsed - _pausedFromSw!;
    return _sw.elapsed - _restAccum - pausedSpan;
  }

  RunClock();

  /// 進入等待態（如 awaiting_confirmation）——暫停計時
  void pause() {
    if (_pausedFromSw != null) return;
    _pausedFromSw = _sw.elapsed;
  }

  /// 離開等待態——恢復計時（暫停段永久排除出工作時間）
  void resume() {
    if (_pausedFromSw == null) return;
    _restAccum += _sw.elapsed - _pausedFromSw!;
    _pausedFromSw = null;
  }

  void stop() => _sw.stop();
}

/// 全域預設 run limit（對應 packages/phone-protocol 的 180 分鐘預設）
const Duration kDefaultRunLimit = Duration(minutes: 180);

/// run 是否超過工作時間上限——對應 routine-bounds.ts:78–83 runOverLimit。
///
/// [timeoutMinutes] 為 run 自訂上限（排程節點 params.timeoutMinutes，
/// 0/null = 未設定 → 用全域預設 [fallback]）。只計 running 工作時間。
bool runOverLimit(RunClock clock, int? timeoutMinutes,
    {Duration fallback = kDefaultRunLimit}) {
  final limit =
      (timeoutMinutes != null && timeoutMinutes > 0) ? Duration(minutes: timeoutMinutes) : fallback;
  return clock.workElapsed > limit;
}

/// skip 原因碼——對應 routines.ts 的 stillWaiting / stillRunning / notStarted
enum SkipCauseKind {
  /// 前一 run 還在執行中（最常見：短排程卡在長 run 後面）
  stillRunning,

  /// 前一 run 在等待（等待不計工作時間，但仍擋新觸發）
  stillWaiting,

  /// 喚醒補跑時更早的錯過 occurrence——直接作廢不補跑（superseded）
  superseded,
}

/// 合併計數的單行 skip 帳——對應 routine-skips.ts:9–19 的 RoutineSkips 結構。
class SkipLedgerEntry {
  /// 同因跳過累計次數（合併計數的核心：33 次跳過 = 本物件 count=33 = 1 行）
  int count;
  final DateTime firstAt;
  DateTime lastAt;
  final SkipCauseKind cause;

  /// 擋路的 run 標識（OpenMausBot 的 behind；本地記錄 run 的 fire 標記）
  String? behind;

  /// 是否已打擾過主人（通知節流：每個 cause 只 push 一次，之後靜默計數）
  bool told;

  SkipLedgerEntry({
    required this.count,
    required this.firstAt,
    required this.lastAt,
    required this.cause,
    this.behind,
    this.told = false,
  });

  /// 人類可讀單行（可見日誌用——禁止沉默 skip）
  String describe(String nodeId) {
    final why = switch (cause) {
      SkipCauseKind.stillRunning => '前一次執行還在跑',
      SkipCauseKind.stillWaiting => '前一次執行等待中',
      SkipCauseKind.superseded => '錯過的排程已過期（作廢不補舊帳）',
    };
    return '[$nodeId] 跳過排程 $count 次：$why'
        '${behind != null ? '（擋路: $behind）' : ''}'
        '（第一次 ${firstAt.toIso8601String()}，最近 ${lastAt.toIso8601String()}）';
  }
}

/// 同因跳過合併計數帳本——對應 routine-skips.ts:39–56 recordSkip。
///
/// 語義：同 nodeId + 同 cause（且同 behind）的重複跳過**不新增行**，
/// 只在既有行上 count+1、lastAt 取 max。不同 cause → 新行。
class SkipLedger {
  final Map<String, SkipLedgerEntry> _byNode = {};

  /// 記錄一次跳過。回傳 (帳本行, 是否首次通知)。
  ///
  /// 首次通知規則（OpenMausBot 通知節流）：每個 cause 只打擾一次
  /// （told 旗標入檔）；之後靜默計數（但日誌每行仍是合併後的單行）。
  ({SkipLedgerEntry entry, bool firstNotice}) record(
    String nodeId,
    SkipCauseKind cause,
    DateTime now, {
    String? behind,
  }) {
    final existing = _byNode[nodeId];
    if (existing != null && existing.cause == cause) {
      // 同因重複跳過 → 合併計數到單一行（不新增行）
      existing.count += 1;
      if (now.isAfter(existing.lastAt)) existing.lastAt = now;
      if (behind != null) existing.behind = behind;
      return (entry: existing, firstNotice: false);
    }
    // 新 cause（或首次）→ 新行；覆蓋舊行（同節點同時只有一行有效帳）
    final entry = SkipLedgerEntry(
        count: 1, firstAt: now, lastAt: now, cause: cause, behind: behind);
    _byNode[nodeId] = entry;
    return (entry: entry, firstNotice: true);
  }

  /// 標記「已打擾過」（通知發出後呼叫，之後同因跳過靜默計數）
  void markTold(String nodeId) => _byNode[nodeId]?.told = true;

  SkipLedgerEntry? entryOf(String nodeId) => _byNode[nodeId];

  /// 前一次 run 已結束 → 清帳（下輪恢復正常，不帶舊帳）
  void clear(String nodeId) => _byNode.remove(nodeId);

  void clearAll() => _byNode.clear();
}

/// 錯過的排程 occurrence 判定——喚醒補跑語義（任務第 4 項）。
///
/// App 被殺/睡眠期間錯過的 occurrence（[occurrenceAt] 逐分鐘可判定）：
/// - 補跑窗（預設 6 小時）內的最近一個 occurrence → [catchUp]=true，
///   醒來補跑一次（對應報告 §2c-5：醒來只補跑最近一次，不傾瀉）。
/// - 其餘錯過的（窗外的、或窗內較舊的）全部 superseded——作廢不補舊帳，
///   呼叫端把它記進 SkipLedger（cause: superseded，合併計數單行）。
({bool catchUp, int supersededCount}) missedOccurrences(
  bool Function(DateTime t) occurrenceAt,
  DateTime lastCheck,
  DateTime now, {
  Duration catchUpWindow = const Duration(hours: 6),
}) {
  if (!now.isAfter(lastCheck)) {
    return (catchUp: false, supersededCount: 0);
  }
  // 掃描起點鉗制在補跑窗（跨週 gap 不逐分鐘掃上百萬次）。windowStart
  // 之前是否錯過無法精數（排程形態不明）→ 保守計 1 筆合併 superseded，
  // 實際跨度由單行帳的 firstAt/lastAt 呈現。
  // 補跑目標恆為「最近一個錯過的 occurrence」：它在 now 之前、且在
  // max(lastCheck, windowStart) 起的掃描區內 → 窗內有錯過就補跑一次。
  final windowStart = now.subtract(catchUpWindow);
  final scanFrom = lastCheck.isBefore(windowStart) ? windowStart : lastCheck;
  var inWindow = 0;
  var t = DateTime(scanFrom.year, scanFrom.month, scanFrom.day,
          scanFrom.hour, scanFrom.minute)
      .add(const Duration(minutes: 1)); // 當下的 occurrence 已處理過
  while (t.isBefore(now)) {
    if (occurrenceAt(t)) inWindow++;
    t = t.add(const Duration(minutes: 1));
  }
  final olderThanWindow = lastCheck.isBefore(windowStart) ? 1 : 0;
  final total = inWindow + olderThanWindow;
  if (total == 0) return (catchUp: false, supersededCount: 0);
  return (
    catchUp: inWindow > 0,
    // 只補跑最近一個錯過的；其余（窗內較舊＋窗外保守計 1）作廢
    supersededCount: total - (inWindow > 0 ? 1 : 0),
  );
}
