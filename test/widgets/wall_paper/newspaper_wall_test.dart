// 「此刻牆」報紙化外殼（工單A）回歸鎖：
//  (a) masthead 全要素渲染：此刻牆 serif30／AT THIS MOMENT muted／六詞導航
//      （水流·門·鐘擺·心腦·靈魂·橋）／國字日期行／第 NNN 期
//  (b) board 結構：七槽殼全部存在、比例鎖（hero 42%；帶 8:6:4；
//      door 55%｜clock+mini 45%；mind 43%｜soul 57%；clock:mini=5:3）
//  (c) footer：編輯注＋「圖像將由你的生活補上」
//  (d) 期數計算純函數（自 2026-01-01 天數三位補零）
//  (e) 日期格式化純函數（國字年月日＋星期）
//  (f) D1 降級：槽位 null → 素色佔位（卡殼仍在、無內容文字）
//  (g) 七槽 widget 參數接通（塞入的卡片出現在對應殼內）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/newspaper_wall.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

void main() {
  // 1920×840＝wall 參考畫布（結構還原文檔基準）
  const wallSize = Size(1920, 840);

  Future<void> pumpWall(
    WidgetTester tester,
    NewspaperWall wall, {
    Size size = wallSize,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox.fromSize(size: size, child: wall),
        ),
      ),
    ));
  }

  group('(d) 期數計算 wallIssueNumber', () {
    test('創刊當日＝第 001 期（含當天）', () {
      expect(wallIssueNumber(DateTime(2026, 1, 1)), '001');
    });

    test('2026-12-08＝第 342 期（1/1 起算第 1 天＝day-of-year）', () {
      // 2026 非閏年：12/8 = day-of-year 342
      expect(wallIssueNumber(DateTime(2026, 12, 8)), '342');
    });

    test('2026-12-09（施工日）＝第 343 期', () {
      expect(wallIssueNumber(DateTime(2026, 12, 9)), '343');
    });

    test('三位補零：前期數不足三位補 0', () {
      expect(wallIssueNumber(DateTime(2026, 1, 9)), '009');
      expect(wallIssueNumber(DateTime(2026, 2, 1)), '032');
    });

    test('創刊日前（防呆）：夾回 001', () {
      expect(wallIssueNumber(DateTime(2025, 12, 31)), '001');
    });

    test('自訂創刊日（參數注入）', () {
      expect(
        wallIssueNumber(DateTime(2026, 12, 8), DateTime(2026, 12, 1)),
        '008',
      );
    });

    test('期數行含「第 … 期」格式', () {
      expect(wallIssueLine(DateTime(2026, 12, 9)), '第 343 期');
    });
  });

  group('(e) 日期格式化純函數', () {
    test('國字數字：個位/十位/首位帶十/年份', () {
      expect(wallChineseNumber(0), '〇');
      expect(wallChineseNumber(9), '九');
      expect(wallChineseNumber(10), '十');
      expect(wallChineseNumber(12), '十二');
      expect(wallChineseNumber(20), '二十');
      expect(wallChineseNumber(21), '二十一');
      expect(wallChineseNumber(2026), '二〇二六');
    });

    test('星期國字：weekday 1–7 → 一…日', () {
      // 2026-12-09 是星期三（DateTime(2026,12,9).weekday == 3）
      expect(DateTime(2026, 12, 9).weekday, 3);
      expect(wallChineseWeekday(DateTime(2026, 12, 9)), '三');
      expect(wallChineseWeekday(DateTime(2026, 12, 6)), '日');
      expect(wallChineseWeekday(DateTime(2026, 12, 7)), '一');
    });

    test('日期行：二〇二六・十二月九日　星期三（全形空格）', () {
      expect(wallChineseDateLine(DateTime(2026, 12, 9)),
          '二〇二六・十二月九日　星期三');
    });

    test('原稿對照：二〇二六・十二月八日　星期二', () {
      expect(wallChineseDateLine(DateTime(2026, 12, 8)),
          '二〇二六・十二月八日　星期二');
    });

    test('跨位數日期：十月一日（10 月 1 日）', () {
      expect(wallChineseDateLine(DateTime(2026, 10, 1)),
          '二〇二六・十月一日　星期四');
    });
  });

  group('(a)(b)(c)(f) 外殼渲染', () {
    testWidgets('masthead 全要素＋footer 文字（零佈局例外）', (tester) async {
      await pumpWall(
        tester,
        NewspaperWall(date: DateTime(2026, 12, 9)),
      );
      expect(tester.takeException(), isNull, reason: '零佈局例外');

      // masthead
      expect(find.text('此刻牆'), findsOneWidget, reason: '報頭標題');
      expect(find.text('AT THIS MOMENT'), findsOneWidget, reason: '英文副標');
      // [Blue 12-18 令] 六詞導航（含彩球）自版面下架——逆向鎖：永不渲染
      for (final w in const ['水流', '門', '鐘擺', '心腦', '靈魂', '橋']) {
        expect(find.text(w), findsNothing, reason: '導航詞 $w 已下架');
      }
      expect(find.text('二〇二六・十二月九日　星期三'), findsOneWidget,
          reason: '國字日期行');
      expect(find.text('第 343 期'), findsOneWidget, reason: '期數行');

      // footer（[12-12 十五刷令] 編輯注＋提示句已刪）
      expect(find.text('編輯注：本期以水流為封面，水流因此多佔一席。'), findsNothing,
          reason: 'footer 已刪');
      expect(find.text('圖像將由你的生活補上・點選任一格，展開靜讀'), findsNothing,
          reason: 'footer hint 已刪');
    });

    testWidgets('board 比例鎖：六卡殼、hero 42%、帶 8:6:4、帶內切分', (tester) async {
      await pumpWall(
        tester,
        NewspaperWall(
          date: DateTime(2026, 12, 9),
          hero: const Text('H'),
          door: const Text('D'),
          clock: const Text('C'),
          mini: const Text('M'),
          mind: const Text('MI'),
          soul: const Text('S'),
          bridge: const Text('B'),
        ),
      );
      expect(tester.takeException(), isNull);

      // [Blue 12-29 令] 六張卡＝六個 ClipRRect 殼：03 整欄行事曆（clock 槽）、
      // 04 心腦單殼＝夢境列表＋安靜時刻主體（mini 槽退役、併入 mind）。
      final clips =
          tester.widgetList<ClipRRect>(find.byType(ClipRRect)).toList();
      expect(clips.length, 6, reason: '六卡殼（hero/door/clock/mind/soul/bridge）');

      Rect rectOf(Finder f) => tester.getTopLeft(f) & tester.getSize(f);
      final rects = [for (final c in clips) rectOf(find.byWidget(c))];
      rects.sort((a, b) {
        final d = a.top.compareTo(b.top);
        return d != 0 ? d : a.left.compareTo(b.left);
      });

      // wall 1918×838（外框 1px）、內距 22 26 16 → board 區：
      // [12-12 十五刷] footer（22）＋footerTopMargin（10）已刪 →
      // 高 = 838 − 22 − 56 − 16 = 744；寬 = 1918 − 52 = 1866
      const boardW = 1918 - 26 - 26;
      const boardH = 728.0;

      // rects[0]＝hero（最左上）
      // [12-12 七刷] 外殼加 1px 深玻璃框（border-box）→ 內盒縮 2px，
      // hero 比例偏移 ~0.0015，容差 0.001→0.005。
      expect(rects[0].width / boardW, closeTo(0.42, 0.005),
          reason: 'hero 左 42%（board 內佔比）');
      expect(rects[0].height, closeTo(boardH, 5.0),
          reason: 'hero 全高（外殼 1px 框＋1px padding 上下共扣 4，7 刷）');

      // 帶高 8:6:4（帶間 gap 12）
      final doorRect = rects.firstWhere((r) => r.width < rects[0].width && r.top == rects[0].top && r.left > rects[0].left);
      final band1H = doorRect.height;
      final bridgeRect = rects.last;
      final band3H = bridgeRect.height;
      final band2H = boardH - band1H - band3H - WallPaperTheme.gridGap * 2;
      expect(band1H / (band1H + band2H + band3H), closeTo(8 / 18, 0.01));
      // [12-12 十五刷] 帶比 8:5.5:4.5（footer 刪、橋帶加高）
      expect(band2H / (band1H + band2H + band3H), closeTo(5.5 / 18, 0.01));
      expect(band3H / (band1H + band2H + band3H), closeTo(4.5 / 18, 0.01));

      // 帶1：door 55%｜clock+mini 欄 45%（door 與帶1 右欄總寬比）
      final band1Rects = rects.where((r) => r.top == doorRect.top && r.left > rects[0].left).toList();
      expect(band1Rects.length, 2, reason: '帶1 兩欄（door｜clock）');
      final doorW = band1Rects.first.width;
      final rightColW = band1Rects.last.width;
      expect(doorW / (doorW + rightColW + WallPaperTheme.gridGap),
          closeTo(0.55, 0.01), reason: 'door 佔帶1 55%');

      // [Blue 12-29 令] 帶1 右欄＝行事曆**整欄**（原 clock＋mini 5:3 直排退役；
      // mini 搬帶2）。右欄只一個殼、吃滿帶1 高。
      final clockRect = band1Rects.last;
      expect(clockRect.height, closeTo(band1H, 1.0),
          reason: '行事曆整欄吃滿帶1 高');
      expect(
          rects.where((r) =>
              r.left == clockRect.left && r.top > clockRect.top && r.width == clockRect.width &&
              r.top < doorRect.bottom),
          isEmpty,
          reason: '帶1 右欄不得再有直排子卡（mini 已搬帶2）');

      // 帶2：mind 43%｜soul 57%
      final mindRect = rects.firstWhere((r) =>
          r.top > doorRect.bottom && r.top < bridgeRect.top && r.left > rects[0].left);
      final soulRect = rects.firstWhere((r) =>
          r.top == mindRect.top && r.left > mindRect.left);
      expect(mindRect.width / (mindRect.width + soulRect.width + WallPaperTheme.gridGap),
          closeTo(0.43, 0.01), reason: 'mind 佔帶2 43%');
      // [Blue 12-29 令·合併] 04 心腦＝單殼全高（夢境列表＋安靜時刻主體）
      // band2H 由帶1/帶3 殼 rect 反推（殼框各扣 8）→ 直接與同帶 soul 殼等高比對
      expect(mindRect.height, closeTo(soulRect.height, 1.0),
          reason: 'mind 殼吃滿帶2 高（與 soul 殼等高）');

      // 帶3：bridge 橫貫（寬＝右欄全寬）
      expect(bridgeRect.left > rects[0].right, isTrue);
      expect(bridgeRect.right, closeTo(clockRect.right, 1.0),
          reason: 'bridge 右緣與右欄對齊');
    });

    testWidgets('六詞導航：鐘擺、靈魂＝ember 圓點；其餘 sage@.7', (tester) async {
      await pumpWall(tester, NewspaperWall(date: DateTime(2026, 12, 9)));
      final navs = wallNavItems();
      expect(navs.length, 6);
      expect(navs.map((n) => n.word).toList(), kWallNavWords);
      expect(navs[2].word, '鐘擺');
      expect(navs[2].dotColor, WallPaperTheme.ember);
      expect(navs[4].word, '靈魂');
      expect(navs[4].dotColor, WallPaperTheme.ember);
      final sageSoft = WallPaperTheme.sage.withValues(alpha: 0.7);
      for (final i in [0, 1, 3, 5]) {
        expect(navs[i].dotColor, sageSoft, reason: '${navs[i].word} 導航點 sage@.7');
      }
    });

    testWidgets('(f) D1 降級：全槽 null → 七卡殼仍在、無內容文字', (tester) async {
      await pumpWall(tester, const NewspaperWall());
      expect(tester.takeException(), isNull);
      // 每個殼都是素色佔位：六個 ClipRRect 仍在（span 固定不隨資料增減）
      expect(find.byType(ClipRRect), findsNWidgets(6));
      // 佔位殼不渲染任何內容槽文字——masthead/footer 固定字數上限鎖：
      // 4 個 masthead 字（標題/副標/日期/期數）。
      // [Blue 12-18 令] 六詞導航下架：原 10 字 → 4 字（footer 15 刷已刪）
      final texts = tester.widgetList<Text>(find.byType(Text)).toList();
      expect(texts.length, 4,
          reason: '降級時只有 masthead(4) 固定文字（六詞下架＋footer 已刪）');
    });

    testWidgets('(g) 六槽 widget 參數接通＋onSlotTap 回呼', (tester) async {
      final tapped = <String>[];
      await pumpWall(
        tester,
        NewspaperWall(
          date: DateTime(2026, 12, 9),
          onSlotTap: tapped.add,
          hero: const Text('HERO_CARD'),
          door: const Text('DOOR_CARD'),
          clock: const Text('CLOCK_CARD'),
          mind: const Text('MIND_CARD'),
          soul: const Text('SOUL_CARD'),
          bridge: const Text('BRIDGE_CARD'),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final label in const [
        'HERO_CARD', 'DOOR_CARD', 'CLOCK_CARD',
        'MIND_CARD', 'SOUL_CARD', 'BRIDGE_CARD',
      ]) {
        expect(find.text(label), findsOneWidget, reason: '槽位卡 $label 已塞入');
      }

      await tester.tap(find.text('HERO_CARD'));
      await tester.pump();
      expect(tapped, contains('hero'), reason: 'hero 殼點擊回呼');
      await tester.tap(find.text('BRIDGE_CARD'));
      await tester.pump();
      expect(tapped, contains('bridge'), reason: 'bridge 殼點擊回呼');
      await tester.tap(find.text('CLOCK_CARD'));
      await tester.pump();
      expect(tapped, containsAll(['hero', 'bridge', 'clock']),
          reason: 'clock 殼獨立回呼（非 clockMini 合併鍵）');
    });

    testWidgets('WallPaperData.empty() 全槽 null＋fromAssetIndex 佔位退 empty', (tester) async {
      final data = WallPaperData.empty();
      expect(data.hero, isNull);
      expect(data.door, isNull);
      expect(data.clock, isNull);
      expect(data.mini, isNull);
      expect(data.mind, isNull);
      expect(data.soul, isNull);
      expect(data.bridge, isNull);
      expect(data.editorNote, isNull);

      final fromIndex = WallPaperData.fromAssetIndex({'anything': 1});
      expect(fromIndex.hero, isNull, reason: '佔位 factory＝全 null');

      // editorNote 注入 → footer 換句
      await pumpWall(
        tester,
        NewspaperWall(
          date: DateTime(2026, 12, 9),
          data: const WallPaperData(editorNote: '編輯注：本期以靈魂為封面，靈魂因此多佔一席。'),
        ),
      );
      expect(tester.takeException(), isNull);
      // [12-12 十五刷] footer 已刪 → editorNote 不再渲染
      expect(find.text('編輯注：本期以靈魂為封面，靈魂因此多佔一席。'), findsNothing);
    });

    testWidgets('窄版不炸（1200×840）：零佈局例外', (tester) async {
      await pumpWall(
        tester,
        NewspaperWall(date: DateTime(2026, 12, 9)),
        size: const Size(1200, 840),
      );
      expect(tester.takeException(), isNull, reason: '窄版零佈局例外');
      expect(find.text('此刻牆'), findsOneWidget);
      expect(find.byType(ClipRRect), findsNWidgets(6));
    });
  });
}
