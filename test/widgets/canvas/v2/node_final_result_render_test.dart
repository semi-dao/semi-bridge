// [12-09 刀A·結果即節點] 交付節點四型 inline 渲染測試
// 鎖：
// 1. 四型（文字/圖/網頁/檔案）渲染不炸
// 2. 空/未跑/中繼節點零回歸（走現行 resultWidget）
// 3. 點開靜讀彈窗（QuietReadDialog）全文可讀
// 樣板抄 test/golden/diagram_node_golden_test.dart（Tier 主題註冊法）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/models/entity_graph/node_final_result.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/canvas/v2/canvas_controller.dart'
    show NodeTypePorts;
import 'package:bridge_app/widgets/canvas/v2/node_widget.dart';

/// 1x1 透明 PNG base64（image 型渲染用）
const _pngB64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAen63NgAAAAASUVORK5CYII=';

void main() {
  late final ThemeData tierHostTheme;
  setUpAll(() async {
    tierHostTheme =
        ThemeData.dark().copyWith(extensions: [await loadDefaultTierTheme()]);
  });

  Future<void> pumpNode(
    WidgetTester tester,
    WorkflowNodeType type,
    Map<String, dynamic> params, {
    CanvasVisualState visualState = CanvasVisualState.idle,
  }) async {
    tester.view.physicalSize = const Size(420, 460);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: tierHostTheme,
        home: Scaffold(
          body: Center(
            child: SingleChildScrollView(
              child: NodeWidget(
                nodeId: 'test-node',
                title: '交付',
                nodeType: type,
                params: params,
                ports: NodeTypePorts.portsFor(type),
                visualState: visualState,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> outputParams(NodeFinalResult r) =>
      NodeFinalResult.writeToParams(
        {'label': '交付', 'displayMode': 'text'},
        kind: r.kind,
        payload: r.payload,
        imageUrl: r.imageUrl,
        imageB64: r.imageB64,
        filePath: r.filePath,
        rawOutput: r.rawOutput,
        completedAt: r.completedAt,
      );

  testWidgets('文字型——節點本體就是文字，點開靜讀彈窗全文', (tester) async {
    await pumpNode(
      tester,
      WorkflowNodeType.output,
      outputParams(NodeFinalResult(
        kind: NodeResultKind.text,
        payload: '排水改善報告：渠道淤積 30 公分，建議清淤。',
        completedAt: DateTime(2026, 12, 9, 10, 30),
      )),
    );
    // inline 文字直接出現（結果即節點）
    expect(find.textContaining('排水改善報告'), findsOneWidget);
    // meta 腳註（型別+完成時間）
    expect(find.textContaining('文字結果'), findsOneWidget);
    expect(find.textContaining('完成 12-09 10:30'), findsOneWidget);

    // 點「點開全文」→ 靜讀彈窗（SelectableText 會吃掉 body tap——
    // 腳註 InkWell 是明確可點目標）
    await tester.tap(find.textContaining('點開全文'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    // 彈窗內文全文（kicker 帶「結果即節點」）
    expect(find.textContaining('結果即節點'), findsOneWidget);
    expect(find.textContaining('渠道淤積'), findsWidgets);
  });

  testWidgets('圖型——終態圖鋪滿節點寬（b64），meta 顯示', (tester) async {
    await pumpNode(
      tester,
      WorkflowNodeType.output,
      outputParams(NodeFinalResult(
        kind: NodeResultKind.image,
        payload: '',
        imageB64: _pngB64,
        completedAt: DateTime(2026, 12, 9, 10, 30),
      )),
    );
    expect(find.byType(Image), findsOneWidget, reason: '圖型要有本體圖');
    expect(find.textContaining('圖片結果'), findsOneWidget);
  });

  testWidgets('網頁型——程式化佔位（瀏覽器感+title 抽取）,點開全文',
      (tester) async {
    await pumpNode(
      tester,
      WorkflowNodeType.output,
      outputParams(NodeFinalResult(
        kind: NodeResultKind.web,
        payload:
            '<html><head><title>週報網頁</title></head><body><div>內容</div></body></html>',
        completedAt: DateTime(2026, 12, 9, 10, 30),
      )),
    );
    // title 抽出當浮字
    expect(find.textContaining('週報網頁'), findsOneWidget);
    expect(find.textContaining('網頁結果'), findsOneWidget);
    // （程式化佔位右上角浮字已收斂到 meta 腳註）
    expect(find.textContaining('點開全文'), findsOneWidget);

    // 點「點開全文」→ 靜讀彈窗看 HTML 全文
    await tester.tap(find.textContaining('點開全文'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.textContaining('<html>'), findsOneWidget);
  });

  testWidgets('檔案型——檔案卡（不存在檔案誠實降級）', (tester) async {
    await pumpNode(
      tester,
      WorkflowNodeType.output,
      outputParams(NodeFinalResult(
        kind: NodeResultKind.file,
        payload: '成果檔',
        filePath: '/tmp/definitely_not_exists_20261209.png',
        completedAt: DateTime(2026, 12, 9, 10, 30),
      )),
    );
    // 檔名出現（路徑尾名）
    expect(find.textContaining('definitely_not_exists'), findsOneWidget);
    // 誠實降級（檔案不存在的白話告知，不是假按鈕）
    expect(find.textContaining('已移動或不存在'), findsOneWidget);
    expect(find.textContaining('檔案結果'), findsOneWidget);
  });

  testWidgets('零回歸——空 params（未跑）走現行樣式，不出結果牆',
      (tester) async {
    await pumpNode(tester, WorkflowNodeType.output,
        {'label': '交付', 'displayMode': 'text'});
    // 沒有終態結果渲染：inline 欄位（顯示模式下拉）仍在
    expect(find.text('顯示模式'), findsOneWidget, reason: 'output 節點欄位零回歸');
    // 不出現任何結果 meta
    expect(find.textContaining('文字結果'), findsNothing);
    expect(find.textContaining('圖片結果'), findsNothing);
    expect(find.textContaining('檔案結果'), findsNothing);
  });

  testWidgets('零回歸——中繼節點（llm）帶 _finalResult 也不渲染結果牆',
      (tester) async {
    // 防禦：即使 params 被外力塞了 _finalResult（不該發生——回寫鏈只寫
    // output），llm 節點也走現行渲染。
    final polluted = NodeFinalResult.writeToParams(
      {'prompt': '摘要', 'serviceId': '', 'model': ''},
      kind: NodeResultKind.text,
      payload: '汙染測試',
    );
    await pumpNode(tester, WorkflowNodeType.llm, polluted);
    expect(find.textContaining('汙染測試'), findsNothing,
        reason: '中繼節點不渲染終態結果');
    // llm 欄位仍在（零回歸）
    expect(find.text('提示詞'), findsOneWidget);
  });

  testWidgets('零回歸——失敗病歷（❌）優先現行顯示，結果牆不搶', (tester) async {
    final p = outputParams(NodeFinalResult(
      kind: NodeResultKind.text,
      payload: '舊成功結果',
      completedAt: DateTime(2026, 12, 9, 10, 30),
    ));
    p['_lastOutput'] = '❌ API 額度用罄';
    await pumpNode(tester, WorkflowNodeType.output, p,
        visualState: CanvasVisualState.blocked);
    // 病歷文字走現行 textResult 顯示
    expect(find.textContaining('❌ API 額度用罄'), findsOneWidget);
    // 終態結果牆不出（不被蓋）
    expect(find.textContaining('文字結果'), findsNothing);
  });
}
