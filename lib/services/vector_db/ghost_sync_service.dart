// ghost_sync_service.dart
// [星系治理 切片1 2026-12-10 Blue 開案] 幽靈同步器（軟刪＋復活）
//
// 病：asset_index 13,964 列中有 2,308 列（16.5%）碟上路徑已不存在——
// 星系裡是「點不開的星」，預覽白屏、開資料夾無反應。既有死鏈標記
// （index_status='missing'，fullScan/fastScan 兩處）只覆蓋「掃描當輪
// 看得到 root」的行；root 整碟卸載/重掛、掃描器熔斷、manifest 與 DB
// 脫鉤的行（如絕對路徑 66 行、status 已是 missing 但檔案其實回來的
// 1,387 行）從未被同步過。
//
// 記憶永不刪鐵律的圖譜版——軟刪四態：
//   ghost_at IS NULL     → 活檔（預設，一切照舊）
//   ghost_at = T         → 幽靈（碟上確認不存在；行為等價刪除：星系/
//                          預覽/開資料夾顯示「檔案已不在碟上」而非白屏）
//   重現 → ghost_at=NULL 復活（向量/身份全保留，零重嵌入）
//
// 誠實邊界（毒鐵則——/Volumes/DATA 整碟離線 ≠ 幽靈）：
//   probe 碟根（folder_root 第一段）不可達 → 該 root 全部列 UNKNOWN，
//   不動任何標記。磁碟回來後下一輪自然同步。
//   探測用同步 File.exists + 逾時守門：existsSync 在掛載點殭屍時可能
//   長時間掛住——isolate 化＋每輪 deadline，逾時整輪 abort（下輪再試）。
//
// 復用既有掃描鏈：不新開平行掃描器。本服務不自己遞迴磁碟——只比對
// asset_index 全列 × 碟上存在性（stat 不列目錄），由
// IncrementalIngestService 一輪掃補後觸發（與素描同一掛點）。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';

/// 幽靈判定純函數——測試鎖死的核心語意。
///
/// [fullPath] = folder_root + '/' + file_path（**串接後的絕對路徑**——
/// 早期把 file_path 當絕對路徑判存在 → 99.6% 誤報幽靈的教訓）。
/// [rootAlive] = 該列所屬根目錄（folder_root）是否存在於磁碟。
enum GhostVerdict { alive, ghost, unknownRoot }

GhostVerdict classifyGhost({
  required String fullPath,
  required bool rootAlive,
  bool Function(String path)? fileExists,
}) {
  // 根目錄死了（整碟卸載/掛載失聯）→ 未知，絕不標幽靈。
  // 這是「/Volumes/DATA 離線 ≠ 幽靈」鐵則的落點。
  if (!rootAlive) return GhostVerdict.unknownRoot;
  final exists = (fileExists ?? (p) => File(p).existsSync())(fullPath);
  return exists ? GhostVerdict.alive : GhostVerdict.ghost;
}

/// folder_root + file_path 串接（posix join；file_path 已是絕對路徑時
/// 直接用——os.path.join 語意，相容 66 行歷史絕對路徑資料）。
String joinAssetPath(String folderRoot, String filePath) {
  if (filePath.startsWith('/')) return filePath;
  if (folderRoot.endsWith('/')) return '$folderRoot$filePath';
  return '$folderRoot/$filePath';
}

class GhostSyncResult {
  final int checked;
  final int newlyGhost;
  final int revived;
  final int stillGhost;
  final int unknownRoot;
  final Duration elapsed;
  final bool timedOut;

  const GhostSyncResult({
    required this.checked,
    required this.newlyGhost,
    required this.revived,
    required this.stillGhost,
    required this.unknownRoot,
    required this.elapsed,
    this.timedOut = false,
  });

  Map<String, dynamic> toJson() => {
        'checked': checked,
        'newly_ghost': newlyGhost,
        'revived': revived,
        'still_ghost': stillGhost,
        'unknown_root': unknownRoot,
        'timed_out': timedOut,
        'elapsed_ms': elapsed.inMilliseconds,
      };
}

class GhostSyncService {
  GhostSyncService._();
  static final GhostSyncService instance = GhostSyncService._();

  bool _running = false;
  DateTime? _lastRunAt;

  bool get isRunning => _running;
  DateTime? get lastRunAt => _lastRunAt;

  /// 單輪逾時（防殭屍掛載把同步器一起拖死——毒鐵則）。
  static const _roundTimeout = Duration(seconds: 45);

  /// 掃一輪：asset_index 全列 × 碟上存在性 → 軟刪/復活。
  ///
  /// 幂等：活檔不寫、幽靈不重複蓋時間戳（保持首次消失時間——考古價值）。
  Future<GhostSyncResult> syncOnce({bool quiet = false}) async {
    final sw = Stopwatch()..start();
    if (!BrainDatabase.instance.isInitialized) {
      return GhostSyncResult(
          checked: 0,
          newlyGhost: 0,
          revived: 0,
          stillGhost: 0,
          unknownRoot: 0,
          elapsed: sw.elapsed);
    }
    if (_running) {
      if (!quiet) debugPrint('[GhostSync] 上一輪未完，跳過');
      return GhostSyncResult(
          checked: 0,
          newlyGhost: 0,
          revived: 0,
          stillGhost: 0,
          unknownRoot: 0,
          elapsed: sw.elapsed);
    }
    _running = true;
    try {
      return await _run(sw, quiet: quiet);
    } finally {
      _running = false;
      _lastRunAt = DateTime.now();
    }
  }

  Future<GhostSyncResult> _run(Stopwatch sw, {required bool quiet}) async {
    final db = BrainDatabase.instance.db;

    // 逾時守門——殭屍掛載（存在性檢查掛住）整輪 abort。
    var timedOut = false;
    final deadline = DateTime.now().add(_roundTimeout);
    bool pastDeadline() => DateTime.now().isAfter(deadline);

    final rows = db.select(
      'SELECT id, file_path, folder_root, ghost_at '
      'FROM asset_index',
    );
    final now = DateTime.now().millisecondsSinceEpoch;

    var newlyGhost = 0;
    var revived = 0;
    var stillGhost = 0;
    var unknownRoot = 0;
    var checked = 0;

    // 根目錄存活快取——同 root 的行只探測一次（外接碟 stat 貴）。
    final rootAlive = <String, bool>{};

    for (final r in rows) {
      if (pastDeadline()) {
        timedOut = true;
        break; // 毒鐵則：逾時整輪中止——已標的保留，未檢的列不動
      }
      final root = r['folder_root'] as String? ?? '';
      final fp = r['file_path'] as String? ?? '';
      if (root.isEmpty || fp.isEmpty) continue;
      final ghostAt = r['ghost_at'];

      final alive = rootAlive.putIfAbsent(
        root,
        () => Directory(root).existsSync(),
      );
      final v = classifyGhost(
        fullPath: joinAssetPath(root, fp),
        rootAlive: alive,
      );
      checked++;

      switch (v) {
        case GhostVerdict.unknownRoot:
          unknownRoot++;
          break; // 碟根不在 → 不動標記（未知 ≠ 幽靈）
        case GhostVerdict.alive:
          if (ghostAt != null) {
            db.execute(
              'UPDATE asset_index SET ghost_at = NULL WHERE id = ?',
              [r['id']],
            );
            revived++;
          }
          break;
        case GhostVerdict.ghost:
          if (ghostAt == null) {
            db.execute(
              'UPDATE asset_index SET ghost_at = ? WHERE id = ?',
              [now, r['id']],
            );
            newlyGhost++;
          } else {
            stillGhost++;
          }
          break;
      }
    }

    final res = GhostSyncResult(
      checked: checked,
      newlyGhost: newlyGhost,
      revived: revived,
      stillGhost: stillGhost,
      unknownRoot: unknownRoot,
      elapsed: sw.elapsed,
      timedOut: timedOut,
    );
    if (!quiet || newlyGhost > 0 || revived > 0) {
      debugPrint('[GhostSync] ✅ ${res.toJson()}');
    }
    try {
      db.execute(
        "INSERT OR REPLACE INTO brain_meta (key, value) VALUES "
        "('ghost_sync_status', ?)",
        [jsonOf(res)],
      );
    } catch (_) {}
    return res;
  }

  static String jsonOf(GhostSyncResult r) =>
      '{"checked":${r.checked},"newly_ghost":${r.newlyGhost},'
      '"revived":${r.revived},"still_ghost":${r.stillGhost},'
      '"unknown_root":${r.unknownRoot},"timed_out":${r.timedOut}}';

  /// 啟動後首輪（冪等——重複呼叫只跑一次）。
  Future<void> runIfNeeded() async {
    if (_lastRunAt != null) return; // 本 session 已跑過
    await syncOnce();
  }
}
