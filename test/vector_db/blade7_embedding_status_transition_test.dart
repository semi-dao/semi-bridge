// blade7_embedding_status_transition_test.dart
// [小葵 2026-12-11 星系治理二期 blade7] 回歸鎖——嵌入成功 → index_status
// 轉 indexed 的狀態機契約。
//
// 病根（12-11 定讞）：AssetFileBackfillService 等補嵌服務寫入
// embedding/content_text/embed_source 但「不轉 index_status」——pending
// 列被補嵌後「有向量但卡 pending」（探針 1211D-I 全中：embedding=3072
// 但 st=pending）。所有消費端（hybrid_search / cluster_assigner /
// cross_reference / generateEmbeddings 候選集）都過濾 ='indexed' →
// 有向量等於隱形。embed_audit 觸發器 NULL!='content' 為 NULL 不觸發，
// 病徵無聲。
//
// 契約：任何「寫 embedding 成功」的 UPDATE 都必須同時宣告
// index_status='indexed'＋indexed_at。本測試用真 sqlite3 記憶體庫
// （含 trg_identity_guard 終態守門——與 brain_schema_sql.dart 同款），
// 走與補嵌服務同款的 UPDATE 語句，驗證：
//   1. pending 列補嵌成功後 → indexed（不卡 pending）
//   2. identity 終態列 → 守門不破（1811 不炸、批次不回滾）
//   3. 「有向量非 indexed」掃毒斷言收斂到 0 筆
//   4. 靜態抽查：六個 blade7 修正寫入點的 SQL 都含轉態欄位
//
// 不初始化真 BrainDatabase（24/7 活體）；測試自建 schema。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database db;

  setUp(() {
    db = sqlite3.openInMemory();
    // 與 brain_schema_sql.dart asset_index 同構（僅測試所需欄位）
    db.execute('''
      CREATE TABLE asset_index (
        id TEXT PRIMARY KEY,
        file_path TEXT NOT NULL UNIQUE,
        folder_root TEXT NOT NULL,
        file_name TEXT NOT NULL,
        file_ext TEXT,
        file_size INTEGER NOT NULL,
        file_modified INTEGER NOT NULL,
        index_status TEXT NOT NULL DEFAULT 'pending',
        indexed_at INTEGER,
        content_text TEXT,
        embed_source TEXT,
        embedding BLOB
      )
    ''');
    // 終態守門（同 trg_identity_guard）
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

  tearDown(() {
    db.close();
  });

  test('[blade7] 補嵌 UPDATE 轉態：pending → indexed（不卡 pending）', () {
    // 佈置：一筆 pending 文字資產（模擬 12-11 探針病況）
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "file_size, file_modified, index_status) "
      "VALUES ('p1', 'probe_1211D.md', '/root', 'probe_1211D.md', 270, 0, "
      "'pending')",
    );

    // blade7 後的 AssetFileBackfill UPDATE 語句（含 index_status 轉態）
    final blob = _vecToBlob(List.filled(768, 0.5));
    db.execute(
      "UPDATE asset_index SET embedding = ?, content_text = ?, "
      "embed_source = 'content', "
      "index_status = 'indexed', indexed_at = ? "
      "WHERE id = ? AND COALESCE(embed_source, '') != 'identity'",
      [blob, '內文', DateTime.now().millisecondsSinceEpoch, 'p1'],
    );

    final row = db.select(
      "SELECT index_status, embed_source, embedding IS NOT NULL AS has_vec "
      "FROM asset_index WHERE id = 'p1'",
    ).first;
    expect(row['index_status'], 'indexed',
        reason: 'blade7 核心契約：嵌入成功必轉 indexed——有向量卡 pending 是隱形病');
    expect(row['embed_source'], 'content');
    expect(row['has_vec'], 1);
  });

  test('[blade7] identity 終態守門：批次 UPDATE 不炸、不回滾整批', () {
    // 佈置：一筆 identity 終態 + 一筆 pending（同批）
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "file_size, file_modified, index_status, embed_source) "
      "VALUES ('i1', 'ident.md', '/root', 'ident.md', 10, 0, "
      "'indexed', 'identity')",
    );
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "file_size, file_modified, index_status) "
      "VALUES ('p2', 'pending.md', '/root', 'pending.md', 10, 0, 'pending')",
    );

    // 模擬 AssetContentReembed 批次（BEGIN...UPDATE...COMMIT，identity
    // 守門在 WHERE——同 blade7 修正後語句）
    final blob = _vecToBlob(List.filled(768, 0.25));
    db.execute('BEGIN');
    try {
      for (final id in ['i1', 'p2']) {
        db.execute(
          "UPDATE asset_index SET embedding = ?, embed_source = 'content', "
          "index_status = 'indexed', indexed_at = ? "
          "WHERE id = ? AND COALESCE(embed_source, '') != 'identity'",
          [blob, DateTime.now().millisecondsSinceEpoch, id],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }

    final ident = db.select(
      "SELECT index_status, embed_source FROM asset_index WHERE id = 'i1'",
    ).first;
    expect(ident['embed_source'], 'identity',
        reason: '終態不破（trg_identity_guard 語意）');
    final pending = db.select(
      "SELECT index_status FROM asset_index WHERE id = 'p2'",
    ).first;
    expect(pending['index_status'], 'indexed',
        reason: '同批 pending 補嵌成功且轉態——identity 混入不回滾整批');
  });

  test('[blade7] 掃毒斷言：無「有向量卡 pending」列（收斂到 0）', () {
    final blob = _vecToBlob(List.filled(768, 0.1));
    // 佈置：健康的 indexed + 病況 pending（有向量）
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "file_size, file_modified, index_status, embedding) "
      "VALUES ('ok', 'ok.md', '/root', 'ok.md', 10, 0, 'indexed', ?)",
      [blob],
    );
    db.execute(
      "INSERT INTO asset_index (id, file_path, folder_root, file_name, "
      "file_size, file_modified, index_status, embedding) "
      "VALUES ('sick', 'sick.md', '/root', 'sick.md', 10, 0, 'pending', ?)",
      [blob],
    );
    // 12-11 病況斷言（blade7 前為 1）
    final sick = db.select(
      "SELECT COUNT(*) AS n FROM asset_index "
      "WHERE embedding IS NOT NULL AND index_status = 'pending'",
    ).first['n'] as int;
    expect(sick, greaterThanOrEqualTo(1),
        reason: '佈置驗證：病況列存在（有向量卡 pending）');

    // blade7 修復動作：補嵌服務掃過後（同 UPDATE 語句）→ 斷言歸零
    db.execute(
      "UPDATE asset_index SET index_status = 'indexed', indexed_at = ? "
      "WHERE embedding IS NOT NULL AND index_status = 'pending' "
      "  AND COALESCE(embed_source, '') != 'identity'",
      [DateTime.now().millisecondsSinceEpoch],
    );
    final after = db.select(
      "SELECT COUNT(*) AS n FROM asset_index "
      "WHERE embedding IS NOT NULL AND index_status = 'pending'",
    ).first['n'] as int;
    expect(after, 0, reason: 'blade7 收斂斷言：全庫無「有向量卡 pending」');
  });

  test('[blade7] 真實修正語句抽查：六個寫入點 SQL 都含轉態欄位', () {
    // 靜態鎖：抽原始碼，六個 blade7 修正的寫入點 UPDATE 必含
    // index_status = 'indexed'（防未來改動把轉態拔掉）。
    final files = <String, List<String>>{
      'lib/services/brain_container/asset_file_backfill_service.dart': [
        "index_status = 'indexed', indexed_at = ?",
      ],
      'lib/services/brain_container/asset_content_reembed_service.dart': [
        "index_status = 'indexed', indexed_at = ?",
      ],
      'lib/services/brain_container/asset_reembed_service.dart': [
        "index_status = 'indexed', indexed_at = ?",
      ],
      'lib/services/vector_db/media_ingest_hook.dart': [
        "index_status = 'indexed', indexed_at = ?",
      ],
      'lib/services/vector_db/eg2_reembed_service.dart': [
        "embed_model_version = ?, index_status = 'indexed', ",
      ],
      'lib/services/vector_db/identity_reembed_service.dart': [
        "embed_source = 'identity', ",
        "index_status = 'indexed', ",
      ],
    };
    final repo = Directory.current.path;
    for (final entry in files.entries) {
      final f = File('$repo/${entry.key}');
      expect(f.existsSync(), isTrue, reason: '${entry.key} 應存在');
      final src = f.readAsStringSync();
      for (final needle in entry.value) {
        expect(src.contains(needle), isTrue,
            reason: '${entry.key} 應含轉態語句片段：$needle '
                '（blade7 契約：寫 embedding 必轉 indexed）');
      }
    }
  });
}

/// 與 AssetFileBackfillService._vecToBlob 同款
List<int> _vecToBlob(List<double> vec) {
  final bytes = ByteData(vec.length * 4);
  for (var i = 0; i < vec.length; i++) {
    bytes.setFloat32(i * 4, vec[i], Endian.little);
  }
  return bytes.buffer.asUint8List();
}
