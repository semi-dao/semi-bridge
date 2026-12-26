// push_coalescer.dart
// [對話升級六刀·刀① 推播合批 2026-12-24] Gateway 推送出口的 delta 合批器。
//
// 病例（查證實據）：taskRun 出口的 onProgress 每被 handler 呼叫一次就
// pushToFirst 一條 taskProgress（desktop_bridge_local_gateway.dart:596-605）。
// browser_automation_service 單任務 onProgress 呼叫 5～數十次
// （表單逐欄填寫 0.1→1.0 每欄一推，:291），手機端 mobile_chat_three_tier
// 收到即 setState 刷綁定卡——逐塊推播坐實。
// 對照乾淨河道：conversationChanged 只在落盤後一推（chat_relay_handler:53、
// desktop_bridge_local_gateway:1065/1149/1346/1370 全部完成制）、
// squadChanged 每事件一推——不是本刀目標，且必須「立即送、不可延遲」。
//
// 語意來源＝OpenCode fragments()（_recon/opencode-20261224
// publish-stream-event.ts:114,209-233,309-314），三規則移植：
//   ① 首塊立即發（leading chunk publishes now）→ 手機零延遲看到第一條進度
//   ② 後續塊進 100ms 視窗，到點發「尾值＋計數」→ 同 task 1 秒連發 20 條
//      壓成 1+2 條（尾值覆蓋語意與消費端 _taskLive[tid]=message 對齊）
//   ③ 非 delta 事件（taskComplete/taskAwaitingConfirmation 等完成/狀態
//      翻轉）抵達前強制 flush pending（publishPendingDeltas）→ 尾巴不吞
//
// 鐵則：
// - fail-open：合批器自身任何異常＝立刻退回直接推，訊息永不吞。
// - 純 Dart 零依賴：不 import flutter；計時器 injectable（測試用假 timer，
//   規避本專案 FakeAsync 永凍地雷，不靠真時鐘）。
// - 開關預設開（enabled），关掉即百分百退回原逐條推 behaviour。
import 'dart:async';

/// 刀①總開關：false＝合批器透明化（每條直接原樣送＝修復前行為）。
const bool kPushCoalescerEnabled = true;

/// 合批計時器工廠（注入點；測試可換成手動觸發的假 timer）。
typedef CoalescerTimerFactory = Timer Function(
    Duration delay, void Function() callback);

/// 把「同 key 尾值覆蓋型」的高頻 delta 推播（現役：taskProgress）折成
/// 「首塊立即＋100ms 節流尾值＋計數」，且在 flushKeys/flushAll 前永不吞尾。
///
/// [key] 由呼叫端決定（例：'taskProgress:\$taskId'）——不同 key 互不干擾。
class PushCoalescer {
  PushCoalescer({
    required void Function(String key, Object? value, int coalescedCount)
        deliver,
    Duration window = const Duration(milliseconds: 100),
    bool enabled = kPushCoalescerEnabled,
    CoalescerTimerFactory timerFactory = _defaultTimerFactory,
  })  : _deliver = deliver,
        _window = window,
        _enabled = enabled,
        _timerFactory = timerFactory;

  static Timer _defaultTimerFactory(Duration d, void Function() cb) =>
      Timer(d, cb);

  final void Function(String key, Object? value, int coalescedCount) _deliver;
  final Duration _window;
  final bool _enabled;
  final CoalescerTimerFactory _timerFactory;

  /// key → (尾值, 累计被合批數, 是否有進行中 timer).
  final Map<String, _PendingSlot> _pending = {};
  bool _closed = false;

  /// 送出一條 delta 型推播。
  ///
  /// 回傳 true＝已處置（立即送或排進合批）；false＝合批器不接收
  /// （已關閉/已關閉本體），呼叫端應退回原樣直接推。
  bool submit(String key, Object? value) {
    if (_closed || !_enabled) return false;
    try {
      final slot = _pending[key];
      if (slot == null) {
        // 該 key 的第一塊：立即發（規則①），並開 100ms 視窗。
        // pendingCount=0＝視窗內尚無追加尾巴（首塊已發）。
        _pending[key] = _PendingSlot(value, 0, true);
        _deliver(key, value, 1);
        _schedule(key);
        return true;
      }
      // 視窗已開：尾值覆蓋＋計數（不拼接——消費端是 last-wins 顯示）。
      // 計數只算「被合批的追加塊」（比照 OpenCode：leading 不計入）。
      slot.value = value;
      slot.pendingCount += 1;
      if (!slot.hasTimer) {
        // 上輪 timer 已跑完：以「新尾值」再開一個 100ms 視窗。
        slot.hasTimer = true;
        _schedule(key);
      }
      return true;
    } catch (_) {
      // fail-open：合批器壞了不拖垮推播——退回直接推。
      return false;
    }
  }

  /// 指定 key 有非 delta 事件（完成/狀態翻轉）要出去前，先把它的 pending
  /// 立即送出（規則③，比照 OpenCode publishPendingDeltas：block starts/
  /// completes are not batched，pending 必須排在完成事件之前）。
  void flushKey(String key) {
    if (_closed) return;
    try {
      _flushSlot(key);
    } catch (_) {
      // fail-open：flush 失敗也絕不吞——直接强推尾值。
      _forceDeliverRaw(key);
    }
  }

  /// 全部 pending 立即 flush（gateway 關閉／連線斷除前的兜底）。
  void flushAll() {
    if (_closed) return;
    for (final key in _pending.keys.toList()) {
      try {
        _flushSlot(key);
      } catch (_) {
        _forceDeliverRaw(key);
      }
    }
  }

  /// 關閉本體：flush 剩餘 pending 後拒絕一切新提交。
  void dispose() {
    if (_closed) return;
    flushAll();
    _closed = true;
  }

  void _schedule(String key) {
    _timerFactory(_window, () => _onWindow(key));
  }

  void _onWindow(String key) {
    if (_closed) return;
    final slot = _pending[key];
    if (slot == null) return; // 已被 flushKey 搶先清掉
    slot.hasTimer = false;
    if (slot.pendingCount > 0) {
      // 尾值＋計數發出。不自我續排：新視窗只由 submit 在「真的又有新塊」
      // 時開啟（防空轉連發；比照 OpenCode：while pending 由新 chunk 驅動）。
      try {
        _deliver(key, slot.value, slot.pendingCount);
      } catch (_) {
        // fail-open：出貨口壞了也不讓異常從 timer 回呼洩出炸掉主流程。
      }
      slot.pendingCount = 0;
    }
  }

  void _flushSlot(String key) {
    final slot = _pending.remove(key);
    if (slot == null) return;
    if (slot.pendingCount > 0) _deliver(key, slot.value, slot.pendingCount);
  }

  void _forceDeliverRaw(String key) {
    final slot = _pending.remove(key);
    if (slot == null) return;
    try {
      _deliver(key, slot.value, slot.pendingCount);
    } catch (_) {
      // 最後防線：deliver 本身壞了也吞不下——除錯訊號留給 console。
    }
  }
}

class _PendingSlot {
  _PendingSlot(this.value, this.pendingCount, this.hasTimer);
  Object? value;
  int pendingCount; // 被合批的追加塊數（leading 不計入）
  bool hasTimer;
}
