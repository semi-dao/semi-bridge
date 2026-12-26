// knife4_purge.dart — [小葵 2026-12-13 刀四二B] asset_index 垃圾行一次性清除。
//
// 規則單一真相源：FileClassifier._pathBlacklistRe（isBlacklistedPath）——
// 與 knife4_reclassify 同款紀律：絕不另寫規則，直接呼叫本體判定。
// 刪除對象＝isBlacklistedPath 命中的行（瀏覽器 profile 殘骸＋vendored
// 依賴樹＋建置產物），另加三個 classifier 黑名單外的明確垃圾模式：
//   parcel_tracking_db / Site Characteristics（Chrome 殘骸命名）、
//   semidao-contracts/out/**（forge 編譯產物）。
//
// 設計（Blue 令「要清」）：
// - 刪 asset_index 行＝連帶刪 embedding（隨列刪）與 asset_chunks/
//   memory_asset_links 子行（FK ON DELETE CASCADE；PRAGMA foreign_keys
//   由 sqlite3.dart 連線預設開啟前需顯式 ON——本腳本逐表先刪子行再刪母行，
//   不依賴 PRAGMA，雙保險）。
// - 絕不碰其他行：embedding / embed_source / index_status / file_hash
//   一律不動（只刪整列，不 UPDATE 倖存行）。
// - 先 cp 時間戳備份（呼叫端 shell 做，本腳本驗證備份存在才肯 --apply）。
// - FTS（asset_fts 外部內容表，無觸發器）：DELETE 後跑 'rebuild' 重建——
//   與 App memory_layer_service 對 agent_memories_fts 的維護同款協定。
//
// 執行：dart run tool/knife4_purge.dart --dry-run   （列清單不寫入）
//       dart run tool/knife4_purge.dart --apply --backup <備份檔路徑>
//       （--apply 必須帶 --backup 且檔案存在 ≥100MB，否則拒絕執行）

// ignore_for_file: avoid_print — 一次性 CLI 工具，stdout 就是交付物。
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/services/vector_db/file_classifier.dart';

void main(List<String> args) {
  final apply = args.contains('--apply');
  final backupIdx = args.indexOf('--backup');
  final backupPath =
      backupIdx >= 0 && backupIdx + 1 < args.length ? args[backupIdx + 1] : null;

  final dbPath =
      '${Platform.environment['HOME']}/Library/Application Support/'
      '<APP_SUPPORT_DIR>/brain_container.db';

  if (!apply) {
    print('=== DRY RUN（不寫入）。加 --apply --backup <檔> 真正執行。 ===');
  } else {
    // 安全閘：無備份或備份過小（<100MB）一律拒殺。
    if (backupPath == null) {
      stderr.writeln('❌ --apply 必須帶 --backup <備份檔路徑>');
      exit(2);
    }
    final f = File(backupPath);
    if (!f.existsSync() || f.lengthSync() < 100 * 1024 * 1024) {
      stderr.writeln('❌ 備份不存在或過小（<100MB）：$backupPath');
      exit(2);
    }
    print('=== APPLY 模式：寫入 $dbPath（備份 $backupPath） ===');
  }

  final db = sqlite3.open(dbPath,
      mode: apply ? OpenMode.readWrite : OpenMode.readOnly);

  // ── 第 1 步：圈選垃圾行（isBlacklistedPath 本體＋三個補充模式） ──
  // SQL 端先粗撈（LIKE 前置過濾縮小掃描面），再逐筆過 isBlacklistedPath
  // 精判——規則真相源只有一個（classifier 本體）。
  final candidates = <String>[];
  final coarse = db.select('''
    SELECT id, file_path, folder_root FROM asset_index
    WHERE file_path LIKE '%browser-profile%' OR folder_root LIKE '%browser-profile%'
       OR file_path LIKE '%node_modules%'
       OR file_path LIKE '%.pub-cache%'
       OR file_path LIKE '%openzeppelin%'
       OR file_path LIKE '%forge-std%'
       OR file_path LIKE '%/Cache/%'
       OR file_path LIKE '%GPUPersistentCache%'
       OR file_path LIKE '%.db-journal%'
       OR file_path LIKE '%leveldb%'
       OR file_path LIKE '%Code Cache%'
       OR file_path LIKE '%parcel_tracking_db%'
       OR file_path LIKE '%Site Characteristics%'
       OR file_path LIKE '%/build/%'
       OR file_path LIKE 'semidao-contracts/out/%'
  ''');
  final segmentCount = <String, int>{};
  for (final row in coarse) {
    final id = row['id'] as String;
    final ap = '${row['folder_root']}/${row['file_path']}';
    final isBl = FileClassifier.isBlacklistedPath(ap);
    final isExtra = (row['file_path'] as String).contains('parcel_tracking_db') ||
        (row['file_path'] as String).contains('Site Characteristics') ||
        (row['file_path'] as String).startsWith('semidao-contracts/out/');
    if (isBl || isExtra) {
      candidates.add(id);
      segmentCount[_segmentOf(row['file_path'] as String)] =
          (segmentCount[_segmentOf(row['file_path'] as String)] ?? 0) + 1;
    }
  }

  final total = db.select('SELECT COUNT(*) c FROM asset_index').first['c'] as int;
  print('總筆數: $total｜圈選垃圾行: ${candidates.length}');

  print('各段筆數:');
  final segSorted = segmentCount.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final e in segSorted) {
    print('  ${e.key}: ${e.value}');
  }

  if (candidates.isEmpty) {
    print('無垃圾行，收工。');
    db.close();
    return;
  }

  // ── 第 2 步：dry-run 列前 30 筆樣本 ──
  if (!apply) {
    final sample = db.select('''
      SELECT folder_root, file_path FROM asset_index
      WHERE id IN (${List.filled(candidates.length, '?').join(',')})
      LIMIT 30
    ''', candidates);
    print('樣本（前 30 筆）:');
    for (final row in sample) {
      print('  ${row['folder_root']}/${row['file_path']}');
    }
    db.close();
    return;
  }

  // ── 第 3 步：apply——先子行後母行（不依賴 FK PRAGMA，雙保險） ──
  final ph = List.filled(candidates.length, '?').join(',');
  db.execute('BEGIN');

  final chunkDel = db.select('SELECT COUNT(*) c FROM asset_chunks WHERE asset_id IN ($ph)',
      candidates).first['c'] as int;
  db.execute('DELETE FROM asset_chunks WHERE asset_id IN ($ph)', candidates);
  final memLinkDel = db.select(
          'SELECT COUNT(*) c FROM memory_asset_links WHERE asset_id IN ($ph)',
          candidates).first['c'] as int;
  db.execute('DELETE FROM memory_asset_links WHERE asset_id IN ($ph)', candidates);
  db.execute('DELETE FROM task_asset_links WHERE asset_id IN ($ph)', candidates);
  db.execute(
      'DELETE FROM asset_causal_links WHERE cause_id IN ($ph) OR effect_id IN ($ph)',
      [...candidates, ...candidates]);

  final assetDel = db.select('SELECT COUNT(*) c FROM asset_index WHERE id IN ($ph)',
      candidates).first['c'] as int;
  db.execute('DELETE FROM asset_index WHERE id IN ($ph)', candidates);
  db.execute('COMMIT');

  print('刪除完成：asset_index $assetDel 筆｜asset_chunks $chunkDel 筆｜'
      'memory_asset_links $memLinkDel 筆');

  // ── 第 4 步：FTS rebuild（外部內容表協定） ──
  db.execute("INSERT INTO asset_fts(asset_fts) VALUES('rebuild')");
  print('FTS rebuild 完成。');

  // ── 第 5 步：寫後驗證 ──
  final after = db.select('SELECT COUNT(*) c FROM asset_index').first['c'] as int;
  final embedded =
      db.select('SELECT COUNT(embedding) c FROM asset_index').first['c'] as int;
  final rooms = <String, int>{};
  for (final row in db.select('SELECT room, COUNT(*) c FROM asset_index GROUP BY room')) {
    rooms[row['room'] as String] = row['c'] as int;
  }
  final ftsCount = db.select('SELECT COUNT(*) c FROM asset_fts').first['c'] as int;
  print('刪後總筆數: $after（預期 ${total - assetDel}）');
  print('刪後 embedding: $embedded｜FTS 行數: $ftsCount');
  print('刪後六房: ${rooms.entries.map((e) => '${e.key}=${e.value}').join(' | ')}');
  // integrity 快查
  final fk = db.select('PRAGMA foreign_key_check').toList();
  print('foreign_key_check: ${fk.isEmpty ? "OK（零違規）" : "❌ ${fk.length} 筆違規"}');
  db.close();
}

/// 段名歸類（報表用，僅統計不影響判定）。
String _segmentOf(String filePath) {
  if (filePath.contains('browser-profile')) return 'browser-profile';
  if (filePath.contains('openzeppelin')) return 'openzeppelin-contracts';
  if (filePath.contains('forge-std')) return 'forge-std';
  if (filePath.contains('parcel_tracking_db')) return 'parcel_tracking_db';
  if (filePath.contains('Site Characteristics')) return 'Site Characteristics';
  if (filePath.startsWith('semidao-contracts/out/')) return 'semidao-contracts/out';
  if (filePath.contains('/build/')) return '/build/';
  if (filePath.contains('/Cache/') || filePath.contains('GPUPersistentCache')) {
    return 'Chrome cache';
  }
  return '其他';
}
