/// [Esc 安全機制 2026-12-22 Blue 拍板] Esc 按鍵的純邏輯狀態機
///
/// 規格（借鑑 Freefall 的 Esc 全停設計，改成三態）：
/// - Agent 執行中：Esc ×1 → 暫停（暫停點＝下一輪 loop 邊界，in-flight
///   LLM call 跑完該輪不再續）。
/// - 暫停中：Esc ×1 → 繼續。
/// - 任何時刻：連按兩下 Esc（間隔 < [_doubleEscWindow]）→ 全停
///   （＝stopAgent 語意：取消＋熄燈）。
/// - 沒有 agent 在跑時 Esc 完全放行（none）——鐵則：閒置時 Esc 必須
///   維持既有行為（關彈窗等），本狀態機只在「有 agent 在跑」時才改寫 Esc。
///
/// 設計（比照 intent_ack_gate.dart 純函數偵測器先例）：
/// - 零 Flutter／IO import，可完全單元測：輸入 (eventTime, isAgentRunning,
///   isPaused)，輸出 none|pause|resume|killAll。
/// - 時鐘由呼叫端注入（eventTime 參數），本檔絕不呼叫 DateTime.now()。
/// - 全停後（[_killedConversationId]）該對話的後續 Esc 一律放行，
///   直到該對話重新開始運行（isAgentRunning 出現 false→true 邊緣）——
///   防「全停後連按」在熄燈視窗內被二次解讀。
library;

/// Esc 按下一拍的決策結論。
enum EscapeDecision {
  /// 放行——事件照常 propagate（閒置／非本機制語意的 Esc）。
  pass,

  /// 暫停——下一輪 loop 邊界暫停（不殺 in-flight 請求）。
  pause,

  /// 繼續——從暫停態resume。
  resume,

  /// 全停——對所有運行中對話呼叫 registerStop 回調（現有 stopAgent 語意）。
  killAll,
}

/// Esc 安全機制狀態機（純邏輯、零依賴）。
class EscapeKillSwitch {
  EscapeKillSwitch({this.doubleEscWindow = const Duration(milliseconds: 1000)});

  /// 連按視窗——兩次 Esc 間隔 < 本值＝全停（1.0s 常數，Blue 拍板）。
  final Duration doubleEscWindow;

  /// 最近一次 Esc 時刻——連按配對用（<1.0s 即視為同一次連按的第二下，
  /// 全停優先於暫停/繼續的單擊語意）。
  DateTime? _lastEscAt;

  /// 被本機制全停過的對話 id——其後續 Esc 放行直到重新運行。
  String? _killedConversationId;

  /// 上一拍的 isAgentRunning（偵測「重新開始運行」邊緣用）。
  bool _wasRunning = false;

  /// 一拍的輸入。[conversationId] 選填——供「全停後放行」的对话級记忆；
  /// 不帶時退化為全域語意（kill 後 idle 的 Esc 照樣放行）。
  EscapeDecision onEscape({
    required DateTime eventTime,
    required bool isAgentRunning,
    required bool isPaused,
    String? conversationId,
  }) {
    // ── 閒置態（沒有 agent 在跑）──
    if (!isAgentRunning) {
      _wasRunning = false;
      // 全停收尾（running→false）清掉連按記憶——下一段運行的第一下 Esc
      // 從乾淨的 idle 態開始，不會跟上一段的最後一按誤配對。
      _lastEscAt = null;
      // 鐵則：閒置時 Esc 完全放行。
      return EscapeDecision.pass;
    }

    // ── 運行態 ──
    // 全停後的同一對話還沒熄燈（stop 收尾有延遲）→ 後續 Esc 一律放行，
    // 直到看到「熄燈拍（running=false）」或「重新開始運行邊緣」才解除。
    if (_killedConversationId != null && !_wasRunning) {
      _killedConversationId = null; // 熄燈後的第一個運行拍→重新武裝
    }
    if (conversationId != null && conversationId == _killedConversationId) {
      return EscapeDecision.pass;
    }
    _wasRunning = true;

    // 「同一次連按」的判別：距上一次 Esc < 1.0s 即為連按第二下→全停。
    // 單一時間戳記即可——單擊路徑（pause/resume）也會刷新它，故
    // 「先暫停（或繼續）後立即再按」同樣落在配對視窗內（killAll 優先）。
    final prev = _lastEscAt;
    final isDoubleTap =
        prev != null && eventTime.difference(prev) < doubleEscWindow;

    if (isDoubleTap) {
      // 連按兩下（間隔 <1.0s）→ 全停。
      _lastEscAt = eventTime;
      _killedConversationId = conversationId;
      return EscapeDecision.killAll;
    }

    // 單擊（含 >1.0s 的第二下——暫停→繼續的 toggle 語意）
    _lastEscAt = eventTime;
    if (isPaused) return EscapeDecision.resume;
    return EscapeDecision.pause;
  }

  /// 測試／狀態重置用。
  void reset() {
    _lastEscAt = null;
    _killedConversationId = null;
    _wasRunning = false;
  }
}
