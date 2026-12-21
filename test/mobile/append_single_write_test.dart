// [2026-11-22 雙寫驗屍] 單次 append＝單份寫入的回歸鎖
//
// 病例（Blue 實測 + conversations.json 指紋）：手機傳 'hi' → user 訊息兩份、
// assistant 回覆兩份。驗屍定罪（詳見報告）：
// 1. assistant 雙寫真兇＝AgentLoop onProgress 收尾輪複註入——最終回覆由
//    sendMessage 主鏈入列一份，loop 收尾輪（toolCall==null）onProgress 又
//    經 injectAssistantMessage 落盤一份（id 指紋 tutorial-*、kind=
//    loop_observation）。此病 2026-11-12 即存在（小葵內部測試對話），
//    **非刀A引入**。修：shouldInjectLoopBubble 只收工具輪旁白。
// 2. gateway append 路本身單寫（controller 不可用 fallback 直寫 store 一次、
//    controller 可用交 sendDirectMessage 單寫）——此檔鎖住不回歸。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/controllers/chat_controller.dart';
import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/services/conversation_store.dart';
import 'package:bridge_app/services/desktop_bridge_gateway_protocol.dart';
import 'package:bridge_app/services/desktop_bridge_local_gateway.dart';
import 'package:bridge_app/services/desktop_bridge_pairing_contract.dart';
import 'package:bridge_app/services/desktop_companion_shell_config.dart';
import 'package:bridge_app/services/desktop_shell_environment_report.dart';
import 'package:bridge_app/services/mobile/chat_relay_handler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DesktopBridgePairingContract _contract() {
  return const DesktopBridgePairingContractService().buildContract(
    config: DesktopCompanionShellConfig(),
    environmentReport: DesktopShellEnvironmentReportService().fromSignals(
      flutterAvailable: true,
      fullXcodeAvailable: true,
      swiftParsePassed: true,
      macosBuildPassed: true,
    ),
    nativeShellConnected: true,
    pairingCode: 'BRIDGE-882201',
    localGatewayReady: true,
    generatedAt: DateTime.utc(2026, 11, 22, 12),
  );
}

Future<DesktopBridgeLocalGatewayHandle> _startGateway() async {
  final gateway = DesktopBridgeLocalGateway();
  return gateway.start(
    pairingContract: _contract(),
    runtimePayloadProvider: () => const {'runtime': {'ok': 1}},
    config: const DesktopBridgeLocalGatewayConfig(host: '127.0.0.1', port: 0),
  );
}

void main() {
  group('泡泡注入決策（assistant 雙寫根因鎖）', () {
    test('收尾輪（無 tool call）永不注入泡泡——最終回覆由主鏈單寫', () {
      // 病例回放：单轮纯聊天 loop，收尾轮 llmOutput＝最終回覆全文。
      // 舊行為：toolCall==null 也注入 → assistant 雙份（tutorial- 指紋）。
      expect(
        ChatController.shouldInjectLoopBubble(
          hasToolCall: false,
          snippet: '夥伴，看見了——訊息完整送達，線路通。順帶對齊一下進度喔。',
        ),
        isFalse,
        reason: '收尾輪輸出＝最終回覆本體，泡泡再收一份＝雙寫（本驗屍定罪根因）',
      );
    });

    test('工具輪旁白正常注入（泡泡語意不回歸）', () {
      expect(
        ChatController.shouldInjectLoopBubble(
          hasToolCall: true,
          snippet: '我先把記憶庫搜一圈，看看有沒有相關的舊討論可以參考看看喔。',
        ),
        isTrue,
      );
    });

    test('工具輪但旁白太短（≤24字）不注入', () {
      expect(
        ChatController.shouldInjectLoopBubble(
          hasToolCall: true,
          snippet: '好的',
        ),
        isFalse,
      );
    });

    test('與上一條泡泡相同不重複注入', () {
      const s = '這段旁白在上一輪已經注入過了，本輪不應再落一份重複的泡泡訊息。';
      expect(
        ChatController.shouldInjectLoopBubble(
          hasToolCall: true,
          snippet: s,
          lastSnippet: s,
        ),
        isFalse,
      );
    });
  });

  group('gateway conversationAppend 單寫鎖', () {
    late Directory storeDir;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      storeDir = await Directory.systemTemp.createTemp('bridge_append_lock');
      ConversationStore.debugSetStorageDirectory(storeDir);
      // controller 未接線（測試環境預設）→ append 走直寫 store fallback 路
      ChatRelayHandler.controllerProvider = null;
    });

    tearDown(() async {
      ConversationStore.debugSetStorageDirectory(null);
      await storeDir.delete(recursive: true);
    });

    test('手機單次 user append → store 恰好一份 user 訊息', () async {
      final conv = Conversation.create(title: '雙寫驗屍測試');
      await ConversationStore.save(conv);

      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = StreamIterator(socket);
      addTearDown(messages.cancel);

      socket.add(jsonEncode(DesktopBridgeGatewayRequest(
        id: 'hello-1',
        type: DesktopBridgeGatewayMessageType.hello,
        payload: const {'pairingCode': 'BRIDGE-882201'},
      ).toJson()));
      expect(await messages.moveNext(), isTrue); // hello 回應

      socket.add(jsonEncode(DesktopBridgeGatewayRequest(
        id: 'append-1',
        type: DesktopBridgeGatewayMessageType.conversationAppend,
        payload: {'conversationId': conv.id, 'role': 'user', 'content': 'hi'},
      ).toJson()));

      // 收集回應（append 同步回應＋可能的 conversationChanged push）
      var appendOk = false;
      for (var i = 0; i < 4 && !appendOk; i++) {
        if (!await messages.moveNext()) break;
        final msg = jsonDecode(messages.current as String) as Map;
        if (msg['type'] == 'conversationAppend') {
          appendOk = msg['ok'] == true;
        }
      }
      expect(appendOk, isTrue);

      // 核心斷言：單次 append＝單份 user 訊息（無雙寫）
      final saved = await ConversationStore.getById(conv.id);
      final hiCount =
          saved!.messages.where((m) => m.role == 'user' && m.content == 'hi').length;
      expect(hiCount, 1, reason: '單次 append 寫入兩份 hi＝雙寫回歸（本驗屍病例）');
    });
  });
}
