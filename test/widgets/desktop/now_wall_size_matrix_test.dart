// [2026-12-08 尺寸矩陣刀] overflow 全尺寸回歸鎖（Blue 抓包：預設視窗不炸、
// 拉大視窗就出黃條——單尺寸驗收=假綠病根。Blue 教：拉大=內容變多非圖放大，
// 更深 BSP 葉子可能拿到「裝不下一行正文」的畸形細胞，各尺寸的排版路徑
// 都必須誠實退化，絕不炸版）。
//
// 方法：多組 (W,H,page,seed) 組合繪牆，tester.takeException() 收 RenderFlex
// overflow 異常（widget test 裡 overflow 以 FlutterError 形式進 takeException，
// 不依賴螢幕黃色條）。任一組合 overflow＝紅。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_wall_rules.dart';
import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;
  // 素材走真實形態：長文（會撐 maxLines）、短文、夢/反思/專訪/心流/鐘擺全素材
  final texts = List.generate(40, (i) => <String, dynamic>{
        'path': '/tmp/mx_note_$i.md',
        'ts': now - i * 3600000,
      });
  final images = List.generate(20, (i) => <String, dynamic>{
        'path': '/tmp/mx_img_$i.jpg',
        'ts': now - i * 86400000,
      });
  final textCache = {
    for (var i = 0; i < 40; i++)
      '/tmp/mx_note_$i.md':
          '# 標題 $i\n這是一段足夠長的內文用來測試各種細胞尺寸下的折行行為。'
              '重複填充文字確保 maxLines 邊界真的被觸發而不是素材太短假綠。' *
              5
  };
  final dreamCards = [
    {'conclusion': '我發現自己曾在工具報錯時先假設使用者錯，這是急迫感的形狀。', 'decision': '先查再說', 'createdAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String()},
    {'conclusion': '竹子的節是結構的 weaknesses 也是 splits 點。', 'decision': '順紋切', 'createdAt': DateTime.fromMillisecondsSinceEpoch(now - 86400000).toIso8601String()},
  ];
  final reflCards = [
    {'conclusion': '安靜時刻讓我省視今天有沒有把「快」當成「對」。', 'decision': '', 'createdAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String()},
  ];
  final interviews = [
    {'id': 'iv1', 'title': '幫我繼續調整此刻牆的版面', 'question': '把此刻牆版面調成兩條並排的矮長條可以嗎？', 'answer': '報紙制的骨架是永不單幅大圖，放大等於內容變多。', 'rounds': '40', 'createdAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String()},
  ];
  final pendulums = [
    {'label': '急迫感', 'text': '今天在回訊息前停了三秒', 'createdAt': (now - 8 * 86400000).toString()},
    {'label': '比較', 'text': '看到別家成果先貶了自己一句', 'createdAt': (now - 18 * 86400000).toString()},
  ];
  final flowCard = {
    'id': 'm1',
    'content': '竹子是最好的結構材料，我們一直在找能蓋出來的方法。',
    'createdAtMs': (now - 120 * 86400000).toString(),
    'speakerName': '小橋',
    'createdAtLabel': '8/10',
    'score': '0.82',
  };

  setUp(() {
    NowWallRules.instance.applyJson(
        {'layoutMode': 'paper', 'sectionSlots': NowWallRules.defaults['sectionSlots']},
        notify: false);
  });

  // 尺寸矩陣：預設(1280x760)、拉大(1920x1200/2560x1440)、超寬(3000x900)、
  // 超窄高(700x1400)、矮扁(1900x500)、方形(1100x1100)、極端(4200x2600)
  const sizes = [
    (1280.0, 760.0),
    (1600.0, 900.0),
    (1920.0, 1200.0),
    (2560.0, 1440.0),
    (3000.0, 900.0), // 超寬矮
    (700.0, 1400.0), // 超窄高
    (1900.0, 520.0), // 矮扁
    (1100.0, 1100.0),
    (4200.0, 2600.0), // 極端拉大
  ];

  for (final (w, h) in sizes) {
    for (final page in [0, 1, 2]) {
      testWidgets('無overflow W=${w.toInt()}x${h.toInt()} 面$page', (tester) async {
        tester.view.physicalSize = Size(w, h);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: w,
              height: h,
              child: DesktopDominoWall(
                files: [...texts, ...images],
                imageCache: const {},
                textCache: textCache,
                visionCache: const {},
                seedKey: 'mx_${w.toInt()}_${h.toInt()}|$page',
                withTourbillon: page == 0,
                dreams: dreamCards,
                reflections: reflCards,
                interviews: interviews,
                pendulums: pendulums,
                flowCard: flowCard,
              ),
            ),
          ),
        ));
        await tester.pump();
        // overflow 線索：takeException 非 null＝有 RenderFlex 異常
        Object? ex;
        try {
          ex = tester.takeException();
        } catch (_) {}
        expect(ex, isNull,
            reason: '尺寸 ${w.toInt()}x${h.toInt()} 面$page 繪製爆出渲染異常：$ex');
      });
    }
  }

  // ═══════════════════════════════════════════════════════════════
  // [2026-12-08 六房欄位化·刀2-5] roomColumns 模式尺寸矩陣——同一批
  // (W,H,page,seed) 在六欄版面下 overflow 全零（欄寬配比縮放＋欄內 BSP
  // 縱切在各尺寸誠實退化）。加碼：池全空 fail-open 面（六欄骨架磚渲染）。
  // ═══════════════════════════════════════════════════════════════
  for (final (w, h) in sizes) {
    for (final page in [0, 1, 2]) {
      testWidgets('roomColumns 無overflow W=${w.toInt()}x${h.toInt()} 面$page',
          (tester) async {
        NowWallRules.instance
            .applyJson({'layoutMode': 'roomColumns'}, notify: false);
        tester.view.physicalSize = Size(w, h);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: w,
              height: h,
              child: DesktopDominoWall(
                files: [...texts, ...images],
                imageCache: const {},
                textCache: textCache,
                visionCache: const {},
                seedKey: 'rc_${w.toInt()}_${h.toInt()}|$page',
                withTourbillon: page == 0,
                dreams: dreamCards,
                reflections: reflCards,
                interviews: interviews,
                pendulums: pendulums,
                flowCard: flowCard,
              ),
            ),
          ),
        ));
        await tester.pump();
        Object? ex;
        try {
          ex = tester.takeException();
        } catch (_) {}
        expect(ex, isNull,
            reason:
                'roomColumns 尺寸 ${w.toInt()}x${h.toInt()} 面$page 繪製爆出渲染異常：$ex');
      });
    }
  }

  // [刀C] 池全空 fail-open：六欄全骨架磚，零素材環境正常渲染不崩。
  for (final (w, h) in sizes) {
    testWidgets('roomColumns 空池 fail-open W=${w.toInt()}x${h.toInt()}',
        (tester) async {
      NowWallRules.instance
          .applyJson({'layoutMode': 'roomColumns'}, notify: false);
      tester.view.physicalSize = Size(w, h);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: w,
            height: h,
            child: const DesktopDominoWall(
              files: [],
              imageCache: {},
              textCache: {},
              seedKey: 'rc_empty_${0}',
              withTourbillon: true,
            ),
          ),
        ),
      ));
      await tester.pump();
      Object? ex;
      try {
        ex = tester.takeException();
      } catch (_) {}
      expect(ex, isNull,
          reason: 'roomColumns 空池 ${w.toInt()}x${h.toInt()} 渲染異常：$ex');
    });
  }

  // ═══════════════════════════════════════════════════════════════
  // [2026-12-09 雜誌版面·刀1] magazine 模式尺寸矩陣——同一批 (W,H,page)
  // 在雜誌版（頂欄+左封面/右三段固定切點）下 overflow 全零。加碼：空池
  // fail-open 面（全骨架磚渲染）。
  // ═══════════════════════════════════════════════════════════════
  for (final (w, h) in sizes) {
    for (final page in [0, 1, 2]) {
      testWidgets('magazine 無overflow W=${w.toInt()}x${h.toInt()} 面$page',
          (tester) async {
        NowWallRules.instance
            .applyJson({'layoutMode': 'magazine'}, notify: false);
        tester.view.physicalSize = Size(w, h);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: w,
              height: h,
              child: DesktopDominoWall(
                files: [...texts, ...images],
                imageCache: const {},
                textCache: textCache,
                visionCache: const {},
                seedKey: 'mg_${w.toInt()}_${h.toInt()}|$page',
                withTourbillon: page == 0,
                dreams: dreamCards,
                reflections: reflCards,
                interviews: interviews,
                pendulums: pendulums,
                flowCard: flowCard,
              ),
            ),
          ),
        ));
        await tester.pump();
        Object? ex;
        try {
          ex = tester.takeException();
        } catch (_) {}
        expect(ex, isNull,
            reason:
                'magazine 尺寸 ${w.toInt()}x${h.toInt()} 面$page 繪製爆出渲染異常：$ex');
      });
    }
  }

  // [雜誌版面·刀1] 池全空 fail-open：雜誌骨架磚（六房頂欄+讓位磚全退化）
  // 零素材環境正常渲染不崩。
  for (final (w, h) in sizes) {
    testWidgets('magazine 空池 fail-open W=${w.toInt()}x${h.toInt()}',
        (tester) async {
      NowWallRules.instance
          .applyJson({'layoutMode': 'magazine'}, notify: false);
      tester.view.physicalSize = Size(w, h);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: w,
            height: h,
            child: const DesktopDominoWall(
              files: [],
              imageCache: {},
              textCache: {},
              seedKey: 'mg_empty',
              withTourbillon: true,
            ),
          ),
        ),
      ));
      await tester.pump();
      Object? ex;
      try {
        ex = tester.takeException();
      } catch (_) {}
      expect(ex, isNull,
          reason: 'magazine 空池 ${w.toInt()}x${h.toInt()} 渲染異常：$ex');
    });
  }
}
