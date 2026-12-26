import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final home = Platform.environment['HOME']!;
  final db = sqlite3.open(
      '$home/Library/Application Support/bridge_app/causal_ledger.db');
  db.execute(
      "ATTACH '$home/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db' AS brain");
  print('--- reaction 依日分佈（正確轉換）---');
  for (final r in db.select(
      "SELECT date(ts/1000, 'unixepoch', 'localtime') d, COUNT(*) c FROM brain.event_ledger WHERE kind='reaction' GROUP BY d ORDER BY d")) {
    print('${r['d']}: ${r['c']}');
  }
  db.dispose();
}
