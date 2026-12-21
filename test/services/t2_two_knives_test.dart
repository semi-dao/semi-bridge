// T2 兩刀回歸鎖（Blue 令 2026-11-30）
// 刀一：canvas_get_state 節點附 ports/params、連線讀巢狀結構（null:null 病例）
// 刀二：write_export_file 工具存在＋接線（指定路徑寫檔缺口）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('T2 兩刀回歸鎖', () {
    test('刀一：canvas_get_state 連線讀巢狀 from/to（null:null 病例）', () {
      final src = File('lib/services/agent_loop/mcp_canvas_tools.dart')
          .readAsStringSync();
      // 病例：snapshot connections 是 {from:{nodeId,port},to:{nodeId,port}}
      // 舊格式化讀平面鍵 fromNodeId＝永遠 null:null。
      expect(src.contains("from['nodeId'] ?? m['fromNodeId']"), isTrue,
          reason: '連線格式化必須讀巢狀 from.nodeId（舊平面鍵 fallback 保留）');
      expect(src.contains("ports=["), isTrue,
          reason: '節點行必須附 ports 清單（canvas_connect 需要 fromPort/toPort）');
    });

    test('刀二：write_export_file 工具檔存在且接線', () {
      expect(File('lib/services/agent_loop/agent_loop_tools/write_export_file_tool.dart')
          .existsSync(), isTrue);
      final reg = File('lib/services/agent_loop/agent_tool_registry.dart')
          .readAsStringSync();
      expect(reg.contains('WriteExportFileTool()'), isTrue,
          reason: '工具必須註冊進 registry');
    });

    test('刀二防呆：安全邊界條款在檔內', () {
      final src = File(
              'lib/services/agent_loop/agent_loop_tools/write_export_file_tool.dart')
          .readAsStringSync();
      // 防逃逸：.. 與絕對路徑拒絕
      expect(src.contains("contains('..')"), isTrue);
      // 寫後回讀驗證（寫成功≠驗證成功鐵律）
      expect(src.contains('existsSync'), isTrue);
      // 只准寫匯出家
      expect(src.contains('bridge_exports'), isTrue);
    });
  });
}
