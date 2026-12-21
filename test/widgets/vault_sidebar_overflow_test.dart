// [Blue 令 2026-12-19 實機修正·點1] 向量庫側欄尺寸矩陣——零 RenderFlex 溢出鎖
//
// 背景：12-18「標籤驅動此刻牆·刀2」落地後，Blue 實機抓包左側欄出現
// Flutter 溢出警示條（肇事嫌疑＝灰區條目 chip 定寬 118＋icon＋筆數徽章、
// 標籤平鋪 chips）。修法＝標籤區樹狀化（名稱 Expanded＋件數永不壓縮）＋
// 未分類區獨立條目/切換鈕下架。
//
// 鎖的座標系：側欄 Container 定寬 220（vault_screen _buildTagPanel），
// 側欄自身寬度與外殼寬无关（主欄另有 Expanded 吸收）——外殼寬只測到
// 「不會更差」，真正被鎖死的是側欄內部排版。
//
// 比照 bridge-overflow-hunting skill：測試環境無 CJK 字體→文字寬度膨脹，
// 本鎖屬保守測試（實機字體更窄=更不會爆）；若掛先讀 creator 鏈分真假陽性。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/screens/vault_screen.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_style.dart'; // loadDefaultTierTheme

Future<void> _pump(WidgetTester tester, double shellW, double shellH) async {
  final theme = await loadDefaultTierTheme();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: [BridgeDSColors.dark, theme]),
      home: Scaffold(
        body: SizedBox(
          width: shellW,
          height: shellH,
          child: const VaultScreen(),
        ),
      ),
    ),
  );
  // DB 未開——VaultScreen fail-quiet（載入中/空狀態），側欄骨架照渲染
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('側欄內部：標準視窗（側欄 220 定寬）零溢出', (tester) async {
    await _pump(tester, 1400, 900);
    expect(tester.takeException(), isNull);
  });

  testWidgets('側欄內部：支援下限視窗 1200px 寬零溢出', (tester) async {
    // [12-21 收尾修正] 原場景 700px 寬超出產品契約——App 視窗令（12-13
    // Blue 拍板）min 1200×700，700px 寬殼在生產不可達。改釘真實支援下限。
    // （420px 那顆走側欄收合分支佈局不同，保留。）
    await _pump(tester, 1200, 700);
    expect(tester.takeException(), isNull);
  });

  testWidgets('側欄內部：高壓縮 420px 小視窗零溢出', (tester) async {
    await _pump(tester, 900, 420);
    expect(tester.takeException(), isNull);
  });

  testWidgets('標籤樹骨架：父節點「標籤」＋未分類區節點在（禁平鋪 chips 回魂）',
      (tester) async {
    await _pump(tester, 1400, 900);
    // 純本地渲染（不吃 DB）——開頁即見樹狀入口
    expect(find.text('標籤'), findsOneWidget);
    expect(find.text('未分類區'), findsOneWidget);
    // 12-18 舊「來看清單/顯示中」切換鈕永不回魂（案卷已殺）
    expect(find.text('來看清單'), findsNothing);
    expect(find.text('顯示中'), findsNothing);
    expect(find.text('還不確定放哪'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜尋種類下拉：預設顯示「全部」，開下拉四項齊全', (tester) async {
    // [12-21 修正] 12-19 點5 收刀：chips 橫排已收進智慧搜尋左側下拉
    // （PopupMenuButton），未開選單時僅現當前種類「全部」——原斷言
    // 「四顆文字全在」滯後於 UI，改按現行設計：先點開再驗四項。
    await _pump(tester, 1400, 900);
    expect(find.text('全部'), findsWidgets);
    final trigger = find.byIcon(Icons.arrow_drop_down).first;
    if (trigger.evaluate().isNotEmpty) {
      await tester.tap(trigger);
      await tester.pumpAndSettle();
    }
    expect(find.text('圖片'), findsWidgets);
    expect(find.text('影像'), findsWidgets);
    expect(find.text('文字'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
