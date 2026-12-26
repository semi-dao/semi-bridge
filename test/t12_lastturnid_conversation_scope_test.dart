// [T12-④ 2026-10-17] lastTurnId 帶對話歸屬驗收——Fable V3 斷鏈⑥
// 「全域 lastTurnId 會指錯輪」的閉環：
//   ① appendTurn 帶 conversationId 落欄（v6 遷移）
//   ② lastTurnId(conversationId) 只回該對話最新一輪
//   ③ 多對話並行：A 對話糾正不會掛到 B 對話的 turn
//   ④ 不帶過濾＝舊行為（全域最新——未遷移呼叫端相容）
//   ⑤ 舊列（無 conversation_id）查無時 fallback 全域
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:bridge_app/services/brain_container/event_ledger.dart';

void main() {
  late EventLedger l;
  late Database db;

  setUp(() {
    // forTest 模式（t2_calibration_signal_test 同款）——不動 singleton
    db = sqlite3.openInMemory();
    l = EventLedger.forTest(db);
  });
  tearDown(() {
    db.dispose();
  });

  test('① appendTurn 帶 conversationId 落欄', () {
    l.appendTurn(
      turnId: 'turn_a1',
      input: 'A 對話第一輪',
      executor: 'agent_loop',
      conversationId: 'convA',
    );
    final row = db.select(
        "SELECT conversation_id FROM event_ledger WHERE turn_id='turn_a1'");
    expect(row.first['conversation_id'], 'convA');
  });

  test('② lastTurnId(conversationId) 回該對話最新一輪', () {
    l.appendTurn(turnId: 'turn_a1', input: 'A1', conversationId: 'convA');
    l.appendTurn(turnId: 'turn_b1', input: 'B1', conversationId: 'convB');
    l.appendTurn(turnId: 'turn_a2', input: 'A2', conversationId: 'convA');

    expect(l.lastTurnId(conversationId: 'convA'), 'turn_a2',
        reason: 'A 對話最新是 a2——不是 B 的輪');
    expect(l.lastTurnId(conversationId: 'convB'), 'turn_b1');
  });

  test('③ 多對話並行：B 的糾正不會掛到 A 的 turn', () {
    l.appendTurn(turnId: 'turn_a1', input: 'A1', conversationId: 'convA');
    l.appendTurn(turnId: 'turn_b1', input: 'B1', conversationId: 'convB');
    // B 對話使用者糾正——帶 B 的歸屬找輪
    final bTurn = l.lastTurnId(conversationId: 'convB');
    expect(bTurn, 'turn_b1');
    expect(l.appendReaction(bTurn!, 'corrected'), isTrue);
    // A 的輪不該有 reaction
    final aRow = db.select(
        "SELECT user_reaction FROM event_ledger WHERE turn_id='turn_a1' AND kind='turn'");
    expect(aRow.first['user_reaction'], isNull,
        reason: 'B 的糾正掛到 B 的輪——A 的輪乾淨');
  });

  test('④ 不帶過濾＝全域最新（舊行為相容）', () {
    l.appendTurn(turnId: 'turn_a1', input: 'A1', conversationId: 'convA');
    l.appendTurn(turnId: 'turn_b1', input: 'B1', conversationId: 'convB');
    expect(l.lastTurnId(), 'turn_b1', reason: '不帶過濾＝全域最新——既有行為');
  });

  test('⑤ 舊列（無歸屬）帶過濾查不到時 fallback 全域', () {
    // 模擬舊輪：appendTurn 不帶 conversationId
    l.appendTurn(turnId: 'turn_old', input: '舊輪（v5 時代）');
    l.appendTurn(turnId: 'turn_new', input: '新輪', conversationId: 'convX');
    // convY 從沒有輪——fallback 全域（回最新的）
    expect(l.lastTurnId(conversationId: 'convY'), 'turn_new',
        reason: '該對話無輪時 fallback 全域最新（不回 null——相容未遷移輪）');
  });
}
