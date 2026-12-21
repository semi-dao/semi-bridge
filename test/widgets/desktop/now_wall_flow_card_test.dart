// [2026-12-08 五環節版位落地·刀2] 心流驚喜位 widget 回歸鎖（比照刀一
// pendulum test 先例）：
//   (a) 有命中出卡——flowCard 有素材＋槽開＋everyPages 滿 → 破格卡
//       渲染（「咦？其實⋯⋯」引子＋引文＋白話日期）
//   (b) fail-open——flowCard null＝整格不出（不留黑槽/空壳；牆體恆在）
//   (c) 決定性——同 seedKey 同素材兩次 build 版面指紋一致（含 flow 卡）
//   (d) 槽關——flow.enabled=false → 卡不出（DSL 真接線）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_wall_rules.dart';
import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';
import 'package:bridge_app/widgets/mobile/tourbillon_dial_widget.dart';

void main() {
  final texts = List.generate(8, (i) => <String, dynamic>{
        'path': '/tmp/flow_note_$i.md',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 3600000,
      });
  final images = List.generate(6, (i) => <String, dynamic>{
        'path': '/tmp/flow_img_$i.jpg',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 86400000,
      });

  final now = DateTime.now().millisecondsSinceEpoch;
  final flowCard = <String, String>{
    'id': 'm1',
    'content': '竹子是最好的結構材料，我們一直在找能蓋出來的方法。後面還有很多句。',
    'createdAtMs': (now - 120 * 24 * 60 * 60 * 1000).toString(),
    'speakerName': '小橋',
    'createdAtLabel': '8/10',
    'score': '0.82',
  };

  setUp(() {
    NowWallRules.instance.applyJson(
        {'layoutMode': 'paper', 'sectionSlots': NowWallRules.defaults['sectionSlots']},
        notify: false);
  });

  Widget wall({
    String seed = 'flowtest|0',
    Map<String, String>? card,
  }) {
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
                (f['path'] as String):
                    '---\ntitle: 第${f['path']}篇\n---\n# 備用標題\n\n心流卡測試的內文第一段，驗證 paper 排版管線。'
            },
            seedKey: seed,
            withTourbillon: true,
            flowCard: card,
          ),
        ),
      ),
    );
  }

  /// 版面 tree 指紋（同 paper/pendulum test 先例）：Text data 序列＋
  /// DecoratedBox 尺寸。
  String layoutFingerprint(WidgetTester tester) {
    final parts = <String>[];
    for (final t in tester.widgetList<Text>(find.byType(Text)).toList()) {
      parts.add('T:${t.data ?? t.textSpan?.toPlainText()}');
    }
    for (final b in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox))) {
      final ro = tester.renderObject(find.byWidget(b));
      final size = (ro as dynamic).size as Size?;
      if (size != null) {
        parts.add('D:${size.width.toStringAsFixed(0)}x${size.height.toStringAsFixed(0)}');
      }
    }
    return parts.join('|');
  }

  testWidgets('(a) 有命中出卡——破格引文卡渲染（引子＋引文＋日期）', (tester) async {
    await tester.pumpWidget(wall(card: flowCard));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '心流卡出場零佈局例外');
    // 破格引子標題
    expect(find.text('咦？其實⋯⋯'), findsOneWidget,
        reason: '破格引子「咦？其實⋯⋯」有渲染');
    // 引文頭條（dreamHeadline 同源：第一個標點前或 18 字——此句逗號處切）
    expect(find.text('竹子是最好的結構材料'), findsOneWidget,
        reason: '冷檔引文頭條有渲染（第一標點前萃取）');
    // 出處行（speaker · M/d）
    expect(find.text('小橋 · 8/10'), findsOneWidget,
        reason: '誰的記憶＋白話日期有渲染');
  });

  testWidgets('(b) fail-open——null＝整格不出（不留黑槽）', (tester) async {
    await tester.pumpWidget(wall(card: null));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '無命中零佈局例外');
    // 整格不出：引子零渲染（無空壳卡）
    expect(find.text('咦？其實⋯⋯'), findsNothing, reason: 'null＝無引子渲染');
    expect(find.text('竹子是最好的結構材料'), findsNothing);
    // 牆體本身仍健在（時鐘磚恆在——頂排紅線不破）
    expect(find.byType(TourbillonDialWidget), findsOneWidget);
  });

  testWidgets('(c) 決定性——同 seedKey 兩次 build 版面指紋一致（含 flow 卡）', (tester) async {
    await tester.pumpWidget(wall(card: flowCard));
    await tester.pump(const Duration(milliseconds: 300));
    final fp1 = layoutFingerprint(tester);

    await tester.pumpWidget(wall(card: flowCard));
    await tester.pump(const Duration(milliseconds: 300));
    final fp2 = layoutFingerprint(tester);

    expect(fp1, isNotEmpty, reason: '指紋非空（有東西可驗）');
    expect(fp2, equals(fp1), reason: '同 seedKey 同素材＝同版面（含心流卡落點）');
    // 指紋裡確實含引子（防「指紋一致但卡沒出」的假綠）
    expect(fp1.contains('咦？其實⋯⋯'), isTrue,
        reason: '指紋含心流卡引子（卡確實在版面上）');
  });

  testWidgets('(d) 槽關——flow.enabled=false → 卡不出（DSL 真接線）', (tester) async {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'flow': {'enabled': false},
      }
    }, notify: false);
    await tester.pumpWidget(wall(card: flowCard));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('咦？其實⋯⋯'), findsNothing,
        reason: '槽 enabled=false＝素材在也不出卡（版位槽真讀 DSL）');
    expect(tester.takeException(), isNull);
  });
}
