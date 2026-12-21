// [手機寫入端①② 2026-11-26] 手機寫入端回流閉環測試
//
// 鎖住的行為：
//   ① 新建對話回流：真 gateway 收 conversationCreate request →
//      ConversationStore（真相源，暫存目錄注入）真的多一筆 → 回應
//      ok:true＋conversation 欄位 → 同 socket 收到 conversationChanged
//      push（新建＝該對話發生變動，走既有 push 機制）。冪等鎖：同
//      clientConversationId 重發＝reused:true 不雙生。
//   ② vault 標籤寫回：path 不在 vault manifest → 誠實紅（白名單鐵則）；
//      manifest 內 → FileTagStore 真的寫入＋回最新標籤集＋收到 vaultChanged
//      push（tagUpdated 標記）。
//   ③ 白名單鐵則（client 端）：真 MobileBridgeClient 打 fake gateway——
//      conversationCreate/vaultTagUpdate 的同步回應必被 completer 接住
//      （漏掛白名單必 timeout 回 null，必紅）。同 task_push_closure /
//      conversation_delete_whitelist_test 的 socket payload 模式。
//
// 怎麼跑：flutter test test/mobile/mobile_writeback_closure_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/conversation_store.dart';
import 'package:bridge_app/services/desktop_bridge_gateway_protocol.dart';
import 'package:bridge_app/services/desktop_bridge_local_gateway.dart';
import 'package:bridge_app/services/desktop_bridge_pairing_contract.dart';
import 'package:bridge_app/services/desktop_companion_shell_config.dart';
import 'package:bridge_app/services/desktop_shell_environment_report.dart';
import 'package:bridge_app/services/file_tag_store.dart';
import 'package:bridge_app/services/mobile/chat_relay_handler.dart';
import 'package:bridge_app/services/mobile_bridge_client.dart';
import 'package:bridge_app/services/vector_db/asset_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pairingCode = 'BRIDGE-663301';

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
    pairingCode: _pairingCode,
    localGatewayReady: true,
    generatedAt: DateTime.utc(2026, 11, 26, 12),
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

/// 打 hello 過配對閘門，回 StreamIterator（後續訊息含 response＋push）
Future<StreamIterator<dynamic>> _hello(WebSocket socket) async {
  _inbox.clear(); // case 間防污染
  final messages = StreamIterator(socket);
  socket.add(jsonEncode(const DesktopBridgeGatewayRequest(
    id: 'hello-1',
    type: DesktopBridgeGatewayMessageType.hello,
    payload: {'pairingCode': _pairingCode},
  ).toJson()));
  expect(await messages.moveNext(), isTrue); // hello 回應
  return messages;
}

/// 讀下一則目標 type 訊息。非目標訊息**緩衝不退還**（push 可能先到，
/// 下一次呼叫優先吃緩衝）——否則先到的 push 被第一次讀取吃掉，第二次
/// 讀取必假紅。
final _inbox = <Map<String, dynamic>>[];

Future<Map<String, dynamic>?> _readUntil(
    StreamIterator<dynamic> it, Set<String> accept) async {
  _inbox.removeWhere((m) => !accept.contains(m['type']));
  if (_inbox.isNotEmpty) {
    final m = _inbox.removeAt(0);
    return accept.contains(m['type']) ? m : null;
  }
  while (await it.moveNext()) {
    final decoded = jsonDecode(it.current as String);
    if (decoded is Map<String, dynamic>) {
      if (accept.contains(decoded['type'] as String?)) return decoded;
      // 不相干的留給後面（只留一次掃描緩衝，避免無界成長）
      _inbox.add(decoded);
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('① conversationCreate 真 gateway 回流（真相源=桌面 store）', () {
    late Directory storeDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storeDir = await Directory.systemTemp.createTemp('bridge_create_lock');
      ConversationStore.debugSetStorageDirectory(storeDir);
      // controller 未接線＝生產 fallback 路（桌面侧欄刷新為順路非必需）
      ChatRelayHandler.controllerProvider = null;
    });

    tearDown(() async {
      ConversationStore.debugSetStorageDirectory(null);
      await storeDir.delete(recursive: true);
    });

    test('新建→store 落盤＋回 conversation＋conversationChanged push',
        () async {
      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = await _hello(socket);
      addTearDown(messages.cancel);

      socket.add(jsonEncode(const DesktopBridgeGatewayRequest(
        id: 'create-1',
        type: DesktopBridgeGatewayMessageType.conversationCreate,
        payload: {'title': '手機建的新對話'},
      ).toJson()));

      // response（requestId 相符）
      final resp = await _readUntil(
          messages, {DesktopBridgeGatewayMessageType.conversationCreate.name});
      expect(resp, isNotNull, reason: '漏 return 會掉進 protocol fallback 退件');
      expect(resp!['ok'], isTrue);
      expect(resp['requestId'], 'create-1');
      final conv = resp['payload']['conversation'] as Map;
      expect(conv['title'], '手機建的新對話');
      expect(conv['type'], 'general');
      expect(conv['id'], isNotEmpty);

      // push（既有 conversationChanged 機制承載「新建」語意）
      final push = await _readUntil(
          messages, {DesktopBridgeGatewayMessageType.conversationChanged.name});
      expect(push, isNotNull,
          reason: '新建不廣播 conversationChanged＝桌面/手機清單不刷新（回流斷鏈）');
      expect((push!['payload'] as Map)['conversationId'], conv['id']);

      // 真相源落盤證據：store 檔案真的多一筆
      final storeFile = File('${storeDir.path}/conversations.json');
      expect(storeFile.existsSync(), isTrue);
      final saved = jsonDecode(await storeFile.readAsString()) as List;
      expect(saved.where((c) => c['id'] == conv['id']), hasLength(1));
      await messages.cancel();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('冪等：同 clientConversationId 重發不雙生（reused:true）', () async {
      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = await _hello(socket);
      addTearDown(messages.cancel);

      for (final id in ['create-a', 'create-b']) {
        socket.add(jsonEncode(const DesktopBridgeGatewayRequest(
          id: 'x',
          type: DesktopBridgeGatewayMessageType.conversationCreate,
          payload: {'clientConversationId': 'mob-777', 'title': '冪等'},
        ).toJson()));
        final resp = await _readUntil(messages,
            {DesktopBridgeGatewayMessageType.conversationCreate.name});
        expect(resp!['ok'], isTrue);
        expect(resp['payload']['conversation']['id'], 'mob-777',
            reason: '冪等鍵必須被採用為真 id（手機佔位 id 原樣保留）');
        expect(resp['payload']['reused'], id == 'create-b',
            reason: '第一次新建 reused=false，第二次命中既有 reused=true');
      }
      final saved =
          jsonDecode(await File('${storeDir.path}/conversations.json')
              .readAsString()) as List;
      expect(saved.where((c) => c['id'] == 'mob-777'), hasLength(1),
          reason: '重發兩次 store 只一筆（不雙生）');
      await messages.cancel();
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('② vaultTagUpdate 最小寫回面', () {
    late Directory vaultRoot;
    late Directory tagDir;

    setUp(() async {
      // FileTagStore 走 SharedPreferences（mock 即可）；vault root 走
      // vector_db_root_paths prefs key（sandbox.loadFromPrefs 讀同一處）
      vaultRoot = await Directory.systemTemp.createTemp('bridge_tag_vault');
      tagDir = await Directory.systemTemp.createTemp('bridge_tag_state');
      ConversationStore.debugSetStorageDirectory(tagDir);
      // manifest：vault root 下 .bridge/manifest.json 一筆檔案
      final bridgeDir = Directory('${vaultRoot.path}/.bridge');
      await bridgeDir.create();
      File('${vaultRoot.path}/note.md').writeAsStringSync('hi');
      File('${bridgeDir.path}/manifest.json').writeAsStringSync(jsonEncode({
        'folders': [
          {'path': '', 'name': 'root'},
        ],
        'files': [
          {
            'path': 'note.md',
            'folder': vaultRoot.path,
            'hash': '',
            'size': 2,
            'modified': 0,
          },
        ],
      }));
      SharedPreferences.setMockInitialValues({
        'vector_db_root_paths': [vaultRoot.path],
      });
    });

    tearDown(() async {
      ConversationStore.debugSetStorageDirectory(null);
      // [總檢2.0 測試縫] sandbox 單例跨 case 殘留——重置讓下個 case 的
      // setMockInitialValues 生效（紅根因見 debugResetForTesting 註解）
      AssetSandbox().debugResetForTesting();
      // sandbox 的 _prefsLoadFuture 單例快取跨 case 殘留——每 case 重置
      //（AssetSandbox 是 new 出來給 gateway 內部用，無 reset API，
      //  靠 loadFromPrefs 重讀 mock prefs；ensurePrefsLoaded 的 future
      //  快取指向舊 setMockInitialValues——見註解）
      try {
        await vaultRoot.delete(recursive: true);
      } catch (_) {}
      try {
        await tagDir.delete(recursive: true);
      } catch (_) {}
    });

    test('manifest 外路徑＝誠實紅（寫側路徑白名單，防任意路徑貼標籤）',
        () async {
      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = await _hello(socket);
      addTearDown(messages.cancel);

      socket.add(jsonEncode(const DesktopBridgeGatewayRequest(
        id: 'tag-bad',
        type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
        payload: {'path': '/etc/passwd', 'add': ['偷渡']},
      ).toJson()));
      final resp = await _readUntil(
          messages, {DesktopBridgeGatewayMessageType.vaultTagUpdate.name});
      expect(resp!['ok'], isFalse);
      expect(resp['error'], contains('manifest'));
      // 沒寫進去（FileTagStore 乾淨）
      final tags = await FileTagStore().tagsForFile('/etc/passwd');
      expect(tags, isEmpty);
      await messages.cancel();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('manifest 內檔案：add 寫入＋回最新標籤集＋vaultChanged push',
        () async {
      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = await _hello(socket);
      addTearDown(messages.cancel);

      socket.add(jsonEncode(const DesktopBridgeGatewayRequest(
        id: 'tag-ok',
        type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
        payload: {'path': 'note.md', 'add': ['重要']},
      ).toJson()));
      final resp = await _readUntil(
          messages, {DesktopBridgeGatewayMessageType.vaultTagUpdate.name});
      expect(resp!['ok'], isTrue, reason: '${resp['error']}');
      expect(resp['payload']['tags'], contains('重要'));

      // FileTagStore 真的落盤（prefs mock 層）
      final tags = await FileTagStore().tagsForFile('note.md');
      expect(tags.map((t) => t.label), contains('重要'));

      // 雙向同步：vaultChanged push 上路（手機端靠它 bump vaultVersion）
      final push = await _readUntil(
          messages, {DesktopBridgeGatewayMessageType.vaultChanged.name});
      expect(push, isNotNull,
          reason: '標籤寫回不推 vaultChanged＝雙向同步斷鏈（桌面改手機不知道）');
      expect((push!['payload'] as Map)['tagUpdatedPath'], 'note.md');
      await messages.cancel();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('add 冪等＋remove 生效（同名 add/remove remove 贏）', () async {
      final handle = await _startGateway();
      addTearDown(handle.close);
      final socket = await WebSocket.connect(handle.endpoint.toString());
      addTearDown(socket.close);
      final messages = await _hello(socket);
      addTearDown(messages.cancel);

      Future<Map<String, dynamic>?> tag(Map<String, dynamic> payload) async {
        socket.add(jsonEncode(DesktopBridgeGatewayRequest(
          id: 't-${DateTime.now().microsecondsSinceEpoch}',
          type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
          payload: payload,
        ).toJson()));
        return _readUntil(
            messages, {DesktopBridgeGatewayMessageType.vaultTagUpdate.name});
      }

      final first = await tag({'path': 'note.md', 'add': ['雙向']});
      expect(first!['ok'], isTrue);
      final twice = await tag({'path': 'note.md', 'add': ['雙向']});
      expect(twice!['payload']['tags'], contains('雙向'),
          reason: '重複 add 冪等——標籤還在（不报错不重複）');
      final both =
          await tag({'path': 'note.md', 'add': ['雙向'], 'remove': ['雙向']});
      expect(both!['ok'], isTrue);
      expect(both['payload']['tags'], isNot(contains('雙向')),
          reason: 'add+remove 同名同時→remove 贏（明確移除優先）');
      await messages.cancel();
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('③ 白名單鐵則（真 MobileBridgeClient × fake gateway）', () {
    // fake gateway 照協議回 ok:true——漏掛 _onMessage 白名單必 timeout
    // → sendX 回 null（假裝桌面沒回應）。鎖法同 task_push_closure /
    // conversation_delete_whitelist_test 的 socket payload 模式。
    late HttpServer server;
    final requestTypes = <String>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.transform(WebSocketTransformer()).listen((ws) {
        ws.listen((data) {
          final req = jsonDecode(data as String) as Map<String, dynamic>;
          final type = req['type'] as String? ?? '';
          final id = req['id'] as String? ?? '';
          if (type != 'hello') requestTypes.add(type);
          ws.add(jsonEncode({
            'schema': 'bridge.desktop.gateway.response.v1',
            'requestId': id,
            'type': type,
            'ok': true,
            'payload': type == 'hello'
                ? {'deviceToken': 'fake', 'desktopName': 'fake'}
                : const <String, dynamic>{},
          }));
        });
      });
      MobileBridgeClient.instance.disconnect();
    });

    tearDown(() async {
      MobileBridgeClient.instance.disconnect();
      await server.close(force: true);
    });

    Future<bool> connectToServer(int port) => MobileBridgeClient.instance
        .connect(host: '127.0.0.1', port: port, pairingCode: 'BRIDGE-000001');

    test('conversationCreate 在白名單——回應完成 completer 不 timeout',
        () async {
      final connected = await connectToServer(server.port);
      expect(connected, isTrue);
      final res = await MobileBridgeClient.instance
          .sendConversationCreate(title: '白名單鎖', clientConversationId: 'mob-1');
      expect(res, isNotNull,
          reason: '白名單漏掛 conversationCreate 會 timeout 回 null（新建回流死路）');
      expect(res!['ok'], isTrue);
      expect(requestTypes, contains('conversationCreate'));
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('vaultTagUpdate 在白名單——payload 帶 path/add', () async {
      final connected = await connectToServer(server.port);
      expect(connected, isTrue);
      final res = await MobileBridgeClient.instance
          .sendVaultTagUpdate(path: 'a.md', add: ['標籤']);
      expect(res, isNotNull,
          reason: '白名單漏掛 vaultTagUpdate 會 timeout 回 null（標籤寫回死路）');
      expect(res!['ok'], isTrue);
      expect(requestTypes, contains('vaultTagUpdate'));
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}
