// soul 靈魂卡（工單D）回歸鎖：
//  (a) 渲染不炸：滿資料／全 null／真圖三路（零佈局例外）
//  (b) D1 降級：null → label 仍在＋「安靜。」；經文 null → 程序化夜景仍在
//  (c) 夢境標題 serif25＋經文 meta sage
//  (d) B6 常數鎖：月亮(77%,20%) 真圓、地平線 y48%、倒影 13/32、水紋 174°/35px
//  (e) 窄版不炸
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/soul_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_story_styles.dart';

void main() {
  // soul 1920 參考：614×224（A1：c17/25, r9/15）
  const cardSize = Size(614, 224);

  Future<void> pumpCard(
    WidgetTester tester,
    Widget child, {
    Size size = cardSize,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox.fromSize(size: size, child: child)),
      ),
    ));
  }

  const fullSlot = SoulSlot(
    caption: '夢境記錄・05:26',
    title: '夢裡，潮水把經文送回岸邊。',
    bodyLines: ['醒來只記得「不要害怕」。', '我坐到天亮，把那句話抄了三次。'],
    morningReadingMeta: '晨讀筆記・「你們要休息」',
  );

  group('(a) 渲染不炸', () {
    testWidgets('滿資料：零佈局例外＋全槽文字', (tester) async {
      await pumpCard(tester, SoulCard(data: fullSlot));
      expect(tester.takeException(), isNull, reason: '滿資料零佈局例外');
      expect(find.textContaining('靈魂／內在流水'), findsOneWidget, reason: 'label');
      expect(find.text('夢境記錄・05:26'), findsOneWidget, reason: 'caption');
      expect(find.text('晨讀筆記・「你們要休息」'), findsOneWidget,
          reason: '經文 meta');
    });

    testWidgets('程序化月海（無圖）：painter 存在', (tester) async {
      await pumpCard(tester, SoulCard(data: fullSlot));
      expect(find.byType(CustomPaint), findsWidgets, reason: '月海 painter');
    });

    testWidgets('真圖（imagePath）＋載入失敗退程序化：不炸', (tester) async {
      await pumpCard(
        tester,
        const SoulCard(
          data: fullSlot,
          imagePath: '/nonexistent/dream.jpg',
        ),
      );
      // errorBuilder 會退程序化（D1：圖退占位、scrim 保留、卡不縮）
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: '真圖失敗降級零例外');
    });

    testWidgets('窄版不炸（320×200）', (tester) async {
      await pumpCard(tester, SoulCard(data: fullSlot),
          size: const Size(320, 200));
      expect(tester.takeException(), isNull);
    });
  });

  group('(b) D1 降級路徑全綠', () {
    testWidgets('data=null → label 仍在＋「安靜。」＋程序化夜景仍在', (tester) async {
      await pumpCard(tester, const SoulCard());
      expect(tester.takeException(), isNull);
      expect(find.textContaining('靈魂／內在流水'), findsOneWidget, reason: 'label 保留');
      expect(find.text('安靜。'), findsOneWidget, reason: 'D1 降級句');
      // 程序化夜景仍要像盲選圖：painter 仍在
      expect(find.byType(CustomPaint), findsWidgets,
          reason: '經文 null → 程序化月海仍在');
      expect(find.byType(WallStoryBody), findsNothing, reason: '內文不渲染');
    });

    testWidgets('經文 null → meta 槽整個不渲染', (tester) async {
      await pumpCard(
        tester,
        const SoulCard(
          data: SoulSlot(title: '只有標題的夢', bodyLines: ['一行內文。']),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('晨讀'), findsNothing,
          reason: '經文 null 整槽不渲染');
      expect(find.text('只有標題的夢'), findsOneWidget);
    });
  });

  group('(c) 文字規格', () {
    testWidgets('夢境標題 25（B0 soul title）＋經文 sage', (tester) async {
      await pumpCard(tester, SoulCard(data: fullSlot));
      final title = tester.widget<WallStoryTitle>(find.byType(WallStoryTitle));
      expect(title.fontSize, 25, reason: 'soul 標題 serif 25');
      expect(title.maxLines, 2, reason: 'D2：soul 標題 2 行上限');
      final meta = tester.widget<WallMeta>(find.byType(WallMeta));
      expect(meta.color, const Color(0xFFA9C3AE), reason: 'soul meta＝sage');
    });

    testWidgets('SoulSlot.imagePath 也可作為真圖源', (tester) async {
      await pumpCard(
        tester,
        const SoulCard(
          data: SoulSlot(imagePath: '/nonexistent/x.jpg', title: '有圖的夢'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    });
  });

  group('(d) B6 常數鎖（kimi.html 提取值）', () {
    test('月亮：中心 (77%, 20%)、核心 4%、外暈 12%、漸隱 20%', () {
      expect(SoulCard.moonCenter, const Offset(0.77, 0.20));
      expect(SoulCard.moonCoreStop, 0.04);
      expect(SoulCard.moonHaloStop, 0.12);
      expect(SoulCard.moonFadeStop, 0.20);
    });

    test('月亮色：rgba(236,220,179,.78) 核心＋.12 外暈', () {
      expect(SoulCard.moonCore, const Color(0xC7ECDCB3));
      expect(SoulCard.moonHaloColor, const Color(0x1FECDCB3));
    });

    test('地平線：y 48%、rgba(222,224,201,.28)', () {
      expect(SoulCard.horizonY, 0.48);
      expect(SoulCard.horizonColor, const Color(0x47DEE0C9));
    });

    test('倒影兩線：+13、+32（alpha .08）', () {
      expect(SoulCard.reflectionOffsets, [13, 32]);
      expect(SoulCard.reflectionColor, const Color(0x14DEE0C9));
    });

    test('水紋：174°、2px、週期 35px、rgba(157,188,181,.11)', () {
      expect(SoulCard.rippleAngle, 174);
      expect(SoulCard.rippleWidth, 2);
      expect(SoulCard.ripplePeriod, 35);
      expect(SoulCard.rippleLineColor, const Color(0x1C9DBCB5));
    });

    test('底 165° 四色標＋scrim 三段', () {
      expect(SoulCard.baseStops, [0.0, 0.38, 0.56, 1.0]);
      expect(SoulCard.baseColor1, const Color(0xFF465F67));
      expect(SoulCard.baseColor4, const Color(0xFF0B222D));
      expect(SoulCard.scrimStops, [0.0, 0.42, 0.88]);
      expect(SoulCard.scrimColor2, const Color(0x52050D13));
    });

    test('標題 serif 25＝B0 soul title', () {
      expect(SoulCard.titleFont, 25);
    });
  });
}
