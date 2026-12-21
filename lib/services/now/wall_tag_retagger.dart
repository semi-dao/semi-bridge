// wall_tag_retagger.dart
// [2026-12-18 Blue 令·標籤驅動此刻牆·刀1] 一鍵全庫重貼標籤引擎。
//
// Blue 拍板：以後不手動一筆筆貼標——向量庫頁「重新整理標籤」一鍵按規則
// 全庫重貼。詞表真相源＝wall_tag_vocabulary.dart（七個系統詞＋第7類
// 副檔名＋灰區副檔名），本檔只引用、不再另設詞表。
//
// 規則（由特殊到一般，先命中先贏——systemTagFor 純函數）：
//   ① 副檔名命中 kCodeFileExts（純機器檔）→「程式碼」（優先於路徑語意）
//   ② 否則 classifyRoomForWall 路徑語意 → 對房系統詞（六欄詞）
//   ③ 都命中不了且副檔名在 kGrayZoneExts → null＝未歸屬（只洗舊系統詞、
//      不貼新詞，等灰區頁人工歸屬）
//
// 使用者自訂標籤（不屬七詞者）永不動——洗舊只洗系統詞。
//
// 寫回雙路（比照 vault 頁 _applyTag 雙寫先例）：
//   · asset_index.tags：單交易 bulkWriteTagsByPath 一次落地
//   · FileTagStore：每個系統詞一次 bulkSetTagFiles（記憶體先算好完整
//     清單，落地共 ≤8 次 _save——13k+ 筆逐筆 SharedPreferences 寫入會炸）
//   · 寫完 notifyTagsRewritten 廣播 → 此刻牆 debounce 重掃吃新標籤
//
// 確定性鐵則：同庫內容恆同輸出（零隨機源、零時間源）。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../file_tag_store.dart';
import '../vector_db/asset_index_service.dart';
import 'wall_room_classifier.dart';
import 'wall_tag_vocabulary.dart';

/// 全部系統詞（六欄詞＋程式碼）——洗舊詞時要移除的集合。
final Set<String> kAllSystemTagWords = {
  ...kWallRoomTagWords.values,
  kCodeTagWord,
};

/// 一筆重貼判定（純函數，零 IO）。
///
/// [lowerExtWithDot] 小寫帶點副檔名（'.html'）；[path] 給路徑語意規則；
/// [source] 'mobile' 等來源標記。回傳：六欄詞／'程式碼'／null。
/// null＝灰區或未判（只洗舊系統詞，不貼新詞）。
String? retagSystemWordFor({
  required String path,
  required String lowerExtWithDot,
  String source = '',
}) {
  // ① 第7類＝純機器檔優先（Blue 令：程式碼類永不進此刻牆）
  if (kCodeFileExts.contains(lowerExtWithDot)) return kCodeTagWord;
  // ② 路徑語意歸房（規則由特殊到一般）→ 對房系統詞
  final extNoDot =
      lowerExtWithDot.startsWith('.') ? lowerExtWithDot.substring(1) : '';
  final room = classifyRoomForWall(path, ext: extNoDot, source: source);
  final word = kWallRoomTagWords[room];
  if (word != null) return word;
  // ③ 房規則認不到（理論上不發生——bridges 兜底）：灰區副檔名＝null
  if (kGrayZoneExts.contains(lowerExtWithDot)) return null;
  return null;
}

/// 洗舊貼新（純函數）：移除所有系統詞、保留使用者自訂詞、加入新系統詞。
/// 自訂詞原序保留；新詞加在最後。同輸入恆同輸出。
List<String> retagMergeTags({
  required Iterable<String> existing,
  required String? systemWord,
}) {
  final kept = existing.where((t) => !kAllSystemTagWords.contains(t)).toList();
  if (systemWord == null || systemWord.isEmpty) return kept;
  if (kept.contains(systemWord)) return kept;
  return [...kept, systemWord];
}

/// 重貼完成回報（數字只來自真實執行，禁編造）。
class RetagReport {
  const RetagReport({
    required this.total,
    required this.countsByWord,
    required this.grayZoneCount,
    required this.elapsed,
    required this.written,
  });

  /// 總筆數（全庫 asset_index 掃描筆數）
  final int total;

  /// 各系統詞筆數（七詞全列，含 0）
  final Map<String, int> countsByWord;

  /// 未歸屬（灰區）筆數
  final int grayZoneCount;

  /// 實際寫回 DB 的筆數（標籤有變動者）
  final int written;

  /// 耗時
  final Duration elapsed;

  /// SnackBar 人話文案（禁內部術語：無 room/retag/tag 字樣）。
  /// 例：「已重貼 13735 筆：水流 82 · 門 6016 · … · 程式碼 509 · 未歸屬 12」
  String toUserText() {
    final parts = <String>[
      for (final e in kWallRoomTagWords.entries)
        if ((countsByWord[e.value] ?? 0) > 0) '${e.value} ${countsByWord[e.value]}',
      if ((countsByWord[kCodeTagWord] ?? 0) > 0)
        '$kCodeTagWord ${countsByWord[kCodeTagWord]}',
      if (grayZoneCount > 0) '未歸屬 $grayZoneCount',
    ];
    final tail = parts.isEmpty ? '' : '：${parts.join(' · ')}';
    return '已重貼 $total 筆$tail';
  }
}

/// 一鍵重貼引擎——讀 asset_index 全量、記憶體判定、雙寫落地。
class WallTagRetagger {
  WallTagRetagger._();
  static final WallTagRetagger instance = WallTagRetagger._();

  /// 一鍵重貼全庫。回傳真實統計報告。
  ///
  /// DB 不可用＝丟 RetagException（UI 端顯示白話錯誤，不亂洗資料）。
  static Future<RetagReport> retagAllDatabase() async {
    final sw = Stopwatch()..start();
    final svc = AssetIndexService();
    final existing = svc.snapshotAllTags();
    if (existing == null) {
      throw const RetagException('向量資料庫尚未就緒');
    }
    // source 欄（手機上傳圖→水流規則需要）；缺欄 fail-open 空字串。
    var sourceByPath = const <String, String>{};
    try {
      sourceByPath = {
        for (final r in svc.getAllRecords()) r.filePath: r.source,
      };
    } catch (_) {}

    final counts = <String, int>{
      for (final w in kWallRoomTagWords.values) w: 0,
      kCodeTagWord: 0,
    };
    var gray = 0;
    final newTagsByPath = <String, List<String>>{};
    // FileTagStore 批次落地用：系統詞 → 完整檔案清單（記憶體先算好）
    final filesBySystemWord = <String, List<String>>{
      for (final w in kWallRoomTagWords.values) w: <String>[],
      kCodeTagWord: <String>[],
    };

    for (final e in existing.entries) {
      final path = e.key;
      final name = path.split('/').last.toLowerCase();
      final dot = name.lastIndexOf('.');
      final lowerExt = dot <= 0 ? '' : name.substring(dot);
      final word = retagSystemWordFor(
        path: path,
        lowerExtWithDot: lowerExt,
        source: sourceByPath[path] ?? '',
      );
      if (word == null) {
        gray++;
      } else {
        counts[word] = (counts[word] ?? 0) + 1;
        filesBySystemWord[word]?.add(path);
      }
      final merged = retagMergeTags(existing: e.value, systemWord: word);
      // 只在標籤真的變動時寫回（冪等：重跑第二次≈零寫入）
      final before = e.value.toSet();
      if (merged.length != before.length ||
          !merged.toSet().containsAll(before)) {
        newTagsByPath[path] = merged;
      }
    }

    // ── 雙寫落地 ──
    final written = svc.bulkWriteTagsByPath(newTagsByPath);
    try {
      final store = FileTagStore();
      for (final w in filesBySystemWord.keys) {
        await store.bulkSetTagFiles(w, filesBySystemWord[w]!);
      }
    } catch (e) {
      // FileTagStore 落地失敗：DB 已正確寫入，記錄後續行（不吞錯）
      debugPrint('[Retagger] FileTagStore 批次同步失敗: $e');
    }
    // 廣播 vault 變動 → 此刻牆 debounce 重掃吃新標籤＋手機推播
    if (written > 0) svc.notifyTagsRewritten(written);

    sw.stop();
    return RetagReport(
      total: existing.length,
      countsByWord: counts,
      grayZoneCount: gray,
      written: written,
      elapsed: sw.elapsed,
    );
  }

  /// 灰區清單（純函數、零 DB——給 vault 頁即時列表用）。
  ///
  /// 灰區定義（Blue 拍板）：副檔名在 kGrayZoneExts × 第7類副檔名除外 ×
  /// 現有標籤裡沒有任何系統詞（已被歸屬＝不再是灰區）。
  /// 歸屬＝人工貼上任一標籤（六欄系統詞或自訂詞都算「歸家完成」）。
  static bool isGrayZoneItem({
    required String path,
    required Iterable<String> tags,
  }) {
    final name = path.split('/').last.toLowerCase();
    final dot = name.lastIndexOf('.');
    final ext = dot <= 0 ? '' : name.substring(dot);
    if (!kGrayZoneExts.contains(ext)) return false;
    if (kCodeFileExts.contains(ext)) return false;
    // 已被歸屬＝tags 帶任一「系統詞」（六欄詞/程式碼）——與牆端口徑一致
    // （wallItemRoom：未歸屬＝無系統詞→暫不歸房）。自訂詞不改變灰區身分。
    return !tags.any((t) => kAllSystemTagWords.contains(t));
  }
}

class RetagException implements Exception {
  const RetagException(this.message);
  final String message;
  @override
  String toString() => message;
}
