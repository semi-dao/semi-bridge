import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final db = sqlite3.open(
    '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db',
  );

  // schema of belief_gate_log
  final schema = db.select("SELECT sql FROM sqlite_master WHERE name='belief_gate_log'");
  print('=== belief_gate_log schema ===');
  for (final r in schema) { print(r['sql']); }

  // the single row
  final row = db.select('SELECT * FROM belief_gate_log');
  print('\n=== belief_gate_log rows ===');
  for (final r in row) {
    final cols = row.columnNames;
    final buf = StringBuffer();
    for (final c in cols) { buf.write('$c=${r[c]} | '); }
    print(buf);
  }

  // activity of learning-pipeline tables
  print('\n=== pipeline table activity ===');
  final tables = ['correction_events', 'embed_audit', 'event_ledger', 'intentions', 'memory_intentions', 'subdivision_events', 'topic_terms'];
  for (final t in tables) {
    try {
      final cols = db.select('PRAGMA table_info($t)');
      final colNames = cols.map((c) => c['name'] as String).toList();
      var timeCol = colNames.firstWhere(
        (c) => c.contains('time') || c.contains('_at') || c.contains('date'),
        orElse: () => '',
      );
      final rs = timeCol.isEmpty
          ? db.select('SELECT COUNT(*) n FROM $t')
          : db.select('SELECT COUNT(*) n, MIN(datetime($timeCol/1000, \'unixepoch\', \'localtime\')) earliest, MAX(datetime($timeCol/1000, \'unixepoch\', \'localtime\')) latest FROM $t');
      final r = rs.first;
      print('$t: n=${r['n']}' + (timeCol.isEmpty ? '' : ' | $timeCol: ${r['earliest']} ~ ${r['latest']}'));
    } catch (e) {
      print('$t: ERR $e');
    }
  }
  db.dispose();
}
