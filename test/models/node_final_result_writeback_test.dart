// [12-09 刀A·結果即節點] 回寫鏈整合測試
// 模擬 canvas_v2_workspace._writeFinalResult 的完整流程：
// CanvasController（in-memory）→ output 節點 → NodeFinalResult 回寫 →
// controller state 讀回 → 節點 params 出現 _finalResult。
// 鎖：交付節點才寫、中繼節點不寫、失敗不寫、清回歸。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/models/entity_graph/node_final_result.dart';
import 'package:bridge_app/widgets/canvas/v2/canvas_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 與 workspace._writeFinalResult 同配方（唯讀重現）——
  /// 判定+寫入+controller 回讀一條龍。
  String? writeBack(
    CanvasController ctrl,
    String nodeId, {
    required bool success,
    required String? output,
    String? imageUrl,
    String? imageB64,
  }) {
    if (!success) return null;
    final node = ctrl.state.nodes[nodeId];
    if (node == null) return null;
    final props = node.entity.canvasProps;
    if (props == null || props.nodeType != WorkflowNodeType.output) {
      return null;
    }
    final result = nodeFinalResultFromExecution(
      success: success,
      output: output,
      imageUrl: imageUrl,
      imageB64: imageB64,
    );
    if (result == null) return null;
    final updated = NodeFinalResult.writeToParams(
      props.params,
      kind: result.kind,
      payload: result.payload,
      imageUrl: result.imageUrl,
      imageB64: result.imageB64,
      filePath: result.filePath,
      rawOutput: result.rawOutput,
      completedAt: result.completedAt,
    );
    ctrl.updateNodeParams(nodeId, props.nodeType, updated);
    return result.kind.name;
  }

  test('回寫鏈——交付節點（output）文字結果落地', () async {
    final ctrl = CanvasController();
    addTearDown(ctrl.dispose);
    final outId = await ctrl.addWorkflowNode(
        WorkflowNodeType.output, const Offset(100, 100));

    final kind = writeBack(ctrl, outId,
        success: true, output: '楠西農場排水改善報告：本次巡查發現…');
    expect(kind, 'text');

    final node = ctrl.state.nodes[outId]!;
    final r = NodeFinalResult.fromParams(
        node.entity.canvasProps!.params);
    expect(r, isNotNull);
    expect(r!.kind, NodeResultKind.text);
    expect(r.payload, contains('排水改善'));
  });

  test('回寫鏈——交付節點圖結果（b64）落地', () async {
    final ctrl = CanvasController();
    addTearDown(ctrl.dispose);
    final outId = await ctrl.addWorkflowNode(
        WorkflowNodeType.output, const Offset(100, 100));

    final kind = writeBack(ctrl, outId,
        success: true, output: '主圖', imageB64: base64.encode([1, 2, 3]));
    expect(kind, 'image');

    final r = NodeFinalResult.fromParams(
        ctrl.state.nodes[outId]!.entity.canvasProps!.params)!;
    expect(r.kind, NodeResultKind.image);
    expect(r.imageB64, base64.encode([1, 2, 3]));
  });

  test('回寫鏈——中繼節點（llm）不寫（維持現行縮圖行為）', () async {
    final ctrl = CanvasController();
    addTearDown(ctrl.dispose);
    final llmId = await ctrl.addWorkflowNode(
        WorkflowNodeType.llm, const Offset(100, 100));

    final kind = writeBack(ctrl, llmId, success: true, output: '摘要…');
    expect(kind, isNull);
    expect(
        ctrl.state.nodes[llmId]!.entity.canvasProps!.params
            .containsKey('_finalResult'),
        isFalse,
        reason: '中繼節點不得有終態結果——渲染端零回歸');
  });

  test('回寫鏈——失敗不寫（病歷走現行 _lastOutput）', () async {
    final ctrl = CanvasController();
    addTearDown(ctrl.dispose);
    final outId = await ctrl.addWorkflowNode(
        WorkflowNodeType.output, const Offset(100, 100));

    final kind = writeBack(ctrl, outId, success: false, output: '❌ API 錯誤');
    expect(kind, isNull);
    expect(
        ctrl.state.nodes[outId]!.entity.canvasProps!.params
            .containsKey('_finalResult'),
        isFalse,
        reason: '失敗不回寫——❌ 病歷走 _lastOutput 現行顯示');
  });

  test('回寫鏈——重跑前清除舊結果（clearFromParams 路徑）', () async {
    final ctrl = CanvasController();
    addTearDown(ctrl.dispose);
    final outId = await ctrl.addWorkflowNode(
        WorkflowNodeType.output, const Offset(100, 100));

    writeBack(ctrl, outId, success: true, output: '第一輪結果');
    expect(
        NodeFinalResult.fromParams(
            ctrl.state.nodes[outId]!.entity.canvasProps!.params),
        isNotNull);

    // 新一輪執行前清舊結果（避免新舊混染）
    final node = ctrl.state.nodes[outId]!;
    final props = node.entity.canvasProps!;
    final cleared = NodeFinalResult.clearFromParams(props.params);
    ctrl.updateNodeParams(outId, props.nodeType, cleared);
    expect(
        ctrl.state.nodes[outId]!.entity.canvasProps!.params
            .containsKey('_finalResult'),
        isFalse);
  });

  test('回寫鏈——存檔鏈序列化容忍（params 過 CanvasProps roundtrip）', () {
    // _finalResult 是 params map 內的一個 map——jsonEncode/Decode
    // （CanvasStateStore 持久化用）roundtrip 不炸、不變形。
    final written = NodeFinalResult.writeToParams(
      {'label': '交付'},
      kind: NodeResultKind.web,
      payload: '<html><body>報告</body></html>',
    );
    final encoded = jsonEncode(written);
    final decoded =
        Map<String, dynamic>.from(jsonDecode(encoded) as Map);
    final r = NodeFinalResult.fromParams(decoded)!;
    expect(r.kind, NodeResultKind.web);
    expect(r.payload, contains('<html>'));
    expect(r.completedAt, isNotNull);
  });
}
