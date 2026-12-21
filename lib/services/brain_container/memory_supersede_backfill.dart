// memory_supersede_backfill.dart
// [記憶收斂戰線・刀4 前置B 2026-11-26] agent_memories 存量 supersede 補標。
//
// 藍本：/tmp/mem_converge/report.md 刀4 節＋風險表 R-2——
// 「存量無 supersede 標記：agent_memories 表根本無 superseded_by 欄，
// 存量全靠讀時純函式重算殭屍入口撐場——砍 R1 後等於無保護」。
// 刀4 前置A 已補欄（schema v21），本檔把存量逐筆落成欄位標記：
//
//   規則＝[MemoryHealth.topicSupersededIndices] 同款（同 topic:<key> 分組、
//   cap=floor(活條目×0.2)、n<5→0 小本不許改、created_at 舊→新取最舊 cap
//   條）——與讀時重算【完全同語義】，欄位只是重算結果的快取（雙保險）。
//
// ⚠ 鐵律：DB 資料本體永不移除——superseded_by＝標記（隱藏非刪除）、
// expires_at＝until 到期戳（讀時隱藏非刪除）。
//
// 冪等策略（誠實申報）：
//   1. 掃描範圍＝agent_memories 全表 is_archived=0 活條目（含全部層）；
//      已隔離條目（auditAndQuarantine 的 is_archived=1）不動。
//   2. 補標 UPDATE 帶 `superseded_by IS NULL` 防重——重複執行為 no-op。
//      已標條目仍留在分組內（它們照樣被讀端欄位過濾），fixed-point：
//      第二次掃描重算出的 hidden 集合與第一次相同→UPDATE 影響 0 列。
//   3. expires_at 回填只補 NULL 欄（fail-open：無 until/壞日期/±10 年
//      窗外＝NULL 永不過期，MemoryHealth.safeExpiresAt 現成規則）。
//   4. 新寫入（gateway 路）寫時不標 agent 側——靠讀時重算＋下次啟動
//      backfill 追平（同語義下時差無行為差：两条過濾路規則一致）。
//
// 零依賴本服務失敗不擋啟動（比照 MemoryWriter fail-open 慣例）。

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/services/brain_container/memory_health_marker.dart';

/// 補標結果（啟動 log／測試斷言用）。
class SupersedeBackfillReport {
  /// 掃描到的活條目數
  final int scanned;

  /// 本次新標 superseded_by 的列數（冪等重跑＝0）
  final int marked;

  /// 本次新回填 expires_at 的列數（冪等重跑＝0）
  final int expiresFilled;

  /// 跳過原因（table_missing / db_error；正常＝null）
  final String? skipped;

  const SupersedeBackfillReport({
    this.scanned = 0,
    this.marked = 0,
    this.expiresFilled = 0,
    this.skipped,
  });

  @override
  String toString() => 'SupersedeBackfillReport(scanned=$scanned, '
      'marked=$marked, expiresFilled=$expiresFilled'
      '${skipped != null ? ', skipped=$skipped' : ''})';
}

class MemorySupersedeBackfill {
  MemorySupersedeBackfill._();
  static final MemorySupersedeBackfill instance =
      MemorySupersedeBackfill._();

  /// 一次性存量補標（啟動鏈呼叫；冪等，可重複執行）。
  SupersedeBackfillReport runIfNeeded(Database db) {
    try {
      final table =
          db.select("SELECT name FROM sqlite_master WHERE type='table' "
              "AND name='agent_memories'");
      if (table.isEmpty) {
        return const SupersedeBackfillReport(skipped: 'table_missing');
      }
      final cols = db.select('PRAGMA table_info(agent_memories)');
      final hasSuperseded =
          cols.any((c) => c['name'] == 'superseded_by');
      final hasExpires = cols.any((c) => c['name'] == 'expires_at');
      if (!hasSuperseded || !hasExpires) {
        // 欄位尚未補上（v21 ensure/migration 未跑）——跳過，讀端純函式
        // 重算照舊撐場（雙保險的另一半）。
        return const SupersedeBackfillReport(skipped: 'columns_missing');
      }

      // 掃描：全部活條目（layer 不分層——topic 鍵分組全域一致，與
      // 讀時重算同範圍）。created_at null 以 '' 視同最舊（比照純函式契約）。
      final rows = db.select(
          'SELECT id, tags, created_at, content, superseded_by, expires_at '
          'FROM agent_memories WHERE is_archived = 0');
      if (rows.isEmpty) return const SupersedeBackfillReport();

      final ids = [for (final r in rows) r['id'] as String];
      final tags = [for (final r in rows) r['tags'] as String?];
      final createdAt = [
        for (final r in rows) (r['created_at'] as String?) ?? ''
      ];

      // 同款規則重算「誰該被誰蓋」：hidden index → 組內最新條 id
      final hidden = MemoryHealth.topicSupersededIndices(
        tags: tags,
        createdAt: createdAt,
      );
      // 主題鍵 → 該組列 index（與純函式同分組法）
      final byKey = <String, List<int>>{};
      for (var i = 0; i < tags.length; i++) {
        final key = MemoryHealth.topicKeyFromTags(
            MemoryHealth.splitTags(tags[i]));
        if (key == null) continue;
        byKey.putIfAbsent(key, () => []).add(i);
      }
      // 每組最新條（created_at 字典序＝時間序；stable 同時間先出現者在後＝
      // 純函式 take(cap) 取的是排序後最舊 cap 條，最新條＝排序後末位）
      final groupNewest = <int, String>{};
      for (final e in byKey.entries) {
        final sorted = [...e.value]
          ..sort((a, b) => createdAt[a].compareTo(createdAt[b]));
        for (final i in e.value) {
          groupNewest[i] = ids[sorted.last];
        }
      }

      // 補標（UPDATE 帶 IS NULL 防重＝冪等核心）。計數走掃描快照
      // （sqlite3 execute 回傳 void，affected rows 以「原本未標」為準）。
      var marked = 0;
      for (final i in hidden) {
        final alreadyMarked = rows[i]['superseded_by'] != null;
        db.execute(
          'UPDATE agent_memories SET superseded_by = ? '
          'WHERE id = ? AND superseded_by IS NULL',
          [groupNewest[i], ids[i]],
        );
        if (!alreadyMarked) marked++;
      }

      // expires_at 回填（until 內容級解析→欄位級；fail-open 規則現成）
      var expiresFilled = 0;
      for (var i = 0; i < rows.length; i++) {
        if (rows[i]['expires_at'] != null) continue; // 已填＝跳過（冪等）
        final ts = MemoryHealth.safeExpiresAt(rows[i]['content'] as String);
        if (ts == null) continue;
        db.execute(
          'UPDATE agent_memories SET expires_at = ? '
          'WHERE id = ? AND expires_at IS NULL',
          [ts, ids[i]],
        );
        expiresFilled++;
      }

      return SupersedeBackfillReport(
        scanned: rows.length,
        marked: marked,
        expiresFilled: expiresFilled,
      );
    } catch (e) {
      debugPrint('[SupersedeBackfill] ⚠️ 補標失敗（讀端純函式重算照舊撐場）: $e');
      return const SupersedeBackfillReport(skipped: 'db_error');
    }
  }

  /// 讀端 SQL 片段：可見性欄級過濾（現行事實＝未被蓋 AND 未到期）。
  ///
  /// [colPrefix] 別名前綴（例：'m.'）。時間比較走 SQL strftime（零 bind
  /// 參數＝插進任何查詢都不打亂參數順序）。欄位存在性由
  /// BrainDatabase._ensureAgentMemoriesSupersedeColumns 在 initialize
  /// 保證（migration v21＋PRAGMA 雙路）；查詢一律發生在開庫之後。
  static String visibilityClause({String colPrefix = ''}) =>
      'AND ${colPrefix}superseded_by IS NULL '
      'AND (${colPrefix}expires_at IS NULL OR ${colPrefix}expires_at > '
      "(strftime('%s','now')*1000)) ";
}
