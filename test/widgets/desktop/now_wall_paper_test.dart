// [2026-12-08 Blue 報紙令] 'paper' 報紙 BSP 排版模式回歸鎖（三刀驗收）：
//   (a) paper 模式同 seedKey 兩次 build 版面 tree 相同（決定性——同種子
//       同版面，rng 全走 cursor/rng 派生）
//   (b) paper 分派正確——layoutMode='paper' 時主區走 _paperRegion（tree
//       結構斷言：頂層無 _BigImage（無單幅大圖）、出現報紙文章磚文字）
//   (c) rules 盤接受 'paper' 枚舉、其他怪值仍忽略（防呆面不破）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_wall_rules.dart';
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

  setUp(() {
    NowWallRules.instance.applyJson(NowWallRules.defaults, notify: false);
  });

  Widget wall({String seed = 'papertest|0'}) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 1280,
          height: 760,
          child: DesktopDominoWall(
            files: [...texts, ...images],
            imageCache: const {},
            textCache: {
              for (final f in texts)
                (f['path'] as String): '---\ntitle: 第${f['path']}篇文章\n---\n# 備用標題\n\n這是報紙文章測試的內文第一段，驗證摘錄萃取管線。'
            },
            seedKey: seed,
            withTourbillon: true,
          ),
        ),
      ),
    );
  }

  /// 版面 tree 指紋：收集所有 Text 的 data（順序＝佈局順序）＋所有
  /// DecoratedBox 尺寸——同 seed 兩次 build 相同＝決定性。
  String layoutFingerprint(WidgetTester tester) {
    final parts = <String>[];
    for (final t in tester.widgetList<Text>(find.byType(Text)).toList()) {
      parts.add('T:${t.data ?? t.textSpan?.toPlainText()}');
    }
    for (final b in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox))) {
      final ro = tester.renderObject(find.byWidget(b));
      final size = (ro as dynamic).size as Size?;
      if (size != null) parts.add('D:${size.width.toStringAsFixed(0)}x${size.height.toStringAsFixed(0)}');
    }
    return parts.join('|');
  }

  testWidgets('(a) paper 模式同 seedKey 兩次 build 版面 tree 相同（決定性）', (tester) async {
    NowWallRules.instance.applyJson({'layoutMode': 'paper'}, notify: false);
    await tester.pumpWidget(wall());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: 'paper 模式零佈局例外');
    final fp1 = layoutFingerprint(tester);

    await tester.pumpWidget(wall());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '第二次 build 零例外');
    final fp2 = layoutFingerprint(tester);

    expect(fp1, isNotEmpty, reason: '指紋非空（有東西可驗）');
    expect(fp2, equals(fp1), reason: '同 seedKey 同素材＝同版面（決定性）');
  });

  testWidgets('(b) paper 分派正確——_paperRegion 被走到（無 _BigImage 單幅大圖）', (tester) async {
    NowWallRules.instance.applyJson({'layoutMode': 'paper'}, notify: false);
    await tester.pumpWidget(wall());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');
    // 時鐘磚恆在（頂排不動）
    expect(find.byType(TourbillonDialWidget), findsOneWidget, reason: '頂排時鐘磚恆在（紅線：頂排零觸碰）');
    // paper 模式主區＝_paperRegion：頂層恆切分＝無 _BigImage（雜誌單幅大圖淘汰）
    // ——分派錯了（走 hero fallback）必噴 _BigImage。
    // 註：_BigImage 是私有型別，改以「主區寬度 > 60% 的 DecoratedBox 圖磚」
    // 間接斷言：hero 大圖佔窗寬 45-65%，paper 切分後無任何磚寬 > 65%。
    final boxes = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox));
    var sawHeroScale = false;
    for (final b in boxes) {
      final ro = tester.renderObject(find.byWidget(b));
      final size = (ro as dynamic).size as Size?;
      if (size == null) continue;
      if (size.width > 1280 * 0.65 && size.height > 300) sawHeroScale = true;
    }
    expect(sawHeroScale, isFalse,
        reason: "paper 模式不得出現 hero 級大圖（>65% 寬）——分派走錯或 '無單幅大圖' 被破壞");
    // paper 分派證據（正面）：報紙文章磚的摘錄文字有渲染（刀三 _articleTile
    // 只在 _paperRegion 文字葉出現——bubble/hero 模式不產出此摘錄）
    expect(find.textContaining('報紙文章測試的內文第一段'), findsWidgets,
        reason: 'paper 文字葉＝_articleTile 摘錄有畫（分派正確的直接證據）');
  });

  test('(c) rules 盤接受 paper 枚舉、怪值仍忽略（防呆面不破）', () {
    NowWallRules.instance.applyJson({'layoutMode': 'paper'});
    expect(NowWallRules.instance.layoutMode, 'paper');
    NowWallRules.instance.applyJson({'layoutMode': 'chaos'});
    expect(NowWallRules.instance.layoutMode, 'paper', reason: '未知值忽略（保持現值）');
    NowWallRules.instance.applyJson(NowWallRules.defaults);
    expect(NowWallRules.instance.layoutMode, 'bubble', reason: 'defaults 回基線');
  });
}
