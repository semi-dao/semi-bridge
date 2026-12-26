// [D21 重複入列根治 刀4/刀0 入口回歸鎖] agent 通道（8420）雙入口單發鎖。
//
// 病例：POST /send_user_message 一則訊息 → conversations.json 同內容兩則
// （16 對，id 差 0~11ms）。外部發訊方是射後不理語意（拿不到送達閉環就重
// POST），入口端必須自己去重。本鎖直接打真實 HTTP 端點（createForTesting
// 隨機 port，零污染）：同一則連打兩次 → onSendUserMessage 只被觸發一次，
// 第二報回 deduped:true（吸收，非報錯）。
//
// 刀0（chat_controller sendMessage 同文字閘）在凍結區只能最小改，其行為
// 由本檔「第二層入口吸收」間接覆蓋；單元級雙發閘因 sendMessage 依賴整條
// LLM 鏈無法在純 test 環境跑，屬【推斷】＋代碼審查覆蓋（[hotfix-chat_
// controller] 標記在案）。
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/bridge_mcp_server.dart';
import 'package:bridge_app/services/conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late BridgeMcpServer server;
  late int actualPort;
  late List<String> userMessages;
  late List<String> chatMessages;

  setUpAll(() async {
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final freePort = probe.port;
    await probe.close(force: true);
    server = BridgeMcpServer.createForTesting(port: freePort);
    userMessages = [];
    chatMessages = [];
    server.onSendUserMessage = (m) {
      userMessages.add(m);
      return true;
    };
    server.onSendChat = (m, {role}) {
      chatMessages.add(m);
    };
    await server.start();
    actualPort = freePort;
  });

  tearDownAll(() async {
    await server.stop();
  });

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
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

  test('POST /send_user_message 同文字連打兩次 → handler 只觸發一次', () async {
    final sentinel = '重複刀驗證-D21 user ${DateTime.now().microsecondsSinceEpoch}';
    final r1 = await post('/send_user_message', {'message': sentinel});
    final r2 = await post('/send_user_message', {'message': sentinel});
    expect(r1['success'], isTrue);
    expect(r2['success'], isTrue, reason: '吸收重報也是成功語意，不是報錯');
    expect(r2['deduped'], isTrue, reason: '第二報必須被入口閘吸收');
    expect(userMessages.where((m) => m == sentinel).length, 1,
        reason: '同文字 5 秒內重報不得第二次觸發 sendMessage');
  });

  test('POST /send_chat 同文字連打兩次 → 只觸發一次', () async {
    // 注意：/send_chat handler 優先走 onSendUserMessage（完整 Agent Loop 語意，
    // 2026-08-08 統一鏈）——onSendUserMessage 可用時 onSendChat 不被呼叫。
    final sentinel = '重複刀驗證-D21 chat ${DateTime.now().microsecondsSinceEpoch}';
    final before = userMessages.length;
    await post('/send_chat', {'message': sentinel, 'role': 'user'});
    final r2 = await post('/send_chat', {'message': sentinel, 'role': 'user'});
    expect(r2['deduped'], isTrue);
    expect(userMessages.length - before, 1,
        reason: '同文字 5 秒內重報不得第二次觸發（無論走哪層 callback）');
    expect(chatMessages.where((m) => m == sentinel).isEmpty, isTrue);
  });

  test('不同文字連續發 → 都放行（閘只殺重報不殺新訊息）', () async {
    final a = '重複刀驗證-D21 A ${DateTime.now().microsecondsSinceEpoch}';
    final b = '重複刀驗證-D21 B ${DateTime.now().microsecondsSinceEpoch}';
    final r1 = await post('/send_user_message', {'message': a});
    final r2 = await post('/send_user_message', {'message': b});
    expect(r1['deduped'], isNull);
    expect(r2['deduped'], isNull);
    expect(userMessages, containsAll(<String>[a, b]));
  });
}
