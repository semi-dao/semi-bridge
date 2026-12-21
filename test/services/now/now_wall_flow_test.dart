// [2026-12-08 五環節版位落地·刀2] 心流驚喜位——判讀純函數鎖：
//   (a) 90 天冷檔閘：新記憶（8 天前）不出卡；冷檔（92 天前）出卡
//   (b) 相似度閘：低分冷檔（<0.55）不出卡（寧缺勿濫）
//   (c) null createdAtMs（FTS 路徑/時間缺）＝不可證冷檔＝淘汰
//   (d) top-1：多冷檔命中時取分數最高那筆
//   (e) 空輸入/全被閘掉＝null（fail-open 不出卡）
//   (f) flowHeadline＝dreamHeadline 同源（第一句萃取）
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_content.dart';
import 'package:bridge_app/services/vector_db/hybrid_search_service.dart';

MemoryHit _hit(
  String id,
  double score,
  int? createdAtMs, {
  String content = '竹子是最好的結構材料，比鋼更輕比混凝土更強。我們一直在找能蓋出來的方法。',
  String? speakerName,
  String? createdAtLabel,
}) =>
    MemoryHit(
      id: id,
      content: content,
      room: 'general',
      score: score,
      speakerName: speakerName,
      createdAtLabel: createdAtLabel,
      createdAtMs: createdAtMs,
    );

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final day = 24 * 60 * 60 * 1000;

  test('(a) 90 天冷檔閘——新記憶不出卡、92 天冷檔出卡', () {
    // 8 天前（熱檔）＋分數極高：冷檔閘擋下（寧缺勿濫）
    final fresh = _hit('m1', 0.95, now - 8 * day);
    expect(pickFlowSurpriseCard([fresh]), isNull,
        reason: '8 天前＝熱檔，再像也不出（冷檔定義 90 天）');

    // 92 天前（冷檔）＋過閘分數：出卡
    final cold = _hit('m2', 0.8, now - 92 * day);
    final card = pickFlowSurpriseCard([cold]);
    expect(card, isNotNull, reason: '92 天前冷檔＋高分＝出卡');
    expect(card!['id'], 'm2');
    expect(card['content'], isNotEmpty);
    expect(card['createdAtMs'], (now - 92 * day).toString());
  });

  test('(b) 相似度閘——冷檔但分數 0.5 不出卡（< kFlowMinScore）', () {
    final weak = _hit('m3', 0.5, now - 200 * day);
    expect(pickFlowSurpriseCard([weak]), isNull,
        reason: '0.50 < 0.55 閘＝牽強引文不出（寧缺勿濫）');

    final edge = _hit('m4', 0.55, now - 200 * day);
    expect(pickFlowSurpriseCard([edge]), isNotNull,
        reason: '0.55 恰在閘上＝可出（閘為閉區間）');
  });

  test('(c) null createdAtMs＝不可證冷檔＝直接淘汰（不猜年紀）', () {
    final noTime = _hit('m5', 0.95, null);
    expect(pickFlowSurpriseCard([noTime]), isNull,
        reason: 'FTS 路徑不帶時間＝不能證明是冷檔＝誠實淘汰');

    // 0/負值同樣不可證
    final zero = _hit('m6', 0.95, 0);
    expect(pickFlowSurpriseCard([zero]), isNull);
  });

  test('(d) top-1——多筆過閘取分數最高', () {
    final hits = [
      _hit('low', 0.6, now - 100 * day),
      _hit('high', 0.9, now - 150 * day),
      _hit('mid', 0.75, now - 120 * day),
    ];
    final card = pickFlowSurpriseCard(hits);
    expect(card!['id'], 'high', reason: 'top-1＝最高分冷檔');
    expect(card['score'], '0.90');
  });

  test('(e) fail-open——空輸入/空內容/全被閘掉＝null（不出卡不留黑槽）', () {
    expect(pickFlowSurpriseCard(const []), isNull, reason: '空候選＝null');
    expect(pickFlowSurpriseCard([_hit('x', 0.9, now - 100 * day, content: '   ')]),
        isNull,
        reason: '空白內容＝不出卡');
    // 全部都熱檔
    final allFresh = [
      _hit('f1', 0.9, now - day),
      _hit('f2', 0.9, now - 2 * day),
    ];
    expect(pickFlowSurpriseCard(allFresh), isNull);
  });

  test('(f) flowHeadline＝dreamHeadline 同源第一句萃取', () {
    const c = '第一句會被抽出來當引文頭條。後面的句子不會。';
    expect(flowHeadline(c), dreamHeadline(c));
    expect(flowHeadline(c), isNotEmpty);
  });

  test('常數鎖——90 天冷檔×0.55 相似度閘（判讀門檻不漂移）', () {
    expect(kFlowColdDays, 90, reason: '與引擎 _ageDecayHalfLifeDays 同值');
    expect(kFlowMinScore, 0.55);
  });
}
