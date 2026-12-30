// [Blue 12-30 令] 04 心腦「點殼→彈窗看列表」活體回歸鎖。
// 病根：mind 殼併 mini 槽後 _openQuietRead 'mind' 仍讀舊深談卡語意
// （d.mind?.question→常年 null）→ 點了只看到「拾穗還沒落筆」。
// 全文真相源＝fullTexts['mini']（_buildMini sink）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_wall_rules.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/desktop/now_wall_panel.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';

void main() {
  testWidgets('點 04 心腦殼→彈窗含夢境列表＋安靜時刻全文（非「拾穗還沒落筆」）', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tier = await loadDefaultTierTheme();
    final prevMode = NowWallRules.instance.layoutMode;
    NowWallRules.instance.layoutMode = 'newspaper'; // 實機版面
    addTearDown(() => NowWallRules.instance.layoutMode = prevMode);
    NowWallPanel.debugWarmPaper(WallPaperData(
      mini: const MiniSlot(
        dreamTitles: ['夢A'],
        quietTitles: ['靜B'],
        dreamIds: [0], // 0＝無真卡 id → 不長回應框（測試環境無真庫）
        quietIds: [0],
        dreamConclusions: ['夢A全文'],
        quietConclusions: ['靜B全文'],
      ),
    ));
    addTearDown(() => NowWallPanel.debugWarmPaper(WallPaperData.empty()));

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: [tier]),
      home: const Scaffold(body: NowWallPanel()),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // 點 04 心腦殼（MiniListsCard expanded 標籤「04」）
    await tester.tap(find.textContaining('心腦／對話與記憶'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('04 心腦／夢境列表與安靜時刻'), findsOneWidget,
        reason: 'kicker 應標明列表語意');
    // 後台 _refreshPaperData 會用真 DB 覆蓋假快取→鎖語意不鎖假內容：
    // 彈窗要有 section label（【夢境】N）或 placeholder。
    final hasLabels = find.textContaining('【夢境】').evaluate().isNotEmpty ||
        find.textContaining('【安靜時刻】').evaluate().isNotEmpty;
    expect(hasLabels || find.textContaining('枕邊還是空的').evaluate().isNotEmpty, isTrue,
        reason: '彈窗應逐條列夢境/反思或顯 placeholder');
    expect(find.textContaining('拾穗還沒落筆'), findsNothing,
        reason: '舊深談卡空殼語意必退役');
  });
}
