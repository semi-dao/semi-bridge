// [12-09 刀A·結果即節點] 靜讀彈窗全幅模式測試
// fullWidth=true（畫布交付節點）→ 內容寬上限 980；false（報紙牆）→ 640 原行為。
// 註：直接 pump Dialog widget 不走 DialogRoute 佈局——用 showDialog 正宮路徑，
// 遍歷 element 樹抓「內容 ConstrainedBox」（對話框 route 內還有 Material/
// min-width 等多層 ConstrainedBox，用 finite maxWidth 判別）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/quiet_read_dialog.dart';

void main() {
  Future<void> pumpDialog(WidgetTester tester, QuietReadDialog dialog) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: [await loadDefaultTierTheme()]),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () => showDialog(context: ctx, builder: (_) => dialog),
              child: const Text('開'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('開'));
    await tester.pumpAndSettle();
  }

  /// 彈窗內容區的寬度上限（區別於 route 外層的 min-width CB）。
  double contentMaxWidth(WidgetTester tester) {
    final root = tester.element(find.byType(QuietReadDialog));
    double? found;
    void walk(Element e) {
      if (e.widget is ConstrainedBox) {
        final cb = e.widget as ConstrainedBox;
        if (cb.constraints.maxWidth.isFinite &&
            cb.constraints.maxWidth > 300) {
          found = cb.constraints.maxWidth;
        }
      }
      e.visitChildren(walk);
    }

    walk(root);
    expect(found, isNotNull, reason: '要找到內容 ConstrainedBox');
    return found!;
  }

  testWidgets('全幅模式：內容寬上限 980（畫布結果全文）', (tester) async {
    await pumpDialog(
      tester,
      const QuietReadDialog(
        kicker: '結果即節點｜文字結果',
        title: '交付全文',
        sections: [QuietReadSection(label: '全文', text: '內容')],
        fullWidth: true,
      ),
    );
    expect(contentMaxWidth(tester), 980, reason: '全幅模式內容寬度上限＝980');
  });

  testWidgets('零回歸：預設（報紙牆）→ 640 原行為', (tester) async {
    await pumpDialog(
      tester,
      const QuietReadDialog(
        kicker: '01 水流／生活流水帳',
        title: '今日農場日記',
        sections: [QuietReadSection(label: '日記', text: '早晨推開陽台的門。')],
      ),
    );
    expect(contentMaxWidth(tester), 640, reason: '不帶 fullWidth＝640 原行為');
  });
}
