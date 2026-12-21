// [2026-11-22 手機發送喚醒agent 刀B] conversationChanged 推播測試
//
// 範圍（比照 squad_push_test.dart 模式）：
// 1. protocol 序列化來回＋push-only 拒絕（手機誤送必須被拒）
// 2. 真 gateway loopback WS：hello 配對後 pushConversationChanged →
//    socket 收到正確 payload（conversationId/updatedAt/at）
// 3. 真 MobileBridgeClient loopback：收到 push → pushStream 廣播
//    conversationChanged 事件（頁面listen 後重抓 history 的觸發源，
//    client 層到此為止——「收到 push 重抓」的端到端鎖）
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/desktop_bridge_gateway_protocol.dart';
import 'package:bridge_app/services/desktop_bridge_local_gateway.dart';
import 'package:bridge_app/services/desktop_bridge_pairing_contract.dart';
import 'package:bridge_app/services/desktop_companion_shell_config.dart';
import 'package:bridge_app/services/desktop_shell_environment_report.dart';
import 'package:bridge_app/services/mobile_bridge_client.dart';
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
    pairingCode: 'BRIDGE-777001',
    localGatewayReady: true,
    generatedAt: DateTime.utc(2026, 11, 22, 10),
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
  group('conversationChanged 序列化來回', () {
    test('Push.toJson 帶 type=conversationChanged 與 payload 欄位', () {
      const push = DesktopBridgeGatewayPush(
        type: DesktopBridgeGatewayMessageType.conversationChanged,
        payload: {
          'conversationId': 'conv-1',
          'updatedAt': '2026-11-22T10:00:00.000Z',
          'at': '2026-11-22T10:00:00.000Z',
        },
      );
      final json = push.toJson();
      expect(json['schema'], 'bridge.desktop.gateway.push.v1');
      expect(json['type'], 'conversationChanged');
      final payload = json['payload'] as Map;
      expect(payload['conversationId'], 'conv-1');
      expect(payload['updatedAt'], '2026-11-22T10:00:00.000Z');

      final restored = DesktopBridgeGatewayMessageType.values.firstWhere(
        (m) => m.name == json['type'],
      );
      expect(restored, DesktopBridgeGatewayMessageType.conversationChanged);
    });

    test('conversationChanged 從手機送來必須被 protocol 以 push-only 拒絕', () {
      const protocol = DesktopBridgeGatewayProtocol();
      final response = protocol.handleRequest(
        request: const DesktopBridgeGatewayRequest(
          id: 'r-1',
          type: DesktopBridgeGatewayMessageType.conversationChanged,
        ),
        pairingContract: _contract(),
        runtimePayload: const {},
      );
      expect(response.ok, isFalse);
      expect(response.error, contains('Push-only'));
    });
  });

  group('pushConversationChanged over loopback websocket', () {
    test('hello 配對後 pushConversationChanged → socket 收到正確 push payload',
        () async {
      final handle = await _startGateway();
      addTearDown(handle.close);

      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = StreamIterator(socket);
      addTearDown(messages.cancel);

      socket.add(
        jsonEncode(
          DesktopBridgeGatewayRequest(
            id: 'hello-1',
            type: DesktopBridgeGatewayMessageType.hello,
            payload: const {'pairingCode': 'BRIDGE-777001'},
          ).toJson(),
        ),
      );
      expect(await messages.moveNext(), isTrue);
      final hello = jsonDecode(messages.current as String) as Map;
      expect(hello['ok'], isTrue);

      final updatedAt = DateTime.now();
      handle.pushConversationChanged(
          conversationId: 'conv-42', updatedAt: updatedAt);

      expect(await messages.moveNext(), isTrue);
      final push = jsonDecode(messages.current as String) as Map;
      expect(push['schema'], 'bridge.desktop.gateway.push.v1');
      expect(push['type'], 'conversationChanged');
      final payload = push['payload'] as Map;
      expect(payload['conversationId'], 'conv-42');
      expect(DateTime.tryParse(payload['updatedAt'] as String), isNotNull);
      expect(DateTime.tryParse(payload['at'] as String), isNotNull);
    });
  });

  group('MobileBridgeClient 收 conversationChanged push → pushStream 廣播', () {
    test('真 client 連線收 push：pushStream 收到 conversationChanged 事件',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      MobileBridgeClient.instance.disconnect();

      final handle = await _startGateway();
      addTearDown(handle.close);

      final client = MobileBridgeClient.instance;
      final events = <BridgePushEvent>[];
      final sub = client.pushStream.listen(events.add);
      addTearDown(sub.cancel);

      final ok = await client.connect(
        host: '127.0.0.1',
        port: handle.port,
        pairingCode: 'BRIDGE-777001',
      );
      expect(ok, isTrue);

      handle.pushConversationChanged(
          conversationId: 'conv-99', updatedAt: DateTime.now());

      // push 經 async 分發——輪詢等最多 3s
      for (var i = 0; i < 60 && events.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        events.any((e) =>
            e.type == DesktopBridgeGatewayMessageType.conversationChanged &&
            e.payload['conversationId'] == 'conv-99'),
        isTrue,
        reason: 'pushStream 應廣播 conversationChanged（頁面據此重抓 history）',
      );
      client.disconnect();
    });
  });
}
