// memory_health.dart
// [OPTIMIZE 戰線 W2+W5 合併刀 2026-11-24] 記憶層健康機制——DB 操作層。
//
// 四項機制的落地實裝（純函式核心見 memory_health_marker.dart）：
// 1. `· until YYYY-MM-DD` 後綴：寫入端解析進 expires_at 欄（fail-open），
//    讀取端 SQL（superseded/expires）＋ pipeline 內容級 until 過濾。
//    過期＝隱藏非刪除，DB 本體不動。
// 2. 同主題鍵（tag `topic:<key>`）覆蓋：舊條標 superseded_by＝新 ID。
// 3. 模型批次變更上限 floor(n×0.2)、n<5→0：守門在寫入管線層
//    （applyTopicMerge 內，超限的舊條不被標記＝繼續可見）。
// 4. 寫時合併 applyTopicMerge：MemoryWriter 同一 transaction 順路執行
//    ——同鍵覆蓋標記＋只掃該主題鍵＋數值互斥矛盾標記為歷史值
//    （integration_result='historical-value'）。不做全庫掃、不另設排程。
//
// 讀取端接線（進 prompt 的實際呼叫鏈，grep 可驗）：
// - chat_controller L1798 → getFormattedContext → retrieveMemories →
//   MemoryRetrievalPipeline.retrieve ← until 內容級過濾點
//   （superseded/expires_at 欄級過濾在 ConnectionRepository SQL，v18 既有）
// - chat_controller L1811 → MemoryLayerService.buildInjectionSection →
//   workingSnapshot ← L1-L3 注入的 until 過濾點

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/services/brain_container/memory_health_marker.dart';

export 'package:bridge_app/services/brain_container/memory_health_marker.dart'
    show MemoryHealth;

/// 寫時合併器——被 [MemoryWriter] 在寫入 transaction 內呼叫。
///
/// 獨立成 static 函式（吃裸 Database）以便單測直打 production 路徑，
/// 行為與正式寫入完全同一份程式碼。
class MemoryHealthMerger {
  MemoryHealthMerger._();

  /// 寫時合併（鐵律：只標記、只 UPDATE 可見性欄位，資料本體永不动）。
  ///
  /// 在 [db] 的【既有 transaction】內執行（呼叫端 MemoryWriter.writeMany
  /// 已 BEGIN，本函式不自行 COMMIT/ROLLBACK）。
  ///
  /// 步驟（全部限定在主題鍵 [topicKey] 的條目範圍——不做全庫掃）：
  /// 1. 取該主題鍵的活條目（superseded_by IS NULL AND archived=0，
  ///    排除新條自身；含已過期條＝「只掃該主題鍵的過期條」順路收編）
  /// 2. n=活條目數（含新條）；cap=floor(n×0.2)，n<5→cap=0（小本不許改）
  /// 3. 依 created_at 舊→新排序取前 cap 條標 superseded_by=新ID；
  ///    數值互斥者另標 integration_result='historical-value'（歷史值）
  ///
  /// 回傳 actually marked 數（供 log/測試）。任何 DB 異常向上丟由
  /// 呼叫端 transaction 一併 ROLLBACK（寫入主體優先）。
  static int applyTopicMerge(
    Database db, {
    required String topicKey,
    required String newMemoryId,
    required String newContent,
    required int nowMs,
  }) {
    // LIKE 萬用字元跳脫（主題鍵可能含 %/_）——ESCAPE 用 '!'（跳脫字元
    // 自身也要 doubling），完全避開跳脫字元在 SQL/Dart 雙層字串裡的引用地雷。
    final escaped = topicKey
        .replaceAll('!', '!!')
        .replaceAll('%', '!%')
        .replaceAll('_', '!_');
    final likePattern = '"${MemoryHealth.topicTagPrefix}$escaped"';

    final rows = db.select(
      "SELECT id, content FROM memories "
      "WHERE tags LIKE '%' || ? || '%' ESCAPE '!' "
      "  AND superseded_by IS NULL AND archived = 0 AND id != ? "
      "ORDER BY created_at ASC", // 舊→新：先標最舊（cap 截斷時留新）
      [likePattern, newMemoryId],
    );

    final n = rows.length + 1; // 活條目數＝既有＋新條
    final cap = MemoryHealth.batchChangeCap(n);
    if (cap <= 0) {
      if (rows.isNotEmpty) {
        debugPrint('[MemoryHealth] 主題 $topicKey 活條目 n=$n < '
            '${MemoryHealth.smallLedgerFloor}（小本）→ 模型覆蓋上限 0，'
            '${rows.length} 條舊條不動');
      }
      return 0;
    }

    var marked = 0;
    for (final r in rows) {
      if (marked >= cap) {
        debugPrint('[MemoryHealth] 主題 $topicKey 觸及 floor(n×0.2)='
            '$cap 上限，剩餘 ${rows.length - marked} 條不標（繼續可見）');
        break;
      }
      final id = r['id'] as String;
      final oldContent = r['content'] as String? ?? '';
      final historical = MemoryHealth.numericContradiction(
          cleanForCompare(oldContent), cleanForCompare(newContent));
      db.execute(
        'UPDATE memories SET superseded_by = ?, updated_at = ?, '
        'integration_result = CASE WHEN ? THEN \'historical-value\' '
        'ELSE integration_result END '
        'WHERE id = ? AND superseded_by IS NULL',
        [newMemoryId, nowMs, historical ? 1 : 0, id],
      );
      marked++;
      debugPrint('[MemoryHealth] 同鍵覆蓋: $id → superseded_by=$newMemoryId'
          '${historical ? '（數值互斥＝歷史值）' : ''}');
    }
    return marked;
  }

  /// 比對前剝 until 後綴（到期標記不是內容的一部分）。
  static String cleanForCompare(String content) =>
      MemoryHealth.cleanContent(content);
}
