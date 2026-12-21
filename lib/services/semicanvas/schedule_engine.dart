// schedule_engine.dart
// SemiCanvas Phase 2c: 排程引擎
// 定時掃描畫布上的 schedule 節點，符合條件就觸發下游 DAG 執行
//
// 設計參考: Hermes cron scheduler（jobs.json + Timer.periodic + deliver）
// 差異: 排程定義從 JSON 升級為畫布上的視覺化節點
//
// P1: 前台模式（App 開著才跑）
// P2: 搬進 daemon（launchd 託管，24/7）

import 'dart:async';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/semicanvas/dag_engine.dart';
import 'package:bridge_app/services/semicanvas/schedule_avalanche_guard.dart';
import 'package:bridge_app/services/semicanvas/workflow_executor.dart';
import 'package:flutter/foundation.dart';

/// 排程觸發回調 — 當排程節點觸發時呼叫
///
/// [nodeId] 觸發的排程節點 ID
/// [nodeTitle] 節點標題
/// [results] DAG 執行結果
typedef ScheduleFiredCallback = void Function(
  String nodeId,
  String nodeTitle,
  List<NodeExecutionResult> results,
);

/// [W4 2026-11-24 OPTIMIZE] 跳過回報回調——禁止沉默 skip。
/// 同因跳過在 SkipLedger 合併為單行計數；本回調只在「首次通知」或
/// 「帳本行結算（擋路 run 結束）」時呼叫，宿主負責寫可見日誌/落盤。
typedef ScheduleSkipCallback = void Function(
  String nodeId,
  String nodeTitle,
  SkipLedgerEntry entry,
  bool firstNotice,
);

/// [W4 2026-11-24 OPTIMIZE] run limit 安全停回報回調。
typedef ScheduleTimeoutCallback = void Function(
  String nodeId,
  String nodeTitle,
  Duration workElapsed,
);

/// [W4] 進行中的排程 run（記憶體態，單一真相源：同節點同時最多一個）。
class _ActiveScheduleRun {
  /// 單調工作時鐘（免疫睡眠/時鐘跳動，只計 running 工作時間）
  final RunClock clock = RunClock();

  /// run 自訂上限（params.timeoutMinutes；null = 用全域預設 180 分鐘）
  final int? timeoutMinutes;

  /// limit-reached 優雅停旗——executor wrapper 據此短路後續節點，
  /// 已在跑的節點跑完即自然收尾（非硬 kill）
  bool aborted = false;

  /// 擋路標識（記進 skip 帳本的 behind 欄）
  final String behindId;

  _ActiveScheduleRun({required this.behindId, this.timeoutMinutes});
}

/// 排程引擎 — 定時掃描畫布上的 schedule 節點，符合條件就觸發執行。
///
/// 使用方式：
/// 1. 注入 [EntityGraphService] 和 [NodeExecutor]
/// 2. 呼叫 [start] 啟動引擎
/// 3. 引擎每 60 秒掃描所有 schedule 節點
/// 4. 符合條件的節點 → 自動執行下游 DAG
/// 5. 呼叫 [stop] 停止引擎
///
/// 防重複觸發：每個節點記錄最後觸發時間，同分鐘不重複觸發。
class ScheduleEngine {
  final EntityGraphService entityGraph;
  final NodeExecutor nodeExecutor;

  /// 排程觸發時的回調（用於 UI 通知、log 等）
  final ScheduleFiredCallback? onFired;

  /// [W4 2026-11-24 OPTIMIZE] 跳過回報（禁止沉默 skip）——首次通知與
  /// 帳本結算時呼叫；同因重複跳過只在 Ledger 合併計數，不逐輪打擾。
  final ScheduleSkipCallback? onSkip;

  /// [W4] run limit 安全停回報（優雅 stop 後呼叫）
  final ScheduleTimeoutCallback? onRunLimitReached;

  /// [W4] 補跑窗：喚醒後只補跑窗內的最近一次 occurrence（防傾瀉）
  final Duration catchUpWindow;

  /// [小葵 2026-09-19 W0.5] 真相回寫——節點執行結果交還 UI 層寫回節點 entity。
  /// 沒有這條，排程執行完畫布上還顯示舊檔名（Single Source of Truth 破口，
  /// Blue 2026-09-19 驗收發現：10:42 跑完，節點還顯示昨天 19:37 的檔名）。
  final void Function(String nodeId, String? output)? onNodeResult;

  /// 掃描間隔（預設 60 秒）
  final Duration scanInterval;

  /// 是否只掃描指定畫布（null = 掃描所有畫布）
  /// 可透過 updateCanvasId() 更新（App 重啟恢復正確畫布 id 後同步）
  String? canvasId;

  Timer? _timer;
  bool _running = false;

  /// [W4 2026-11-24 OPTIMIZE] 進行中的 run（nodeId → run）。同節點有 active
  /// run 時，本次觸發「不建立 run、直接跳過」（overlap skip，語義鐵則：
  /// 不是建了再 cancel）。run 結束（_fire 返回）即移除。
  final Map<String, _ActiveScheduleRun> _activeRuns = {};

  /// [W4] 同因跳過合併計數帳本（單行 count，非每輪一行）
  @visibleForTesting
  final SkipLedger skipLedger = SkipLedger();

  /// [W4] 上一次 tick 時刻——大 gap（睡眠/被暫停）偵測→喚醒補跑語義
  DateTime? _lastTickAt;

  /// 每個節點最後觸發的 DateTime（防重複）
  final Map<String, DateTime> _lastFiredMap = {};

  /// 每個節點下次預計觸發的 DateTime（用於 UI 顯示）
  final Map<String, DateTime> _nextFireMap = {};

  ScheduleEngine({
    required this.entityGraph,
    required this.nodeExecutor,
    this.onFired,
    this.onNodeResult,
    this.onSkip,
    this.onRunLimitReached,
    this.catchUpWindow = const Duration(hours: 6),
    this.scanInterval = const Duration(seconds: 60),
    this.canvasId,
  });

  /// 引擎是否正在運行
  bool get isRunning => _running;

  /// 更新掃描的畫布 id（null = 掃全庫），更新後立即重掃一次
  /// 供 workspace 在 didUpdateWidget 恢復正確畫布 id 後同步引擎
  void updateCanvasId(String? newCanvasId) {
    if (canvasId == newCanvasId) return;
    canvasId = newCanvasId;
    debugPrint('[ScheduleEngine] canvasId 更新為 $newCanvasId，立即重掃');
    // 注意：不清 _lastFiredMap——保留同分鐘防重觸發，切畫布不會二次開槍
    _scanAndFire();
  }

  /// [W1 2026-10-08 小葵] 手動重掃 — App 層宿主（AppScheduleEngine）在
  /// 前景畫布註冊/切換後呼叫，立即恢復正確的執行路由。
  /// 不清 _lastFiredMap（同 updateCanvasId 慣例，不會二次開槍）。
  void rescan() => _scanAndFire();

  /// [W1] 引擎當下正在觸發的畫布 id（_fire 期間有效；掃描間隙為 null）。
  /// AppScheduleEngine 用它分派節點執行：== 前景畫布 → workspace executor。
  String? get firingCanvasId => _firingCanvasId;
  String? _firingCanvasId;

  /// 取得指定節點下次預計觸發時間（給 UI 顯示用）
  DateTime? getNextFireTime(String nodeId) => _nextFireMap[nodeId];

  /// [W3 2026-10-08] 靜態版下次觸發計算——UI（排隊卡）不持引擎實例也能算。
  /// 與實例方法 calculateNextFire 同邏輯（純函數，無狀態）。
  static DateTime? calcNextFirePublic(
          Map<String, dynamic> params, DateTime now) =>
      _calcNextFire(params, now);

  /// 啟動排程引擎
  void start() {
    if (_running) return;
    _running = true;
    debugPrint('[ScheduleEngine] 引擎啟動，掃描間隔 ${scanInterval.inSeconds}s');

    // 立即掃描一次
    _scanAndFire();

    // 啟動定期 Timer
    _timer = Timer.periodic(scanInterval, (_) => _scanAndFire());
  }

  /// 停止排程引擎
  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    debugPrint('[ScheduleEngine] 引擎停止');
  }

  /// 釋放資源
  void dispose() {
    stop();
    _lastFiredMap.clear();
    _nextFireMap.clear();
  }

  /// 主掃描迴圈 — 每次 tick 執行
  Future<void> _scanAndFire() async {
    try {
      final entries = await entityGraph.getCanvasNodes(canvasId: canvasId);
      final now = DateTime.now();

      // ── [W4 2026-11-24 OPTIMIZE] 喚醒補跑（任務第 4 項）──
      // Timer gap（睡眠/App 被暫停）> 3×掃描間隔 且 > 2 分鐘 → 视为「醒來」：
      // 對每個排程節點用 missedOccurrences 判定——窗內最近一次錯過補跑，
      // 更早的直接作廢（記 superseded 合併帳）。不做「錯過的每一輪全補」
      // ——傾瀉補跑是雪崩的直接來源（藍本 §2b-5 雙重閘門）。
      final prevTick = _lastTickAt;
      final gap = prevTick == null ? Duration.zero : now.difference(prevTick);
      final wokeFromGap = prevTick != null &&
          gap > const Duration(minutes: 2) &&
          gap > scanInterval * 3;
      _lastTickAt = now;

      // ── [W4] run limit 掃描迴路（藍本 routines.ts:1028–1031）──
      // 逾時的 active run 立優雅停旗（在跑節點收尾、後續節點短路）+ 回報。
      for (final e in _activeRuns.entries) {
        if (!e.value.aborted &&
            runOverLimit(e.value.clock, e.value.timeoutMinutes)) {
          e.value.aborted = true;
          e.value.clock.stop();
          debugPrint('[ScheduleEngine] run limit 安全停: ${e.key} '
              '（工作時間 ${e.value.clock.workElapsed}）');
          onRunLimitReached?.call(e.key, e.key, e.value.clock.workElapsed);
        }
      }

      for (final entry in entries) {
        final props = entry.props;
        if (props.nodeType != WorkflowNodeType.schedule) continue;

        final nodeId = entry.entity.id;
        final params = props.params;

        // 計算下次觸發時間（給 UI 用）
        final next = calculateNextFire(params, now);
        if (next != null) {
          _nextFireMap[nodeId] = next;
        }

        // 檢查是否該觸發
        var due = shouldFire(params, now, nodeId);

        // [W4] 醒來補跑：本輪未到點，但 gap 窗內有錯過的 occurrence → 補跑一次
        var superseded = 0;
        if (!due && wokeFromGap) {
          final missed = missedOccurrences(
            (t) => shouldFire(params, t, nodeId),
            prevTick,
            now,
            catchUpWindow: catchUpWindow,
          );
          due = missed.catchUp;
          superseded = missed.supersededCount;
          if (missed.catchUp) {
            debugPrint('[ScheduleEngine] 喚醒補跑: '
                '${entry.entity.title}（錯過後作廢 $superseded 次）');
          }
        }
        if (superseded > 0) {
          final r = skipLedger.record(
              nodeId, SkipCauseKind.superseded, now, behind: 'gap-catchup');
          if (r.firstNotice) {
            onSkip?.call(nodeId, entry.entity.title, r.entry, true);
            skipLedger.markTold(nodeId);
          }
        }
        if (!due) continue;

        // 防重複：同分鐘不重複觸發
        final lastFired = _lastFiredMap[nodeId];
        if (lastFired != null) {
          if (_isSameMinute(lastFired, now)) continue;
        }

        // ── [W4 2026-11-24 OPTIMIZE] overlap skip（任務第 1 項）──
        // 同節點已有 active run（進行中）→ 本次觸發「不建立 run、直接跳過」
        // （語義鐵則 R1：不是建了再 cancel）。合併計數入帳（任務第 2 項），
        // 首次/結算經 onSkip 寫可見回報——禁止沉默 skip。
        final blocker = _activeRuns[nodeId];
        if (blocker != null) {
          final cause = SkipCauseKind.stillRunning;
          final r = skipLedger.record(nodeId, cause, now,
              behind: blocker.behindId);
          if (r.firstNotice && !r.entry.told) {
            onSkip?.call(nodeId, entry.entity.title, r.entry, true);
            skipLedger.markTold(nodeId);
          }
          debugPrint('[ScheduleEngine] overlap skip: ${entry.entity.title} '
              '（count:${r.entry.count}，前一次仍在跑——不建立新 run）');
          continue; // ← 不觸發、不建 run
        }

        // 觸發！
        _lastFiredMap[nodeId] = now;
        debugPrint(
            '[ScheduleEngine] 觸發排程: ${entry.entity.title} ($nodeId) at $now');

        // [W1] 觸發期間回填該節點所屬畫布——宿主以此分派執行路徑，
        // _fire 內的 DagEngine 也用同值（絕不 null——超級 DAG 是
        // 2026-08-26 28 幽靈圖事件根因，DagEngine 註釋明載）。
        final nodeCanvasId = props.canvasId ?? canvasId;
        if (nodeCanvasId == null) {
          debugPrint('[ScheduleEngine] 節點 $nodeId 無所屬畫布——跳過（'
              '排程節點必須活在某張畫布上）');
          continue;
        }
        _firingCanvasId = nodeCanvasId;
        await _fire(nodeId, entry.entity.title,
            canvasId: nodeCanvasId,
            timeoutMinutes: _timeoutMinutesOf(params));
        _firingCanvasId = null;
      }
    } catch (e, stack) {
      debugPrint('[ScheduleEngine] 掃描錯誤: $e\n$stack');
    }
  }

  /// [W4] 讀排程節點的 run limit 設定（可選欄位，分鐘為單位；
  /// 0/未設定 = 用全域預設 kDefaultRunLimit=180 分鐘）
  static int? _timeoutMinutesOf(Map<String, dynamic> params) {
    final v = params['timeoutMinutes'];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  /// 判斷排程節點是否應該在 [now] 觸發
  @visibleForTesting
  bool shouldFire(Map<String, dynamic> params, DateTime now, String nodeId) {
    // [P0-1 大搬家雷一 2026-12-02] paused 執行閘——鏡像卡（hermesJobId
    // 雙跑保險）與使用者手動暫停卡一律不自動觸發。hermes_task_migration
    // 註記「shouldFire 現行不看 paused，零雙跑靠執行權留在 Hermes 的約定」
    // ——本閘把約定升級成引擎層硬攔截：66 條鏡像全量落地後，即使畫布引擎
    // 掃到鏡像 schedule 節點也不可能雙跑（雙倍 LLM 費＋產出打架）。
    // 語意邊界：只攔自動觸發；fireNow（使用者手動▶）不经此閘＝人工意圖放行。
    // 字串变體防御：鏡像卡 params 可能經 MCP/vLLM 路徑被字串化（自家病歷
    // 「數字/布林字串化」）——'true'/'1' 亦視為暫停（代價不對稱：漏跑只延後、
    // 雙跑=雙倍錢＋產出打架）。
    final paused = params['paused'];
    if (paused == true || paused == 'true' || paused == '1') return false;
    final scheduleType = params['scheduleType']?.toString() ?? 'daily';
    final timeStr = params['time']?.toString() ?? '09:00';

    // 解析時間（HH:MM）
    final timeParts = timeStr.split(':');
    if (timeParts.length != 2) return false;
    final hour = int.tryParse(timeParts[0]);
    final minute = int.tryParse(timeParts[1]);
    if (hour == null || minute == null) return false;

    switch (scheduleType) {
      case 'daily':
        // 每天 hour:minute 觸發
        return now.hour == hour && now.minute == minute;

      case 'weekly':
        final weekday = params['weekday'] as int? ?? 1;
        // DateTime.weekday: 1=Monday..7=Sunday（跟 params 一致）
        return now.weekday == weekday &&
            now.hour == hour &&
            now.minute == minute;

      case 'monthly':
        final dayOfMonth = params['dayOfMonth'] as int? ?? 1;
        return now.day == dayOfMonth &&
            now.hour == hour &&
            now.minute == minute;

      case 'once':
        final dateStr = params['date']?.toString() ?? '';
        if (dateStr.isEmpty) return false;
        // 格式: YYYY-MM-DD
        final dateParts = dateStr.split('-');
        if (dateParts.length != 3) return false;
        final year = int.tryParse(dateParts[0]);
        final month = int.tryParse(dateParts[1]);
        final day = int.tryParse(dateParts[2]);
        if (year == null || month == null || day == null) return false;

        return now.year == year &&
            now.month == month &&
            now.day == day &&
            now.hour == hour &&
            now.minute == minute;

      case 'cron':
        // 自訂 cron 語法（P2 擴充）
        final cronExpr = params['cronExpr']?.toString() ?? '';
        if (cronExpr.isEmpty) return false;
        return matchCron(cronExpr, now);

      default:
        return false;
    }
  }

  /// 計算下次觸發時間（給 UI 顯示用）
  @visibleForTesting
  DateTime? calculateNextFire(Map<String, dynamic> params, DateTime now) =>
      _calcNextFire(params, now);

  /// 純函數實作——實例方法與靜態公開版共用
  static DateTime? _calcNextFire(Map<String, dynamic> params, DateTime now) {
    final scheduleType = params['scheduleType']?.toString() ?? 'daily';
    final timeStr = params['time']?.toString() ?? '09:00';

    final timeParts = timeStr.split(':');
    if (timeParts.length != 2) return null;
    final hour = int.tryParse(timeParts[0]);
    final minute = int.tryParse(timeParts[1]);
    if (hour == null || minute == null) return null;

    switch (scheduleType) {
      case 'daily':
        // 今天這個時間還沒到 → 今天；否則明天
        var target = DateTime(now.year, now.month, now.day, hour, minute);
        if (!target.isAfter(now)) {
          target = target.add(const Duration(days: 1));
        }
        return target;

      case 'weekly':
        final weekday = params['weekday'] as int? ?? 1;
        var target = DateTime(now.year, now.month, now.day, hour, minute);
        // 找到下一個符合 weekday 的日期
        int daysUntil = (weekday - now.weekday) % 7;
        if (daysUntil < 0) daysUntil += 7;
        if (daysUntil == 0 && !target.isAfter(now)) {
          daysUntil = 7;
        }
        return target.add(Duration(days: daysUntil));

      case 'monthly':
        final dayOfMonth = params['dayOfMonth'] as int? ?? 1;
        var target = DateTime(now.year, now.month, dayOfMonth, hour, minute);
        if (!target.isAfter(now)) {
          // 下個月
          var nextMonth = now.month + 1;
          var nextYear = now.year;
          if (nextMonth > 12) {
            nextMonth = 1;
            nextYear++;
          }
          target = DateTime(nextYear, nextMonth, dayOfMonth, hour, minute);
        }
        return target;

      case 'once':
        final dateStr = params['date']?.toString() ?? '';
        if (dateStr.isEmpty) return null;
        final dateParts = dateStr.split('-');
        if (dateParts.length != 3) return null;
        final year = int.tryParse(dateParts[0]);
        final month = int.tryParse(dateParts[1]);
        final day = int.tryParse(dateParts[2]);
        if (year == null || month == null || day == null) return null;
        return DateTime(year, month, day, hour, minute);

      default:
        return null;
    }
  }

  /// 觸發排程 — 執行該節點的下游 DAG
  ///
  /// [W1] canvasId 由 _scanAndFire 回填（節點所屬畫布）——掃全庫模式下
  /// 不能用 this.canvasId（null）建 DagEngine（超級 DAG 危險）。
  /// [W4.5 Blue 令 2026-10-09] 手動立即執行——▶ 鈕用。
  /// 走與排程觸發完全相同的 _fire 管線（DagEngine 限該畫布、自律保險絲、
  /// onFired 回呼）——唯一差別是不看 shouldFire。
  Future<void> fireNow(String nodeId, String nodeTitle, String canvasId) async {
    _lastFiredMap[nodeId] = DateTime.now();
    _firingCanvasId = canvasId;
    try {
      await _fire(nodeId, nodeTitle, canvasId: canvasId);
    } finally {
      _firingCanvasId = null;
    }
  }

  Future<void> _fire(String nodeId, String nodeTitle,
      {String? canvasId, int? timeoutMinutes}) async {
    // ── [W4 2026-11-24 OPTIMIZE] run 登記 ──
    // 進入即登記 active run（overlap skip 判定的資料源）＋啟動單調時鐘。
    // timeoutMinutes=null → runOverLimit 走全域預設 180 分鐘。
    final run = _ActiveScheduleRun(
        behindId: '$nodeId@${DateTime.now().toIso8601String()}',
        timeoutMinutes: timeoutMinutes);
    _activeRuns[nodeId] = run;
    try {
      // [教練 Agent 2026-08-26 跨畫布洩漏修復] 排程也只跑自己畫布
      final dagEngine = DagEngine(entityGraph: entityGraph, canvasId: canvasId);
      // [W4] executor wrapper：limit 優雅停旗生效時短路「尚未開始」的節點
      // （在跑節點由 WorkflowExecutor 層級自然收尾——非硬 kill，
      // 對應藍本 stopRun(..., "limit-reached") 走正常收尾路徑）。
      // wrapper 同時是等待計時的掛鉤點：排程路徑的節點執行全在 running 態，
      // 未來若加 awaiting 態，在進入/離開處呼叫 run.clock.pause()/resume()。
      Future<NodeExecutionResult> guardedExecutor(
        String nId,
        WorkflowNodeType? nType,
        Map<String, dynamic> params,
        UpstreamData upstreamData,
      ) async {
        if (run.aborted) {
          debugPrint('[ScheduleEngine] run limit：短路節點 $nId（優雅停止）');
          return NodeExecutionResult.failure(
              nId, 'run limit 安全停——後續節點未執行（limit-reached）');
        }
        // 每次節點前再檢查一次（DAG 多層時不依赖 tick 粒度）
        if (runOverLimit(run.clock, run.timeoutMinutes)) {
          run.aborted = true;
          run.clock.stop();
          debugPrint('[ScheduleEngine] run limit 安全停（節點間檢查）: $nodeId');
          onRunLimitReached?.call(nodeId, nodeTitle, run.clock.workElapsed);
          return NodeExecutionResult.failure(
              nId, 'run limit 安全停——工作時間超過上限（limit-reached）');
        }
        return nodeExecutor(nId, nType, params, upstreamData);
      }

      final executor = WorkflowExecutor(
        entityGraph: entityGraph,
        dagEngine: dagEngine,
        nodeExecutor: guardedExecutor,
        canvasId: canvasId,
        // [教練 Agent 2026-08-21] 自律——排程是無人值守，更要保守：
        // 首個付費資產完成即停止本次觸發（不彈窗——背景環境無 UI 可承載；
        // 成果保留，下次觸發前使用者會在畫布看到）。
        // 保險絲（PaidActionGate）仍然是最後一道牆。
        onFirstPaidCheckpoint: (reason, _, __, ___) async {
          debugPrint(
              '[ScheduleEngine] 首個付費資產($reason)已產出——自律停止本次觸發，成果保留');
          return false;
        },
      );

      final results = await executor.execute(
        onProgress: (id, state, output, {imageData, imageUrl, extraParams}) {
          debugPrint('[ScheduleEngine] 節點 $id → ${state.name}'
              '${output != null ? ': $output' : ''}');
          // [小葵 2026-09-19 W0.5] 真相回寫——執行結果不能只進 log，要進節點
          if (output != null && output.isNotEmpty) {
            onNodeResult?.call(id, output);
          }
        },
      );

      debugPrint('[ScheduleEngine] DAG 完成: ${results.length} 個節點執行完畢');

      // 通知外部
      onFired?.call(nodeId, nodeTitle, results);
    } catch (e, stack) {
      debugPrint('[ScheduleEngine] 觸發失敗 ($nodeId): $e\n$stack');
    } finally {
      // ── [W4] run 結算 ──
      // 擋路 run 結束：若該節點有 stillRunning 帳（曾被合併計數），
      // 結帳並經 onSkip 做「結算回報」（firstNotice=false 語意=結算行），
      // 之後清帳——下輪恢復正常，不帶舊帳。
      run.clock.stop();
      _activeRuns.remove(nodeId);
      final settled = skipLedger.entryOf(nodeId);
      if (settled != null && settled.count > 0) {
        onSkip?.call(nodeId, nodeTitle, settled, false);
        skipLedger.clear(nodeId);
      }
    }
  }

  /// 比較兩個 DateTime 是否在同一分鐘
  bool _isSameMinute(DateTime a, DateTime b) {
    return a.year == b.year &&
        a.month == b.month &&
        a.day == b.day &&
        a.hour == b.hour &&
        a.minute == b.minute;
  }

  /// 簡易 cron 語法比對（P2 擴充用）
  ///
  /// 支援格式: `分 時 日 月 週`
  /// 每個欄位可以是: `*` | 數字 | `*/N` | `A-B` | `A,B,C`
  @visibleForTesting
  bool matchCron(String expr, DateTime now) {
    final parts = expr.trim().split(RegExp(r'\s+'));
    if (parts.length != 5) return false;

    if (!_matchCronField(parts[0], now.minute, 0, 59)) return false;
    if (!_matchCronField(parts[1], now.hour, 0, 23)) return false;
    if (!_matchCronField(parts[2], now.day, 1, 31)) return false;
    if (!_matchCronField(parts[3], now.month, 1, 12)) return false;
    // cron 週: 0=Sunday..6=Saturday; DateTime.weekday: 1=Monday..7=Sunday
    final cronWeekday = now.weekday == 7 ? 0 : now.weekday;
    if (!_matchCronField(parts[4], cronWeekday, 0, 7)) return false;

    return true;
  }

  /// 比對 cron 單一欄位
  bool _matchCronField(String field, int value, int min, int max) {
    // 萬用字元
    if (field == '*') return true;

    // 列表 (A,B,C)
    if (field.contains(',')) {
      for (final part in field.split(',')) {
        if (_matchCronField(part, value, min, max)) return true;
      }
      return false;
    }

    // 步進 (*/N)
    if (field.startsWith('*/')) {
      final step = int.tryParse(field.substring(2));
      if (step == null || step == 0) return false;
      return (value - min) % step == 0;
    }

    // 範圍 (A-B)
    if (field.contains('-')) {
      final range = field.split('-');
      if (range.length != 2) return false;
      final start = int.tryParse(range[0]);
      final end = int.tryParse(range[1]);
      if (start == null || end == null) return false;
      return value >= start && value <= end;
    }

    // 單一數字
    final num = int.tryParse(field);
    if (num == null) return false;
    return value == num;
  }
}
