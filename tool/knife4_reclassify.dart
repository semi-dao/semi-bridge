// knife4_reclassify.dart — [小葵 2026-12-12 刀四] 全庫 room 重刷一次性腳本。
//
// 規則單一真相源：走 FileClassifier.classify 本體（絕不另寫規則）。
// 重現 App 掃描時的分類條件：
//   fileName / fileExt（DB 欄位原值）/ absolutePath = folder_root + '/' + file_path
//   contentText = null（掃描層當時不帶 content——classify 保守不使用內容層；
//   內容層 0.6 的歷史分類是 identity 補嵌時代的舊路徑，本輪一律以
//   「無內容」呼叫 = 對齊 fullScan _buildRecord 的真實行為）。
//
// 鐵則：
// - 只 UPDATE room / classification_confidence 兩欄。
// - 絕不碰 embedding / embed_source / content_text / index_status / file_hash
//   （刀二已 100% 補章，勿動）。
// - 逐筆只寫「room 或 confidence 有變化」的行（最小寫入）。
// - App 活體運行中：用 sqlite3 事務短批次寫，避開長鎖。
//
// 執行：dart run tool/knife4_reclassify.dart --dry-run  （先看預演）
//       dart run tool/knife4_reclassify.dart --apply     （真正寫入）

// ignore_for_file: avoid_print — 一次性 CLI 工具，stdout 就是交付物。
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/services/vector_db/file_classifier.dart';

void main(List<String> args) {
  final dryRun = !args.contains('--apply');
  final dbPath =
      '${Platform.environment['HOME']}/Library/Application Support/'
      '<APP_SUPPORT_DIR>/brain_container.db';

  if (dryRun) {
    print('=== DRY RUN（不寫入）。加 --apply 真正執行。 ===');
  } else {
    print('=== APPLY 模式：寫入 $dbPath ===');
  }

  final db = sqlite3.open(dbPath, mode: dryRun ? OpenMode.readOnly : OpenMode.readWrite);
  final classifier = FileClassifier.instance;

  final before = <String, int>{};
  for (final row in db.select('SELECT room, COUNT(*) c FROM asset_index GROUP BY room')) {
    before[row['room'] as String] = row['c'] as int;
  }
  print('刷前分佈: ${_fmt(before)}');

  final after = <String, int>{};
  var toUpdate = 0;
  var sameRoom = 0;
  final updates = <List<dynamic>>[]; // [id, room, confidence]
  final changes = <String, int>{};

  final rows = db.select(
      'SELECT id, file_path, folder_root, file_name, file_ext FROM asset_index');
  for (final row in rows) {
    final id = row['id'] as String;
    final filePath = row['file_path'] as String;
    final folderRoot = row['folder_root'] as String;
    final fileName = row['file_name'] as String;
    final fileExt = (row['file_ext'] as String?) ?? '';
    final absPath = '$folderRoot/$filePath';

    final r = classifier.classify(
      fileName: fileName,
      fileExt: fileExt.toLowerCase(),
      absolutePath: absPath,
      // 內容層不帶：對齊 fullScan _buildRecord 行為（classify 當時無 contentText）。
    );

    after[r.room.name] = (after[r.room.name] ?? 0) + 1;

    // 需要比對現值——查回 room（批次撈一次現值 map）
    // 這裡逐筆行為：先撐在記憶體，apply 時一次 UPDATE。
    // （row 沒撈現 room/conf，補一個預撈 map。）
    updates.add([id, r.room.name, r.confidence]);
  }

  // 撈現值對照（一次全撈）
  final current = <String, (String, double)>{};
  for (final row in db.select('SELECT id, room, classification_confidence FROM asset_index')) {
    current[row['id'] as String] = (
      row['room'] as String,
      (row['classification_confidence'] as num).toDouble(),
    );
  }

  for (final u in updates) {
    final id = u[0] as String;
    final newRoom = u[1] as String;
    final newConf = u[2] as double;
    final cur = current[id];
    if (cur == null) continue;
    if (cur.$1 == newRoom && (cur.$2 - newConf).abs() < 0.001) {
      sameRoom++;
      continue;
    }
    toUpdate++;
    final key = '${cur.$1} -> $newRoom';
    changes[key] = (changes[key] ?? 0) + 1;
  }

  print('刷後分佈（預測）: ${_fmt(after)}');
  print('總筆數: ${updates.length}｜不變: $sameRoom｜需重分: $toUpdate');
  print('room 遷移 top 20:');
  final sortedChanges = changes.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final e in sortedChanges.take(20)) {
    print('  ${e.key}: ${e.value}');
  }

  if (!dryRun) {
    print('寫入中…（分批 500 筆/事務）');
    final stmt =
        db.prepare('UPDATE asset_index SET room = ?, classification_confidence = ? WHERE id = ?');
    var done = 0;
    db.execute('BEGIN');
    for (final u in updates) {
      final id = u[0] as String;
      final newRoom = u[1] as String;
      final newConf = u[2] as double;
      final cur = current[id];
      if (cur == null) continue;
      if (cur.$1 == newRoom && (cur.$2 - newConf).abs() < 0.001) continue;
      stmt.execute([newRoom, newConf, id]);
      done++;
      if (done % 500 == 0) {
        db.execute('COMMIT');
        db.execute('BEGIN');
      }
    }
    db.execute('COMMIT');
    stmt.dispose(); // ignore: deprecated_member_use — sqlite3 慣例名，無害。
    print('寫入完成: $done 筆 UPDATE。');

    // 寫後驗證
    final afterReal = <String, int>{};
    for (final row in db.select('SELECT room, COUNT(*) c FROM asset_index GROUP BY room')) {
      afterReal[row['room'] as String] = row['c'] as int;
    }
    print('刷後分佈（實測）: ${_fmt(afterReal)}');
  }

  db.close();
}

String _fmt(Map<String, int> m) {
  final keys = ['stream', 'doors', 'pendulums', 'heartMind', 'fraile', 'bridges'];
  return keys.map((k) => '$k=${m[k] ?? 0}').join(' | ');
}
