// [2026-11-22 陀飛輪+夢磚] dreamList gateway 三方一致回歸鎖
//
// 三方：
//   1. protocol 序列化：DesktopBridgeGatewayMessageType.dreamList 的 name
//      必須是 'dreamList'（request/response JSON 的 type 欄位真相源）；
//      且 request 委派給同步 protocol 時走「gateway 處理」退件分支
//      （防呆：漏接 gateway 路由時行為可見）。
//   2. desktop handler fail-open：真 DesktopBridgeLocalGateway 收 dreamList
//      → ok:true + dreams 列表（本机 DB 讀到讀不到都必須 ok:true，
//      絕不 error——時刻磚沒夢列依然是完整的牆）。
//   3. mobile client 白名單：真 client 打真 gateway 走 sendDreamList——
//      ⚠️ 11-14 教訓：_onMessage 回應白名單漏掛 dreamList = completer
//      永不完成 = 10s timeout = 回 null。本測試 5s 封頂：漏掛必 timeout
//      必先紅（等不到 10s）。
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
    localGatewayReady: true,
    generatedAt: DateTime.utc(2026, 11, 22, 10),
  );
}

Map<String, dynamic> _runtimePayload() {
  return {
    'schema': 'bridge.companion.runtime.v1',
    'runtime': {'activeCompanionName': '星槌', 'statusText': '自由待機'},
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('1. protocol 序列化：dreamList enum name=type 欄位，且同步委派走退件分支',
      () {
    // 序列化端（request.toJson 的 type 欄位 = enum name）
    const req = DesktopBridgeGatewayRequest(
      id: 'dream-1',
      type: DesktopBridgeGatewayMessageType.dreamList,
    );
    expect(req.toJson()['type'], 'dreamList');
    // 反序列化端（gateway 側 fromJson 認得）
    final back = DesktopBridgeGatewayRequest.fromJson(req.toJson());
    expect(back.type, DesktopBridgeGatewayMessageType.dreamList);
    // 同步 protocol 委派：dreamList 歸 gateway 直接處理，走到 protocol
    // 應退「handled by the gateway」類錯誤（防呆可見，非靜默支援）。
    final resp = const DesktopBridgeGatewayProtocol().handleRequest(
      request: req,
      pairingContract: _contract(),
      runtimePayload: _runtimePayload(),
    );
    expect(resp.ok, isFalse);
    expect(resp.error, contains('gateway'));
  });

  test('2+3. 真 gateway×真 client 端到端：sendDreamList fail-open 收列表不 timeout',
      () async {
    // ⚠️ contract 只建一次——buildContract 的 pairingCode 未指定時是
    // Random.secure() 隨機值，两次 _contract() 呼叫會拿到不同 code（配對必敗）。
    final contract = _contract();
    final gateway = DesktopBridgeLocalGateway();
    final handle = await gateway.start(
      pairingContract: contract,
      runtimePayloadProvider: _runtimePayload,
      config: const DesktopBridgeLocalGatewayConfig(
          host: '127.0.0.1', port: 0),
    );
    addTearDown(handle.close);

    MobileBridgeClient.instance.disconnect();
    final client = MobileBridgeClient.instance;
    final connected = await client.connect(
      host: handle.endpoint.host,
      port: handle.port,
      pairingCode: contract.pairingCode,
    );
    expect(connected, isTrue);

    // 5s 封頂（< 內部 10s 逾時）：白名單漏掛 → completer 永不完成 →
    // 本 expect 必先 timeout 紅，不會假綠。
    final res =
        await client.sendDreamList(limit: 2).timeout(const Duration(seconds: 5));
    expect(res, isNotNull, reason: '回應白名單漏掛 dreamList 會 timeout→null');
    expect(res!['ok'], isTrue, reason: 'handler 必 fail-open（ok:true 非 error）');
    final dreams = (res['payload'] as Map)['dreams'];
    expect(dreams, isA<List>(), reason: 'dreams 欄位必為列表（可为空）');
    client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 45)));
}
