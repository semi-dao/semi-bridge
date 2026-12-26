import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final home = Platform.environment['HOME'] ?? '.';
  final brain = sqlite3.open('$home/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db', mode: OpenMode.readOnly);
  var causalPath = '$home/Library/Application Support/bridge_app/causal_ledger.db';
  if (!File(causalPath).existsSync()) {
    causalPath = '$home/Library/Application Support/<APP_SUPPORT_DIR>/causal_ledger.db';
  }
  final causal = sqlite3.open(causalPath, mode: OpenMode.readOnly);

  // schema
  print('=== event_ledger schema ===');
  for (final r in brain.select("PRAGMA table_info(event_ledger)")) {
    print('  ${r["name"]}  ${r["type"]}');
  }
  print('=== agent_causal_ledger schema ===');
  for (final r in causal.select("PRAGMA table_info(agent_causal_ledger)")) {
    print('  ${r["name"]}  ${r["type"]}');
  }

  // 沒配上的樣本各抓 5 個比對
  final reacted = <String>{};
  for (final row in brain.select(
      "SELECT ref_turn_id FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL "
      "AND ref_turn_id NOT LIKE 'compass_%'")) {
    reacted.add(row['ref_turn_id'] as String);
  }
  final byTurn = <String>{};
  for (final r in causal.select(
      "SELECT turn_id FROM agent_causal_ledger "
      "WHERE tool_name='k1_gatekeeper' AND turn_id IS NOT NULL")) {
    byTurn.add(r['turn_id'] as String);
  }
  print('=== 反應輪 turn_id 樣本（前5） ===');
  print('  ' + reacted.take(5).join('\n  '));
  print('=== K1 記帳 turn_id 樣本（前5） ===');
  print('  ' + byTurn.take(5).join('\n  '));

  // K1 全部記帳（含 null turn_id）統計
  final total = causal.select("SELECT COUNT(*) c FROM agent_causal_ledger WHERE tool_name='k1_gatekeeper'");
  final nullTurn = causal.select("SELECT COUNT(*) c FROM agent_causal_ledger WHERE tool_name='k1_gatekeeper' AND (turn_id IS NULL OR turn_id='')");
  print('K1 總記帳: ${total.first["c"]} / turn_id 空值: ${nullTurn.first["c"]}');

  causal.dispose(); brain.dispose();
}
