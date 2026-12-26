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

  // 1. 反應層
  final lastReaction = <String, String>{};
  for (final r in brain.select(
      "SELECT ref_turn_id, user_reaction FROM event_ledger "
      "WHERE kind='reaction' AND ref_turn_id IS NOT NULL ORDER BY rowid")) {
    final tid = r['ref_turn_id'] as String;
    if (tid.startsWith('compass_')) continue;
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

  int tsOf(String tid) {
    final m = RegExp('turn_(\\d+)_').firstMatch(tid);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  // 3a. 斷層驗證：noK1 的時間戳 vs K1 最早時間戳
  final noK1Ts = <int>[];
  var acceptedCount = 0;
  for (final e in lastReaction.entries) {
    if (e.value != 'accepted') continue;
    acceptedCount++;
    if (!k1Turns.containsKey(e.key)) noK1Ts.add(tsOf(e.key));
  }
  noK1Ts.sort();
  final k1Ts = k1Turns.keys.map(tsOf).toList()..sort();
  final fmt = (int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String().substring(0, 16);
  print('=== 斷層驗證 ===');
  print('accepted 總數=$acceptedCount，其中無K1記帳=${noK1Ts.length}');
  print('無K1記帳的時間範圍: ${fmt(noK1Ts.first)} ~ ${fmt(noK1Ts.last)}');
  print('K1 記帳時間範圍: ${fmt(k1Ts.first)} ~ ${fmt(k1Ts.last)}');
  final overlap = noK1Ts.where((t) => t >= k1Ts.first).length;
  print('無K1記帳但時間在K1記帷首輪之後的筆數=$overlap  <-- 若>0 才是真配對bug');

  // 3b. L7 驗屍：配對成功者的 text 到底什麼樣
  print('');
  print('=== 配對成功 12 筆的 text 驗屍 ===');
  var emptyCnt = 0, overCnt = 0, okCnt = 0;
  for (final e in lastReaction.entries) {
    if (e.value != 'accepted') continue;
    final iv = k1Turns[e.key];
    if (iv == null || iv.contains('escalate_failopen')) continue;
    final digest = k1Digests[e.key] ?? '';
    final m = RegExp('使用者最新訊息：(.*)').firstMatch(digest);
    if (m == null) continue;
    final text = m.group(1)!.trim();
    if (text.isEmpty) {
      emptyCnt++;
      print('[空] ${e.key}');
    } else if (text.length > 500) {
      overCnt++;
      print('[過長 ${text.length}字] ${e.key} 開頭60字: ${text.substring(0, 60)}');
    } else {
      okCnt++;
      print('[可用 ${text.length}字] ${e.key}');
    }
  }
  print('空=$emptyCnt 過長=$overCnt 可用=$okCnt');

  // 3c. digest 是不是多行（regex 只抓到第一行就斷？）
  print('');
  print('=== digest 樣本（第一筆配對成功者，前500字）===');
  for (final e in lastReaction.entries) {
    if (e.value != 'accepted') continue;
    final iv = k1Turns[e.key];
    if (iv == null || iv.contains('escalate_failopen')) continue;
    print('turn=${e.key}');
    print(k1Digests[e.key]!.substring(
        0, k1Digests[e.key]!.length < 500 ? k1Digests[e.key]!.length : 500));
    break;
  }
  causal.close();
  brain.close();
}
