// [Blue 12-30 令] 04 心腦點擊看列表——回歸鎖（純 source 一致性，零 pump）。
// 病根：mind 殼併了 mini 槽（夢境列表＋安靜時刻），但 _openQuietRead 的
// 'mind' case 還是舊深談卡語意（d.mind?.question＋fullTexts['mind']）→ 點了
// 只看到「拾穗還沒落筆」。真相源全文在 fullTexts['mini']（_buildMind 退役前
// _buildMini sink）。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('now_wall_panel _openQuietRead mind case 讀 fullTexts[mini] 並標夢境列表', () {
    final src = File('lib/widgets/desktop/now_wall_panel.dart').readAsStringSync();
    final i = src.indexOf("case 'mind':");
    expect(i, greaterThan(0), reason: '找不到 mind case');
    final block = src.substring(i, src.indexOf("case 'soul':", i));
    expect(block.contains('d.mini'), isTrue,
        reason: 'mind 殼併 mini 槽→全文必讀 d.mini（dreamConclusions/quietConclusions）');
    expect(block.contains('adjudicateAndRemember'), isTrue,
        reason: '刀1：回應入口必走 adjudicateAndRemember（樹的帳＋L5 記憶）');
    expect(block.contains('onReply'), isTrue, reason: '刀1：彈窗必掛 onReply');
    expect(block.contains('夢境列表與安靜時刻'), isTrue, reason: 'kicker 標明列表語意');
    expect(block.contains('d.mind?.question'), isFalse,
        reason: '舊深談卡語意（question 常年 null→顯示空）必退役');
  });
}
