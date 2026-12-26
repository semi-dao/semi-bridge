import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

String fmt(int? ms) => ms == null ? '-' : DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

void main() {
  final home = Platform.environment['HOME'] ?? '.';
  final brain = sqlite3.open('$home/Library/Application Support/<APP_SUPPORT_DIR>/brain_container.db', mode: OpenMode.readOnly);
  var causalPath = '$home/Library/Application Support/bridge_app/causal_ledger.db';
  if (!File(causalPath).existsSync()) {
    causalPath = '$home/Library/Application Support/<APP_SUPPORT_DIR>/causal_ledger.db';
  }
  final causal = sqlite3.open(causalPath, mode: OpenMode.readOnly);

  // 1. 兩邊時間窗
  final rWin = brain.select("SELECT MIN(ts) a, MAX(ts) b, COUNT(*) c FROM event_ledger WHERE kind='reaction' AND ref_turn_id IS NOT NULL AND ref_turn_id NOT LIKE 'compass_%'").first;
  print('反應錄製窗: ${fmt(rWin["a"])} ~ ${fmt(rWin["b"])}  共 ${rWin["c"]} 筆');
  final cWin = causal.select("SELECT MIN(created_at) a, MAX(created_at) b, COUNT(*) c FROM agent_causal_ledger WHERE tool_name='k1_gatekeeper'").first;
  print('K1 記帳窗: ${cWin["a"]} ~ ${cWin["b"]}  共 ${cWin["c"]} 筆');

  // 2. 反應按天分佈（看哪天斷流）
  print('--- 反應按天 ---');
  for (final r in brain.select("SELECT date(ts/1000,'unixepoch','localtime') d, COUNT(*) c FROM event_ledger WHERE kind='reaction' AND ref_turn_id IS NOT NULL AND ref_turn_id NOT LIKE 'compass_%' GROUP BY d ORDER BY d")) {
    print('  ${r["d"]}: ${r["c"]}');
  }

  // 3. K1 記帳按天分佈
  print('--- K1 按天 ---');
  for (final r in causal.select("SELECT substr(created_at,1,10) d, COUNT(DISTINCT turn_id) c FROM agent_causal_ledger WHERE tool_name='k1_gatekeeper' AND turn_id IS NOT NULL GROUP BY d ORDER BY d")) {
    print('  ${r["d"]}: ${r["c"]}');
  }

  // 4. compass_ 反應有多少（反應機制是否搬家了）
  final comp = brain.select("SELECT COUNT(*) c FROM event_ledger WHERE kind='reaction' AND ref_turn_id LIKE 'compass_%'");
  print('compass_ 開頭的反應: ${comp.first["c"]}');

  // 5. 重疊窗內沒配上的反應：K1 到底有沒有跑那些輪？抽 5 筆查全部工具記帳
  final k1minMs = DateTime.parse(cWin['a'] as String).millisecondsSinceEpoch;
  final recent = brain.select("SELECT ref_turn_id, ts FROM event_ledger WHERE kind='reaction' AND ref_turn_id IS NOT NULL AND ref_turn_id NOT LIKE 'compass_%' AND ts >= $k1minMs ORDER BY ts DESC LIMIT 20");
  print('--- K1 開記 turn_id 之後的反應（前20） ---');
  for (final r in recent) {
    final tid = r['ref_turn_id'] as String;
    final rows = causal.select("SELECT tool_name, intervention FROM agent_causal_ledger WHERE turn_id = ?", [tid]);
    final tools = rows.isEmpty ? '【無任何記帳】' : rows.map((x) => x['tool_name'] as String).toSet().join(',');
    print('  ${fmt(r["ts"])}  $tid  ->  $tools');
  }

  causal.dispose(); brain.dispose();
}
