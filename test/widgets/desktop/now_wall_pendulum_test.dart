// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條（窄條走馬欄）回歸鎖：
//   (a) 有資料出條——pendulums ≥2 條時牆上渲染窄條（label＋白話日期
//       一行式；色點紅系）
//   (b) 無資料不出條——pendulums 空＝整條不出（fail-open：不留黑槽/
//       空壳；受保護版位「不可歸零≠硬湊」鐵則）
//   (c) 決定性——同 seedKey 同素材兩次 build 版面指紋一致（同牆重畫
//       不閃跳）
//   (d) 純函數面——pendulumDateShort 白話日期＋pendulumLabelFor 標籤
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_content.dart';
import 'package:bridge_app/services/now/now_wall_rules.dart';
import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';
import 'package:bridge_app/widgets/mobile/tourbillon_dial_widget.dart';

void main() {
  final texts = List.generate(8, (i) => <String, dynamic>{
        'path': '/tmp/pend_note_$i.md',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 3600000,
      });
  final images = List.generate(6, (i) => <String, dynamic>{
        'path': '/tmp/pend_img_$i.jpg',
        'ts': DateTime.now().millisecondsSinceEpoch - i * 86400000,
      });

  final pendulums = <Map<String, String>>[
    {
      'label': '急迫感',
      'text': '一直在趕下一件事，沒有停下來的時刻',
      'createdAtMs':
          (DateTime.now().millisecondsSinceEpoch - 86400000).toString(),
    },
    {
      'label': '比較與跟風',
      'text': '看到別人的進度就焦慮自己不夠快',
      'createdAtMs':
          (DateTime.now().millisecondsSinceEpoch - 2 * 86400000).toString(),
    },
    {
      'label': '義務與愧疚',
      'text': '答應太多人的事，愧疚感在拉扯',
      'createdAtMs':
          (DateTime.now().millisecondsSinceEpoch - 4 * 86400000).toString(),
    },
  ];

  setUp(() {
    NowWallRules.instance.applyJson(
        {'layoutMode': 'paper', 'sectionSlots': NowWallRules.defaults['sectionSlots']},
        notify: false);
  });

  Widget wall({
    String seed = 'pendtest|0',
    List<Map<String, String>> pends = const [],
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
                    '---\ntitle: 第${f['path']}篇\n---\n# 備用標題\n\n鐘擺條測試的內文第一段，驗證 paper 排版管線。'
            },
            seedKey: seed,
            withTourbillon: true,
            pendulums: pends,
          ),
        ),
      ),
    );
  }

  /// 版面 tree 指紋（同 paper test 先例）：Text data 序列＋DecoratedBox 尺寸。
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

  testWidgets('(a) 有資料出條——pendulums 2+ 條渲染窄條一行式', (tester) async {
    await tester.pumpWidget(wall(pends: pendulums));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '鐘擺條出場零佈局例外');
    // 窄條本體：label 有畫（急迫感／比較與跟風——去重後首 2~3 條）
    expect(find.text('急迫感'), findsWidgets,
        reason: '鐘擺簡訊條第一條 label 有渲染');
    expect(find.text('比較與跟風'), findsWidgets,
        reason: '鐘擺簡訊條第二條 label 有渲染');
    // 白話日期（createdAtMs → M/D）
    final d0 = DateTime.fromMillisecondsSinceEpoch(
        int.parse(pendulums[0]['createdAtMs']!));
    expect(find.text('${d0.month}/${d0.day}'), findsWidgets,
        reason: '白話日期有渲染（一行式第三欄）');
  });

  testWidgets('(b) 無資料不出條——fail-open 整條不出（不留空壳/黑槽）',
      (tester) async {
    await tester.pumpWidget(wall(pends: const []));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '無資料零佈局例外');
    // 整條不出：label 零渲染（無空壳條）
    expect(find.text('急迫感'), findsNothing, reason: '無資料＝無 label 渲染');
    expect(find.text('比較與跟風'), findsNothing);
    // 牆體本身仍健在（時鐘磚恆在——頂排紅線不破）
    expect(find.byType(TourbillonDialWidget), findsOneWidget);
  });

  testWidgets('(c) 決定性——同 seedKey 兩次 build 版面指紋一致', (tester) async {
    await tester.pumpWidget(wall(pends: pendulums));
    await tester.pump(const Duration(milliseconds: 300));
    final fp1 = layoutFingerprint(tester);

    await tester.pumpWidget(wall(pends: pendulums));
    await tester.pump(const Duration(milliseconds: 300));
    final fp2 = layoutFingerprint(tester);

    expect(fp1, isNotEmpty, reason: '指紋非空（有東西可驗）');
    expect(fp2, equals(fp1), reason: '同 seedKey 同素材＝同版面（含鐘擺條）');
    // 指紋裡確實含鐘擺 label（防「指紋一致但條沒出」的假綠）
    expect(fp1.contains('急迫感'), isTrue,
        reason: '指紋含鐘擺條 label（條確實在版面上）');
  });

  test('(d) 純函數——pendulumDateShort 白話日期＆pendulumLabelFor 標籤', () {
    // 白話日期：有效 ms → M/D；無效 → 空（誠實不編日期）
    final ms = DateTime(2026, 11, 30).millisecondsSinceEpoch;
    expect(pendulumDateShort(ms.toString()), '11/30');
    expect(pendulumDateShort(''), '');
    expect(pendulumDateShort('abc'), '');
    expect(pendulumDateShort('-5'), '');
    // 標籤：sub_category → 白話短標；未知 fallback「擺錘」
    expect(pendulumLabelFor('mustMoment'), '急迫感');
    expect(pendulumLabelFor('anxietySource'), '恐懼與焦慮');
    expect(pendulumLabelFor('comparisonTarget'), '比較與跟風');
    expect(pendulumLabelFor('groupPressure'), '義務與愧疚');
    expect(pendulumLabelFor(''), '擺錘');
    expect(pendulumLabelFor('unknownType'), '擺錘');
  });
}
