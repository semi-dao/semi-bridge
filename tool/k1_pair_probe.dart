// 唯讀探針：解剖 K1 配對管線良率。dart run tool/k1_pair_probe.dart
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final home = Platform.environment['HOME']!;
  final bcPath =
      '$home/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db';
  final ledgerPath =
      '$home/Library/Application Support/bridge_app/causal_ledger.db';

  final bc = sqlite3.open(bcPath, mode: OpenMode.readOnly);
  print('== brain_container ==');
  _dumpTables(bc);
  _reactionStats(bc);
  bc.dispose();

  final ledger = sqlite3.open(ledgerPath, mode: OpenMode.readOnly);
  print('== causal_ledger (bridge_app) ==');
  _dumpTables(ledger);
  ledger.dispose();
}

void _dumpTables(Database db) {
  final tables = db.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name");
  for (final row in tables) {
    final name = row['name'] as String;
    final n = db.select('SELECT COUNT(*) AS n FROM "$name"').first['n'];
    print('table=$name rows=$n');
  }
}

void _reactionStats(Database db) {
  print('-- reaction 分佈（每輪取最後一筆）--');
  try {
    final r = db.select('''
      SELECT reaction, COUNT(*) AS n FROM (
        SELECT ref_turn_id, user_reaction AS reaction, MAX(rowid)
        FROM event_ledger
        WHERE kind='reaction' AND ref_turn_id IS NOT NULL
        GROUP BY ref_turn_id
      ) GROUP BY reaction ORDER BY n DESC
    ''');
    for (final row in r) {
      print('reaction=${row['reaction']} turns=${row['n']}');
    }
  } catch (e) {
    print('event_ledger 查詢失敗: $e');
  }
}
