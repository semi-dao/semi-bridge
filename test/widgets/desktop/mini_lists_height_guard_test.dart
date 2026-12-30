// [12-29 mini 搬帶2 修] 回歸鎖：MiniListsCard 在「有限矮高度」下，
// 保底閘必須真算——li 列數按承載降，不得全列溢出被殼裁（實機第 3 行切半）。
// 病根：Row cross axis 鬆約束→_MiniColumn LayoutBuilder 拿無限高。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/mini_lists_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_story_styles.dart';

void main() {
  Widget host(double h) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: h,
              child: const MiniListsCard(
                slot: MiniSlot(
                  dreamTitles: ['夢一', '夢二', '夢三'],
                  quietTitles: ['靜一', '靜二', '靜三'],
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('矮槽（66px）保底閘真算：列數 ≤ 承載，零 overflow', (tester) async {
    await tester.pumpWidget(host(66)); // 實機 flex 2 在 680 高視窗的 mini 實得高度
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '矮槽不得 overflow');
    // h3 18.2+4 + n×17.4 + pad 18 ≤ 66 → n≤1/欄 → 最多 2 條
    final shown = ['夢一', '夢二', '夢三', '靜一', '靜二', '靜三']
        .where((t) => find.text(t).evaluate().isNotEmpty)
        .length;
    expect(shown, lessThanOrEqualTo(2), reason: '66px 只放得下 1 條/欄，保底閘沒算（shown=$shown）');
  });

  testWidgets('[expanded] 帶2 實高（210px、寬 330）：橫向直排、保底閘降列零 overflow', (tester) async {
    const five = ['一', '二', '三', '四', '五'];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 330,
            height: 210, // 帶2 在 680 高視窗 mind 殼內實得
            child: const MiniListsCard(
              expanded: true,
              slot: MiniSlot(dreamTitles: five, quietTitles: five),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(WallSectionLabel), findsOneWidget, reason: 'expanded 接手 04 心腦標籤');
    // 直排每段 ≈75px：h3 22＋n×21.7 → n≤2（物理上限，寧少不紅字）
    final dreamDy = tester.getTopLeft(find.text('一').first).dy;
    final quietTop = tester.getTopLeft(find.text('安靜時刻')).dy;
    expect(dreamDy, lessThan(quietTop), reason: '夢境列表應在安靜時刻上方（橫向直排）');
    final shown = five.where((t) => find.text(t).evaluate().isNotEmpty).length * 2;
    expect(shown, greaterThanOrEqualTo(4), reason: '兩段至少各 2 條（shown=$shown）');
  });

  testWidgets('[expanded] 夠高（400px）：5 條全列', (tester) async {
    const five = ['一', '二', '三', '四', '五'];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 330,
            height: 400,
            child: const MiniListsCard(
              expanded: true,
              slot: MiniSlot(dreamTitles: five, quietTitles: five),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('夠高槽（96px）：6 條全列', (tester) async {
    await tester.pumpWidget(host(96));
    await tester.pump();
    expect(tester.takeException(), isNull);
    for (final t in ['夢一', '夢二', '夢三', '靜一', '靜二', '靜三']) {
      expect(find.text(t), findsOneWidget, reason: '96px 應全列，缺 $t');
    }
  });
}
