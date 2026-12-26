// CrashGuard — 崩潰迴圈守門員（自救三刀・刀一）
//
// [小葵 2026-10-31 Safe Mode] 起源：10-30 暴衝案——素材索引器吃 62,726 筆 →
// Dart heap 83GB → jetsam 連環殺 App 13 次。launchd watchdog 一直拉活，
// 但拉起來又馬上死，使用者看到的是「打不開」。本服務讓 App 在連續快速
// 重啟後自動降級啟動（Safe Mode）——先活著，再談修。
//
// [小葵 2026-12-10 星系治理二期刀二] 崩潰計數只算「異常退場」：
// 舊版把「窗口內第 3 次啟動」一律當崩潰迴圈——watchdog 重拉、開發期
// pkill→重啟、裝機替換 binary 全被誤計（11-30 Blue 令拔橫幅的元凶）。
// 新判定（三層證據，正向優先）：
//   1. macOS crash report 證據（~/Library/Logs/DiagnosticReports/
//      bridge_app-*.ips / JetsamEvent-*.ips 內含 bridge_app，mtime 在
//      上一筆 heartbeat 之後）→ 異常退場（非零 exit/abort/jetsam）
//   2. watchdog 重拉旗標（watchdog v6 拉起前寫 flag，新鮮=120s 內）→
//      外部拉起，不計崩潰
//   3. 無證據 fallback：距上一筆 heartbeat < 90s（崩潰迴圈節奏）保守
//      計崩潰；> 90s（裝機/開發週期）不計
// heartbeat 檔 v2：[{"at": iso, "crash": bool}]（本進程筆 crash 省略=
// 未判定，下次啟動回填）。舊格式 [iso, iso] 相容讀取（保守視為已崩潰）。
//
// [小葵 2026-12-10 刀二] 跳過自啟必留痕三路：
//   - brain_meta 'safe_mode_skip'（JSON array，含 service+時戳）
//   - 活動中心掛牌（UI ListenableBuilder 渲染 CrashGuard.safeMode）
//   - 做夢議程一條（dream_once_tool 查 safeMode/brain_meta 進紅燈）
// 狀態帶時間戳：safeModeSince（進入時間），過期可顯示「最後更新於」。
//
// 誠實 UI 鐵則：Safe Mode 進入必須明顯可見、可解釋、可退出。
// 絕不假裝一切正常。

import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Directory, Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBindingObserver, AppLifecycleState;
import 'package:sqlite3/sqlite3.dart' show Database;

import '../brain_container/brain_database.dart';
import '../vector_db/incremental_ingest_service.dart';

/// Safe Mode 事件（給 DiagnosticBox／做夢議程訂閱的合約）。
class CrashGuardEvent {
  const CrashGuardEvent({required this.type, required this.detail, required this.at});

  /// 事件種類：'safe_mode_entered'／'safe_mode_exited'／'heartbeat_cleared'
  /// ／'safe_mode_skip'（刀二：跳過自啟留痕）
  final String type;

  /// 白話繁中補充說明（給人看，也給黑盒子存檔）
  final String detail;

  /// 事件時間
  final DateTime at;

  @override
  String toString() => '[CrashGuard] $type：$detail（$at）';
}

/// [刀二合約] DiagnosticBox 反向接線座——刀一不 import 刀二（依賴方向：
/// app.dart 接線，CrashGuard 只認這個 callback 座）。未接線時全 null。
class DiagnosticBoxBridge {
  static void Function(String kind, String detail)? onCrashGuardEvent;
}

/// 單筆 heartbeat（一次啟動）。
///
/// [crash] = 該次啟動的進程是否「異常退場」（非零 exit/abort/jetsam）。
/// null = 未判定（本進程仍在跑，下次啟動回填）。
class _Hb {
  const _Hb(this.at, this.crash);
  final DateTime at;
  final bool? crash;

  Map<String, dynamic> toJson() =>
      {'at': at.toIso8601String(), if (crash != null) 'crash': crash};

  static _Hb? fromJson(dynamic e) {
    if (e is Map) {
      final at = DateTime.tryParse(e['at'].toString());
      if (at == null) return null;
      final c = e['crash'];
      return _Hb(at, c is bool ? c : null);
    }
    // 舊格式：純 ISO 字串——保守視為已崩潰（維持舊判定行為）
    final at = DateTime.tryParse(e.toString());
    if (at == null) return null;
    return _Hb(at, true);
  }
}

/// 上一進程退場證據（markLaunched 時收集一次）。
class _ExitEvidence {
  const _ExitEvidence({
    this.crashReportSince,
    this.watchdogRelaunch = false,
  });
  /// 最新相關 crash report 的時間（null=沒找到證據）
  final DateTime? crashReportSince;
  /// watchdog 重拉旗標是否新鮮（本次啟動由 watchdog 拉起）
  final bool watchdogRelaunch;
}

/// 崩潰迴圈守門員單例。
///
/// 繼承 ChangeNotifier：safeMode 變化時 notifyListeners()，
/// 讓活動中心的安全模式掛牌（SystemActivityCard）用 ListenableBuilder
/// 即時反應。
///
/// 可注入 [storageDir]（heartbeat 檔所在目錄）與 [clock]（時間源），
/// 測試不碰真實 App Support、不靠真實時間。
class CrashGuard extends ChangeNotifier {
  CrashGuard._();
  static final CrashGuard instance = CrashGuard._();

  /// [測試注入] 測試專用實例——單例保留給正式程式，測試用乾淨實例
  /// 避免跨測線污染。
  factory CrashGuard.forTest() => CrashGuard._();

  // ── 可注入依賴（測試用）──────────────────────────────────────
  /// heartbeat 檔所在目錄。預設 null＝尚未接線，init() 時由 main 注入。
  Directory? storageDir;

  /// 時鐘函數。預設系統時間；測試注入 fake time 控制「10 分鐘」判定。
  DateTime Function() clock = DateTime.now;

  /// [測試注入] 覆寫 crash-report 目錄（預設 ~/Library/Logs/DiagnosticReports）。
  /// 設 null=停用查證（模擬讀不到）。
  Directory? crashReportDirOverride;

  /// [測試注入] watchdog 重拉旗標路徑覆寫。
  File? watchdogFlagOverride;

  // ── 閾值常數（可持續觀察調整）────────────────────────────────
  /// 崩潰迴圈判定窗：10 分鐘
  static const Duration windowDuration = Duration(minutes: 10);

  /// 窗內第 N 次「異常退場」觸發 Safe Mode：3 次
  static const int crashThreshold = 3;

  /// 無證據 fallback：距上一筆 heartbeat 小於此值視為崩潰節奏（保守計）
  static const Duration rapidRelaunchGrace = Duration(seconds: 90);

  /// watchdog 旗標新鮮度（拉起後多久內讀到算數）
  static const Duration watchdogFlagFreshness = Duration(seconds: 120);

  /// heartbeat 檔名
  static const String fileName = 'crash_guard.json';

  /// watchdog v6 重拉旗標檔名（與 ~/Library/LaunchAgents/bridge_watchdog.sh 約定）
  static const String watchdogFlagName = 'watchdog_relaunch.flag';

  // ── 狀態 ────────────────────────────────────────────────────
  /// 是否處於安全模式。持久判定結果（跨本次啟動有效，直到 exitSafeMode）。
  bool safeMode = false;

  /// [刀二] 進入安全模式的時間（狀態帶時戳——過期顯示「自 XX 起」）。
  DateTime? safeModeSince;

  /// 橫幅是否被使用者〔知道了〕收起（本次啟動內有效）
  bool _bannerDismissed = false;

  /// 橫幅現在該不該顯示：Safe Mode 中且未被收起。
  /// [Blue 令 2026-11-30] 安全模式橫幅移除——黃色通知條對使用者是噪音。
  /// 刀二改版後可見性走活動中心掛牌（非橫幅），本 getter 保留 false。
  bool get shouldShowBanner => false;

  /// 本次啟動前的 heartbeat 陣列（判斷依據，留給診斷用）
  List<_Hb> _heartbeats = [];

  final StreamController<CrashGuardEvent> _eventController =
      StreamController<CrashGuardEvent>.broadcast();

  /// Safe Mode 事件流——DiagnosticBox 的合約：
  /// broadcast stream，任何人可訂閱，事件文字全白話繁中。
  Stream<CrashGuardEvent> get eventStream => _eventController.stream;

  File get _heartbeatFile {
    final dir = storageDir;
    if (dir == null) {
      throw StateError('CrashGuard 尚未接線：先呼叫 init() 注入 storageDir');
    }
    return File('${dir.path}/$fileName');
  }

  /// 啟動早期接線（main() 內呼叫）：注入目錄即可，讀檔延到 markLaunched。
  void init(Directory dir) {
    storageDir = dir;
  }

  /// 讀 heartbeat 檔（crash_guard.json），壞檔視為空——不擋啟動。
  /// 相容兩種格式：v2 [{at, crash}] / v1 [iso,...]（保守 crash=true）。
  Future<List<_Hb>> _loadHeartbeats() async {
    try {
      final file = _heartbeatFile;
      if (!await file.exists()) return [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map(_Hb.fromJson)
          .whereType<_Hb>()
          .toList();
    } catch (e) {
      // 檔案毀損不算崩潰證據——fail-open，寧可漏判不可誤判擋啟動
      debugPrint('[CrashGuard] heartbeat 讀取失敗（視為空）: $e');
      return [];
    }
  }

  /// 寫 heartbeat 檔。失敗只 log——守門員掛了不能反過來擋 App 活著。
  Future<void> _saveHeartbeats(List<_Hb> stamps) async {
    try {
      final file = _heartbeatFile;
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(stamps.map((h) => h.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('[CrashGuard] heartbeat 寫入失敗（不擋啟動）: $e');
    }
  }

  /// 記錄本次啟動＋判定是否進 Safe Mode。main() 早期呼叫。
  ///
  /// [刀二 2026-12-10] 判定改「窗口內異常退場數」：
  /// 先回填上一筆未判定 heartbeat 的 crash 值（三層證據），
  /// 窗口內 crash=true 的筆數 >= crashThreshold-1 → 進 Safe Mode。
  Future<void> markLaunched() async {
    final now = clock();
    _heartbeats = await _loadHeartbeats();

    // 回填未判定筆（= 上一進程的死因判定）
    if (_heartbeats.isNotEmpty && _heartbeats.last.crash == null) {
      final prev = _heartbeats.last;
      final ev = await _collectExitEvidence(prev.at, now);
      final wasCrash = _classifyExit(prev.at, ev, now);
      _heartbeats[_heartbeats.length - 1] = _Hb(prev.at, wasCrash);
      debugPrint('[CrashGuard] 上一進程退場判定：'
          '${wasCrash ? "異常（計入崩潰）" : "非異常（watchdog 重拉/正常關閉/慢重啟，不計）"}'
          '（at=${prev.at}）');
    }

    // 只留窗口內的紀錄
    _heartbeats =
        _heartbeats.where((d) => now.difference(d.at) <= windowDuration).toList();

    final crashCount =
        _heartbeats.where((h) => h.crash == true).length;
    if (crashCount >= crashThreshold - 1) {
      safeMode = true;
      safeModeSince = now;
      notifyListeners();
      debugPrint(
        '[CrashGuard] 🟡 崩潰迴圈判定成立：窗口內 $crashCount 次異常退場 → 進 Safe Mode',
      );
      _emit(
        'safe_mode_entered',
        '系統偵測到 App 在短時間內異常退出 ${crashCount + 1} 次，已進入安全模式：'
        '背景索引與本地模型自動排程暫停，你的資料完好無損。',
      );
      Future.delayed(windowDuration, () async {
        if (!safeMode) return; // 已手動退出
        // 存活期滿且期間沒有新 heartbeat 落檔（=沒再崩）→ 自動退場
        final latest = await _loadHeartbeats();
        final last = latest.isEmpty ? null : latest.last;
        if (last != null && clock().difference(last.at) >= windowDuration) {
          await exitSafeMode();
        }
      });
    } else {
      debugPrint(
        '[CrashGuard] 啟動 heartbeat 記錄（窗口內 ${_heartbeats.length + 1} 筆，'
        '異常退場 $crashCount 筆，未達門檻 $crashThreshold）',
      );
    }

    // 記下這次啟動（crash 未判定，下次啟動回填）
    _heartbeats = [..._heartbeats, _Hb(now, null)];
    await _saveHeartbeats(_heartbeats);
  }

  // ── 刀二：退場證據收集與判定 ────────────────────────────────

  /// 收集上一進程的退場證據（crash report + watchdog 旗標）。
  Future<_ExitEvidence> _collectExitEvidence(
      DateTime prevAt, DateTime now) async {
    return _ExitEvidence(
      crashReportSince: await _findCrashReportSince(prevAt, now),
      watchdogRelaunch: _consumeWatchdogFlag(now),
    );
  }

  /// 三層判定（正向證據優先）：
  /// 1. crash report 在 prevAt 之後 → true
  /// 2. watchdog 重拉旗標 → false（外部拉起）
  /// 3. 快速重啟（<90s）無反證 → 保守 true；慢重啟 → false
  bool _classifyExit(DateTime prevAt, _ExitEvidence ev, DateTime now) {
    final reportSince = ev.crashReportSince;
    if (reportSince != null &&
        reportSince.isAfter(prevAt.subtract(const Duration(seconds: 30)))) {
      return true; // 有崩潰報告（abort/segv/jetsam）——鐵證
    }
    if (ev.watchdogRelaunch) {
      return false; // watchdog 拉起（且無 crash report）——不計
    }
    return now.difference(prevAt) < rapidRelaunchGrace;
  }

  /// 查 macOS crash report：~/Library/Logs/DiagnosticReports 下
  /// bridge_app-*.ips，或 JetsamEvent-*.ips 內容含 bridge_app。
  /// 只看 mtime 在 [prevAt-30s, now] 的檔（視窗小，成本可控）。
  /// 讀不到目錄 → null（fail-open，交給 fallback heuristic）。
  Future<DateTime?> _findCrashReportSince(
      DateTime prevAt, DateTime now) async {
    Directory? dir = crashReportDirOverride;
    if (dir == null) {
      final home = Platform.environment['HOME'];
      if (home == null || home.isEmpty) return null;
      dir = Directory('$home/Library/Logs/DiagnosticReports');
    }
    try {
      if (!dir.existsSync()) return null;
      final since = prevAt.subtract(const Duration(seconds: 30));
      DateTime? latest;
      for (final entity in dir.listSync(followLinks: false)) {
        final name = entity.path.split('/').last;
        final isCrash = name.startsWith('bridge_app-') && name.endsWith('.ips');
        final isJetsam =
            name.startsWith('JetsamEvent-') && name.endsWith('.ips');
        if (!isCrash && !isJetsam) continue;
        try {
          final mtime = (entity as File).lastModifiedSync();
          if (mtime.isBefore(since) || mtime.isAfter(now)) continue;
          if (isJetsam) {
            // Jetsam report 是全系統的——內容要驗證含 bridge_app
            final head = await _readHead(entity, 4096);
            if (head == null || !head.contains('bridge_app')) continue;
          }
          if (latest == null || mtime.isAfter(latest)) latest = mtime;
        } catch (_) {/* 單檔失敗跳過 */}
      }
      return latest;
    } catch (e) {
      debugPrint('[CrashGuard] crash report 查證失敗（fail-open）: $e');
      return null;
    }
  }

  /// 讀檔案前 N bytes（JetsamEvent 內容驗證用）。
  Future<String?> _readHead(File f, int bytes) async {
    try {
      final handle = await f.open();
      try {
        final data = await handle.read(bytes);
        return String.fromCharCodes(data);
      } finally {
        await handle.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// watchdog 重拉旗標（v6 約定）：watchdog 拉起 App 前寫 ISO 時戳。
  /// 新鮮（<120s）→ true 並消費（刪檔）。讀不到 → false。
  bool _consumeWatchdogFlag(DateTime now) {
    File? flag = watchdogFlagOverride;
    if (flag == null) {
      final home = Platform.environment['HOME'];
      if (home == null || home.isEmpty) return false;
      flag = File(
          '$home/Library/Application Support/<APP_SUPPORT_DIR>/$watchdogFlagName');
    }
    try {
      if (!flag.existsSync()) return false;
      final ts = DateTime.tryParse(flag.readAsStringSync().trim());
      // 消費（單次）：讀完就刪，避免舊旗標汙染未來判定
      flag.deleteSync();
      if (ts == null) return false;
      return now.difference(ts) < watchdogFlagFreshness;
    } catch (_) {
      return false;
    }
  }

  // ── 刀二：跳過自啟留痕 ──────────────────────────────────────

  /// [刀二] SafeMode 跳過自啟留痕——跳過點（main / brain_container_service）
  /// 必呼叫。三路：DiagnosticBox 事件＋brain_meta 'safe_mode_skip'（JSON
  /// array，最多 10 筆）＋（活動中心掛牌由 UI 訂閱 safeMode 渲染）。
  /// brain_meta 寫入 fail-open（DB 未開時只留黑盒子事件，夢議程另有
  /// CrashGuard.instance.safeMode 直查兜底）。
  Future<void> noteSafeModeSkip({
    required String service,
    String? reason,
  }) async {
    final at = clock();
    final detail = '背景服務「$service」因安全模式跳過自啟'
        '${reason == null ? '' : '（$reason）'}'
        '（自 ${_fmtShort(safeModeSince ?? at)} 起）';
    _emit('safe_mode_skip', detail);
    try {
      final db = _brainDb();
      if (db == null) return;
      final rows = db.select(
        "SELECT value FROM brain_meta WHERE key = 'safe_mode_skip'",
      );
      var list = <Map<String, dynamic>>[];
      if (rows.isNotEmpty) {
        try {
          final raw = rows.first['value'] as String?;
          if (raw != null && raw.isNotEmpty) {
            final decoded = jsonDecode(raw);
            if (decoded is List) {
              list = decoded.cast<Map<String, dynamic>>();
            }
          }
        } catch (_) {/* 壞值重來 */}
      }
      list.add({
        'service': service,
        'at': at.toIso8601String(),
        if (reason != null) 'reason': reason,
      });
      while (list.length > 10) {
        list.removeAt(0);
      }
      db.execute(
        "INSERT OR REPLACE INTO brain_meta (key, value) "
        "VALUES ('safe_mode_skip', ?)",
        [jsonEncode(list)],
      );
    } catch (e) {
      debugPrint('[CrashGuard] safe_mode_skip 落盤失敗（黑盒子已留痕）: $e');
    }
  }

  /// 優雅退出——lifecycle detached（正常關閉）時呼叫，清空 heartbeat。
  ///
  /// 正常關閉不算崩潰：下次啟動從零起算，不會因為「用戶開開關關三次」
  /// 誤進 Safe Mode。
  Future<void> clearHeartbeat() async {
    _heartbeats = [];
    safeMode = false;
    safeModeSince = null;
    await _saveHeartbeats([]);
    debugPrint('[CrashGuard] 優雅退出——heartbeat 已清空');
    _emit('heartbeat_cleared', 'App 正常關閉，重啟計數已重置。');
  }

  /// 使用者按〔重試背景服務〕時呼叫：退出 Safe Mode。
  ///
  /// 做三件事：清 heartbeat（重啟計數歸零）、safeMode=false、
  /// 重新拉 IncrementalIngestService.start()（被停掉的背景索引）。
  Future<void> exitSafeMode() async {
    safeMode = false;
    safeModeSince = null;
    notifyListeners();
    _bannerDismissed = false;
    _heartbeats = [];
    await _saveHeartbeats([]);
    debugPrint('[CrashGuard] 使用者退出 Safe Mode——背景服務將重新啟動');
    _emit('safe_mode_exited', '你按了「重試背景服務」，安全模式已退出，背景索引重新啟動。');
    // 重新拉背景索引（10-30 案暴衝源，Safe Mode 下被擋在 start 前）。
    // [測試注入] exitRestartHook 非 null 時走注入路徑（測試不碰真實索引器）。
    if (exitRestartHook != null) {
      await exitRestartHook!();
      return;
    }
    try {
      final ingest = IncrementalIngestService.instance;
      await ingest.start();
    } catch (e) {
      debugPrint('[CrashGuard] 背景索引重啟失敗（誠實不假成功，留給橫幅重試）: $e');
      rethrow;
    }
  }

  /// [測試注入] 退出 Safe Mode 時的背景索引重啟動作。
  /// 預設 null＝走真實 IncrementalIngestService.start()。
  @visibleForTesting
  Future<void> Function()? exitRestartHook;

  /// 使用者按〔知道了〕時呼叫：只收橫幅，Safe Mode 狀態不變。
  void dismissBanner() {
    _bannerDismissed = true;
    notifyListeners();
    debugPrint('[CrashGuard] 橫幅已收起（Safe Mode 維持，背景服務仍暫停）');
    _emit('banner_dismissed', '你按了「知道了」，橫幅收起。安全模式仍在，背景索引與模型排程維持暫停。');
    DiagnosticBoxBridge.onCrashGuardEvent?.call(
        'banner_dismissed', '使用者收起安全模式橫幅（狀態維持）');
  }

  void _emit(String type, String detail) {
    _eventController.add(CrashGuardEvent(
      type: type,
      detail: detail,
      at: clock(),
    ));
    // [刀二合約] DiagnosticBox 反向入口——app.dart 接線後，每條事件同步
    // 進黑盒子（kind: safe_mode）。未接線時為 null，零依賴。
    DiagnosticBoxBridge.onCrashGuardEvent?.call(type, detail);
  }

  /// brain_meta 寫入用——DB 未初始化回 null（fail-open）。
  Database? _brainDb() {
    try {
      return BrainDatabase.instance.tryDb;
    } catch (_) {
      return null;
    }
  }

  /// 測試用：完整重置（狀態＋依賴）
  @visibleForTesting
  void resetForTest() {
    safeMode = false;
    safeModeSince = null;
    _heartbeats = [];
    storageDir = null;
    clock = DateTime.now;
    crashReportDirOverride = null;
    watchdogFlagOverride = null;
  }

  String _fmtShort(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// [小葵 2026-10-31 Safe Mode] main() 用的 CrashGuard lifecycle 觀察器：
/// App 正常關閉（detached）時清 heartbeat——正常關閉不算崩潰。
///
/// 注意：jetsam 殺進程時 detached 不會觸發——這正是設計重點，
/// 被殺掉的紀錄會留在 heartbeat 檔裡成為崩潰證據。
class CrashGuardLifecycleObserver with WidgetsBindingObserver {
  const CrashGuardLifecycleObserver();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      // 優雅退出：清 heartbeat。fire-and-forget——detached 時不保證等得到 await
      unawaited(CrashGuard.instance.clearHeartbeat());
    }
  }
}
