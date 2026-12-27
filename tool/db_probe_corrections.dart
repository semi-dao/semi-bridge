import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final db = sqlite3.open(
    '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db',
    mode: OpenMode.readOnly,
  );
  final schema = db.select("SELECT sql FROM sqlite_master WHERE name='correction_events'");
  for (final r in schema) print('SCHEMA: ${r['sql']}');
  final count = db.select('SELECT COUNT(*) AS c FROM correction_events');
  print('COUNT: ${count.first['c']}');
  final cols = db.select('PRAGMA table_info(correction_events)');
  print('COLS: ${cols.map((r) => r['name']).toList()}');
  final recent = db.select('SELECT * FROM correction_events ORDER BY rowid DESC LIMIT 5');
  for (final r in recent) print('ROW: $r');
  db.dispose();
}
