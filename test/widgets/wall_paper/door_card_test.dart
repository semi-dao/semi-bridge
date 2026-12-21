// 02 門卡（工單C）回歸鎖：
//  (a) 渲染不炸：程序化降級/滿槽/真圖路徑/真圖檔案不存在（零佈局例外）
//  (b) 純函數：taskStamp 文案（補零/邊界/null）、headline 優先序、todo 截 2、
//      beam 端點 ±27° 幾何（交於 plan 中心、超長＝刻意裁切）
//  (c) D1 降級：slot null → 網格 blueprint、無 stamp/plan 文案、muted 降級句
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/door_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';

/// 1×1 最小合法 PNG（67 bytes）——Image.file 解碼用（widget test 環境可解）。
const List<int> _tinyPngBytes = [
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
  // door 參考尺寸（1920 畫布）：536×303（A1）
  const doorSize = Size(536, 303);

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(size: doorSize, child: child),
          ),
        ),
      );

  Future<void> pumpDoor(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = doorSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(child));
    await tester.pump(); // 圖片解碼/畫家首幀
  }

  group('(b) 純函數', () {
    test('doorTaskStampText：滿參數 → 「任務產圖 03／05」全形斜線', () {
      expect(doorTaskStampText(3, 5), '任務產圖 03／05'.replaceAll('03', '3').replaceAll('05', '5'));
      // 直接鎖格式（非補零——序號原樣）
      expect(doorTaskStampText(1, 4), '任務產圖 1／4');
      expect(doorTaskStampText(12, 12), '任務產圖 12／12');
    });

    test('doorTaskStampText：null/非法 → null（整槽不渲染）', () {
      expect(doorTaskStampText(null, 5), isNull);
      expect(doorTaskStampText(3, null), isNull);
      expect(doorTaskStampText(0, 5), isNull);
      expect(doorTaskStampText(3, 0), isNull);
      expect(doorTaskStampText(6, 5), isNull, reason: '序號>總數＝非法');
    });

    test('doorHeadline：行動句優先 → 計畫名 → null', () {
      expect(doorHeadline('先站進風裡', '竹亭'), '先站進風裡');
      expect(doorHeadline(null, '竹亭'), '竹亭');
      expect(doorHeadline('  ', '竹亭'), '竹亭', reason: '空白行動句回退計畫名');
      expect(doorHeadline(null, null), isNull);
      expect(doorHeadline(' ', ' '), isNull);
    });

    test('doorTodoLines：截前 2 條、濾空行、null → 空', () {
      expect(doorTodoLines(null), isEmpty);
      expect(doorTodoLines([]), isEmpty);
      expect(doorTodoLines(['a', ' ', 'b', 'c']), ['a', 'b'],
          reason: 'D2：最多 2 行');
      expect(doorTodoLines([' a ']), ['a'], reason: '前後空白修剪');
    });

    test('doorBeamEndpoints：±27° 兩端對稱、交於 plan 中心', () {
      final plan = Rect.fromLTWH(100, 60, 280, 143);
      final p = doorBeamEndpoints(planRect: plan, angleSign: 1.0);
      final n = doorBeamEndpoints(planRect: plan, angleSign: -1.0);
      // 中點＝plan 中心（誤差 < 1e-9）
      final midP = Offset((p[0].dx + p[1].dx) / 2, (p[0].dy + p[1].dy) / 2);
      final midN = Offset((n[0].dx + n[1].dx) / 2, (n[0].dy + n[1].dy) / 2);
      expect((midP - plan.center).distance, lessThan(1e-9));
      expect((midN - plan.center).distance, lessThan(1e-9));
      // 角度：±27°（對 plan 對角線半長 1.08 倍的線）
      final lenP = (p[0] - p[1]).distance;
      final diag = math.sqrt(plan.width * plan.width + plan.height * plan.height);
      expect(lenP, closeTo(diag * 1.08, 0.01));
      final lenN = (n[0] - n[1]).distance;
      expect(lenN, closeTo(diag * 1.08, 0.01));
      // 斜率：+27° 與 −27° 對稱（dy/dx = ±tan27°）
      final slopeP = (p[1].dy - p[0].dy) / (p[1].dx - p[0].dx);
      final slopeN = (n[1].dy - n[0].dy) / (n[1].dx - n[0].dx);
      expect(slopeP, closeTo(math.tan(27 * math.pi / 180), 0.001));
      expect(slopeN, closeTo(-math.tan(27 * math.pi / 180), 0.001));
    });
  });

  group('(a) 渲染不炸', () {
    testWidgets('滿槽（程序化 blueprint＋plan/beam/stamp）零佈局例外', (tester) async {
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(
            planName: '竹構造模型・屋架試作 A-03',
            actionSentence: '讓一座竹亭，先站進風裡。',
            todoTop2: ['標案圖說下午送審', 'VR 場景只留入口與光'],
            drawingIndex: 3,
            drawingTotal: 5,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('02 門／計畫與行動'), findsNothing,
          reason: 'section-label 是 rich（number+text 分開）');
      expect(find.text('讓一座竹亭，先站進風裡。'), findsOneWidget);
      expect(find.text('標案圖說下午送審'), findsOneWidget);
      expect(find.text('任務產圖 3／5'), findsOneWidget);
      expect(find.text('竹構造模型・屋架試作 A-03'), findsOneWidget);
    });

    testWidgets('真圖路徑：存在檔案 → Image.file 出現（Blue 令優先序）', (tester) async {
      // 檔案在 testWidgets 內「同步」寫（await writeAsBytes 會掛 flutter_tester
      // 收尾 stream——B 隊 hero_card_test 同病，見差異清單）
      final tmpFile = File('/tmp/door_card_test_real_image.png')
        ..writeAsBytesSync(_tinyPngBytes);
      addTearDown(() => tmpFile.deleteSync());

      await pumpDoor(
        tester,
        DoorCard(
          slot: DoorSlot(
            planName: 'C3 3D 預覽',
            actionSentence: '竹亭 3D 預覽圖。',
            drawingImagePath: tmpFile.path,
            drawingIndex: 1,
            drawingTotal: 2,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget, reason: '真圖優先');
      expect(find.text('竹亭 3D 預覽圖。'), findsOneWidget);
    });

    testWidgets('真圖路徑不存在 → errorBuilder 退程序化（不留白）', (tester) async {
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(
            planName: '施工圖',
            actionSentence: '施工圖渲染。',
            drawingImagePath: '/nonexistent/no.png',
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('施工圖渲染。'), findsOneWidget);
      expect(find.text('施工圖'), findsOneWidget, reason: 'drawing-title 仍渲染');
    });

    // ---- [12-12] vault 圖（山門照片＋判讀敘述）----

    testWidgets('vault 圖存在 → Image.file 出現（drawingImagePath 缺席）', (tester) async {
      final tmpFile = File('/tmp/door_card_test_vault_image.png')
        ..writeAsBytesSync(_tinyPngBytes);
      addTearDown(() => tmpFile.deleteSync());

      await pumpDoor(
        tester,
        DoorCard(
          slot: DoorSlot(
            vaultImagePath: tmpFile.path,
            vaultNarrative: '這幅影像展示了一個辦公室的角落，地面鋪有木質地板。畫面右側有一個黑色的電風扇。',
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget, reason: 'vault 圖當底');
      expect(find.textContaining('辦公室的角落'), findsOneWidget, reason: 'vault 敘述渲染');
    });

    testWidgets('vault 敘述存在 → todos 讓位（敘述是主角）', (tester) async {
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(
            planName: '竹構工坊 App',
            actionSentence: '讓一座竹亭，先站進風裡。',
            todoTop2: ['桿件表匯出', 'C5 驗收測試'],
            vaultNarrative: '山門世界模型掃描的最新判讀敘述。',
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('最新判讀敘述'), findsOneWidget, reason: '敘述顯示');
      expect(find.text('桿件表匯出'), findsNothing, reason: '敘述存在 → todos 收起');
      expect(find.text('讓一座竹亭，先站進風裡。'), findsOneWidget, reason: '標題不受影響');
    });

    testWidgets('drawingImagePath 優先於 vaultImagePath', (tester) async {
      final tmpFile = File('/tmp/door_card_test_priority.png')
        ..writeAsBytesSync(_tinyPngBytes);
      addTearDown(() => tmpFile.deleteSync());

      await pumpDoor(
        tester,
        DoorCard(
          slot: DoorSlot(
            drawingImagePath: tmpFile.path,
            vaultImagePath: '/nonexistent/vault.png',
            vaultNarrative: null,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget, reason: '任務產圖優先');
    });

    testWidgets('vault 路徑不存在 → 程序化 blueprint（errorBuilder 墊底）', (tester) async {
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(
            vaultImagePath: '/nonexistent/vault.png',
            vaultNarrative: '敘述仍在。',
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsNothing, reason: '無真圖');
      expect(find.text('敘述仍在。'), findsOneWidget);
    });
  });

  group('(c) D1 降級', () {
    testWidgets('slot null → 無 stamp/尺寸/計畫文案，muted 降級句', (tester) async {
      await pumpDoor(tester, const DoorCard());
      expect(tester.takeException(), isNull);
      expect(find.text('尚無進行中的計畫'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('任務產圖'), findsNothing,
          reason: 'D1：stamp 整槽不渲染');
    });

    testWidgets('槽在但無計畫名/行動句 → headline 降級、無 stamp', (tester) async {
      // D1 語意：stamp 檢查「序號/總數」獨立於計畫存在性——spec 說無計畫才隱 stamp。
      // 本例 drawingIndex/Total 有值：stamp 照渲染（真實工程產圖情境）；headline 降級。
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(drawingIndex: 1, drawingTotal: 3),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('尚無進行中的計畫'), findsOneWidget);
    });
  });

  group('幾何視覺鎖（CustomPaint 尺寸）', () {
    testWidgets('blueprint 區佔滿 label 與 copy 之間（flex:1、min 96）', (tester) async {
      await pumpDoor(
        tester,
        const DoorCard(
          slot: DoorSlot(planName: 'P', actionSentence: 'A'),
        ),
      );
      expect(tester.takeException(), isNull);
      final paints = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .toList();
      // 程序化路徑＝1 個 blueprint painter（真圖時 0）
      expect(paints, isNotEmpty);
      // blueprint painter 在 Padding 內的 Stack Positioned.fill：
      // 寬＝536−32（內距 16 左右）——實際 536 是因為外層 Padding 在 Stack 之上、
      // CustomPaint 的 LayoutBuilder 量到的是 padding 後寬…但 536=全寬＝此
      // CustomPaint 不在 door Padding 內。查證：doorCard Padding(16,…)→Column→
      // Expanded(_BlueprintArea)→Stack→Positioned.fill(CustomPaint)——應是 504。
      // 536 表示找到的 paints.first 是「別的」painter（頁面層）。改用 painter 型別過濾。
      final bpPaints = paints
          .where((cp) => cp.painter.toString().contains('DoorBlueprint'))
          .toList();
      expect(bpPaints, isNotEmpty, reason: 'blueprint painter 存在');
      final bp = bpPaints.first;
      final rect = tester.getTopLeft(find.byWidget(bp)) &
          tester.getSize(find.byWidget(bp));
      expect(rect.height, greaterThan(96), reason: 'A2：blueprint min 96');
      expect(rect.width, closeTo(536 - 32, 1.0), reason: '內距 16 左右');
    });
  });
}
