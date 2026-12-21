// bridge_action_card_auth_test.dart
// [A6 切片2 2026-12-10] 拍板卡系統認證閘測試——三徑：
// 成功（放行 onExecute）/ 失敗（不執行＋紅字）/ 取消（不執行＋紅字）。
// 認證走 SystemAuthService.authenticateOverride 接縫（不碰真 LAContext）。
// 另鎖：requireAuth=false 零回歸（不彈認證直接執行）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/bridge_action.dart';
import 'package:bridge_app/screens/chat/cards/bridge_action_card.dart';
import 'package:bridge_app/services/bridge_action_execution_decision_service.dart';
import 'package:bridge_app/services/system_auth_service.dart';
import 'package:bridge_app/theme/tier_style.dart';

typedef _OnExecute = Future<void> Function(BridgeAction,
    {String? messageId,
    int? actionIndex,
    bool? confirmed,
    BridgeActionExecutionOverride? executionOverride});

void main() {
  late ThemeData hostTheme;

  setUp(() async {
    SystemAuthService.instance.resetForTest();
    hostTheme = ThemeData.dark().copyWith(
      extensions: [await loadDefaultTierTheme()],
    );
  });

  tearDown(() {
    SystemAuthService.instance.resetForTest();
  });

  Widget buildCard({required bool requireAuth, required _OnExecute onExecute}) {
    return MaterialApp(
      theme: hostTheme,
      home: Scaffold(
        body: Center(
          child: BridgeActionConfirmationCard(
            action: const BridgeAction(
              type: BridgeActionType.desktopFiles,
              prompt: '整理桌面圖片和文件',
            ),
            messageId: 'msg_a6',
            actionIndex: 0,
            requireAuth: requireAuth,
            onExecute: onExecute,
            onCancel: (msgId, idx, {required String message}) async {},
          ),
        ),
      ),
    );
  }



  testWidgets('成功徑：認證通過 → onExecute 執行＋無紅字', (tester) async {
    var executed = 0;
    SystemAuthService.instance.authenticateOverride =
        () async => SystemAuthResult.authenticated;

    await tester.pumpWidget(buildCard(
      requireAuth: true,
      onExecute: (a, {messageId, actionIndex, confirmed, executionOverride}) async {
        executed++;
      },
    ));
    await tester.tap(find.text('確認執行'));
    await tester.pumpAndSettle();

    expect(executed, 1, reason: '認證成功 → 走既有 onExecute');
    expect(find.text('系統認證未完成——這次沒有執行。'), findsNothing);
  });

  testWidgets('失敗徑：認證失敗 → 不執行＋誠實紅字', (tester) async {
    var executed = 0;
    SystemAuthService.instance.authenticateOverride =
        () async => SystemAuthResult.failed;

    await tester.pumpWidget(buildCard(
      requireAuth: true,
      onExecute: (a, {messageId, actionIndex, confirmed, executionOverride}) async {
        executed++;
      },
    ));
    await tester.tap(find.text('確認執行'));
    await tester.pumpAndSettle();

    expect(executed, 0, reason: '認證失敗 → 敏感操作不執行（鎖）');
    expect(find.text('系統認證未完成——這次沒有執行。'), findsOneWidget,
        reason: '卡片本體誠實紅字留證');
  });

  testWidgets('取消徑：使用者取消 → 不執行＋誠實紅字', (tester) async {
    var executed = 0;
    SystemAuthService.instance.authenticateOverride =
        () async => SystemAuthResult.cancelled;

    await tester.pumpWidget(buildCard(
      requireAuth: true,
      onExecute: (a, {messageId, actionIndex, confirmed, executionOverride}) async {
        executed++;
      },
    ));
    await tester.tap(find.text('確認執行'));
    await tester.pumpAndSettle();

    expect(executed, 0, reason: '取消 → 不執行（與失敗同鎖——local_auth 不分流也誠實）');
    expect(find.text('系統認證未完成——這次沒有執行。'), findsOneWidget);
  });

  testWidgets('零回歸：requireAuth=false → 不彈認證直接執行', (tester) async {
    var executed = 0;
    var authAsked = 0;
    SystemAuthService.instance.authenticateOverride = () async {
      authAsked++;
      return SystemAuthResult.failed; // 故意設 failed——證明根本沒被問
    };

    await tester.pumpWidget(buildCard(
      requireAuth: false,
      onExecute: (a, {messageId, actionIndex, confirmed, executionOverride}) async {
        executed++;
      },
    ));
    await tester.tap(find.text('確認執行'));
    await tester.pumpAndSettle();

    expect(executed, 1, reason: '非敏感卡＝原有行為零回歸');
    expect(authAsked, 0, reason: '沒彈系統認證框');
  });
}
