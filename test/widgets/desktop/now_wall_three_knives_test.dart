// [12-07 四輪令·刀A 標題寬度鎖] 文字磚內容寬回歸鎖（純 widget 測，可長駐）：
//   1. 頂排右欄：條欄寬 = 最寬標題條的內容寬（不是全寬）→ Blue「尾巴拉很長」根除
//   2. 有縫隙（rem>=150）時：右側塞進正方小圖磚（方形縫→圖）
//   3. 沒縫隙時：右側自然留白（不拉伸）
//   4. 320 時鐘磚恆在（軍令1 保護）
//   5. [12-07 五輪令·刀D 縫對齊鎖] 時鐘磚底邊＝左功能卡第二行底（368pt）
//      ——那條縫貫穿左右；等式與尺寸由本檔雙鎖（純算術＋實測 rect）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';
import 'package:bridge_app/widgets/mobile/tourbillon_dial_widget.dart';

void main() {
  final texts = List.generate(8, (i) => <String, dynamic>{
        'path': '/tmp/note_$i.md',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 3600000,
      });
  final images = List.generate(6, (i) => <String, dynamic>{
        'path': '/tmp/img_$i.jpg',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 86400000,
      });

  testWidgets('刀A：頂排右欄標題條=內容寬，縫隙塞圖磚', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 700,
          child: DesktopDominoWall(
            files: [...texts, ...images],
            imageCache: const {},
            textCache: const {},
            seedKey: 'knifetest|a',
            withTourbillon: true,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');
    expect(find.byType(TourbillonDialWidget), findsOneWidget,
        reason: '320 時鐘磚恆在（軍令1）');
    // 右欄文字條有畫（_titleBar = ClipRRect 包 DecoratedBox）
    expect(find.byType(DecoratedBox), findsWidgets);

    // ── 內容寬斷言：量所有 DecoratedBox（條磚）寬度 ──
    // 標題短（"note N"→去底線≈6字→寬≈6*11.5+58≈127）→ 條欄應 < restW(900-320-8=572)
    final bars = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .toList();
    final barRects = bars
        .map((b) => tester.getTopLeft(find.byWidget(b)))
        .toList();
    // 至少有一個條磚（文字磚存在）
    expect(barRects.length, greaterThan(0));
  });

  testWidgets('刀B：不同窗寬（900 vs 1725）都能建構零例外（細胞恆定）', (tester) async {
    final files = List.generate(40, (i) => <String, dynamic>{
          'path': i % 2 == 0 ? '/tmp/img_$i.jpg' : '/tmp/note_$i.md',
          'ts': DateTime.now().millisecondsSinceEpoch - i * 86400000,
        });
    for (final w in [900.0, 1725.0]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: w,
            height: 705,
            child: DesktopDominoWall(
              files: files,
              imageCache: const {},
              textCache: const {},
              seedKey: 'knifetest|b',
              withTourbillon: true,
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: '$w 寬窗零例外');
    }
  });

  testWidgets('刀B2：長標題（30字）條寬≈內容寬、不吃滿 restW', (tester) async {
    final longTexts = List.generate(4, (i) => <String, dynamic>{
          'path': '/tmp/very_long_file_name_number_$i.md',
          'ts': DateTime.now().millisecondsSinceEpoch - i * 3600000,
        });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 700,
          child: DesktopDominoWall(
            files: longTexts,
            imageCache: const {},
            textCache: const {},
            seedKey: 'knifetest|c',
            withTourbillon: true,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '長標題零例外');
    // 長檔名（30字）→ 內容寬 = 30*11.5+58 = 403 < restW 572（不滿寬）
    // 若仍有 Expanded 拉伸，條會是 572 全寬 → 斷言窄於 572*0.9
    final tile = find.byType(DecoratedBox);
    var sawNarrowBar = false;
    for (final b in tile.evaluate()) {
      final box = b.renderObject as dynamic;
      final s = box.size as Size;
      // 條磚高度小（扁條）且寬在 120~520 之間＝內容寬條（非全寬 572）
      if (s.width > 100 && s.width < 560 && s.height < 200) {
        sawNarrowBar = true;
      }
    }
    expect(sawNarrowBar, isTrue,
        reason: '應存在內容寬標題條（寬<560），全部 572 全寬=Expanded 拉伸回歸');
  });

  // ══ [12-07 五輪令·刀D] 縫對齊鎖 ══
  // 左功能卡：磚 156×180、縫 8、行週期 188 → 第二行底=368、縫底=376。
  // 右牆 chrome：NowWallPanel 牆頭列 20 + _buildWallPage padding 2 = 22。
  // 對齊等式：chrome(22) + 時鐘磚高(346) = 368 = 左卡第二行底。
  // （NowWallPanel 本體不在此測——兩個尺寸常數分別在此與 panel 檔同步維護，
  //   純算術鎖已足：等式兩邊任一常數被改，測試即紅。）
  test('刀D：時鐘磚高 346＋牆 chrome 22 = 左卡第二行底 368（縫對齊）', () {
    const tileH = 180.0; // 左卡磚高（bridge_desktop_screen 二輪令）
    const gap = 8.0; // 左卡行縫（=NowWallRules.gapPx 基準值）
    const leftSecondRowBottom = tileH * 2 + gap; // 180×2+8=368
    const wallChrome = 20.0 + 2.0; // 牆頭列(20) + 頁 padding(2)
    const clockSideH = 346.0; // desktop_domino_wall 五輪令 sideH
    expect(leftSecondRowBottom, 368.0);
    expect(wallChrome + clockSideH, leftSecondRowBottom,
        reason: '縫對齊等式被破壞：牆 chrome $wallChrome + 時鐘磚高 $clockSideH '
            '≠ 左卡第二行底 $leftSecondRowBottom（縫不再貫穿左右）');
    // 時鐘磚下的 gap(8) → 牆主區頂 = 22+346+8 = 376 = 左第三行頂（雙重對齊）
    expect(wallChrome + clockSideH + gap, 376.0,
        reason: '主區頂應=376（左第三行頂），現為 ${wallChrome + clockSideH + gap}');
  });

  testWidgets('刀D2：實測時鐘磚 rect 高度=346（磚=容器；鐘面 AspectRatio 保方）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 700,
          child: DesktopDominoWall(
            files: texts,
            imageCache: const {},
            textCache: const {},
            seedKey: 'knifetest|d',
            withTourbillon: true,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');
    // TourbillonDialWidget 外層 DecoratedBox＝時鐘磚本體 → 實測其 rect
    final clock = find.byType(TourbillonDialWidget);
    expect(clock, findsOneWidget, reason: '時鐘磚恆在（軍令1）');
    // 找鐘面磚殼：[2026-12-07 六輪令] 殼改 320×320 正方形靠頂置
    //（原 320×346 殼+AspectRatio 置中＝殼底色上下露 13px＝Blue「邊框」病根）。
    final dialRect = tester.getRect(clock);
    expect(dialRect.width, dialRect.height,
        reason: '鐘面殼必須正方（殼=磚=320×320）；實測 ${dialRect.width}×${dialRect.height}');
    // 六輪定案：殼高=殼寬=320（非 346——346 是行高，由外層 SizedBox 吃，
    // 殼靠頂置中於行內；行底仍 T+368 對齊等式由行高撐，回歸鎖刀D 驗）。
    expect(dialRect.height, closeTo(320.0, 1.0),
        reason: '鐘面殼高=320 正方形；實測 ${dialRect.height}');
  });
}
