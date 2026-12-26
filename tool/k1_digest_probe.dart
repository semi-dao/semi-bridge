import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final home = Platform.environment['HOME'] ?? '.';
  var causalPath =
      '$home/Library/Application Support/bridge_app/causal_ledger.db';
  if (!File(causalPath).existsSync()) {
    causalPath = '$home/Library/Application Support/'
        '<APP_SUPPORT_DIR>/causal_ledger.db';
  }
  final brainPath = '$home/Library/Application Support/'
      '<APP_SUPPORT_DIR>/brain_container.db';
  final causal = sqlite3.open(causalPath);
  final brain = sqlite3.open(brainPath);

  final reacted = <String, String>{};
  for (final row in brain.select(
      "SELECT ref_turn_id, user_reaction FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL "
      "AND ref_turn_id NOT LIKE 'compass_%'")) {
    reacted[row['ref_turn_id'] as String] =
        (row['user_reaction'] ?? '') as String;
  }

  var shown = 0;
  for (final row in causal.select(
      "SELECT turn_id, intervention, context_digest FROM agent_causal_ledger "
      "WHERE tool_name='k1_gatekeeper' AND turn_id IS NOT NULL ORDER BY id")) {
    final tid = row['turn_id'] as String;
    if (reacted[tid] != 'accepted') continue;
    final digest = (row['context_digest'] ?? '') as String;
    final idx = digest.indexOf('使用者最新訊息：');
    if (idx < 0) {
      final head = digest.length > 200 ? digest.substring(0, 200) : digest;
      print('=== $tid: 【無標記】digest 開頭：');
      print(head.replaceAll('\n', '⏎'));
      print('');
      continue;
    }
    var after = digest.substring(idx);
    if (after.length > 400) after = after.substring(0, 400);
    print('=== $tid（${row['intervention']}）');
    print(after.replaceAll('\n', '⏎'));
    print('');
    shown++;
  }
  print('共顯示 $shown 筆');
  causal.close();
  brain.close();
}
