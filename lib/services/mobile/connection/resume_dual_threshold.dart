// 回前台雙閾值（Resume dual-threshold）——純函數抽屜
// [2026-12-26 斷線刀②] 借鑑 OpenCode 2.0 machine.rs:297-320：
// App 回前景時依「離場時長（gap）」分級，取代盲打：
//
//   gap <  3s      → none       什麼都不做（切個通知列回來，線多半還活著）
//   3s ≤ gap < 20s → probe      先 1.5s HTTP probe；探得通不殺、探不通才砍
//   gap ≥ 20s      → reconnect  直接砍流重連（NAT/UDP 表早過期，probe 也省）
//
// 設計鐵則：
//   - 純函數：gap 判級與 probe 後決策都不碰 Timer/網路/UI；掛點在
//     mobile_home_screen.dart 的 didChangeAppLifecycleState。
//   - 邊界含否：3s 屬 probe（下界含）、20s 屬 reconnect（上界含）——與
//     OpenCode 規格「3–20s 先 probe、≥20s 砍流」一致，由單測鎖死。
//   - 負 gap（時鐘回撥／日光節約）→ none——保守不擾動健康線。

/// 回前台時要採取的動作。
sealed class ResumeAction {
  const ResumeAction();

  /// 什麼都不做。
  const factory ResumeAction.none() = ResumeNone;

  /// 先 probe，探不通才砍。
  const factory ResumeAction.probe() = ResumeProbe;

  /// 直接砍流重連。
  const factory ResumeAction.reconnect() = ResumeReconnect;
}

class ResumeNone extends ResumeAction {
  const ResumeNone();
  @override
  bool operator ==(Object other) => other is ResumeNone;
  @override
  int get hashCode => (ResumeNone).hashCode;
}

class ResumeProbe extends ResumeAction {
  const ResumeProbe();
  @override
  bool operator ==(Object other) => other is ResumeProbe;
  @override
  int get hashCode => (ResumeProbe).hashCode;
}

class ResumeReconnect extends ResumeAction {
  const ResumeReconnect();
  @override
  bool operator ==(Object other) => other is ResumeReconnect;
  @override
  int get hashCode => (ResumeReconnect).hashCode;
}

/// 下閾值：離場 ≥ 3s 才值得 probe（OpenCode 實測值）。
const Duration kResumeProbeThreshold = Duration(seconds: 3);

/// 上閾值：離場 ≥ 20s 直接砍流重連（OpenCode 實測值）。
const Duration kResumeReconnectThreshold = Duration(seconds: 20);

/// 依離場時長判級。
ResumeAction classifyResumeGap(Duration gap) {
  if (gap < kResumeProbeThreshold) return const ResumeAction.none();
  if (gap < kResumeReconnectThreshold) return const ResumeAction.probe();
  return const ResumeAction.reconnect();
}

/// 是否需要先 probe（只有 probe 帶）。
bool shouldProbeBeforeResume(ResumeAction action) => action is ResumeProbe;

/// probe 結果 → 最終動作。
///
/// probe 帶探得通 → none（健康線保留，不 bootstrap）；探不通 → reconnect。
/// 其他帶原樣回傳（none 不 probe、reconnect 不 probe）。
ResumeAction decideAfterResumeProbe(ResumeAction action,
    {required bool probeAlive}) {
  if (action is ResumeProbe) {
    return probeAlive ? const ResumeAction.none() : const ResumeAction.reconnect();
  }
  return action;
}
