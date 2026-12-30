// [Blue 12-30 三刀令·刀2/刀3] 裁決入帳＋adjudicatedVerdicts 讀回（法則注入真相源）。
// 測試絕不碰真庫（dbPathOverride）。記憶層 writeFact 在測試環境無 BrainDatabase
// → fail-open 不擋裁決（誠實邊界：這裡只驗樹的帳與讀回）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lt_verdict_test');
    LifeTreeStore.dbPathOverride = '${tmp.path}/causal_ledger.db';
  });
  tearDown(() {
    LifeTreeStore.instance.dispose();
    try { tmp.deleteSync(recursive: true); } catch (_) {}
  });

  test('adjudicateAndRemember：帳入＋hasAdjudications＋adjudicatedVerdicts 讀回裁決', () async {
    final store = LifeTreeStore.instance;
    final id = store.addDream(LifeTreeDream(
      dreamSessionId: 'dream_verdict_test',
      branchType: 'human_consensus',
      conclusion: '提案：靜讀彈窗加回應入口',
      decision: 'propose',
      sourceClues: const ['04 心腦無回應入口'],
      companionIds: const [],
      modelUsed: 'test',
      createdAt: DateTime(2026, 12, 30, 10),
    ));
    expect(store.hasAdjudications, isFalse);

    final ok = await store.adjudicateAndRemember(id, '三刀全開，直接做',
        issueConclusion: '提案：靜讀彈窗加回應入口');
    expect(ok, isTrue);
    expect(store.hasAdjudications, isTrue);

    final v = store.adjudicatedVerdicts(limit: 8);
    expect(v.length, 1);
    expect(v.first['verdict'], '三刀全開，直接做');
    expect(v.first['conclusion'], contains('回應入口'));
  });

  test('空裁決不列入 adjudicatedVerdicts', () async {
    final store = LifeTreeStore.instance;
    final id = store.addDream(LifeTreeDream(
      dreamSessionId: 'dream_empty_verdict',
      branchType: 'human_consensus',
      conclusion: '另一案',
      decision: 'propose',
      sourceClues: const [],
      companionIds: const [],
      modelUsed: 'test',
      createdAt: DateTime(2026, 12, 30, 11),
    ));
    store.adjudicate(id, '', remember: false); // 直接寫空（舊路徑）→ 不算裁定
    expect(store.adjudicatedVerdicts(), isEmpty);
  });
}
