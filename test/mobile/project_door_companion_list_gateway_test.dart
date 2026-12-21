// [SPEC §9.2-1 殘項清償 2026-11-24] projectDoorList / companionList
// gateway 三方一致回歸鎖（照 dream_list_gateway_test.dart 模式）
//
// 三方：
//   1. protocol 序列化：兩 enum 的 name 必須是 'projectDoorList'/'companionList'
//      （request/response JSON type 欄位真相源）；同步委派走「gateway 處理」
//      退件分支（防呆：漏接 gateway 路由時行為可見）。
//   2. desktop handler fail-open：真 gateway 收兩 request → ok:true + 列表
//      （有資料=名稱正確帶出；空 prefs=空列表，絕不 error）。
//   3. mobile client 白名單：真 client 打真 gateway 走 sendProjectDoorList /
//      sendCompanionList——⚠️ 11-14 教訓：_onMessage 回應白名單漏掛 =
//      completer 永不完成 = 10s timeout = null。本測試 5s 封頂：漏掛必紅。
import 'dart:convert';

import 'package:bridge_app/services/companion_store.dart';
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
    generatedAt: DateTime.utc(2026, 11, 24, 10),
  );
}

Map<String, dynamic> _runtimePayload() {
  return {
    'schema': 'bridge.companion.runtime.v1',
    'runtime': {'activeCompanionName': '星槌', 'statusText': '自由待機'},
  };
}

/// 種子資料：一扇門（title=「竹構溫室」）＋一個夥伴（name=「小橋」附頭像）。
Map<String, Object> _seededPrefs() {
  final door = {
    'id': 'project-door-seed-1',
    'title': '竹構溫室',
    'sourceIntent': '蓋一座拱型竹構溫室',
    'currentFlow': '目標定義',
    'intakeQuestions': <String>[],
    'requiredBridges': <String>[],
    'createdAt': '2026-11-01T00:00:00.000Z',
    'updatedAt': '2026-11-20T00:00:00.000Z',
    'status': 'active',
    'secondBrainEntryId': 'second-brain-project-door-seed-1',
    'flowSteps': <Map<String, dynamic>>[],
    'linkedAssetIds': <String>[],
    'linkedMemoryIds': <String>[],
  };
  final companion = {
    'id': 'cmp_seed_1',
    'name': '小橋',
    'nameEn': 'Bridge',
    'mbtiCode': 'ENFJ',
    'role': 'general',
    'avatarImagePath': '/tmp/avatar_seed.png',
    'createdAt': '2026-11-01T00:00:00.000Z',
    'updatedAt': '2026-11-20T00:00:00.000Z',
  };
  return {
    'bridge_project_doors_v0': jsonEncode([door]),
    'bridge_companions_v1': jsonEncode([companion]),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('1. protocol 序列化：兩 enum name=type 欄位，且同步委派走退件分支', () {
    for (final entry in {
      DesktopBridgeGatewayMessageType.projectDoorList: 'projectDoorList',
      DesktopBridgeGatewayMessageType.companionList: 'companionList',
    }.entries) {
      const id = 'pd-1';
      final req = DesktopBridgeGatewayRequest(
        id: id,
        type: entry.key,
      );
      expect(req.toJson()['type'], entry.value);
      final back = DesktopBridgeGatewayRequest.fromJson(req.toJson());
      expect(back.type, entry.key);
      // 同步 protocol 委派：歸 gateway 直接處理，走到 protocol 應退
      // 「handled by the gateway」類錯誤（防呆可見，非靜默支援）。
      final resp = const DesktopBridgeGatewayProtocol().handleRequest(
        request: req,
        pairingContract: _contract(),
        runtimePayload: _runtimePayload(),
      );
      expect(resp.ok, isFalse);
      expect(resp.error, contains('gateway'));
    }
  });

  test('2. 真 gateway×真 client 端到端（有資料）：門名/夥伴名正確帶出不 timeout',
      () async {
    SharedPreferences.setMockInitialValues(_seededPrefs());
    // CompanionStore 是單例——清掉其他測試可能殘留的記憶體狀態，
    // 讓 gateway handler 的 init() 從本 case 的 mock prefs 重載。
    CompanionStore().resetForTest();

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

    // 5s 封頂（< 內部 10s 逾時）：白名單漏掛 → 本 expect 必先 timeout 紅。
    final doorRes = await client
        .sendProjectDoorList()
        .timeout(const Duration(seconds: 5));
    expect(doorRes, isNotNull,
        reason: '回應白名單漏掛 projectDoorList 會 timeout→null');
    expect(doorRes!['ok'], isTrue);
    final doors = (doorRes['payload'] as Map)['doors'] as List;
    expect(doors, hasLength(1));
    expect(doors.first['id'], 'project-door-seed-1');
    expect(doors.first['name'], '竹構溫室',
        reason: 'name=門 title（L1 工作區列名稱糧道核心宣稱）');
    expect(doors.first['createdAt'], isA<String>());

    final compRes = await client
        .sendCompanionList()
        .timeout(const Duration(seconds: 5));
    expect(compRes, isNotNull,
        reason: '回應白名單漏掛 companionList 會 timeout→null');
    expect(compRes!['ok'], isTrue);
    final comps = (compRes['payload'] as Map)['companions'] as List;
    expect(comps, hasLength(1));
    expect(comps.first['id'], 'cmp_seed_1');
    expect(comps.first['name'], '小橋');
    expect(comps.first['avatar'], '/tmp/avatar_seed.png');

    client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('3. 真 gateway×真 client 端到端（空資料）：fail-open 回空列表 ok:true',
      () async {
    SharedPreferences.setMockInitialValues({});
    CompanionStore().resetForTest();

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

    final doorRes = await client
        .sendProjectDoorList()
        .timeout(const Duration(seconds: 5));
    expect(doorRes, isNotNull);
    expect(doorRes!['ok'], isTrue, reason: '空資料必 fail-open（ok:true 非 error）');
    expect((doorRes['payload'] as Map)['doors'], isEmpty);
    expect((doorRes['payload'] as Map)['total'], 0);

    final compRes = await client
        .sendCompanionList()
        .timeout(const Duration(seconds: 5));
    expect(compRes, isNotNull);
    expect(compRes!['ok'], isTrue);
    expect((compRes['payload'] as Map)['companions'], isEmpty);
    expect((compRes['payload'] as Map)['total'], 0);

    client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 45)));
}
