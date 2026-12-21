// live_app_probe_hook.dart
// [訓練中即時探路掛鉤 2026-11-26 Blue 令] 訓練錄製中偵測到新開啟的本機 App
// → 當下立刻背景探路（不用等招式存檔——招式錄完地圖已備好）。
//
// 偵測機制取捨（誠實申報）：
//   複用 SystemRoutineRecorder 既有事件流的 app 欄位——原生端
//   （SystemRoutineNative.swift / AXSnapshot.frontmostApp）已經用
//   NSWorkspace.shared.frontmostApplication 標記每個事件的現行前台 App。
//   錄製器只需要在 Dart 端比較「相鄰事件的 app 是否不同」即可得到
//   App 切換訊號——零新增原生碼、零輪詢、零 poll 成本。
//   代價：純「開著但完全沒互動」的 App 切換不會進事件流（CGEventTap
//   只在看見互動時送事件）。要無互動也偵測需另掛 Swift 端
//   NSWorkspaceDidActivateApplicationNotification 觀察者——尚未做，
//   留給未來擴充；實務上使用者「開啟某軟體」幾乎必伴隨點擊/鍵盤事件，
//   訓練場景覆盖率夠用。
//
// 與原隊模組（routine_channel_map）的介面：
//   本掛鉤不直接 import 探路模組（原隊 deleg_1416c6ed 施工中，檔尚未落地）。
//   介面是 `prober` 注入點：ChannelMapProber = Future<void> Function(String app)。
//   原隊模組完工後在啟動鏈某處（建議 training_screen 或 app.dart 初始化段）
//   呼叫 LiveAppProbeHook.instance.prober = RoutineChannelMap.probeApp;
//   即可完成接線——本檔零改動。未注入前，探路呼叫記 status=pending_module
//   並照樣登記防呆表（同一 App 不重複觸發 pending 記錄）。
//
// 防呆鐵則：
//   1. 同 App 未過期不重複探（TTL 預設 30 分鐘）
//   2. 探路失敗靜默記錄（probeLog），絕不throw回錄製流、不擋訓練
//   3. 黑名單（系統殼層＋橋樑本體）不探
//   4. 錄製結束（onRecordingStop）→ 偵測自動停用

import 'package:flutter/foundation.dart';

/// 探路呼叫端簽名——原隊 routine_channel_map 模組的接縫
/// （T1/T2/T3 階梯＋元素結構掃描，背景執行不干擾訓練）。
typedef ChannelMapProber = Future<void> Function(String appName);

/// 單筆探路紀錄（除錯/申報用，靜默不代表無痕）
class ProbeRecord {
  final String app;
  final DateTime at;
  final String status; // ok | fail | skip_blacklist | skip_fresh | skip_disarmed | pending_module
  final String? error;
  const ProbeRecord(this.app, this.at, this.status, [this.error]);

  @override
  String toString() => '[$status] $app${error != null ? ' ($error)' : ''}';
}

/// 訓練中即時探路觸發器——單例，由 SystemRoutineRecorder 的事件流餵
class LiveAppProbeHook {
  LiveAppProbeHook._();
  static final LiveAppProbeHook instance = LiveAppProbeHook._();

  /// 地圖有效期待（過期才重探）
  Duration ttl = const Duration(minutes: 30);

  /// 黑名單（小寫比對）——系統殼層與橋樑本體不探
  final Set<String> blacklist = {
    'bridge_app', 'bridge', 'finder', 'dock', 'windowserver',
    'spotlight', 'controlcenter', 'control center',
    'notification center', 'notificationcenter',
    'loginwindow', 'systemuiserver',
  };

  /// 探路實作注入點——null＝原隊模組尚未接線（呼叫端留 TODO，見檔頭）
  ChannelMapProber? prober;

  bool _armed = false;
  final Map<String, DateTime> _probedAt = {};
  final Set<String> _inFlight = {};
  final List<ProbeRecord> _log = [];

  bool get armed => _armed;
  List<ProbeRecord> get probeLog => List.unmodifiable(_log);
  Iterable<String> get probedApps => _probedAt.keys;

  /// 錄製開始——偵測上膛（recorder.start 呼叫）
  void onRecordingStart() {
    _armed = true;
    debugPrint('[LiveProbe] 上膛：錄製中新 App 將觸發背景探路');
  }

  /// 錄製結束——偵測停用（recorder.stop / discard 呼叫）
  void onRecordingStop() {
    _armed = false;
    _inFlight.clear();
    debugPrint('[LiveProbe] 收膛：偵測停止');
  }

  /// 測試用全清
  void reset() {
    _armed = false;
    _probedAt.clear();
    _inFlight.clear();
    _log.clear();
  }

  /// 前台 App 切換訊號入口（recorder 事件流呼叫；非錄製中自拒）
  Future<void> onAppSeen(String appName) async {
    final app = appName.trim();
    if (app.isEmpty) return;
    if (!_armed) {
      _record(app, 'skip_disarmed');
      return;
    }
    final key = app.toLowerCase();
    if (blacklist.contains(key)) {
      _record(app, 'skip_blacklist');
      return;
    }
    final last = _probedAt[key];
    if (last != null && DateTime.now().difference(last) < ttl) {
      _record(app, 'skip_fresh');
      return;
    }
    if (_inFlight.contains(key)) return; // 並發防抖：探測中不重複排

    _inFlight.add(key);
    final p = prober;
    if (p == null) {
      // TODO(routine_channel_map): 原隊模組（deleg_1416c6ed）完工後於啟動鏈
      //   注入 prober（見檔頭「與原隊模組的介面」）。未接線前靜默記錄。
      _inFlight.remove(key);
      _probedAt[key] = DateTime.now();
      _record(app, 'pending_module');
      return;
    }
    try {
      await p(app); // 背景探路：失敗不允許冒泡進錄製流
      _probedAt[key] = DateTime.now();
      _inFlight.remove(key);
      _record(app, 'ok');
      debugPrint('[LiveProbe] $app 探路完成');
    } catch (e) {
      _probedAt[key] = DateTime.now(); // 失敗也記時間（TTL 後才再試，防重試風暴）
      _inFlight.remove(key);
      _record(app, 'fail', '$e');
      debugPrint('[LiveProbe] $app 探路失敗（靜默，不擋訓練）: $e');
    }
  }

  void _record(String app, String status, [String? error]) {
    _log.add(ProbeRecord(app, DateTime.now(), status, error));
    if (_log.length > 200) _log.removeAt(0); // 防長錄製膨脹
  }
}
