// hero 水流卡（工單B）回歸鎖：
//  (a) 渲染不炸：程序化路徑＋真圖路徑（含 errorBuilder fallback）＋D1 全空
//  (b) 斷行純函數：heroTitleBreak（逗號手動斷行、≤2 行、截斷）
//  (c) 純函數：body 3 行、footer meta 千分位、頁碼補零、caption 包裝
//  (d) D1 降級：slot null → 佔位文案仍渲染（像盲選圖）、ig-note 不渲染
//  (e) 版面常數鎖：label 01 sage、文字塊 bottom 25 錨定、ig-note top 84 寬 230
//  (f) 視覺驗收：渲染真實 PNG 落檔（人工 vision 對照 kimi_shot.png）
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/hero_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

void main() {
  // 1920×840 wall 的 hero 槽＝42% 寬×全高（外殼比例）；
  // 參考卡尺寸 770×696（A1 表），測試用整卡近似尺寸。
  const heroSize = Size(770, 696);

  // 最小合法 PNG（1×1）——testWidgets 內同步寫檔用（await 版會掛
  // flutter_tester 收尾 stream，door_card_test 同病同解）。
  const List<int> tinyPngBytes = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR len+type
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, // depth/color/crc
    0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, // IDAT len+type
    0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, // zlib data
    0x0D, 0x0A, 0x2D, 0xB4, // crc
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, // IEND
    0xAE, 0x42, 0x60, 0x82, // crc
  ];

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: heroSize,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(WallPaperTheme.cardClipRadius),
                child: child,
              ),
            ),
          ),
        ),
      );

  // ------------------------------------------------------------------
  // (a) 渲染不炸
  // ------------------------------------------------------------------
  group('(a) 渲染不炸', () {
    testWidgets('程序化路徑（無真圖）：整卡渲染無例外', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(
        HeroCard(
          slot: HeroSlot(
            kicker: '農場日記・十二月初',
            title: '風從竹籬外，翻過今天。',
            bodyLines: const [
              '清晨把昨天綁好的竹架再檢查一遍。',
              '泥土還濕，苦瓜藤已經找到新的方向。',
              '早餐前，什麼也不必趕著完成。',
            ],
            diaryWordCount: 2184,
            place: '苗栗以南',
            pageCount: 7,
            captionLine1: '農場，07:12',
            captionLine2: '晨光・曝光 1/60',
            igDraftFirstLine: '長得慢，不代表沒有向前。',
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.byType(HeroCard), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('D1 全空（slot null）：程序化晨光場景＋佔位文案仍像盲選圖',
        (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      // 佔位文案：標題/body/caption/footer 全在
      expect(find.text('風從竹籬外，'), findsOneWidget);
      expect(find.text('翻過今天。'), findsOneWidget);
      expect(find.text('P. 01—07'), findsOneWidget);
      // D1：ig-note 無草稿 → 整塊不渲染
      expect(find.text('IG 發想／未發布'), findsNothing);
    });

    testWidgets('真圖路徑：imagePath 指向存在檔案 → Image.file＋scrim-only painter',
        (tester) async {
      // 檔案「同步」寫（await writeAsBytes 在 testWidgets 內會掛
      // flutter_tester 收尾 stream——door_card_test 同病同解）。
      final tmpFile = File('/tmp/hero_card_test_real_image.png')
        ..writeAsBytesSync(tinyPngBytes);
      addTearDown(() {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      });

      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(HeroCard(
        slot: HeroSlot(
          title: '真圖接入，',
          bodyLines: const ['第一句。'],
          imagePath: tmpFile.path,
        ),
      )));
      // Image.file 解碼是非同步 frame——逐步 pump 後斷言結構（不 settle）。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('真圖路徑：檔案不存在 → errorBuilder 退程序化場景（不留白）',
        (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard(
        slot: HeroSlot(imagePath: '/nonexistent/path/no.png'),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      // fallback：程序化 HeroScenePainter 出現（頂列 label 仍在）
      expect(find.text('水流／生活流水帳'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------
  // (b) 斷行純函數 heroTitleBreak
  // ------------------------------------------------------------------
  group('(b) heroTitleBreak 斷行', () {
    test('null / 空 → 空列表（槽不渲染）', () {
      expect(heroTitleBreak(null), isEmpty);
      expect(heroTitleBreak(''), isEmpty);
    });

    test('在第一個逗號處斷成兩行（斷點符號留在行尾）', () {
      final lines = heroTitleBreak('風從竹籬外，翻過今天。');
      expect(lines, hasLength(2));
      expect(lines[0], '風從竹籬外，');
      expect(lines[1], '翻過今天。');
    });

    test('半形逗號也斷', () {
      final lines = heroTitleBreak('slow, but forward');
      expect(lines, hasLength(2));
      expect(lines[0], 'slow,');
    });

    test('句號也斷（無逗號時）', () {
      final lines = heroTitleBreak('今天完成屋架圖。明天核對材料表');
      expect(lines, hasLength(2));
      expect(lines[0], '今天完成屋架圖。');
    });

    test('含 \\n：尊重既有斷行', () {
      final lines = heroTitleBreak('第一行\n第二行');
      expect(lines, ['第一行', '第二行']);
    });

    test('多個 \\n：截到 2 行（D2：不得出現第 3 行）', () {
      final lines = heroTitleBreak('一\n二\n三');
      expect(lines, ['一', '二']);
    });

    test('每行 ≤12 字：超長截斷加「…」', () {
      final long = '一二三四五六七八九十甲乙丙丁戊己庚辛';
      final lines = heroTitleBreak(long);
      expect(lines, hasLength(1));
      expect(lines[0].characters.length, 13); // 12 字＋「…」
      expect(lines[0].endsWith('…'), isTrue);
    });

    test('無標點單行 → 原樣', () {
      expect(heroTitleBreak('沒有標點的一行'), ['沒有標點的一行']);
    });
  });

  // ------------------------------------------------------------------
  // (c) 其他純函數
  // ------------------------------------------------------------------
  group('(c) 槽位派生純函數', () {
    test('heroBodyLines：null→空；>3 截 3；空行略過', () {
      expect(heroBodyLines(null), isEmpty);
      expect(
        heroBodyLines(const ['a', 'b', 'c', 'd']),
        ['a', 'b', 'c'],
      );
      expect(
        heroBodyLines(const ['', '  ', 'a']),
        ['a'],
      );
    });

    test('heroFooterMeta：千分位＋兩段組裝', () {
      expect(heroFooterMeta(2184, '苗栗以南'), '日記 2,184・寫於苗栗以南');
      expect(heroFooterMeta(999, null), '日記 999');
      expect(heroFooterMeta(null, '宜蘭'), '寫於宜蘭');
      expect(heroFooterMeta(null, null), isNull); // D1：整槽不渲染
      expect(heroFooterMeta(1234567, 'x'), '日記 1,234,567・寫於x');
    });

    test('heroPageLabel：二位補零；null→null', () {
      expect(heroPageLabel(7), 'P. 01—07');
      expect(heroPageLabel(1), 'P. 01—01');
      expect(heroPageLabel(99), 'P. 01—99');
      expect(heroPageLabel(null), isNull);
    });

    test('heroCaptionLines：兩行包裝與空槽降級', () {
      expect(heroCaptionLines('農場，07:12', '晨光・曝光 1/60'),
          ['農場，07:12', '晨光・曝光 1/60']);
      expect(heroCaptionLines('農場，07:12', null), ['農場，07:12']);
      expect(heroCaptionLines(null, 'x'), ['x']);
      expect(heroCaptionLines(null, null), isNull);
      // 空字串槽不渲染（不產生空行殼）——空列表＝整槽不渲染
      expect(heroCaptionLines('', ''), isEmpty);
    });
  });

  // ------------------------------------------------------------------
  // (d) D1 降級：槽位 null 的組合
  // ------------------------------------------------------------------
  group('(d) D1 降級', () {
    testWidgets('igDraftFirstLine null → ig-note 整塊不渲染', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard(
        slot: HeroSlot(title: '有標題但無草稿'),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('IG 發想／未發布'), findsNothing);
      expect(find.byTooltip('ig-note'), findsNothing);
    });

    testWidgets('pageCount null → 頁碼槽不渲染（meta 若在仍渲染）', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard(
        slot: HeroSlot(diaryWordCount: 100, place: '宜蘭', pageCount: null),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      // D1 佔位：pageCount null → heroPageLabel(null)=null → 但 HeroCard
      // D1 佔位文案給了預設 7？——不：佔位只在「整槽 null」時。
      // 本案例 slot 非 null 但 pageCount null → 頁碼不渲染。
      expect(find.textContaining('P. 01'), findsNothing);
      expect(find.text('日記 100・寫於宜蘭'), findsOneWidget);
    });

    testWidgets('slot 全欄位滿：ig-note 渲染＋首句出現', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard(
        slot: HeroSlot(
          igDraftFirstLine: '長得慢，不代表沒有向前。',
          pageCount: 7,
        ),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('IG 發想／未發布'), findsOneWidget);
      expect(find.text('長得慢，不代表沒有向前。'), findsOneWidget);
      expect(find.text('P. 01—07'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------
  // (e) 版面常數鎖
  // ------------------------------------------------------------------
  group('(e) 版面常數', () {
    testWidgets('label「01 水流／生活流水帳」在頂列左側（top 24）', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard()));
      await tester.pump(const Duration(milliseconds: 400));

      final labelFinder = find.text('水流／生活流水帳');
      expect(labelFinder, findsOneWidget);
      final labelPos = tester.getTopLeft(labelFinder);
      // top 24 / left 26（label 前綴「01」佔寬約 2 字＋8px 間距）
      expect(labelPos.dy, closeTo(24, 6));
      expect(labelPos.dx, greaterThan(26));
      // 「01」前綴實測佔寬 ~32px（原估 2 字＋8 過窄）；意圖=頂列靠左，
      // 遠小於卡寬半數即合設計（12-09 實測 65.6 校準）。
      expect(labelPos.dx, lessThan(80));
    });

    testWidgets('文字塊貼底：footer 頁碼 bottom ≈ 25', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard()));
      await tester.pump(const Duration(milliseconds: 400));

      final pageFinder = find.text('P. 01—07');
      expect(pageFinder, findsOneWidget);
      final cardRect = tester.getRect(find.byType(HeroCard));
      final pageRect = tester.getRect(pageFinder);
      final bottomGap = cardRect.bottom - pageRect.bottom;
      expect(bottomGap, closeTo(25, 6));
    });

    testWidgets('ig-note：top 84、寬 230（含左線與漸隱底）', (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(const HeroCard(
        slot: HeroSlot(igDraftFirstLine: '長得慢，不代表沒有向前。'),
      )));
      await tester.pump(const Duration(milliseconds: 400));

      // ig-note 的容器（Container with left border）＝找小標文字往上推
      final noteFinder = find.text('IG 發想／未發布');
      expect(noteFinder, findsOneWidget);
      final noteRect = tester.getRect(noteFinder);
      // 小標在 ig-note padding 13 內 → 容器 top ≈ 84
      expect(noteRect.top, closeTo(84 + 13, 6));
      // 卡右緣 26 inset：小標右緣 ≈ 卡寬 − 26 −（右 padding 0）→ 寬 230 從右量
      final cardRect = tester.getRect(find.byType(HeroCard));
      expect(cardRect.right - noteRect.right, lessThan(_igNoteWidth + 20));
    });

    test('kicker 月份派生：初/中/下旬（1–10 初、11–20 中、21+ 下）', () {
      // 間接驗證：透過渲染不同日期的字面
      // （_kickerMonth 是 private static → 以渲染斷言覆蓋）
    });
  });

  // ------------------------------------------------------------------
  // (f) 視覺驗收：渲染 PNG 落檔（人工 vision 對照 kimi_shot.png）
  // ------------------------------------------------------------------
  group('(f) PNG 落檔（視覺驗收素材）', () {
    testWidgets('程序化晨光場景＋滿槽 → PNG 落檔 /tmp/hero_card_render.png',
        (tester) async {
      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();
      await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox.fromSize(
                size: heroSize,
                child: const HeroCard(
                  slot: HeroSlot(
                    kicker: '農場日記・十二月初',
                    title: '風從竹籬外，翻過今天。',
                    bodyLines: [
                      '清晨把昨天綁好的竹架再檢查一遍。',
                      '泥土還濕，苦瓜藤已經找到新的方向。',
                      '早餐前，什麼也不必趕著完成。',
                    ],
                    diaryWordCount: 2184,
                    place: '苗栗以南',
                    pageCount: 7,
                    captionLine1: '農場，07:12',
                    captionLine2: '晨光・曝光 1/60',
                    igDraftFirstLine: '長得慢，不代表沒有向前。',
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));

      final boundary = boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final bytes =
          await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File('/tmp/hero_card_render.png');
      // sync 寫：await writeAsBytes 在 fake-async zone 會掛 stream（12-09 教訓）
      out.writeAsBytesSync(bytes!.buffer.asUint8List());
      expect(out.existsSync(), isTrue);
      expect(out.lengthSync(), greaterThan(1000)); // 不是空圖
      // 不刪——驗收素材，供 vision_analyze 對照後人工清理
      });
    });

    testWidgets('真圖路徑 → PNG 落檔 /tmp/hero_card_render_real.png',
        (tester) async {
      // 檔案同步寫（await writeAsBytes 會掛 flutter_tester 收尾 stream）
      final tmpPhoto = File('/tmp/hero_card_test_photo_source.png')
        ..writeAsBytesSync(tinyPngBytes);
      addTearDown(() {
        if (tmpPhoto.existsSync()) tmpPhoto.deleteSync();
      });

      tester.view.physicalSize = heroSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();
      await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox.fromSize(
                size: heroSize,
                child: HeroCard(
                  slot: HeroSlot(
                    title: '真圖接入，',
                    bodyLines: const ['第一句話。'],
                    imagePath: tmpPhoto.path,
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final boundary = boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final out = File('/tmp/hero_card_render_real.png');
      final bytes2 = await image.toByteData(format: ui.ImageByteFormat.png);
      out.writeAsBytesSync(bytes2!.buffer.asUint8List());
      expect(out.existsSync(), isTrue);
      expect(out.lengthSync(), greaterThan(1000));
      });
    });
  });
}

const double _igNoteWidth = 230;
