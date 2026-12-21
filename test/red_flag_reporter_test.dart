// [殘件① 2026-10-19 → 重構對齊 2026-11-17] RedFlagReporter 驗收——SelfGauge 紅旗的「嘴」。
// 病史：redFlags() 只算不說（唯一生產者=凌晨夢）。本刀補白天路＋同類紅旗去重。
//
// ★ 新舊架構映射（ff82fc4b + c18c7034 重構：dayKey 記帳 → 待決策卡閉環）：
//   舊：report() 寫 compass_meta 記帳鍵 `RedFlagReporter.dayKey()`（當日一鍵、
//       值=已報類別清單），同類當日第二次查重帳本靜默。
//   新：去重真相源改為 DecisionCardStore.tryOpenCard（BEGIN IMMEDIATE 原子開卡：
//       同 categoryKey 未結案卡存在 → 回 null → 靜默）＋ dismissed 7 天冷卻
//       （compass_meta key=`redflag_cooldown_<categoryKey>`）＋ resolved 3 天
//       冷卻（key=`redflag_resolved_cooldown_<categoryKey>`）。
//       舊 dayKey 記帳已刪（讀取相容保留、不再寫入）——「記帳」的對等物就是卡本身。
//
// 驗收線（四條意圖全部保留，逐條對映新機制）：
//   ① 同類紅旗第二次 report 靜默（數字不同也算同類）
//      → 新對等物：同類未結案卡存在 → tryOpenCard 回 null → report 靜默
//   ② 新類紅旗當日可再報（額度內）
//      → 新對等物：不同 categoryKey 各自開卡，互不擋
//   ③ 被閘擋（無證據）不記帳——下小時重試
//      → 新對等物：卡=去重真相源，開口另有證據閘。無證據時「卡仍開成
//        （記帳的對等物）、但開口被 speaker 證據閘擋（report 回 false）」。
//        舊「不記帳保重試」語義已被卡片生命週期取代：卡掛著等使用者拍板，
//        不會因開口失敗而遺失事件。
//   ④ 類別鍵歸一：數字→#（紅旗數字變了仍是同類）——原樣保留
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/compass/red_flag_reporter.dart';
import 'package:bridge_app/services/compass/compass_store.dart';
import 'package:bridge_app/services/compass/compass_speaker.dart';
import 'package:bridge_app/services/compass/decision_card_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('redflag_reporter');
    final dbPath = '${tmp.path}/compass_store.db';
    // 雙 singleton 注入鐵律：CompassStore 與 DecisionCardStore 開同一顆 db
    // （正式啟動鏈 compass_bootstrap 同款）。
    await CompassStore.instance.reopenForTest(dbPath);
    await DecisionCardStore.instance.reopenForTest(dbPath);
    // 舊 setUp 的 setMeta(dayKey,'[]') 清帳碼已由「每測試乾淨 db」取代
    // （記帳機制本身已被卡庫取代）。speaker 單例清記憶體佇列防跨測試殘留。
    CompassSpeaker.instance.resetForTest();
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  /// 開口佇列目前落了幾則（compass_meta speak_queue，落盤真相源）
  int queuedCount() {
    final q = CompassStore.instance.getMeta('speak_queue');
    if (q == null || q.isEmpty) return 0;
    return (jsonDecode(q) as List).length;
  }

  test('① 同類紅旗第二次 report 靜默（新對等物：同類未結案卡存在→tryOpenCard 回 null）', () {
    // 證據閘種子（閘②要 agent.loop 有 pitfalls 實證，不然測的是閘不是去重）
    CompassStore.instance.addPitfall('agent.loop', '證據', author: 'test');
    final r = RedFlagReporter.instance;
    final first = r.report(['未結案傷口 7 筆堆積——同工具反覆撞牆沒長出藥'],
        source: 'test');
    expect(first, isTrue, reason: '第一次必須開卡入列');
    expect(DecisionCardStore.instance.unresolvedCards().length, 1,
        reason: '卡是去重真相源（舊 dayKey 記帳的對等物）');
    final second = r.report(['未結案傷口 9 筆堆積——同工具反覆撞牆沒長出藥'],
        source: 'test');
    expect(second, isFalse,
        reason: '同類紅旗（數字變了仍是同類）→ tryOpenCard 回 null → 靜默');
    expect(DecisionCardStore.instance.unresolvedCards().length, 1,
        reason: '沒開新卡');
    expect(queuedCount(), 1, reason: '佇列裡只能有一則（第二次被開卡閘擋下）');
  });

  test('② 新類紅旗可再報（額度內）——不同 categoryKey 各自開卡互不擋', () {
    CompassStore.instance.addPitfall('agent.loop', '證據', author: 'test');
    final r = RedFlagReporter.instance;
    expect(
        r.report(['K1 escalate 率 80% 過高（>50%）——頭沒訓練或規則層覆蓋不足'],
            source: 'test'),
        isTrue);
    expect(
        r.report(['認知傷口 2 筆未結案——結論與事實不符（宣稱看到沒有的東西），痊癒條件=主動說出看不見'],
            source: 'test'),
        isTrue);
    expect(DecisionCardStore.instance.unresolvedCards().length, 2,
        reason: '兩面紅旗是不同類——各開一張卡（同類归一由④①把關）');
  });

  test('③ 無證據：卡仍開成（記帳對等物不丟）、開口被證據閘擋（report 回 false）', () {
    // 乾淨 db：agent.loop 無 pitfalls → speaker 閘② 擋開口。
    // 舊斷言「被擋不記帳→下小時重試」的映射：新架構去重真相源是卡不是帳本——
    // 開卡（記帳對等物）發生在開口之前且獨立成功，事件不會因開口失敗遺失；
    // 卡掛著等使用者，重試再 report 同類會被 tryOpenCard 靜默（卡已在）。
    final r = RedFlagReporter.instance;
    final blocked = r.report(['未結案傷口 7 筆堆積——同工具反覆撞牆沒長出藥'],
        source: 'test');
    expect(blocked, isFalse, reason: '無證據開口必須被證據閘擋');
    expect(queuedCount(), 0, reason: '被擋的紅旗不得入佇列');
    expect(DecisionCardStore.instance.unresolvedCards().length, 1,
        reason: '★記帳的對等物＝卡——卡仍開成，事件不丟（取代舊「不記帳保重試」）');
    // 補證據後重試：卡已在 → tryOpenCard null → 靜默不重開（卡就是重試憑據）
    CompassStore.instance.addPitfall('agent.loop', '證據', author: 'test');
    expect(
        r.report(['未結案傷口 7 筆堆積——同工具反覆撞牆沒長出藥'],
            source: 'test'),
        isFalse,
        reason: '同類未結案卡存在——新架構由卡去重，不再靠帳本重試');
    expect(DecisionCardStore.instance.unresolvedCards().length, 1,
        reason: '不會因重試開出第二張同類卡');
  });

  test('④ 類別鍵歸一：數字→#', () {
    expect(redFlagCategoryKey('未結案傷口 7 筆堆積'),
        redFlagCategoryKey('未結案傷口 9 筆堆積'));
    expect(
        redFlagCategoryKey('K1 escalate 率 80% 過高') !=
            redFlagCategoryKey('認知傷口 2 筆未結案'),
        isTrue);
  });
}
