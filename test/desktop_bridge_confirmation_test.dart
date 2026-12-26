// [S1 2026-10-31 補鏈] confirmationRespond 拍板迴路測試
// 鎖住行為：approve 繼續 / reject 終止 / 逾時否決 / 未知 taskId not_found / WebSocket 真迴路

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/desktop_bridge_gateway_protocol.dart';
import 'package:bridge_app/services/desktop_bridge_local_gateway.dart';
import 'package:bridge_app/services/desktop_bridge_pairing_contract.dart';
import 'package:bridge_app/services/desktop_companion_shell_config.dart';
import 'package:bridge_app/services/desktop_shell_environment_report.dart';
import 'package:flutter_test/flutter_test.dart';

DesktopBridgePairingContract _contract({String code = 'BRIDGE-123456'}) {
  return const DesktopBridgePairingContractService().buildContract(
    config: DesktopCompanionShellConfig(),
    environmentReport: DesktopShellEnvironmentReportService().fromSignals(
      flutterAvailable: true,
      fullXcodeAvailable: true,
      swiftParsePassed: true,
      macosBuildPassed: true,
    ),
    nativeShellConnected: true,
    pairingCode: code,
  );
}

void main() {
  test('suspend → resume(approve) 喚醒任務為 true', () {
    final registry = ConfirmationRegistry();
    final suspender = registry.suspend('task-a');
    expect(suspender.isCompleted, isFalse);
    final resumed = registry.resume('task-a', approve: true);
    expect(resumed, isTrue);
    expect(suspender.future, completion(isTrue));
  });

  test('suspend → resume(reject) 喚醒任務為 false', () async {
    final registry = ConfirmationRegistry();
    final suspender = registry.suspend('task-b');
    registry.resume('task-b', approve: false);
    expect(await suspender.future, isFalse);
  });

  test('未拍板逾時 → setTimeout 否決（false），之後 resume 回 false', () async {
    final registry = ConfirmationRegistry();
    final suspender = registry.suspend('task-c');
    suspender.setTimeout(const Duration(milliseconds: 50));
    expect(await suspender.future, isFalse);
    expect(registry.resume('task-c', approve: true), isFalse);
  });

  test('close() 清場：所有暫停任務視同否決喚醒', () async {
    final registry = ConfirmationRegistry();
    final a = registry.suspend('task-x');
    final b = registry.suspend('task-y');
    registry.close();
    expect(await a.future, isFalse);
    expect(await b.future, isFalse);
  });

  test('confirmationRespond 經 WebSocket 真迴路：approve → resumed', () async {
    final gateway = DesktopBridgeLocalGateway();
    final handle = await gateway.start(
      pairingContract: _contract(),
      runtimePayloadProvider: () => const {},
      config: const DesktopBridgeLocalGatewayConfig(host: '127.0.0.1', port: 0),
    );
    addTearDown(handle.close);

    final client = await WebSocket.connect(
      'ws://127.0.0.1:${handle.port}/bridge',
    );
    addTearDown(client.close);

    // hello 過閘
    client.add(jsonEncode(DesktopBridgeGatewayRequest(
      id: 'hello-1',
      type: DesktopBridgeGatewayMessageType.hello,
      payload: {'pairingCode': 'BRIDGE-123456'},
    ).toJson()));

    // 桌面端：暫停 task-ws 等拍板
    final suspender = gateway.confirmations.suspend('task-ws');

    // 手機端：拍板 approve
    client.add(jsonEncode(DesktopBridgeGatewayRequest(
      id: 'resp-1',
      type: DesktopBridgeGatewayMessageType.confirmationRespond,
      payload: {'taskId': 'task-ws', 'approve': true},
    ).toJson()));

    var sawRespond = false;
    final responses = await client
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .where((m) => m['type'] == 'confirmationRespond')
        .first
        .timeout(const Duration(seconds: 5));
    sawRespond = true;
    expect(sawRespond, isTrue);
    expect(responses['ok'], isTrue);
    expect((responses['payload'] as Map)['status'], 'resumed');
    expect(await suspender.future, isTrue);
  });

  test('confirmationRespond 未知 taskId → not_found（且不 crash）', () async {
    final gateway = DesktopBridgeLocalGateway();
    final handle = await gateway.start(
      pairingContract: _contract(),
      runtimePayloadProvider: () => const {},
      config: const DesktopBridgeLocalGatewayConfig(host: '127.0.0.1', port: 0),
    );
    addTearDown(handle.close);

    final client = await WebSocket.connect(
      'ws://127.0.0.1:${handle.port}/bridge',
    );
    addTearDown(client.close);

    client.add(jsonEncode(DesktopBridgeGatewayRequest(
      id: 'hello-1',
      type: DesktopBridgeGatewayMessageType.hello,
      payload: {'pairingCode': 'BRIDGE-123456'},
    ).toJson()));

    client.add(jsonEncode(DesktopBridgeGatewayRequest(
      id: 'resp-2',
      type: DesktopBridgeGatewayMessageType.confirmationRespond,
      payload: {'taskId': 'ghost-task', 'approve': true},
    ).toJson()));

    final response = await client
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .where((m) => m['type'] == 'confirmationRespond')
        .first
        .timeout(const Duration(seconds: 5));
    expect(response['ok'], isFalse);
    expect((response['payload'] as Map)['status'], 'not_found');
  });
}
