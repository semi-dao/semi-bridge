// [12-07 雜誌化 A 案·刀乙/丙] 專欄卡回歸鎖：
//   1. 夢境卡出現——dreams 傳入且 slot enabled → 頂排右欄渲染「夢境欄」卡
//   2. 同頁決定性不閃跳——同 seedKey 重 build 兩次，選卡（headline）恆同
//   3. 反思卡出現＋槽關閉時不出（fail-open 版位讓給條+圖）
//   4. 無夢素材 → 原刀A 行為（零卡、零例外）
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
  final dreams = List.generate(
      3,
      (i) => <String, String>{
            'conclusion': '夢境卡測試第${i + 1}場夢的教訓',
            'decision': 'maintain',
            'createdAt': DateTime(2026, 12, 7, 2).toIso8601String(),
          });
  final reflections = List.generate(
      2,
      (i) => <String, String>{
            'conclusion': '深夢想到：反思簡訊測試${i + 1}',
            'decision': 'maintain',
            'createdAt': DateTime(2026, 12, 6, 22).toIso8601String(),
          });

  setUp(() {
    NowWallRules.instance.applyJson(NowWallRules.defaults, notify: false);
  });

  Widget wall({String seed = 'mag|0', List<Map<String, String>>? ds, List<Map<String, String>>? rs}) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 700,
          child: DesktopDominoWall(
            files: [...texts, ...images],
            imageCache: const {},
            textCache: const {},
            seedKey: seed,
            withTourbillon: true,
            dreams: ds ?? const [],
            reflections: rs ?? const [],
          ),
        ),
      ),
    );
  }

  testWidgets('刀乙：夢境卡出現——頂排右欄渲染「夢境欄」標籤＋headline', (tester) async {
    await tester.pumpWidget(wall(ds: dreams));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');
    expect(find.byType(TourbillonDialWidget), findsOneWidget, reason: '320 時鐘磚恆在（軍令1）');
    expect(find.text('夢境欄'), findsOneWidget, reason: '夢境專欄卡卡頭標籤');
    // headline＝dreamHeadline 萃取第一句（內容為王）
    expect(
      find.textContaining('夢境卡測試第'),
      findsWidgets,
      reason: '夢境卡標題=內容萃取第一句',
    );
  });

  testWidgets('刀乙：同頁決定性不閃跳——同 seedKey 兩次 build 選卡恆同', (tester) async {
    await tester.pumpWidget(wall(seed: 'mag|0', ds: dreams));
    await tester.pump(const Duration(milliseconds: 300));
    final first = tester
        .widgetList<Text>(find.textContaining('夢境卡測試第'))
        .map((t) => t.data)
        .toList();

    await tester.pumpWidget(wall(seed: 'mag|0', ds: dreams));
    await tester.pump(const Duration(milliseconds: 300));
    final second = tester
        .widgetList<Text>(find.textContaining('夢境卡測試第'))
        .map((t) => t.data)
        .toList();

    expect(first, isNotEmpty);
    expect(second, equals(first), reason: '同頁同素材＝同卡（決定性種子=日期+頁碼）');
  });

  testWidgets('刀丙：反思卡出現（槽 enabled）＋槽關閉＝不出（fail-open）', (tester) async {
    await tester.pumpWidget(wall(ds: dreams, rs: reflections));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('安靜時刻'), findsOneWidget, reason: '反思卡卡頭標籤');
    expect(find.textContaining('反思簡訊測試'), findsWidgets);

    // 槽關閉（enabled=false）→ 反思卡不出現
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'reflection': {'enabled': false},
      }
    }, notify: false);
    await tester.pumpWidget(wall(ds: dreams, rs: reflections));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('安靜時刻'), findsNothing, reason: '槽關＝不出卡，版位讓給條+圖');
    expect(find.text('夢境欄'), findsOneWidget, reason: '夢境槽未動＝照出');
  });

  testWidgets('刀丙：everyPages 閘門——reflection everyPages=2 → 面號奇數不出卡', (tester) async {
    // 面號 1（0-indexed 奇數）：1 % 2 != 0 → 反思卡不出（但夢境卡 everyPages=1 照出）
    await tester.pumpWidget(wall(seed: 'mag|1', ds: dreams, rs: reflections));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('安靜時刻'), findsNothing,
        reason: '面1（奇數）不滿足 1%2==0 → 反思卡不出');
    // 夢境卡 everyPages=1 → 每面都出（連面1）
    expect(find.text('夢境欄'), findsOneWidget, reason: '夢境 everyPages=1 每面出');
  });

  testWidgets('刀乙/丙：無夢無反思素材 → 零卡零例外（原刀A 行為）', (tester) async {
    await tester.pumpWidget(wall());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');
    expect(find.text('夢境欄'), findsNothing);
    expect(find.text('安靜時刻'), findsNothing);
    expect(find.byType(TourbillonDialWidget), findsOneWidget);
  });
}
