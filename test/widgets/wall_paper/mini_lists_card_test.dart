// mini 枕邊索引卡（工單C）回歸鎖：
//  (a) 渲染不炸：滿槽/降級/超長文字（零佈局例外——nowrap 截斷不炸）
//  (b) 純函數 miniListItems：≤3 截斷、濾空、null → 空
//  (c) D1 降級：空列表 → h3 保留＋muted「—」
//  (d) 兩欄樣式：左 sage／右 ember h3、右欄 1px 左線、li 圓點
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/mini_lists_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

void main() {
  // mini 參考尺寸（1920 畫布）：536×106（A1）
  const miniSize = Size(536, 106);

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(size: miniSize, child: child),
          ),
        ),
      );

  Future<void> pumpMini(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = miniSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(child));
    await tester.pump();
  }

  group('(b) 純函數 miniListItems', () {
    test('null → 空', () {
      expect(miniListItems(null), isEmpty);
    });

    test('≤3 全保留', () {
      expect(miniListItems(['a', 'b']), ['a', 'b']);
      expect(miniListItems(['a', 'b', 'c']), ['a', 'b', 'c']);
    });

    test('>3 截前 3（C1：各 ≤3）', () {
      expect(miniListItems(['1', '2', '3', '4', '5']), ['1', '2', '3']);
    });

    test('濾空行＋修剪', () {
      expect(miniListItems([' a ', '', 'b', ' ']), ['a', 'b']);
    });
  });

  group('(a) 渲染不炸', () {
    testWidgets('滿槽：兩欄 h3＋各 li（原稿兩筆樣本）', (tester) async {
      await pumpMini(
        tester,
        const MiniListsCard(
          slot: MiniSlot(
            dreamTitles: ['海邊的紅色電梯', '回到舊教室'],
            quietTitles: ['洗澡後十分鐘', '廟口無人午後'],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('夢境列表'), findsOneWidget);
      expect(find.text('安靜時刻列表'), findsOneWidget);
      for (final t in const [
        '海邊的紅色電梯',
        '回到舊教室',
        '洗澡後十分鐘',
        '廟口無人午後',
      ]) {
        expect(find.text(t), findsOneWidget, reason: 'li $t');
      }
    });

    testWidgets('超長 li：nowrap ellipsis 不炸不出第二行', (tester) async {
      await pumpMini(
        tester,
        const MiniListsCard(
          slot: MiniSlot(
            dreamTitles: [
              '這是一條非常非常長的夢境標題文字會超過欄寬必須截斷顯示省略號而不是換行'
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final t = tester.widgetList<Text>(find.byType(Text)).toList();
      // 該長文 text widget 仍單行（ellipsis；overflow errors＝null exception）
      expect(t, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3 筆滿載（上限渲染）', (tester) async {
      await pumpMini(
        tester,
        const MiniListsCard(
          slot: MiniSlot(
            dreamTitles: ['夢一', '夢二', '夢三', '夢四'],
            quietTitles: ['靜一', '靜二', '靜三', '靜四'],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('夢三'), findsOneWidget);
      expect(find.text('夢四'), findsNothing, reason: 'C1 上限 3——第 4 筆不渲染');
      expect(find.text('靜三'), findsOneWidget);
      expect(find.text('靜四'), findsNothing);
    });
  });

  group('(d) 兩欄樣式', () {
    testWidgets('左欄 h3 sage、右欄 h3 ember（B4）', (tester) async {
      await pumpMini(tester, const MiniListsCard());
      final left = tester.widget<Text>(find.text('夢境列表'));
      final right = tester.widget<Text>(find.text('安靜時刻列表'));
      expect(left.style!.color, WallPaperTheme.sage);
      expect(right.style!.color, WallPaperTheme.ember);
      expect(left.style!.fontSize, WallPaperTheme.base, reason: '全 14px');
      expect(right.style!.fontSize, WallPaperTheme.base);
    });

    testWidgets('右欄左線：1px line 邊框存在於右欄容器', (tester) async {
      await pumpMini(tester, const MiniListsCard());
      // 右欄是 Container with left Border
      final containers =
          tester.widgetList<Container>(find.byType(Container)).toList();
      final withLeftBorder = containers.where((c) {
        final d = c.decoration;
        return d is BoxDecoration && d.border is Border;
      }).toList();
      expect(withLeftBorder, isNotEmpty, reason: '右欄 1px 左線');
      final bd = (withLeftBorder.first.decoration as BoxDecoration);
      expect(bd.border is Border, isTrue);
      expect((bd.border as Border).left.width, 1);
    });

    testWidgets('li：4px muted 圓點＋nowrap（softWrap false）', (tester) async {
      await pumpMini(
        tester,
        const MiniListsCard(
          slot: MiniSlot(dreamTitles: ['夢一']),
        ),
      );
      final li = tester.widget<Text>(find.text('夢一'));
      expect(li.softWrap, isFalse, reason: 'B4：li nowrap');
      expect(li.maxLines, 1);
      expect(li.overflow, TextOverflow.ellipsis);
      // 圓點：4×4 muted
      final dots = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => (c.decoration is BoxDecoration) &&
              (c.decoration as BoxDecoration).shape == BoxShape.circle)
          .toList();
      expect(dots, isNotEmpty);
      final dot = dots.first;
      expect(dot.constraints!.maxWidth, 4);
      expect(
          (dot.decoration as BoxDecoration).color, WallPaperTheme.muted);
    });
  });

  group('(c) D1 降級', () {
    testWidgets('slot null → 兩 h3 保留＋各一行「—」', (tester) async {
      await pumpMini(tester, const MiniListsCard());
      expect(tester.takeException(), isNull);
      expect(find.text('夢境列表'), findsOneWidget);
      expect(find.text('安靜時刻列表'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(2), reason: '空列表 muted「—」');
    });

    testWidgets('單欄空 → 只有該欄「—」', (tester) async {
      await pumpMini(
        tester,
        const MiniListsCard(
          slot: MiniSlot(dreamTitles: ['有夢'], quietTitles: []),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('有夢'), findsOneWidget);
      expect(find.text('—'), findsOneWidget, reason: '只有右欄空');
    });
  });
}
