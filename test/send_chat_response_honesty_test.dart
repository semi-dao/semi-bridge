// [P3 回項誠實化 2026-12-27] send_chat 回項回歸鎖。
//
// 病例（docs/forensics/2026-12-27_P0_前輪未收場吞訊息根因報告.md §2）：
// POST /send_chat 回 `{"success":true,"message":"Message sent (full Agent Loop)"}`
// 恆真——bridge_desktop_screen 的 onSendUserMessage 不 await sendDirectMessage
// （fire-and-forget），success 語意只是「Future 已排入」。P0 病例中 4 題
// 0 次 LLM 呼叫卻全部回 success，runner 誤信已啟動。
//
// 修法（非破壞性）：success/message 原樣保留（舊契約不動），**新增**
// stage:'queued' ＋ note 欄位如實標註。本鎖斷言：
//   1. 新欄位存在且值正確（stage 不是 'loop'——不得宣稱迴圈已啟動）
//   2. 舊欄位 success/message 字面不變（下游硬比對字串者不受影響）
//   3. fallback 路徑（onSendUserMessage 不可用→UI 注入）不被誤標 stage
//   4. deduped 吸收回報不含 stage（它根本沒排入新輪）
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/bridge_mcp_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late BridgeMcpServer server;
  late int actualPort;

  Future<Map<String, dynamic>> post(
      String path, Map<String, dynamic> body) async {
    final client = HttpClient();
    final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:$actualPort$path'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    client.close(force: true);
    return {'status': res.statusCode, ...jsonDecode(text) as Map<String, dynamic>};
  }

  group('POST /send_chat 回項誠實化（stage:queued）', () {
    setUpAll(() async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = probe.port;
      await probe.close(force: true);
      server = BridgeMcpServer.createForTesting(port: freePort);
      // 真實接線：bridge_desktop_screen 不 await sendDirectMessage 就回 true。
      server.onSendUserMessage = (m) => true;
      await server.start();
      actualPort = freePort;
    });

    tearDownAll(() async {
      await server.stop();
    });

    test('onSendUserMessage 回 true → 含 stage:queued＋note，舊欄位原樣', () async {
      final r = await post('/send_chat', {
        'message': 'P3 誠實化 probe ${DateTime.now().microsecondsSinceEpoch}',
        'role': 'user',
      });
      expect(r['status'], 200);
      // 舊契約凍結（下游可能硬比對字串）
      expect(r['success'], isTrue);
      expect(r['message'], 'Message sent (full Agent Loop)');
      // 新欄位如實：只承諾「排入」，不宣稱迴圈已啟動
      expect(r['stage'], 'queued',
          reason: 'success 只代表 Future 已排入，不得宣稱 loop 已啟動');
      expect(r['stage'], isNot('loop'));
      expect(r['note'], contains('loop_vitals'),
          reason: '要告訴 runner 去哪查真實啟動狀態');
      expect(r['note'], contains('帳本'));
      expect(r['deduped'], isNull, reason: '首報不是吸收回報');
    });

    test('deduped 吸收回報不含 stage（沒有排入新一輪）', () async {
      final sentinel = 'P3 dedup probe ${DateTime.now().microsecondsSinceEpoch}';
      await post('/send_chat', {'message': sentinel, 'role': 'user'});
      final r2 = await post('/send_chat', {'message': sentinel, 'role': 'user'});
      expect(r2['deduped'], isTrue);
      expect(r2.containsKey('stage'), isFalse,
          reason: '吸收回報沒有新 Future 排入，不得標 queued 誤導對帳');
    });
  });

  group('POST /send_chat fallback 路徑（UI 注入）不誤標', () {
    late BridgeMcpServer server2;
    late int port2;

    setUpAll(() async {
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port2 = probe.port;
      await probe.close(force: true);
      server2 = BridgeMcpServer.createForTesting(port: port2);
      server2.onSendUserMessage = null; // Agent Loop 不可用
      server2.onSendChat = (m, {role}) {};
      await server2.start();
    });

    tearDownAll(() async {
      await server2.stop();
    });

    test('onSendUserMessage 不可用 → UI 注入語意不帶 stage:queued', () async {
      final client = HttpClient();
      final req = await client.postUrl(
          Uri.parse('http://127.0.0.1:$port2/send_chat'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'message': 'P3 fallback probe ${DateTime.now().microsecondsSinceEpoch}',
      }));
      final res = await req.close();
      final body =
          jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      client.close(force: true);
      expect(body['success'], isTrue);
      expect(body['message'], 'Message injected to UI');
      expect(body.containsKey('stage'), isFalse,
          reason: 'UI 注入沒有排入 Agent 迴圈，不適用 queued 語意');
    });
  });
}
