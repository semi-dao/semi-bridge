// v6_v4_fallback_test.dart
// [2026-11-29 v6→v4 自動 fallback 刀] 單測（Blue 第一優先令）
//
// 病例（Blue 11-29 凌晨手機實錘）：ISP 換 v6 前綴 → 手機拿舊 v6 硬撞
// SocketException errno 51（Network is unreachable）→ UI 噴 error 卡死。
//
// 驗收面：
// ①errno 51 → 同輪直換 v4 候選重連，UI 狀態全軌不進 error（connecting→connected）
// ②sticky 若指向死 v6 → 立即失效清除（11-25 sticky bug 同族）
// ③errno 60（timeout）→ 既有行為一絲不動（回歸）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/mobile/sticky_endpoint_memory.dart';
import 'package:bridge_app/services/mobile_bridge_client.dart';

/// 假 v6（ISP 換前綴後的舊殭屍位址）與真 v4 loopback gateway 端點。
const _deadV6 = '2001:b011:7801:d360:0:0:0:8cd4';

/// 起一个只回 hello-ok 的最小 gateway（同 relay_client_ladder_test 手法）。
Future<HttpServer> _startHelloGateway() async {
  final gateway = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  gateway.listen((req) async {
    if (req.uri.path == '/bridge') {
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((msg) {
        final decoded = jsonDecode(msg as String);
        if (decoded['type'] == 'hello') {
          ws.add(jsonEncode({
            'id': decoded['id'],
            'type': 'hello',
            'ok': true,
            'payload': {
              'deviceToken': 'v6-fallback-test-token',
              'desktopName': 'Test Desktop',
            },
          }));
        }
      });
    } else {
      req.response.statusCode = 404;
      await req.response.close();
    }
  });
  return gateway;
}

SocketException _socketException(int errno, String message, String host) {
  return SocketException(
    message,
    address: InternetAddress(host),
    osError: OSError(message, errno),
    port: 8790,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StickyEndpointMemory.resetCacheForTest();
    MobileBridgeClient.instance.disconnect();
    MobileBridgeClient.connectorOverrideForTest = null;
  });

  tearDown(() {
    MobileBridgeClient.connectorOverrideForTest = null;
  });

  test('errno 51：v6 死 → 同輪直換 v4 重連，UI 全程不進 error', () async {
    final gateway = await _startHelloGateway();
    addTearDown(() => gateway.close());

    final client = MobileBridgeClient.instance;
    // 候選集：v4（真 loopback gateway）＋死 v6（假位址，connect 必拋 errno 51）
    client.setAltHosts(['127.0.0.1', _deadV6]);

    // 狀態軌跡採集——error 出現即違規
    final stateTrace = <BridgeConnectionState>[];
    client.addListener(() => stateTrace.add(client.state));

    final attemptedUrls = <String>[];
    MobileBridgeClient.connectorOverrideForTest = (url, {headers}) {
      attemptedUrls.add(url);
      if (url.contains('[')) {
        // v6 端點（URL 帶 [ ] 包裹）＝ISP 換前綴後的殭屍位址——實錘拋 errno 51
        return Future.error(
            _socketException(51, 'Network is unreachable', _deadV6));
      }
      return WebSocket.connect(url, headers: headers);
    };

    final ok = await client.connect(
      host: _deadV6, // 先撞死 v6（bootstrap 順序：v6 在前）
      port: gateway.port,
      pairingCode: 'BRIDGE-V6TEST',
    );

    expect(ok, isTrue, reason: 'errno 51 後同輪 fallback v4 必須成功');
    expect(attemptedUrls.first, contains('['),
        reason: '第一發打的是 v6 位址');
    expect(attemptedUrls.last, contains('127.0.0.1'),
        reason: 'fallback 必須直換候選集裡的 v4');
    expect(attemptedUrls.length, 2,
        reason: '一輪內完成（v6 一發＋v4 一發，零重試等待）');
    expect(stateTrace, isNot(contains(BridgeConnectionState.error)),
        reason: 'error 只准進 log，UI 狀態不得出現 error：$stateTrace');
    expect(client.isConnected, isTrue);
    client.disconnect();
  });

  test('errno 51：sticky 指向死 v6 → 立即失效清除', () async {
    final gateway = await _startHelloGateway();
    addTearDown(() => gateway.close());

    // sticky 記的正是將要撞死的 v6
    await StickyEndpointMemory.recordSuccess(_deadV6);
    expect(await StickyEndpointMemory.loadLastGoodHost(), _deadV6);

    final client = MobileBridgeClient.instance;
    client.setAltHosts(['127.0.0.1', _deadV6]);
    MobileBridgeClient.connectorOverrideForTest = (url, {headers}) {
      if (url.contains('[')) {
        return Future.error(
            _socketException(51, 'Network is unreachable', _deadV6));
      }
      return WebSocket.connect(url, headers: headers);
    };

    final ok = await client.connect(
      host: _deadV6,
      port: gateway.port,
      pairingCode: 'BRIDGE-V6TEST',
    );
    expect(ok, isTrue);
    // 死 v6 的 sticky 立即失效；v4 fallback 成功後 recordSuccess 把 last-good
    // 改記成 v4——總之絕不能殘留死 v6（11-25 sticky bug 同族）。
    expect(await StickyEndpointMemory.loadLastGoodHost(), isNot(_deadV6),
        reason: '死 v6 的 sticky 必須清除，不給它第二次直攻機會');
    client.disconnect();
  });

  test('errno 60（timeout）回歸：維持既有行為，不觸發 v4 直換', () async {
    final client = MobileBridgeClient.instance;
    client.setAltHosts(['127.0.0.1', _deadV6]);

    final attemptedUrls = <String>[];
    MobileBridgeClient.connectorOverrideForTest = (url, {headers}) {
      attemptedUrls.add(url);
      return Future.error(
          _socketException(60, 'Operation timed out', _deadV6));
    };

    final ok = await client.connect(
      host: _deadV6,
      port: 8790,
      pairingCode: 'BRIDGE-TIMEOUT',
    );

    // 既有行為：首發失敗即 _setError＋排程重連（走既有輪替路）——
    // 不得同輪直換 v4（那是 errno 51 專屬通道）。
    expect(ok, isFalse);
    expect(attemptedUrls.length, 1,
        reason: 'errno 60 不得觸發同輪 v4 直換——輪替交給既有排程重連');
    expect(client.state, BridgeConnectionState.error,
        reason: 'errno 60 的既有 UI 行為不動（error 照舊上 UI）');
    client.disconnect();
  });
}
