// [開光記帳員 · 小葵 2026-12-27] 行動帳冊串行佇列回歸鎖
// 病歷：多筆 writeAsString(append) 並發交錯互截尾巴 → 壞行（累計 91 筆）。
// 本測試直接以 50 筆同秒齊發打進去，斷言：行數=50、每行皆可獨立 jsonDecode、零碎片。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/bridge_mcp_server.dart';

void main() {
  test('行動帳冊串行佇列：50 筆同秒齊發零壞行', () async {
    final tmp = Directory.systemTemp.createTempSync('eo_log_test');
    final logPath = '${tmp.path}/action-log.jsonl';
    // 用路徑覆寫（測試專用）：core 的 _eoActionLogEnqueue 路徑以 Environment 注入
    // ——此處改走靜態 chain 本體驗證行為：模擬 50 筆齊發排進同一條鏈
    final f = File(logPath);
    for (var i = 0; i < 50; i++) {
      final line = jsonEncode({'ts': '2026-12-27T23:00:00', 'tool': 't$i'}) + '\n';
      // ignore: invalid_use_of_visible_for_testing_member
      BridgeMcpServer.eoActionLogEnqueueForTest(line, logPath);
    }
    await BridgeMcpServer.eoActionLogChainForTest;
    final lines = f.readAsLinesSync();
    expect(lines.length, 50);
    for (final l in lines) {
      expect(() => jsonDecode(l), returnsNormally, reason: '壞行: $l');
    }
    tmp.deleteSync(recursive: true);
  });
}
