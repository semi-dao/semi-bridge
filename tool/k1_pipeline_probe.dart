// 唯讀探針：K1 配對樣本現況（不寫入任何 DB）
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

  final reacted = <String, String>{};
  for (final row in brain.select(
      "SELECT ref_turn_id, user_reaction FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL "
      "AND ref_turn_id NOT LIKE 'compass_%'")) {
    reacted[row['ref_turn_id'] as String] = (row['user_reaction'] ?? '') as String;
  }
  print('reaction 輪總數（排除 compass_）: ${reacted.length}');

  final byTurn = <String, String>{};
  for (final r in causal.select(
      "SELECT turn_id, intervention FROM agent_causal_ledger "
      "WHERE tool_name='k1_gatekeeper' AND turn_id IS NOT NULL ORDER BY id")) {
    byTurn[r['turn_id'] as String] = (r['intervention'] ?? '') as String;
  }
  print('K1 記帳筆數（有 turn_id）: ${byTurn.length}');

  var accepted = 0, matched = 0, failopen = 0, need = 0, no = 0, unmatched = 0;
  for (final e in reacted.entries) {
    final iv = byTurn[e.key];
    if (iv == null) { unmatched++; continue; }
    matched++;
    if (e.value != 'accepted') continue;
    if (iv.contains('escalate_failopen')) { failopen++; continue; }
    accepted++;
    if (iv.contains('need_memory_lookup')) { need++; } else { no++; }
  }
  print('配對成功: $matched / 沒配上: $unmatched');
  print('可用訓練樣本（accepted 非 failopen）: $accepted（need=$need、no=$no、failopen 排除=$failopen）');

  print('--- 最近 10 筆反應 ---');
  for (final row in brain.select(
      "SELECT ref_turn_id, user_reaction, created_at FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL "
      "AND ref_turn_id NOT LIKE 'compass_%' ORDER BY id DESC LIMIT 10")) {
    print('  ${row["created_at"]}  ${row["user_reaction"]}  ${row["ref_turn_id"]}');
  }

  print('--- 最近 10 筆 K1 記帳 turn_id ---');
  for (final r in causal.select(
      "SELECT turn_id, intervention, created_at FROM agent_causal_ledger "
      "WHERE tool_name='k1_gatekeeper' AND turn_id IS NOT NULL ORDER BY id DESC LIMIT 10")) {
    print('  ${r["created_at"]}  ${r["turn_id"]}  ${r["intervention"]}');
  }

  causal.dispose(); brain.dispose();
}
