// incremental_ingest_service.dart
// [教練 Agent 2026-08-21] 鐵三角 #7 + #9 — 事件驅動髒標記 + 週期自動 ingest
//
// #7 髒標記事件驅動：Directory.watch 監看已授權根目錄，檔案
//    變更 → 300ms 防抖 → 只重掃該根目錄（fullScan 冪等，已嵌入
//    記錄自動保留）→ generateEmbeddings 補嵌新增 pending 檔。
// #9 週期自動 ingest：watch 之外每 30 分鐘兜底重掃一輪（watch
//    會漏：App 沒開時的變更、外接碟卸載重掛）。
//
// 設計原則：
// - 讓出 UI：重掃/補嵌本來就是背景 worker 設計（分批 + await Future.delayed）
// - 單輪互斥：掃描中收到新事件只設 _dirty，不重入
// - 誠實：進度寫 brain_meta（'auto_ingest_status'），MCP /import_progress 可查

import 'dart:async';
import 'dart:convert';

import '../activity/background_task_registry.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'vector_sketch_service.dart';

import '../brain_container/brain_database.dart';
import 'asset_index_service.dart';
import 'cluster_assigner_service.dart'; // [星系治理 切片2] 增量歸屬
import 'ghost_sync_service.dart'; // [星系治理 切片1] 幽靈同步（軟刪＋復活）
import 'ingest_circuit_breaker.dart'; // [小葵 2026-10-31 熔斷器] 閘 A 攔截層
import 'void_scout_service.dart'; // [向量庫補完計劃 §A4] 孤島哨兵（一天一輪 fail-open）

class IncrementalIngestService {
  IncrementalIngestService._();
  static final IncrementalIngestService instance = IncrementalIngestService._();

  final AssetIndexService _indexService = AssetIndexService();
  Timer? _cycleTimer;
  final List<StreamSubscription<FileSystemEvent>> _watchers = [];
  final Set<String> _dirtyRoots = {};
  bool _scanning = false;
  bool _started = false;

  /// 啟動：watch 所有已授權根目錄 + 30 分鐘週期兜底
  Future<void> start() async {
    if (_started) return;
    _started = true;

    final roots = _sandboxRoots();
    debugPrint('[AutoIngest] 啟動：${roots.length} 個根目錄');

    for (final root in roots) {
      _watch(root, skipIfCircuitOpen: true);
    }

    _cycleTimer = Timer.periodic(const Duration(minutes: 30), (_) {
      _markAllDirty('週期兜底');
    });

    // 啟動時先跑一輪（補 App 沒開時的變更）
    _markAllDirty('啟動補掃');
  }

  /// [星系治理二期 刀三 2026-12-10] 已啟動？（活動中心重試入口用——
  /// 區分「SafeMode 擋掉從未 start」與「已 start 只需重掃」兩種復甦路徑）
  bool get isStarted => _started;

  List<String> _sandboxRoots() {
    try {
      final db = BrainDatabase.instance.db;
      final rows = db.select(
        "SELECT DISTINCT folder_root FROM asset_index WHERE folder_root IS NOT NULL",
      );
      final roots = rows
          .map((r) => r['folder_root'] as String)
          .where((p) => Directory(p).existsSync())
          .toSet()
          .toList();
      return roots;
    } catch (e) {
      debugPrint('[AutoIngest] 讀根目錄失敗: $e');
      return const [];
    }
  }

  void _watch(String root, {bool skipIfCircuitOpen = false}) {
    final dir = Directory(root);
    if (!dir.existsSync()) return;
    // [小葵 2026-10-31 熔斷器] 閘 A——熔斷中的 root 不建 watcher（冷卻中，
    // 事件只會累積無意義重掃；resetCircuits 後重啟才恢復）
    if (skipIfCircuitOpen && IngestCircuitBreaker.instance.isRootOpen(root)) {
      debugPrint('[AutoIngest] ⚡ root 熔斷中，不建 watcher: $root');
      return;
    }
    // [星系治理二期 blade6 12-11] 毒根降級中不建 watcher（30 分鐘冷卻後
    // 週期兜底 _markAllDirty 會再進場；與熔斷同款閘，避免毒 root 的
    // watcher 事件無限餵 dirty 佇列）。
    if (IngestCircuitBreaker.instance.isRootDegraded(root)) {
      debugPrint('[AutoIngest] 🟠 root 毒根降級中，不建 watcher: $root');
      return;
    }
    try {
      final sub = dir.watch(recursive: true, events: FileSystemEvent.all).listen(
        (event) {
          // 忽略系統暫存（.DS_Store、隱藏檔、.tmp 前綴——偵探框架排除慣例）
          final path = event.path;
          final base = path.split('/').last;
          if (base.startsWith('.') || base.startsWith('.tmp.')) return;
          // [教練 Agent 2026-08-21] P0 自觸發死循環修復——fullScan 會把
          // manifest.json 寫進 watch 目錄的 .bridge/，事件回頭觸發
          // watcher → 300ms 後又 fullScan → 又寫 manifest → 無限循環。
          // 實測：App 啟動 120 秒（autoIngest 啟動）後 CPU 爬到 125%、
          // 記憶體 +64MB/min 漲到系統 OOM、每數秒重寫 manifest 一次。
          // 修：.bridge/ 是我們自己的工作目錄，事件一律忽略。
          if (path.contains('/.bridge/')) return;
          _dirtyRoots.add(root);
          _scheduleScan();
        },
        onError: (e) {
          // 外接碟卸載等——watcher 掛掉不炸服務，週期兜底會補
          debugPrint('[AutoIngest] watcher 錯誤 ($root): $e');
        },
      );
      _watchers.add(sub);
    } catch (e) {
      debugPrint('[AutoIngest] watch 失敗 ($root): $e');
    }
  }

  Timer? _debounce;

  /// [教練 Agent 2026-08-21] P0 保險絲——單一 root 兩輪掃描最小間隔 30 秒。
  /// 動機：除 .bridge 自觸發外，任何「掃描本身會寫回 watch 目錄」的
  /// 路徑（DB、快取、日誌）都會形成回授循環。防抖只解決突發，解決
  /// 不了持續回授；冷卻讓「掃描→事件→掃描」每輪至少間隔 30 秒，
  /// CPU 佔用從無限循環降到可忽略。真正的變更最多晚 30 秒入庫。
  final Map<String, DateTime> _lastScanAt = {};

  void _scheduleScan() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _scanDirtyRoots);
  }

  bool _onCooldown(String root) {
    final last = _lastScanAt[root];
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds < 30;
  }

  void _markAllDirty(String reason) {
    debugPrint('[AutoIngest] $reason：標記全部根目錄');
    for (final r in _sandboxRoots()) {
      _dirtyRoots.add(r);
    }
    _scheduleScan();
  }

  /// [小葵 2026-09-09 Blue 令] 手動重掃（模擬重新匯入）——
  /// 完成後自動觸發素描（分類自動修正）
  void requestFullRescan() => _markAllDirty('手動重掃');

  Future<void> _scanDirtyRoots() async {
    if (_scanning || _dirtyRoots.isEmpty) return;
    _scanning = true;
    // [教練 Agent 2026-08-21] 冷卻中的 root 延後處理（不丟失真實變更）
    final roots = List<String>.from(_dirtyRoots).where((r) {
      if (_onCooldown(r)) {
        Future.delayed(const Duration(seconds: 30), () {
          _dirtyRoots.add(r);
          _scheduleScan();
        });
        return false;
      }
      return true;
    }).toList();
    _dirtyRoots.clear();
    if (roots.isEmpty) {
      _scanning = false;
      return;
    }
    for (final r in roots) {
      _lastScanAt[r] = DateTime.now();
    }

    try {
      _writeStatus('running: 掃描 ${roots.length} 個根目錄');
      for (final root in roots) {
        // [小葵 2026-10-31 熔斷器] 閘 A——熔斷中的 root 整輪跳過
        //（週期兜底與 watcher 觸發都不會誤闖；復位只能 resetCircuits）
        // [星系治理二期 刀三] 冷卻到期（>30min）的 root isRootOpen 回
        // false＝半開放行試探一輪；再熔才計半開失敗（3 次鎖死）。
        if (IngestCircuitBreaker.instance.isRootOpen(root)) {
          debugPrint('[AutoIngest] ⚡ root 熔斷中，跳過: $root');
          continue;
        }
        // [星系治理二期 毒根 2026-12-10] EINTR 毒根降級中——跳過不連坐
        //（30 分鐘冷卻；其他根照常巡邏）
        if (IngestCircuitBreaker.instance.isRootDegraded(root)) {
          debugPrint('[AutoIngest] 🟠 root 毒根降級中，跳過: $root');
          continue;
        }
        try {
          // [教練 Agent 2026-08-21] 24/7 記憶體治理——樹指紋一致就整輪跳過
          //（不重建 records/不寫 manifest/不寫 DB），heap 不再緩漲
          await _indexService.fullScan(root, skipIfUnchanged: true);
        } on ScanAbortedException catch (e) {
          // [小葵 2026-10-31 熔斷器] 閘 A 觸發——root 進冷卻、狀態白話寫明、
          // 活動中心告警。這輪的其他 root 照常掃（一個 root 暴衝不連坐）。
          // [星系治理二期 刀三] 判據已是「新增量」——熔＝真的有爆量新檔。
          IngestCircuitBreaker.instance.tripScan(e.root, e.count);
          _writeStatus('circuit_open: ${e.root} 單輪新增 ${e.count} 筆超過上限 '
              '${IngestCircuitBreaker.instance.limits.scanMaxRecords}，'
              '已暫停該資料夾的自動巡邏（30 分鐘後自動重試）');
          BackgroundTaskRegistry.instance.update(BackgroundTask(
            id: 'auto_ingest',
            name: '自動檔案巡邏',
            detail: '已暫停：$root 熔斷（單輪新增 ${e.count} 筆超過上限）',
            startedAt: DateTime.now(),
            progress: -1,
            current: '熔斷冷卻中（30 分鐘後自動重試）',
          ));
        } catch (e) {
          debugPrint('[AutoIngest] 重掃失敗 ($root): $e');
        }
      }

      // 補嵌新增的 pending 檔（generateEmbeddings 本身冪等：
      // 只處理 DB pending / manifest embedding=false 的）
      _writeStatus('running: 補嵌新增檔案');
      await _indexService.generateEmbeddings();

      // [星系治理 切片1 2026-12-10] 幽靈同步——復用本輪掃描節奏（不新開
      // 平行掃描器）：嵌入完成後比對 asset_index 全列 × 碟上存在性，
      // 不存在標 ghost_at（軟刪）、重現自動復活。root 整碟離線的列
      // 判 UNKNOWN 不動標記（毒鐵則）。失敗 fail-open（不影響嵌入輪）。
      try {
        await GhostSyncService.instance.syncOnce(quiet: true);
      } catch (e) {
        debugPrint('[AutoIngest] 幽靈同步失敗（不影響嵌入輪）: $e');
      }

      // [星系治理 切片2 2026-12-10] 增量歸屬——新檔入庫後接歸屬鏈：
      // 嵌入完成 → 系列鍵/質心雙閘門歸屬（solo 是最後手段不是預設）。
      // 病根：_deriveTopicCluster 只跑 display_title IS NULL 的啟動回填，
      // 增量新檔從未被歸屬 → 全落 solo 外圍星塵殼。限量 500/輪（禮貌）。
      // 失敗 fail-open。
      try {
        await ClusterAssignerService.instance.assign(quiet: true);
      } catch (e) {
        debugPrint('[AutoIngest] 增量歸屬失敗（不影響嵌入輪）: $e');
      }

      // [向量庫補完計劃 §A4 2026-12-19] 孤島哨兵——歸屬鏈之後接空白偵測：
      // 新檔到全庫最近鄰 cosine 距離 > 閾值 → 記帳進
      // brain_state/void_scout_report_v1.json（UI 列表可讀，v0 不主動彈訊）。
      // runGuarded 自帶一天一輪防刷閘（brain_meta 時間戳）。fail-open。
      unawaited(VoidScoutService.instance.runGuarded());

      _writeStatus('idle: ${DateTime.now().toIso8601String()}');
      debugPrint('[AutoIngest] 一輪完成');

      // [星系治理二期 blade6 12-11] 毒根降級痕跡持久化——掃描輪結束時
      // 把熔斷器記憶體層 _degradedRoots 同步一份到 brain_meta
      // 'degraded_roots'（UI/查證可讀；fullScan 的 _markRootDegraded
      // 只在 EINTR 例外路徑落盤，逾時輪結束時記憶體真相源由此補寫）。
      // fail-open：DB 未開時跳過（記憶體層 + 活動中心掛牌仍在）。
      _persistDegradedRoots();

      // [小葵 2026-09-09 Blue 令] 差異嵌入完成 → 自動向量資料素描。
      // 使用者新增/編輯檔案 → 增量嵌入 → 素描自動重跑 → 分類/關聯詞
      // 自動修正（含重複資料夾合併規則：葉段 key 寫回 folder_origin）。
      // 素描失敗不影響嵌入（fail-open）。
      unawaited(() async {
        try {
          await VectorSketchService.instance.run();
          debugPrint('[AutoIngest] ✅ 自動素描完成（分類自動修正）');
        } catch (e) {
          debugPrint('[AutoIngest] 素描失敗（不影響嵌入）: $e');
        }
      }());
    } catch (e) {
      _writeStatus('error: $e');
      debugPrint('[AutoIngest] 輪失敗: $e');
    } finally {
      _scanning = false;
      // 掃描期間又髒了 → 立刻再來一輪
      if (_dirtyRoots.isNotEmpty) _scheduleScan();
    }
  }

  void _writeStatus(String s) {
    // [星系治理二期 刀三 2026-12-10] 每筆狀態帶時戳前綴（ISO）——
    // 過期判讀（「最後更新於」）不必猜；狀態字本身白話繁中不變。
    final stamped = '${DateTime.now().toIso8601String()} | $s';
    // [小葵 2026-09-30 F2] 活動中心掛牌——AutoIngest 全生命週期可視
    final r = BackgroundTaskRegistry.instance;
    final now = DateTime.now();
    if (s.startsWith('running:')) {
      r.update(BackgroundTask(
        id: 'auto_ingest', name: '自動檔案巡邏',
        detail: s.substring(8), startedAt: now,
        progress: -1, current: s.substring(8),
      ));
    } else if (s.startsWith('idle')) {
      r.finish('auto_ingest', note: '一輪完成');
    } else if (s.startsWith('error')) {
      r.finish('auto_ingest', note: '失敗：$s');
    } else if (s.startsWith('circuit_open') || s.startsWith('degraded')) {
      // 熔斷/毒根掛牌（不 finish——巡邏還活著，只是部分根隔離）
      r.update(BackgroundTask(
        id: 'auto_ingest', name: '自動檔案巡邏',
        detail: s, startedAt: now,
        progress: -1, current: s,
      ));
    }
    try {
      final db = BrainDatabase.instance.db;
      db.execute(
        "INSERT OR REPLACE INTO brain_meta (key, value) VALUES ('auto_ingest_status', ?)",
        [stamped],
      );
    } catch (_) {}
  }

  /// [星系治理二期 blade6 12-11] 毒根降級痕跡持久化——把熔斷器
  /// _degradedRoots（單一真相源）同步到 brain_meta 'degraded_roots'
  /// （JSON array：[{root, reason, at}]，最多 10 筆；與 asset_index
  /// _markRootDegraded 同 key 同格式——那邊只在 EINTR 例外路徑寫，
  /// 這邊每輪 idle 時對帳補寫）。fail-open：DB 未開跳過。
  void _persistDegradedRoots() {
    try {
      final cb = IngestCircuitBreaker.instance;
      final roots = cb.degradedRoots;
      if (roots.isEmpty) return; // 無降級不寫（冪等零噪）
      final db = BrainDatabase.instance.db;
      final list = <Map<String, dynamic>>[];
      for (final r in roots) {
        list.add({
          'root': r,
          'reason': 'EINTR/掃描逾時連續 3 輪——blade6 執行期護甲標記',
          'at': DateTime.now().toIso8601String(),
        });
      }
      db.execute(
        "INSERT OR REPLACE INTO brain_meta (key, value) "
        "VALUES ('degraded_roots', ?)",
        [jsonEncode(list)],
      );
    } catch (_) {/* fail-open：記憶體層 + 掛牌仍在 */}
  }

  void dispose() {
    _cycleTimer?.cancel();
    _debounce?.cancel();
    for (final w in _watchers) {
      w.cancel();
    }
    _watchers.clear();
    _started = false;
  }
}
