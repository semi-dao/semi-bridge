// [Blue 12-30 三刀令·刀1] 回應框活體鏈——彈窗每條帶「回應」、送出走 onReply。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/quiet_read_dialog.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData(extensions: [_tier!]),
      home: Scaffold(body: child),
    );

TierTheme? _tier;

void main() {
  setUpAll(() async => _tier = await loadDefaultTierTheme());

  testWidgets('replyId 的 section 長「回應」鈕→點開→輸入→送出→onReply(id,text)', (tester) async {
    int? gotId; String? gotText;
    await tester.pumpWidget(_wrap(QuietReadDialog(
      kicker: '04 心腦',
      sections: const [
        QuietReadSection(label: '【夢境】1', text: '夢全文', replyId: 7),
        QuietReadSection(label: '【夢境】2', text: '不可回應'),
      ],
      onReply: (id, text) async { gotId = id; gotText = text; return true; },
    )));
    await tester.pumpAndSettle();

    // 只有 replyId 那條有「回應」鈕
    expect(find.text('回應'), findsOneWidget);
    expect(find.text('不可回應'), findsOneWidget);

    await tester.tap(find.text('回應'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '就這樣定案');
    await tester.tap(find.text('送出裁決'));
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(milliseconds: 50)); }

    expect(gotId, 7); expect(gotText, '就這樣定案');
    expect(find.textContaining('已送出 ✓'), findsOneWidget, reason: '成功後收合顯示已送出');
  });

  testWidgets('onReply 回 false→紅字不假成功、框不收合', (tester) async {
    await tester.pumpWidget(_wrap(QuietReadDialog(
      kicker: 'k',
      sections: const [QuietReadSection(text: 'x', replyId: 1)],
      onReply: (_, __) async => false,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('回應')); await tester.pump();
    await tester.enterText(find.byType(TextField), 'y');
    await tester.tap(find.text('送出裁決'));
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(milliseconds: 50)); }
    expect(find.textContaining('送出失敗'), findsOneWidget);
    expect(find.textContaining('已送出 ✓'), findsNothing);
  });
}
