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
  final causal = sqlite3.open(causalPath);
  final brain = sqlite3.open('$home/Library/Application Support/'
      '<APP_SUPPORT_DIR>/brain_container.db');

  // 1. 反應層（後蓋前＝每輪最後一筆）
  final lastReaction = <String, String>{};
  var compassRows = 0;
  var totalReactionRows = 0;
  for (final r in brain.select(
      "SELECT ref_turn_id, user_reaction FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL ORDER BY rowid")) {
    totalReactionRows++;
    final tid = r['ref_turn_id'] as String;
    if (tid.startsWith('compass_')) {
      compassRows++;
      continue;
    }
    lastReaction[tid] = (r['user_reaction'] ?? '') as String;
  }

  // 2. K1 記帳層
  final k1Turns = <String, String>{};
  final k1Digests = <String, String>{};
  for (final r in causal.select(
      "SELECT turn_id, intervention, context_digest FROM "
      "agent_causal_ledger WHERE tool_name='k1_gatekeeper' "
      "AND turn_id IS NOT NULL ORDER BY rowid")) {
    final tid = r['turn_id'] as String;
    k1Turns[tid] = (r['intervention'] ?? '') as String;
    k1Digests[tid] = (r['context_digest'] ?? '') as String;
  }

  // 3. 漏斗
  var accepted = 0, noK1 = 0, failopen = 0, paired = 0;
  var noDigestMatch = 0, tooLong = 0, finalOk = 0;
  final missSamples = <String>[];
  final k1KeySamples = k1Turns.keys.take(5).toList();
  for (final e in lastReaction.entries) {
    if (e.value != 'accepted') continue;
    accepted++;
    final iv = k1Turns[e.key];
    if (iv == null) {
      noK1++;
      if (missSamples.length < 8) missSamples.add(e.key);
      continue;
    }
    if (iv.contains('escalate_failopen')) {
      failopen++;
      continue;
    }
    paired++;
    final digest = k1Digests[e.key] ?? '';
    final m = RegExp('使用者最新訊息：(.*)').firstMatch(digest);
    if (m == null) {
      noDigestMatch++;
      continue;
    }
    final text = m.group(1)!.trim();
    if (text.isEmpty || text.length > 500) {
      tooLong++;
      continue;
    }
    finalOk++;
  }

  print('=== 漏斗解剖 ===');
  print('reaction 原始列=$totalReactionRows（compass 列=$compassRows）');
  print('L1 reaction 輪(排compass)=${lastReaction.length}');
  print('L2 accepted=$accepted');
  print('L3 accepted但K1無此turn=$noK1  <-- 最大嫌疑');
  print('L4 failopen排除=$failopen');
  print('L5 配對成功=$paired');
  print('L6 digest抓不到使用者訊息=$noDigestMatch');
  print('L7 text空或超500字=$tooLong');
  print('L8 最終可用=$finalOk');
  print('');
  print('=== ID 形態比對 ===');
  print('配不上的 ref_turn_id 樣本:');
  for (final s in missSamples) {
    print('  $s');
  }
  print('K1 turn_id 樣本:');
  for (final s in k1KeySamples) {
    print('  $s');
  }
  print('K1 記帳總輪數=${k1Turns.length}');
  causal.close();
  brain.close();
}
