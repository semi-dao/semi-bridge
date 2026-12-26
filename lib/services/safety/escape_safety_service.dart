// [Esc 安全機制 2026-12-22 Blue 拍板] Esc 全域監聽＋動作執行服務
//
// 規格（借鑑 Freefall Esc 全停，改三態）：
// - Agent 執行中：Esc ×1 → 暫停（暫停點＝下一輪 loop 邊界）。
// - 暫停中：Esc ×1 → 繼續。
// - 任何時刻：連按兩下（間隔 <1.0s）→ 全停（＝現有 stopAgent 語意：
//   對所有運行中對話呼叫 ConversationActivityStore.registerStop 回調）。
// - 沒有 agent 在跑時 Esc 完全放行（鐵則：閒置 Esc 維持既有行為）。
//
// 架構（比照 voice_typing_hotkey.dart 單例＋持久化模式，企圖最小侵入）：
// - 決策純邏輯在 escape_killswitch.dart（零 Flutter，單元測全覆蓋）；
//   本服務只做接線：全域狀態查詢（ConversationActivityStore）→
//   狀態機 → 動作（pause/resume 打 AgentLoop 全域閘門；killAll 走
//   store.requestStop 逐對話直擊）。
// - 掛載點＝根 Shortcuts 層（BridgeShortcuts 內 EscapeSafetyWatcher）。
//   不用 hotkey_manager system scope：HotKeyManager.init 未初始化時
//   呼叫會拋（本 App 未全域 init），且 Esc 屬特殊鍵、全域 grab 會踩到
//   其他 App 的 Esc 語意——故走 app-level focus 路徑（Shortcuts 層），
//   App 在焦點時生效，符合「自己的 agent 自己停」的邊界。
// - 暫停的實作點在 AgentLoop 全域閘門（agent_loop.dart paused 旗標），
//   零動 chat_controller（凍結區）：其 isCancelled callback 不看暫停，
//   loop 照跑到下一輪邊界在 await _pauseGate() 處等候。
// - 狀態顯示走既有真相源 ConversationActivityStore：暫停期間 stage 寫
//   'paused'（比照 'intent_ack' 黃燈先例），運行燈 UI 自動跟上。
//
// [測試接縫] 比照 voice_typing_hotkey registerOverride 先例——
// storeOverride/noticeOverride 讓純 Dart 測試餵假 store 與假通知。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../agent_loop/agent_loop.dart';
import '../conversation_activity_store.dart';
import 'escape_killswitch.dart';

/// 即時回饋出口（UI 層掛 SnackBar；未掛時 fallback debugPrint）。
typedef EscapeNotice = void Function(String message);

class EscapeSafetyService extends ChangeNotifier {
  EscapeSafetyService._();

  static final EscapeSafetyService instance = EscapeSafetyService._();

  /// 開關持久化 key（預設開——Blue 拍板的安全機制預設上線）。
  static const prefsKey = 'escape_safety_enabled';

  final EscapeKillSwitch _machine = EscapeKillSwitch();

  bool _enabled = true;
  bool get enabled => _enabled;

  /// 任一 agent 暫停中（純 Dart 面真相：AgentLoop 全域閘門）。
  bool get isPaused => AgentLoop.pauseGatePaused;

  /// 即時回饋出口（app.dart 掛 scaffoldMessenger；null 時僅 debugPrint）。
  static EscapeNotice? notice;

  /// [測試接縫] 假 store（提供 runningIds/isRunning/requestStop）。
  @visibleForTesting
  Object? storeOverride;

  /// [測試接縫] 假通知收集器。
  @visibleForTesting
  static List<String>? noticeLog;

  /// 冷啟動載入偏好（main.dart/app.dart 呼叫）。fail-open。
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(prefsKey) ?? true;
      notifyListeners();
    } catch (e) {
      debugPrint('[EscapeSafety] restore 失敗（預設開）: $e');
    }
  }

  /// 開關（設定頁用）：持久化＋關閉時解除暫停（不讓關功能把 agent 鎖住）。
  Future<void> setEnabled(bool value) async {
    _enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, value);
    } catch (_) {}
    if (!value && AgentLoop.pauseGatePaused) {
      AgentLoop.resumeAllLoops();
    }
    notifyListeners();
  }

  ConversationActivityStore get _store =>
      (storeOverride as ConversationActivityStore?) ??
      ConversationActivityStore.instance;

  /// Esc 按下（根 Shortcuts 層呼叫）。回傳 true＝事件已被本機制消費，
  /// false＝放行（事件照常 propagate，維持關彈窗等既有行為）。
  bool onEscapePressed() {
    if (!_enabled) return false;
    final store = _store;
    final running = store.runningIds;

    final decision = _machine.onEscape(
      eventTime: DateTime.now(),
      isAgentRunning: running.isNotEmpty,
      isPaused: AgentLoop.pauseGatePaused,
      // 單對話語意：以第一個運行中對話為代表（多對話並行時 killAll
      // 本來就打全部，鎖定語意用任一個都等價）。
      conversationId: running.isNotEmpty ? running.first : null,
    );

    switch (decision) {
      case EscapeDecision.pass:
        return false;
      case EscapeDecision.pause:
        AgentLoop.pauseAllLoops();
        _markStage(store, running, 'paused', detail: '已暫停（Esc 繼續）');
        _notify('已暫停（Esc 繼續、連按兩下 Esc 全停）');
        return true;
      case EscapeDecision.resume:
        AgentLoop.resumeAllLoops();
        _markStage(store, running, 'thinking', detail: '繼續執行中');
        _notify('已繼續');
        return true;
      case EscapeDecision.killAll:
        // 先解閘——被暫停的 loop 要能被 stop 打斷（不卡在暫停 await 後頭）。
        AgentLoop.resumeAllLoops();
        var killed = 0;
        for (final id in store.runningIds) {
          if (store.requestStop(id)) killed++;
        }
        // 兜底：運行中但沒登記 stop 鉤子的（理論上不該存在）——記 log 不漏停。
        final leftovers = store.runningIds.length - killed;
        if (leftovers > 0) {
          debugPrint('[EscapeSafety] ⚠️ $leftovers 個運行中對話無 stop 鉤子');
        }
        _notify(killed > 0 ? '已全停（$killed 個任務）' : '已全停');
        return true;
    }
  }

  /// stage 寫入走真相源（比照 'intent_ack' 黃燈先例；UI 直讀自動跟上）。
  void _markStage(
      ConversationActivityStore store, List<String> ids, String stage,
      {String? detail}) {
    for (final id in ids) {
      if (store.isRunning(id)) {
        store.setStage(id, stage, detail: detail);
      }
    }
    notifyListeners();
  }

  void _notify(String msg) {
    noticeLog?.add(msg);
    final n = notice;
    if (n != null) {
      n(msg);
      return;
    }
    debugPrint('[EscapeSafety] $msg');
  }

  @visibleForTesting
  void resetForTest() {
    _machine.reset();
    AgentLoop.resumeAllLoops();
    _enabled = true;
  }
}
