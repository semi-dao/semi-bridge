// [畫圖本能 Phase 2.1 2026-11-27] diagram 節點外觀 golden test
//
// 基準：Mermaid 碼編輯區（真相源可見）＋渲染快取圖＋失敗降級提示。
// 更新 baseline：flutter test --update-goldens test/golden/diagram_node_golden_test.dart
// 比對回歸：      flutter test test/golden/diagram_node_golden_test.dart
// [2026-12-28] CI 本體（ubuntu）排除；golden-baseline job（ubuntu）零容忍把關
@Tags(['golden'])
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/canvas/v2/canvas_controller.dart'
    show NodeTypePorts;
import 'package:bridge_app/widgets/canvas/v2/node_widget.dart';

/// 1x1 透明 PNG 的 base64（渲染快取佔位用，標準範例字串）
const _pngB64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAen63NgAAAAASUVORK5CYII=';

void main() {
  late final ThemeData tierHostTheme;
  setUpAll(() async {
    // [Tier 整肅鐵則] TierStyle.of() 要求 TierTheme 註冊
    tierHostTheme =
        ThemeData.dark().copyWith(extensions: [await loadDefaultTierTheme()]);
  });

  Future<void> pumpNode(WidgetTester tester, Map<String, dynamic> params) async {
    tester.view.physicalSize = const Size(420, 460);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: tierHostTheme,
        home: Scaffold(
          body: Center(
            child: NodeWidget(
              nodeId: 'golden-diagram',
              title: '🗺️ 結構圖',
              nodeType: WorkflowNodeType.diagram,
              params: params,
              ports: NodeTypePorts.portsFor(WorkflowNodeType.diagram),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('diagram 節點——帶碼＋渲染快取', (tester) async {
    await pumpNode(tester, {
      'mermaid': 'graph TD\n  A[開始] --> B{判斷}',
      'label': '🗺️ 結構圖',
      '_renderedB64': _pngB64,
      '_renderFailed': false,
    });
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/diagram_node_rendered.png'),
    );
  });

  testWidgets('diagram 節點——渲染失敗降級（碼仍在、如實標記）', (tester) async {
    await pumpNode(tester, {
      'mermaid': 'graph TD\n  A[開始] --> B{判斷}',
      'label': '🗺️ 結構圖',
      '_renderedB64': '',
      '_renderFailed': true,
    });
    // 降級提示必須如實出現（寧降級不假成功的視覺鎖定）
    expect(find.textContaining('渲染失敗'), findsOneWidget);
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/diagram_node_degraded.png'),
    );
  });
}
