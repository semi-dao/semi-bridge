// intention_store.dart
// [總體檢第三波 乙1 2026-11-25] intentions 表激活——IntentionRouter 的持久化端
//
// 背景：IntentionRouter（Sprint 2）的意圖閉環是活的（chat_controller →
// brain_reflection_panel 有展示），但意圖只活在記憶體，重開即忘；
// intentions 表 schema 建了卻零讀零寫（總體檢乙1）。
// 處置（Blue 拍板路徑 a）：讓表活過來——
//   - 寫入端：IntentionRouter 每次建立/推進意圖 → upsert 進 intentions 表
//   - 讀取端：IntentionRouter 建立時（chat_controller 延遲初始化=啟動後
//     第一次對話前）從表恢復未閉環的 open/confirmed 意圖
// memory_intentions 中間表不在本接線範圍（見 brain_schema_sql.dart 退役註解）。
//
// 設計紀律：
// - 失敗安靜（意圖閉環是 chat 熱路徑，DB 掛了不能卡對話）
// - DB 資料永不刪——UPDATE 只推進 status，不 DELETE

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

import '../../models/intention_record.dart';
import '../brain_container/brain_database.dart';

/// intentions 表 ↔ [IntentionRecord] 的持久化橋。
///
/// 表欄位對映：
///   id          ← IntentionRecord.id（格式 `int_〈ts〉_〈hash〉`）
///   title       ← userMessage（使用者宣告原文）
///   description ← contextSnapshot（宣告時的上下文快照）
///   question    ← confirmationReply（確認時的回覆）
///   status      ← status.name（open/confirmed/acted/cancelled）
///   created_at  ← createdAtMs（毫秒）
///   resolved_at ← status=acted/cancelled 時寫 updatedAtMs，否則 null
///
/// 啟動恢復只撈未閉環的（open/confirmed）——acted/cancelled 是歷史，
/// 留在表裡即可，不載回記憶體狀態機。
class IntentionStore {
  IntentionStore() : _injectedDb = null;

  /// 測試用：注入臨時庫（生產路徑永远走 BrainDatabase 單例）。
  IntentionStore.forTesting(this._injectedDb);

  final Database? _injectedDb;

  static const int _restoreLimit = 50;

  Database? get _db => _injectedDb ?? BrainDatabase.instance.tryDb;

  /// 寫入/更新一條意圖（INSERT OR REPLACE，冪等）。
  Future<void> upsert(IntentionRecord record) async {
    final db = _db;
    if (db == null) return;
    try {
      final resolved =
          (record.isActed || record.isCancelled) ? record.updatedAtMs : null;
      db.execute(
        'INSERT OR REPLACE INTO intentions '
        '(id, title, description, question, status, created_at, resolved_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          record.id,
          record.userMessage,
          record.contextSnapshot ?? '',
          record.confirmationReply ?? '',
          record.status.name,
          record.createdAtMs,
          resolved,
        ],
      );
    } catch (e) {
      debugPrint('[IntentionStore] upsert 失敗: $e');
    }
  }

  /// 啟動恢復：把表裡未閉環（open/confirmed）的意圖載回記憶體狀態機。
  ///
  /// 回傳依建立時間由舊到新（新的 append 在後面，維持
  /// IntentionRouter「取最近一筆」語意）。
  Future<List<IntentionRecord>> restore() async {
    final db = _db;
    if (db == null) return const [];
    try {
      final rows = db.select(
        'SELECT * FROM intentions '
        "WHERE status IN ('open', 'confirmed') "
        'ORDER BY created_at ASC '
        'LIMIT ?',
        [_restoreLimit],
      );
      return rows.map(_fromRow).toList();
    } catch (e) {
      debugPrint('[IntentionStore] restore 失敗: $e');
      return const [];
    }
  }

  IntentionRecord _fromRow(Map<String, dynamic> row) {
    final statusName = row['status'] as String? ?? 'open';
    return IntentionRecord(
      id: row['id'] as String? ?? '',
      userMessage: row['title'] as String? ?? '',
      contextSnapshot: (row['description'] as String?)?.isEmpty ?? true
          ? null
          : row['description'] as String?,
      createdAtMs: (row['created_at'] as int?) ?? 0,
      updatedAtMs: (row['resolved_at'] as int?) ??
          (row['created_at'] as int?) ??
          0,
      status: IntentionStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => IntentionStatus.open,
      ),
      confirmationReply: (row['question'] as String?)?.isEmpty ?? true
          ? null
          : row['question'] as String?,
    );
  }
}
