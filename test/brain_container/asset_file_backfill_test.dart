// asset_file_backfill_test.dart
// [小葵 2026-10-30 暴衝案刀4 回歸鎖] backfill SELECT 必須排除 identity 終態列。
// 舊條件 '!= content' → identity 列被選中 → UPDATE 觸發 trg_identity_guard
// RAISE(ABORT 1811) 回滾整批 → 檔案都在磁碟 → 每輪重選同一批無限循環
// （實測 file_backfill_progress = 37680/24938，繞 600+ 圈，全為無效功）。
//
// 本測試鎖三件事：
// 1. identity 列不進 backfill 待辦集
// 2. unreadable 列不進 backfill 待辦集（冪等：已判定不可讀不重試）
// 3. metadata 列照常進（唯一合法的補嵌對象）
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database db;

  setUp(() {
    db = sqlite3.openInMemory();
    db.execute('''
      CREATE TABLE asset_index (
        id TEXT PRIMARY KEY,
        file_path TEXT,
        folder_root TEXT,
        file_name TEXT,
        display_title TEXT,
        file_ext TEXT,
        embed_source TEXT,
        embedding BLOB,
        content_text TEXT
      )
    ''');
    db.execute('''
      CREATE TRIGGER trg_identity_guard
      BEFORE UPDATE OF embed_source ON asset_index
      FOR EACH ROW
      WHEN OLD.embed_source = 'identity' AND NEW.embed_source != 'identity'
      BEGIN
        SELECT RAISE(ABORT, 'identity is terminal state');
      END
    ''');
  });

  tearDown(() => db.close());

  // 與 AssetFileBackfillService._textExts 同步的精簡版（測試用）
  const textExts = ['.md', '.txt', '.json', '.csv'];
  final extList = textExts.map((e) => "'$e'").join(',');

  // [10-30 刀4] 修復後的篩選條件——與 service 兩處 SELECT 同步
  const fixedPredicate =
      "COALESCE(embed_source,'') NOT IN ('content', 'identity', 'unreadable')";

  void seed(String id, String ext, String? src) {
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "display_title, file_ext, embed_source) VALUES (?, ?, '/', ?, ?, ?, ?)",
      [id, '$id$ext', '$id$ext', id, ext, src],
    );
  }

  group('FileBackfill 待辦集篩選 [10-30 暴衝案刀4 回歸鎖]', () {
    test('identity 終態列不進待辦集（無限循環根因）', () {
      seed('a', '.md', 'identity');
      seed('b', '.txt', 'identity');
      final rows = db.select(
        "SELECT id FROM asset_index WHERE $fixedPredicate "
        "AND LOWER(COALESCE(file_ext,'')) IN ($extList)",
      );
      expect(rows.map((r) => r['id']), isEmpty,
          reason: 'identity 是終態，UPDATE 必 1811——進了就永遠出不去');
    });

    test('unreadable 列不進待辦集（冪等不重試）', () {
      seed('c', '.json', 'unreadable');
      final rows = db.select(
        "SELECT id FROM asset_index WHERE $fixedPredicate "
        "AND LOWER(COALESCE(file_ext,'')) IN ($extList)",
      );
      expect(rows.map((r) => r['id']), isEmpty);
    });

    test('metadata 列照常進待辦集（唯一合法補嵌對象）', () {
      seed('d', '.csv', 'metadata');
      seed('e', '.md', null); // 空 source = 從未嵌入，也該補
      final rows = db.select(
        "SELECT id FROM asset_index WHERE $fixedPredicate "
        "AND LOWER(COALESCE(file_ext,'')) IN ($extList)",
      );
      expect(rows.map((r) => r['id']).toSet(), {'d', 'e'});
    });

    test('修復前的無限循環現場重現（舊條件 + identity → 1811 回滾循環）', () {
      seed('x', '.md', 'identity');
      // 舊條件會選出 identity 列
      final oldRows = db.select(
        "SELECT id FROM asset_index WHERE COALESCE(embed_source,'') != 'content' "
        "AND LOWER(COALESCE(file_ext,'')) IN ($extList)",
      );
      expect(oldRows.map((r) => r['id']), ['x'],
          reason: '舊條件確實會選出 identity——這是 bug 現場');
      // 且對它 UPDATE 必炸 1811（trg_identity_guard），整批回滾
      expect(
        () => db.execute(
          "UPDATE asset_index SET embedding = ?, content_text = 't', "
          "embed_source = 'content' WHERE id = 'x'",
          [Uint8List(32)],
        ),
        throwsA(isA<SqliteException>()),
        reason: 'trg_identity_guard 擋下——所以舊循圈永遠出不去',
      );
    });
  });
}
