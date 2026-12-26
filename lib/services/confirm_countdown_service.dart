// [confirm 倒數膠囊 2026-12-22] 危險指令「人臉確認閘」＋沉默＝拒絕
//
// 病例動機：危險指令的確認框（D002）會永遠等——使用者沒看到＝永遠掛著，
// Agent 卡在 onToolConfirmation 的 await 上，對話流也沒有任何記錄。
//
// 規格（借鑑 Freefall「沉默即拒絕」）：
// - AgentLoop 判定高風險工具 → 開始倒數（預設 30s）→ UI 膠囊顯示摘要＋倒數條。
// - 使用者點「准許」→ 放行；點「拒絕」→ 走既有拒絕路徑。
// - **沉默＝拒絕**：倒數歸零自動 deny，並把拒絕寫進對話流一筆系統級記錄
//   （讓 Agent 與歷史都知道被拒），工具呼回 failure 循既有拒絕路徑。
// - 不彈窗、不搶 focus：膠囊錨定在對話運行狀態燈同側（狀態詞表 waiting 態
//   「等待你」的視覺延伸，見 companion_state_lexicon）。
//
// 架構（比照 escape_safety_service 單例＋測試接縫先例）：
// - 本服務是 pendingConfirm 的真相源；UI（ConfirmCountdownCapsule）訂閱之。
// - 倒數時長集中在 [defaultConfirmTimeout] 一處（未來可做成設定）。
// - 對話流寫入走 ConversationStore.save 既有咽喉（比照 appendLocalSystemMessage
//   先例：assistant 訊息＋metadata 標記），不另開真相源。
// - chat_controller 零動（凍結區）：橋接只在 UI 層（面板/桌面的
//   onToolConfirmation 掛點包一層 askWithCountdown）。
//
// [測試接縫] clockOverride/messageAppenderOverride 讓純 Dart 測試免真等、
// 免 SharedPreferences（比照 escape_safety_service storeOverride 先例）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/conversation.dart';
import 'agent_loop/agent_safety.dart';
import 'conversation_store.dart';

/// 倒數預設時長——集中此處定義（未來可做成設定頁選項）。
const Duration confirmCountdownDefaultTimeout = Duration(seconds: 30);

/// 掛號中的確認請求。
class PendingConfirmRequest {
  final String id;
  final String toolName;
  final Map<String, dynamic> args;

  /// 綁定的對話 id（寫系統記錄 + waiting 態燈的歸屬）。null＝無法歸屬，
  /// 超時仍 deny，只是不寫對話流。
  final String? conversationId;
  final DateTime startedAt;
  final Duration timeout;
  final DateTime deadline;
  final bool isDestructive;

  PendingConfirmRequest({
    required this.id,
    required this.toolName,
    required this.args,
    required this.conversationId,
    required this.startedAt,
    required this.timeout,
    required this.isDestructive,
  }) : deadline = startedAt.add(timeout);

  /// 一行摘要（工具名＋參數截斷）。
  String get summary {
    final firstArg = args.entries
        .map((e) => '${e.key}: ${e.value}')
        .join('，');
    final clipped =
        firstArg.length > 60 ? '${firstArg.substring(0, 60)}…' : firstArg;
    final base = clipped.isEmpty ? toolName : '$toolName（$clipped）';
    return isDestructive ? '$base ⚠️不可逆' : base;
  }
}

/// 一筆確認的最終判決（給 UI 顯示歷史/測試斷言用）。
enum ConfirmCountdownOutcome { allowed, denied, timedOut }

class ConfirmCountdownService extends ChangeNotifier {
  ConfirmCountdownService._();

  static final ConfirmCountdownService instance = ConfirmCountdownService._();

  /// [測試接縫] 假時鐘（超時判定與剩餘時間都問它）。
  @visibleForTesting
  DateTime Function()? clockOverride;

  /// [測試接縫] 系統記錄寫入覆寫（跳過 SharedPreferences/檔案系統）。
  @visibleForTesting
  static void Function(String conversationId, String content,
      Map<String, dynamic> metadata)? messageAppenderOverride;

  static const Duration _defaultTimeout = confirmCountdownDefaultTimeout;

  final Map<String, PendingConfirmRequest> _pending = {};
  final Map<String, Completer<bool>> _completers = {};
  final Map<String, PendingConfirmRequest> _history = {};
  /// 最近一次「沉默超時自動拒絕」的工具名與時間（agent_loop 端組拒絕措辭用，
  /// 5 秒窗口內有效——只有剛發生超時的確認才會趕上 toolResult 組裝）。
  (String toolName, DateTime at)? _lastSilentTimeout;
  Timer? _ticker;

  DateTime get _now => (clockOverride ?? DateTime.now)();

  /// 某對話目前掛號中的確認（UI 顯示膠囊 + waiting 態的真相查詢）。
  PendingConfirmRequest? pendingOf(String? conversationId) {
    if (conversationId == null) return null;
    for (final r in _pending.values) {
      if (r.conversationId == conversationId) return r;
    }
    return null;
  }

  /// 最近一筆已判決的確認（膠囊顯示結果簡短回饋用）。
  PendingConfirmRequest? lastResolvedOf(String? conversationId) {
    if (conversationId == null) return null;
    PendingConfirmRequest? latest;
    for (final r in _history.values) {
      if (r.conversationId == conversationId &&
          (latest == null || r.startedAt.isAfter(latest.startedAt))) {
        latest = r;
      }
    }
    return latest;
  }

  /// 目前有任何掛號中確認（全域語意）。
  bool get hasPending => _pending.isNotEmpty;

  /// 目前執行中 AgentLoop 歸屬的對話 id（供確認橋接在 callback 未帶
  /// conversationId 時歸屬用——run() 開始時寫入，比照 _currentTurnId 先例）。
  String? get currentLoopConversationId => _loopConversationId;
  String? _loopConversationId;

  /// AgentLoop 進出鉤（UI 層橋接設定）：run() 開始/結束時登記對話歸屬。
  static void Function(String? conversationId)? loopConversationHook;

  /// 由 AgentLoop 端呼叫（比照 _currentTurnId 先例的靜態接縫）——
  /// 登記當前跑的對話，供確認橋接歸屬 waiting 態。
  static void noteLoopConversation(String? conversationId) {
    instance._loopConversationId = conversationId;
    loopConversationHook?.call(conversationId);
  }

  /// 開始一筆確認倒數，回傳 completer：true=准許、false=拒絕（含超時）。
  /// 同步 notifyListeners（膠囊即時出現）。
  Future<bool> begin({
    required String toolName,
    required Map<String, dynamic> args,
    String? conversationId,
    Duration? timeout,
    bool isDestructive = false,
    String? id,
  }) {
    final effTimeout = timeout ?? _defaultTimeout;
    final req = PendingConfirmRequest(
      id: id ??
          'confirm-${_now.microsecondsSinceEpoch}-${_pending.length + _history.length}',
      toolName: toolName,
      args: args,
      conversationId: conversationId,
      startedAt: _now,
      timeout: effTimeout,
      isDestructive: isDestructive,
    );
    final completer = Completer<bool>();
    _pending[req.id] = req;
    _completers[req.id] = completer;
    _ensureTicker();
    notifyListeners();
    return completer.future;
  }

  /// 使用者准許。
  void resolve(String id) => _settle(id, allowed: true, timedOut: false);

  /// 使用者拒絕。
  void reject(String id) => _settle(id, allowed: false, timedOut: false);

  /// 超時自動拒絕（沉默＝拒絕鐵則）＋對話流系統級記錄。
  void expire(String id) => _settle(id, allowed: false, timedOut: true);

  void _settle(String id, {required bool allowed, required bool timedOut}) {
    final req = _pending.remove(id);
    final completer = _completers.remove(id);
    if (req == null || completer == null) return;
    _history[id] = req;
    if (_history.length > 32) {
      // 只留最近 32 筆（lastResolvedOf 用，不需要全自動歷史）
      final oldest = _history.values
          .reduce((a, b) => a.startedAt.isBefore(b.startedAt) ? a : b);
      _history.remove(oldest.id);
    }
    if (timedOut) {
      _lastSilentTimeout = (req.toolName, _now);
      _appendTimeoutSystemRecord(req);
    }
    if (!completer.isCompleted) completer.complete(allowed);
    if (_pending.isEmpty) _ticker?.cancel();
    notifyListeners();
    debugPrint(
        '[ConfirmCountdown] ${req.toolName} → ${timedOut ? '超時自動拒絕' : (allowed ? '准許' : '拒絕')}');
  }

  /// 某工具剛發生「沉默超時自動拒絕」與否（5 秒窗口，agent_loop 端拒絕措辭用）。
  bool wasSilentlyTimedOut(String toolName) {
    final t = _lastSilentTimeout;
    if (t == null || t.$1 != toolName) return false;
    return _now.difference(t.$2).inSeconds <= 5;
  }

  /// 秒數顯示用（膠囊倒數條）。
  Duration remainingOf(PendingConfirmRequest req) {
    final left = req.deadline.difference(_now);
    return left.isNegative ? Duration.zero : left;
  }

  void _ensureTicker() {
    // 1 秒一跳——膠囊倒數條刷新由 widget 自跑 AnimatedBuilder/Timer，
    // 本 ticker 只負責「歸零自動 deny」的確定性判定（時效判定在 _checkExpired）。
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _checkExpired());
  }

  void _checkExpired() {
    if (_pending.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    final now = _now;
    for (final req in _pending.values.toList()) {
      if (!now.isBefore(req.deadline)) expire(req.id);
    }
  }

  /// 超時拒絕寫進對話流一筆系統級記錄（讓 Agent 與歷史都知道被拒）。
  /// 走 ConversationStore.save 既有咽喉（比照 appendLocalSystemMessage 先例），
  /// 不另開真相源。fail-open：寫檔異常不影響 deny 本身（工具呼回拒絕照發）。
  void _appendTimeoutSystemRecord(PendingConfirmRequest req) {
    final convId = req.conversationId;
    if (convId == null) {
      debugPrint('[ConfirmCountdown] ⚠️ 超時拒絕無法歸屬對話，僅工具層拒絕');
      return;
    }
    final content =
        '⏳ ${req.summary} 的確認請求倒數結束，使用者未回應——依「沉默＝拒絕」自動拒絕，未執行。';
    if (messageAppenderOverride != null) {
      messageAppenderOverride!(
          convId, content, {'kind': 'confirm_timeout_denied', 'tool': req.toolName});
      return;
    }
    unawaited(_writeSystemMessage(convId, content,
        {'kind': 'confirm_timeout_denied', 'tool': req.toolName}));
  }

  Future<void> _writeSystemMessage(String convId, String content,
      Map<String, dynamic> metadata) async {
    try {
      final all = await ConversationStore.getAll();
      final conv = all.where((c) => c.id == convId).firstOrNull;
      if (conv == null) {
        debugPrint('[ConfirmCountdown] 對話 $convId 已不存在，跳過系統記錄');
        return;
      }
      await ConversationStore.save(conv.copyWith(messages: [
        ...conv.messages,
        Message(
          id: '${DateTime.now().millisecondsSinceEpoch}',
          role: 'assistant',
          content: content,
          timestamp: DateTime.now(),
          metadata: metadata,
        ),
      ]));
    } catch (e) {
      debugPrint('[ConfirmCountdown] 系統記錄寫入失敗（不影響 deny）: $e');
    }
  }

  @visibleForTesting
  void resetForTest() {
    for (final c in _completers.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _ticker?.cancel();
    _ticker = null;
    _pending.clear();
    _completers.clear();
    _history.clear();
    clockOverride = null;
  }
}

/// [confirm 橋接 2026-12-22] UI 層 onToolConfirmation 掛點的倒數包裝：
/// 需確認工具 → 掛膠囊倒數（沉默＝拒絕）；膠囊沒人看（headless/無對話）時
/// fallback 既有 D002 彈窗。回傳 true=放行、false=拒絕（含超時）。
///
/// 拒絕對 Agent 的措辭沿用既有「使用者拒絕了此操作」語意（agent_loop
/// 端 toolResult.failure），超時則多一句「未回應·沉默視為拒絕」。
Future<bool> askWithCountdown({
  required String toolName,
  required Map<String, dynamic> args,
  String? conversationId,
  required Future<bool> Function() legacyDialog,
}) async {
  final needs = AgentSafetyConstraints.needsToolConfirmation(toolName, args);
  if (!needs) return true;
  final convId = conversationId ??
      ConfirmCountdownService.instance.currentLoopConversationId;
  // 無法歸屬對話（理論上 loop 都在對話裡跑，防呆）→ 走舊彈窗，不裸放行
  if (convId == null) return legacyDialog();
  final destructive =
      AgentSafetyConstraints.isToolDestructive(toolName, args);
  return ConfirmCountdownService.instance.begin(
    toolName: toolName,
    args: args,
    conversationId: convId,
    isDestructive: destructive,
  );
}
