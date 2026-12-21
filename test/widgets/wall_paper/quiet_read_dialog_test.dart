// 靜讀彈窗渲染測試（12-09 工單F）：資料版＝全文出現；空版＝白話降級文案。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/quiet_read_dialog.dart';

Future<Widget> _wrap(Widget child) async {
  final tierTheme = await loadDefaultTierTheme();
  return MaterialApp(
    theme: ThemeData(
      extensions: [BridgeDSColors.dark, tierTheme],
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('資料版：kicker＋標題＋全文渲染', (tester) async {
    await tester.pumpWidget(await _wrap(const QuietReadDialog(
      kicker: '01 水流／生活流水帳',
      title: '今日農場日記｜2026-12-08（週二）',
      sections: [
        QuietReadSection(label: '今日日記全文', text: '早晨推開陽台的門。'),
      ],
    )));
    await tester.pump();
    expect(find.text('01 水流／生活流水帳'), findsOneWidget);
    expect(find.textContaining('今日農場日記'), findsOneWidget);
    expect(find.textContaining('早晨推開陽台的門'), findsOneWidget);
    expect(find.text('今日日記全文'), findsOneWidget);
  });

  testWidgets('降級版：空 sections → 白話 placeholder（非空殼非假文）',
      (tester) async {
    await tester.pumpWidget(await _wrap(const QuietReadDialog(
      kicker: '06 橋／書籍與收藏',
      placeholder: '（書架還空著——讀過的書會一條條住進來）',
    )));
    await tester.pump();
    expect(find.textContaining('書架還空著'), findsOneWidget);
    // 佈局零溢出：無 RenderFlex 例外（測試即斷言）
  });

  testWidgets('✕ 關閉按鈕存在', (tester) async {
    await tester.pumpWidget(await _wrap(const QuietReadDialog(kicker: '測試')));
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);
  });
}
