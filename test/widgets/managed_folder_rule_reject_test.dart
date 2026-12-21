// [缺陷#11回歸鎖 2026-11-29] 受管資料夾規則卡必帶「拒絕」钮且按下觸發回調。
// 病例：M1-5 實測——卡片只有「套用」钮，Blue 按拒絕（系統對話框）後
// agent 上下文零感知，靜默掛 10 分鐘。外部事件不回神經＝同族病 #9/#10。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/models/chat_card_data.dart';
import 'package:bridge_app/screens/chat/cards/managed_folder_card.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/theme/tier_registry.dart';

// 最小 TierRegistry（同款取自 golden/responsive_layout_test，補齊本卡用到的 tier）
final _tierRegistry = TierRegistry.fromJson(const {
  'id': 'test',
  'name': 'Test Manifest',
  'author': 'test',
  'license': 'MIT',
  'tiers': <String, dynamic>{
    'card.title': {'key': 'card.title', 'fontSize': 16, 'fontWeight': 'w600', 'letterSpacing': 0.3},
    'card.body': {'key': 'card.body', 'fontSize': 14, 'fontWeight': 'w400', 'letterSpacing': 0.2},
    'card.caption': {'key': 'card.caption', 'fontSize': 12, 'fontWeight': 'w400', 'letterSpacing': 0.1},
    'card.caption.bold': {'key': 'card.caption.bold', 'fontSize': 12, 'fontWeight': 'w700', 'letterSpacing': 0.1},
    'numeric.emphasis': {'key': 'numeric.emphasis', 'fontSize': 14, 'fontWeight': 'w900', 'letterSpacing': 0},
  },
  'tokens': <String, dynamic>{},
  'fonts': <String, String>{},
});

void main() {
  testWidgets('規則卡有拒絕钮，按下觸發 onReject（事件回神經）', (tester) async {
    var rejected = 0;
    final card = ManagedFolderRulePickerCardData(
      request: '把對話匯出成 zip',
      rules: [
        ManagedFolderRulePickerItem(
          id: 'r1',
          ruleTitle: '測試規則',
          folderLabel: '測試夾',
          folderPath: '/tmp/x',
          rulePath: '/tmp/x/.rule.md',
          modeLabel: '安全模式',
          categorySummary: 'test',
          builtIn: true,
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: [TierTheme.fromManifest(_tierRegistry)]),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ManagedFolderRulePickerCard(
            card: card,
            onApplyRule: (_) {},
            onOpenRulePath: (_) {},
            onReject: () => rejected++,
          ),
        ),
      ),
    ));
    final btn = find.byKey(const Key('managed-folder-rule-reject'));
    expect(btn, findsOneWidget, reason: '規則卡必須渲染出拒絕钮（缺陷#11修法）');
    await tester.tap(btn);
    expect(rejected, 1, reason: '拒絕钮必須落回調→寫進對話史');
  });
}
