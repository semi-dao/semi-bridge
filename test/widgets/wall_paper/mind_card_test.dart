// mind 心腦卡（工單D）回歸鎖：
//  (a) 渲染不炸：滿資料／全 null／真圖三路（零佈局例外）
//  (b) D1 降級：null → label 仍在＋底部 muted「安靜。」；槽位 null 整槽不渲染
//  (c) 語錄卡：問句「」自動包裹（資料不含引號）＋答句兩行＋meta
//  (d) CSS 幾何純函數：cssGradientDirection / cssGradientLineLength
//  (e) B5 常數鎖：窗框矩形 %定位、scrim 色標、暗斜條硬邊
//  (f) 窄版不炸
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/mind_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_story_styles.dart';

void main() {
  // mind 1920 參考：458×224（A1：c11/17, r9/15）
  const cardSize = Size(458, 224);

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

  const fullSlot = MindSlot(
    caption: '深談 042・23:18',
    question: '如果不必立刻回答，你會先承認什麼？',
    answerLines: ['我說，也許不是害怕失敗，', '只是不願再替別人的期待趕路。'],
    meta: '專訪式問答／Q07',
  );

  group('(a) 渲染不炸', () {
    testWidgets('滿資料：零佈局例外＋全槽文字', (tester) async {
      await pumpCard(
          tester, MindCard(data: fullSlot));
      expect(tester.takeException(), isNull, reason: '滿資料零佈局例外');
      expect(find.textContaining('心腦／對話與記憶'), findsOneWidget, reason: 'label');
      expect(find.text('深談 042・23:18'), findsOneWidget, reason: 'caption');
      expect(find.text('專訪式問答／Q07'), findsOneWidget, reason: 'meta');
    });

    testWidgets('程序化背景（無圖）：CustomPainter 存在', (tester) async {
      await pumpCard(tester, MindCard(data: fullSlot));
      expect(tester.takeException(), isNull);
      expect(find.byType(CustomPaint), findsWidgets,
          reason: '程序化窗景 painter');
    });

    testWidgets('窄版不炸（320×200 極小卡）', (tester) async {
      await pumpCard(
        tester,
        MindCard(data: fullSlot),
        size: const Size(320, 200),
      );
      expect(tester.takeException(), isNull, reason: '極小卡零佈局例外');
    });
  });

  group('(b) D1 降級路徑全綠', () {
    testWidgets('data=null → label 仍在＋「安靜。」；無問答殼', (tester) async {
      await pumpCard(tester, const MindCard());
      expect(tester.takeException(), isNull);
      expect(find.textContaining('心腦／對話與記憶'), findsOneWidget,
          reason: '降級仍保留 label');
      expect(find.text('安靜。'), findsOneWidget, reason: 'D1 降級句');
      expect(find.byType(WallStoryBody), findsNothing, reason: '答句不渲染');
      expect(find.textContaining('專訪'), findsNothing, reason: 'meta 不渲染');
    });

    testWidgets('槽位 null（caption 缺）→ 整槽不渲染', (tester) async {
      await pumpCard(
        tester,
        const MindCard(
          data: MindSlot(
            question: '你今天為什麼想休息？',
            answerLines: ['因為想要一天不追進度。'],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('深談'), findsNothing,
          reason: 'caption null 整槽不渲染（無空殼）');
      expect(find.textContaining('專訪'), findsNothing,
          reason: 'meta null 整槽不渲染');
    });

    testWidgets('問句 null＋答句有 → 只渲染答句、不出空引號', (tester) async {
      await pumpCard(
        tester,
        const MindCard(
          data: MindSlot(answerLines: ['只有一行答案。'], meta: '專訪式問答／Q01'),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('「'), findsNothing, reason: '問句 null → 無「」殼');
      expect(find.text('只有一行答案。'), findsOneWidget);
    });
  });

  group('(c) 語錄卡「」自動包裹', () {
    testWidgets('問句帶「」sage 引號＋資料原句', (tester) async {
      await pumpCard(tester, MindCard(data: fullSlot));
      // Text.rich 合併渲染 → 以 textContaining 鎖內容
      expect(find.textContaining('「如果不必立刻回答，你會先承認什麼？」'),
          findsOneWidget, reason: '「」渲染端自動包裹');
      expect(find.textContaining(fullSlot.question!), findsOneWidget);
      // 答句兩行 join 渲染
      expect(find.textContaining('我說，也許不是害怕失敗，'), findsOneWidget);
      expect(find.textContaining('只是不願再替別人的期待趕路。'), findsOneWidget);
    });

    testWidgets('問句已含引號 → 不雙重包裹（防呆：先剝再包）', (tester) async {
      await pumpCard(
        tester,
        const MindCard(
          data: MindSlot(question: '「已經有引號的問句？」'),
        ),
      );
      expect(find.textContaining('「「'), findsNothing, reason: '不產生「「雙引號');
    });
  });

  group('(d) CSS 幾何純函數', () {
    test('cssGradientDirection：0°朝上、90°朝右、180°朝下、270°朝左', () {
      final up = cssGradientDirection(0);
      expect(up.dx, closeTo(0, 1e-9));
      expect(up.dy, closeTo(-1, 1e-9));

      final right = cssGradientDirection(90);
      expect(right.dx, closeTo(1, 1e-9));
      expect(right.dy, closeTo(0, 1e-9));

      final down = cssGradientDirection(180);
      expect(down.dx, closeTo(0, 1e-9));
      expect(down.dy, closeTo(1, 1e-9));

      final left = cssGradientDirection(270);
      expect(left.dx, closeTo(-1, 1e-9));
      expect(left.dy, closeTo(0, 1e-9));
    });

    test('cssGradientDirection：145° = (sin145, −cos145)', () {
      final d = cssGradientDirection(145);
      expect(d.dx, closeTo(0.5736, 1e-3));
      expect(d.dy, closeTo(0.8192, 1e-3));
    });

    test('cssGradientLineLength：E1 公式 |W·sin|+|H·cos|', () {
      // 45° 正方形 100×100 → 100·0.707+100·0.707 ≈ 141.4
      final len = cssGradientLineLength(const Rect.fromLTWH(0, 0, 100, 100), 45);
      expect(len, closeTo(141.42, 0.1));
      // 0°（垂直）＝高
      expect(cssGradientLineLength(const Rect.fromLTWH(0, 0, 100, 50), 0), 50);
      // 90°（水平）＝寬
      expect(cssGradientLineLength(const Rect.fromLTWH(0, 0, 100, 50), 90), 100);
    });

    test('resolveWallImage：http → NetworkImage；路徑 → FileImage', () {
      expect(resolveWallImage('https://x.test/a.jpg'), isA<NetworkImage>());
      expect(resolveWallImage('/tmp/a.jpg'), isA<FileImage>());
    });
  });

  group('(e) B5 常數鎖（kimi.html 提取值）', () {
    test('窗框矩形：left12% top22% w29% h30%', () {
      expect(MindCard.frameRect01, const Rect.fromLTWH(0.12, 0.22, 0.29, 0.30));
    });

    test('scrim 色標：.08 → .88@74% → #071117', () {
      expect(MindCard.scrimStops, [0.0, 0.74, 1.0]);
      expect(MindCard.scrimColor1, const Color(0x14060E13));
      expect(MindCard.scrimColor2, const Color(0xE0060E13));
      expect(MindCard.scrimColor3, const Color(0xFF071117));
    });

    test('暗斜條硬邊：115° 47.5–51%', () {
      expect(MindCard.darkBandStart2, 0.475);
      expect(MindCard.darkBandEnd, 0.51);
      expect(MindCard.darkBandColor, const Color(0xCC050D12));
    });

    test('底 145° 四色標', () {
      expect(MindCard.baseStops, [0.0, 0.42, 0.73, 1.0]);
      expect(MindCard.baseColor1, const Color(0xFF536765));
      expect(MindCard.baseColor4, const Color(0xFF0A151C));
    });

    test('光暈：暖(22%,33%) 26% 衰減、冷(80%,28%) 32% 衰減', () {
      expect(MindCard.warmLightCenter, const Offset(0.22, 0.33));
      expect(MindCard.warmLightFalloff, 0.26);
      expect(MindCard.coolLightCenter, const Offset(0.80, 0.28));
      expect(MindCard.coolLightFalloff, 0.32);
    });

    test('標題 serif 23＝B0 mind title', () {
      expect(MindCard.titleFont, 23);
    });
  });
}
