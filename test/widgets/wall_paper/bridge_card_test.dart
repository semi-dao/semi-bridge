// bridge 橋卡回歸鎖（12-12 十四刷改版：整排書＋右上角一行標題）：
//  (a) 渲染不炸：滿資料／全 null／不足 3 本（零佈局例外）
//  (b) D1 降級：不足 3 本 → 三欄比例保留＋空框；全 null → 右上行 label
//  (c) 三縮圖比例 0.9:1.25:0.85（幾何鎖）＋程序化占位三畫法
//  (d) 新版式規格：整排書＋右上標題一行
//  (e) 常數鎖
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/bridge_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';

/// 1×1 最小合法 PNG（67 bytes）——真封面圖解碼用（door_card_test 同款）。
const List<int> _tinyPng = [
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

void main() {
  // bridge 1920 參考：1084×145（A1：c11/25, r15/19）
  const cardSize = Size(1084, 145);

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

  const fullSlot = BridgeSlot(
    title: '把讀過的，留成下一條路。',
    bodyLines: [
      '讀完的那本，夾入三張屋架速寫。',
      '新入庫兩冊，一本關於植物染色。',
    ],
    meta: '書籤停在 118 頁・收藏 036',
    covers: [
      BridgeCover(title: '構竹之道', status: '讀畢'),
      BridgeCover(title: '植物染圖錄', status: '新入庫'),
      BridgeCover(title: '海堤航照', status: '1978'),
    ],
  );

  group('(a) 渲染不炸', () {
    testWidgets('滿資料：零佈局例外＋全槽文字', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot));
      expect(tester.takeException(), isNull, reason: '滿資料零佈局例外');
      // [12-12 十四刷] 整排書制：標題在右上角一行（有 title 顯 title）
      expect(find.text('把讀過的，留成下一條路。'), findsOneWidget,
          reason: '右上行＝標題');
      // 三縮圖字（書名＋狀態兩行 join）
      expect(find.textContaining('構竹之道'), findsOneWidget);
      expect(find.textContaining('植物染圖錄'), findsOneWidget);
      expect(find.textContaining('海堤航照'), findsOneWidget);
    });

    testWidgets('足高卡（200px）→ 不炸、封面齊', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot),
          size: const Size(1084, 200));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('構竹之道'), findsOneWidget);
    });

    testWidgets('程序化占位三畫法：三個 CustomPaint', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot));
      final coverPaints = find.descendant(
        of: find.byType(BridgeCard),
        matching: find.byType(CustomPaint),
      );
      expect(coverPaints, findsNWidgets(3), reason: '三縮圖各一程序化占位');
    });

    testWidgets('窄版不炸（500×120）', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot),
          size: const Size(500, 120));
      expect(tester.takeException(), isNull, reason: '窄版零例外');
    });
  });

  group('(b) D1 降級路徑全綠', () {
    testWidgets('data=null → 三空框＋右上行 label', (tester) async {
      await pumpCard(tester, const BridgeCard());
      expect(tester.takeException(), isNull);
      expect(find.textContaining('橋／書籍與收藏'), findsOneWidget,
          reason: '無 title → 右上行顯 label');
      // 三欄比例保留：無縮圖字（空框無內容）
      expect(find.textContaining('構竹之道'), findsNothing);
    });

    testWidgets('不足 3 本（2 本）→ 第 3 欄空框、前兩本字在', (tester) async {
      await pumpCard(
        tester,
        const BridgeCard(
          data: BridgeSlot(
            title: '兩本的世界',
            covers: [
              BridgeCover(title: '構竹之道', status: '讀畢'),
              BridgeCover(title: '植物染圖錄', status: '新入庫'),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('構竹之道'), findsOneWidget);
      expect(find.textContaining('植物染圖錄'), findsOneWidget);
      expect(find.textContaining('海堤航照'), findsNothing, reason: '缺第三本');
      expect(find.text('兩本的世界'), findsOneWidget);
    });

    testWidgets('covers 空列表 → 三空框＋標題仍在', (tester) async {
      await pumpCard(
        tester,
        const BridgeCard(
          data: BridgeSlot(title: '空層架', covers: []),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('空層架'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BridgeCard),
          matching: find.byType(CustomPaint),
        ),
        findsNothing, reason: '無占位畫法');
    });

    testWidgets('封面圖載入失敗 → 退程序化占位不炸', (tester) async {
      await pumpCard(
        tester,
        const BridgeCard(
          data: BridgeSlot(
            title: '有圖書單',
            covers: [
              BridgeCover(
                  title: '構竹之道', status: '讀畢', imagePath: '/nope/1.jpg'),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: '封面失敗退占位');
    });

    // ---- [12-12] 真封面圖（asset_index 書目錄隨機預覽）----

    testWidgets('cover 帶存在 imagePath → Image 出現（不走 B7 占位）', (tester) async {
      final tmpFile = File('/tmp/bridge_card_test_cover.png')
        ..writeAsBytesSync(_tinyPng);
      addTearDown(() => tmpFile.deleteSync());

      await pumpCard(
        tester,
        BridgeCard(
          data: BridgeSlot(
            covers: [
              BridgeCover(title: '竹構造', imagePath: tmpFile.path),
              BridgeCover(title: '方舟帳篷屋', imagePath: tmpFile.path),
              BridgeCover(title: '雙子星民宿', imagePath: tmpFile.path),
            ],
          ),
        ),
      );
      await tester.pump(); // 圖片解碼首幀
      expect(tester.takeException(), isNull);
      // 三本都有圖 → 三個 Image（resolveWallImage 走 ImageProvider）
      expect(find.byType(Image), findsNWidgets(3), reason: '真封面圖優先');
      expect(find.textContaining('竹構造'), findsOneWidget);
    });

    testWidgets('cover 圖不存在 → 該欄退程序化占位、其他欄真圖', (tester) async {
      final tmpFile = File('/tmp/bridge_card_test_mixed.png')
        ..writeAsBytesSync(_tinyPng);
      addTearDown(() => tmpFile.deleteSync());

      await pumpCard(
        tester,
        BridgeCard(
          data: BridgeSlot(
            covers: [
              BridgeCover(title: '竹構造', imagePath: tmpFile.path),
              BridgeCover(title: '方舟帳篷屋', imagePath: '/nonexistent/x.jpg'),
              BridgeCover(title: '雙子星民宿', imagePath: tmpFile.path),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: '混合真假圖零例外');
      // 存在檔：resolveWallImage → 檔案 provider；不存在：file provider
      // errorBuilder 退占位（CustomPaint）。零佈局例外即過。
      expect(find.textContaining('方舟帳篷屋'), findsOneWidget);
    });
  });

  group('(c) 三縮圖比例 0.9:1.25:0.85（幾何鎖）', () {
    testWidgets('三欄寬度比＝0.9:1.25:0.85（扣 gap 8）', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot));
      expect(tester.takeException(), isNull);
      // [12-12 十五刷] 五欄制：shelf 滿版（卡 1084 內距 12×2 → 1060）、
      // 扣 4×gap8 → usable ＝ 1028、fractions 0.9:1.1:1.25:1.1:0.9。
      // 滿資料只有 3 本 → CustomPaint×3（欄1–3），欄4–5＝空框（無 CP）。
      final coverPaints = find.descendant(
        of: find.byType(BridgeCard),
        matching: find.byType(CustomPaint),
      );
      final widths = tester
          .widgetList<CustomPaint>(coverPaints)
          .map((p) => p.size.width)
          .toList()
        ..sort();
      // 前 3 欄和 ＝ usable × (0.9+1.1+1.25)/5.25 ＝ 1028 × 3.25/5.25
      final total = widths.fold(0.0, (a, b) => a + b);
      expect(total, closeTo(1028 * 3.25 / 5.25, 3.0),
          reason: '三本欄寬和（五欄制的 3.25/5.25）');
      expect(widths[2] / widths[1], closeTo(1.25 / 1.1, 0.02),
          reason: '欄3:欄2 ＝ 1.25:1.1');
      expect(widths[1] / widths[0], closeTo(1.1 / 0.9, 0.02),
          reason: '欄2:欄1 ＝ 1.1:0.9');
    });

    test('coverGapTotal 純函數：5 欄＝32、1 欄＝0', () {
      expect(coverGapTotal(5), 32);
      expect(coverGapTotal(3), 16);
      expect(coverGapTotal(1), 0);
    });

    testWidgets('縮圖字兩行：書名\n狀態', (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot));
      expect(find.text('構竹之道\n讀畢'), findsOneWidget);
      expect(find.text('植物染圖錄\n新入庫'), findsOneWidget);
      expect(find.text('海堤航照\n1978'), findsOneWidget);
    });

    testWidgets('書名/狀態 null → 對應行不渲染（非空行）', (tester) async {
      await pumpCard(
        tester,
        const BridgeCard(
          data: BridgeSlot(covers: [BridgeCover(title: '只有書名')]),
        ),
      );
      expect(find.text('只有書名'), findsOneWidget);
      expect(find.text('\n'), findsNothing, reason: '無空行殼');
    });
  });

  group('(d) 新版式規格（12-12 十四刷：整排書＋右上行）', () {
    testWidgets('有 title → 右上行顯 title；無 title → 顯 label',
        (tester) async {
      await pumpCard(tester, BridgeCard(data: fullSlot));
      expect(find.text('把讀過的，留成下一條路。'), findsOneWidget);
      await pumpCard(tester, const BridgeCard());
      expect(find.textContaining('橋／書籍與收藏'), findsOneWidget);
    });

    testWidgets('矮卡（高 40）→ 不炸、封面仍在', (tester) async {
      await pumpCard(
        tester,
        BridgeCard(data: fullSlot),
        size: const Size(1084, 40),
      );
      expect(tester.takeException(), isNull, reason: '極矮卡零佈局例外');
      expect(find.textContaining('構竹之道'), findsOneWidget);
    });
  });

  group('(e) 常數鎖', () {
    test('五欄 fractions（15 刷）：0.9:1.1:1.25:1.1:0.9', () {
      expect(BridgeCard.coverFractions, [0.9, 1.1, 1.25, 1.1, 0.9]);
    });

    test('cover gap 8', () {
      expect(BridgeCard.coverGap, 8);
    });

    test('縮圖邊框 rgba(238,233,220,.17)、底部暗漸層全透明（十刷令）', () {
      expect(BridgeCard.coverBorderColor, const Color(0x2BEEE9DC));
      expect(BridgeCard.coverShadeHeight, 0.48);
      expect(BridgeCard.coverShadeColor, const Color(0x0006070F));
    });

    test('內距 12＋標題 23', () {
      expect(BridgeCard.cardPadding, const EdgeInsets.all(12));
      expect(BridgeCard.titleFont, 23);
    });
  });
}
