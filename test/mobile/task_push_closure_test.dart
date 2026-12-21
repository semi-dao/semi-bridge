// [總體檢第一波 2026-11-25] 手機任務 push 閉環測試（甲1/甲2/甲3）
//
// 鎖住的行為（分報告1 斷鏈清單 1/2/3）：
//   ① 甲1 拍板閉環：taskAwaitingConfirmation push 到達 → 對話頁頂部拍板卡
//      出現（任務摘要＋允許/拒絕）；按「允許」→ client.sendConfirmationRespond
//      → gateway 收到 confirmationRespond request（approve:true）。
//   ② 甲2 任務進度收聽：taskProgress push → 任務卡行內進度列出現；
//      taskComplete push → 任務面板重抓 taskList（第二次 taskList request）。
//   ③ 甲3 按鈕③接線：三選單「暫停/啟動」→ 真發 taskToggle（payload 帶
//      id＋enabled）；「立即執行一次」→ 真發 taskRunNow（id）。_comingSoon
//      不再出現。
//
// 怎麼跑：flutter test test/mobile/task_push_closure_test.dart
// 不連真 gateway——fake WebSocket 伺服器說 gateway 協議（integration 式
// widget test，連法同 now_page_pagination_test.dart；真 MobileBridgeClient
// 單例打進來，fake gateway 記錄 request type/payload＝「按鈕呼叫 client
// 方法」的 mock 驗證）。

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/screens/mobile_home_screen.dart';
import 'package:bridge_app/services/mobile_bridge_client.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_registry.dart';
import 'package:bridge_app/theme/tier.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_manifest_string.dart';

// ─────────────────────────────────────────────────────────
// Fake gateway：說 bridge desktop gateway 協議的最小伺服器＋push 發射器
// ─────────────────────────────────────────────────────────

class FakeGateway {
  late final HttpServer _server;
  WebSocket? _ws;

  /// 收到的 request type 序列（除 hello）
  final requestTypes = <String>[];
  /// type → payloads（驗證 taskToggle {id,enabled}／confirmationRespond
  /// {taskId,approve} 等欄位）
  final payloads = <String, List<Map<String, dynamic>>>{};

  Future<int> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.transform(WebSocketTransformer()).listen(_onSocket);
    return _server.port;
  }

  Future<void> stop() async => _server.close(force: true);

  /// 桌面→手機推播（taskAwaitingConfirmation / taskProgress / taskComplete）
  void push(String type, Map<String, dynamic> payload) {
    _ws?.add(jsonEncode({
      'schema': 'bridge.desktop.gateway.push.v1',
      'type': type,
      'payload': payload,
    }));
  }

  void _onSocket(WebSocket ws) {
    _ws = ws;
    ws.listen((data) {
      final req = jsonDecode(data as String) as Map<String, dynamic>;
      final type = req['type'] as String? ?? '';
      final id = req['id'] as String? ?? '';
      final payload = req['payload'] is Map
          ? Map<String, dynamic>.from(req['payload'] as Map)
          : const <String, dynamic>{};
      if (type != 'hello') {
        requestTypes.add(type);
        payloads.putIfAbsent(type, () => []).add(payload);
      }

      Map<String, dynamic> respPayload = const {};
      switch (type) {
        case 'hello':
          respPayload = {'deviceToken': 'fake-token', 'desktopName': 'fake'};
          break;
        case 'taskList':
          respPayload = {
            'tasks': [
              {
                'id': 't1',
                'name': '每日簡報',
                'schedule': '每天 08:00',
                'enabled': true,
                'lastRunOk': true,
              }
            ],
            'total': 1,
          };
          break;
        case 'conversationList':
          respPayload = {'conversations': [], 'trash': []};
          break;
        case 'companionList':
        case 'projectDoorList':
          respPayload = {'total': 0};
          break;
        case 'confirmationRespond':
        case 'taskToggle':
        case 'taskRunNow':
          respPayload = {'status': 'ok'};
          break;
        default:
          respPayload = const {};
      }
      ws.add(jsonEncode({
        'schema': 'bridge.desktop.gateway.response.v1',
        'requestId': id,
        'type': type,
        'ok': true,
        if (respPayload.isNotEmpty) 'payload': respPayload,
      }));
    });
  }
}

// ─────────────────────────────────────────────────────────
// 測試驅動工具（真 IO：socket 收發必须在 runAsync 真時區裡推進）
// ─────────────────────────────────────────────────────────

late FakeGateway _g;
late Directory _tmp;

/// 起 fake gateway＋pump 真 MobileHomeScreen＋client 配對
Future<void> boot(WidgetTester tester) async {
  _g = FakeGateway();
  final port = await tester.runAsync(_g.start) ??
      (throw StateError('fake gateway 啟動失敗'));
  addTearDownNow(_g);
  await tester.runAsync(() => MobileBridgeClient.instance
      .connect(host: '127.0.0.1', port: port, pairingCode: 'BRIDGE-000001'));
  final tierTheme = TierTheme.fromManifest(
    TierRegistry.fromManifestString(TestManifestString.bridgeDefault),
  );
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(
      useMaterial3: true,
      extensions: [BridgeDSColors.dark, tierTheme],
    ),
    home: const MobileHomeScreen(),
  ));
  await settle(tester, () => MobileBridgeClient.instance.isConnected);
  // 任務面板 initState 已發 taskList（IndexedStack 全建）——等它落地
  await settle(tester, () => _g.requestTypes.contains('taskList'));
}

/// 切 tab（底部單色列）＋等渲染穩定
Future<void> goTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// 真 IO 排空＋pump 直到 predicate 或輪次盡
Future<void> settle(WidgetTester tester, bool Function() done,
    {int maxRounds = 300}) async {
  for (var i = 0; i < maxRounds; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
    if (done()) return;
  }
}

/// push 下發＋等客戶端收斂（async socket→stream→setState）
Future<void> pushAndSettle(WidgetTester tester, String type,
    Map<String, dynamic> payload,
    {bool Function()? until}) async {
  await tester.runAsync(() => Future<void>(() => _g.push(type, payload)));
  await settle(tester, until ?? () => false, maxRounds: 60);
}

void addTearDownNow(FakeGateway g) {
  addTearDown(() async {
    MobileBridgeClient.instance.disconnect();
    await g.stop();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    _tmp = Directory.systemTemp.createTempSync('task_push_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => _tmp.path,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    MobileBridgeClient.instance.disconnect();
  });

  tearDown(() {
    MobileBridgeClient.instance.disconnect();
  });

  tearDownAll(() async {
    try {
      _tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  // ═════════════ ① 甲1 拍板閉環 ═════════════

  group('① 拍板閉環｜taskAwaitingConfirmation → 拍板卡 → confirmationRespond',
      () {
    testWidgets('push 到達→對話頁頂部拍板卡出現（摘要＋允許/拒絕）',
        (tester) async {
      await boot(tester);
      await goTab(tester, '對話');
      expect(find.byKey(const Key('confirmation-card')), findsNothing,
          reason: '未收到 push 前不得憑空掛卡');

      await pushAndSettle(tester, 'taskAwaitingConfirmation', {
        'taskId': 'browser-123',
        'reason': '登入頁面需要拍板',
        'context': {'taskType': 'browser.navigate'},
        'timestamp': DateTime.now().toIso8601String(),
      });

      expect(find.byKey(const Key('confirmation-card')), findsOneWidget,
          reason: 'taskAwaitingConfirmation push 必須讓拍板卡出現');
      expect(find.text('任務等待拍板'), findsOneWidget);
      expect(find.text('允許'), findsOneWidget);
      expect(find.text('拒絕'), findsOneWidget);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('按「允許」→ gateway 收到 confirmationRespond approve:true',
        (tester) async {
      await boot(tester);
      await goTab(tester, '對話');
      await pushAndSettle(tester, 'taskAwaitingConfirmation', {
        'taskId': 'browser-123',
        'reason': '登入頁面需要拍板',
        'context': const {},
      });
      expect(find.byKey(const Key('confirmation-card')), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirmation-approve')));
      await settle(tester, () => _g.requestTypes.contains('confirmationRespond'));

      expect(_g.requestTypes, contains('confirmationRespond'),
          reason: '允許鈕必須經 client.sendConfirmationRespond 送出 request');
      final sent = _g.payloads['confirmationRespond']!.first;
      expect(sent['taskId'], 'browser-123');
      expect(sent['approve'], isTrue);
      // 送出即收卡
      expect(find.byKey(const Key('confirmation-card')), findsNothing,
          reason: '回應已送出——卡不得殘留');
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('按「拒絕」→ confirmationRespond approve:false',
        (tester) async {
      await boot(tester);
      await goTab(tester, '對話');
      await pushAndSettle(tester, 'taskAwaitingConfirmation',
          {'taskId': 'browser-9', 'reason': '付款頁面需要拍板'});
      expect(find.byKey(const Key('confirmation-card')), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirmation-reject')));
      await settle(tester, () => _g.requestTypes.contains('confirmationRespond'));

      final sent = _g.payloads['confirmationRespond']!.first;
      expect(sent['taskId'], 'browser-9');
      expect(sent['approve'], isFalse, reason: '拒絕＝approve:false（桌面終止）');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  // ═════════════ ② 甲2 任務進度收聽 ═════════════

  group('② 進度收聽｜taskProgress 上卡／taskComplete 重抓 taskList', () {
    testWidgets('taskProgress push → 任務卡行內進度列出現', (tester) async {
      await boot(tester);
      await goTab(tester, '任務面板');
      expect(find.text('每日簡報'), findsWidgets,
          reason: 'taskList 已渲染任務卡');
      expect(find.byKey(const Key('task-live-progress')), findsNothing);

      await pushAndSettle(tester, 'taskProgress', {
        'taskId': 't1',
        'progress': 0.5,
        'message': '抓取素材中',
        'timestamp': DateTime.now().toIso8601String(),
      });

      expect(find.byKey(const Key('task-live-progress')), findsOneWidget,
          reason: 'taskProgress push 必須即時上卡（不再人間蒸發）');
      expect(find.textContaining('抓取素材中'), findsWidgets);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('taskComplete push → 任務面板重抓 taskList', (tester) async {
      await boot(tester);
      await goTab(tester, '任務面板');
      final before =
          _g.requestTypes.where((t) => t == 'taskList').length;

      await pushAndSettle(tester, 'taskComplete', {
        'taskId': 't1',
        'success': true,
        'result': const {},
        'timestamp': DateTime.now().toIso8601String(),
      },
          until: () =>
              _g.requestTypes.where((t) => t == 'taskList').length > before);

      expect(
          _g.requestTypes.where((t) => t == 'taskList').length,
          greaterThan(before),
          reason: 'taskComplete 必須觸發 taskList 重抓（真相源覆核）');
      // 進度列收掉（完成＝進行中語意終結）
      expect(find.byKey(const Key('task-live-progress')), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  // ═════════════ ③ 甲3 按鈕③接線 ═════════════

  group('③ 按鈕③接線｜三選單→真呼叫 taskToggle/taskRunNow', () {
    testWidgets('「暫停」→ gateway 收到 taskToggle {id,enabled:false}',
        (tester) async {
      await boot(tester);
      await goTab(tester, '任務面板');
      expect(find.text('每日簡報'), findsWidgets);

      // ⋯ → bottom sheet → 暫停（enabled=true→false）
      final moreBtn = find.byIcon(Icons.more_vert).hitTestable().first;
      await tester.ensureVisible(moreBtn);
      await settle(tester, () => false, maxRounds: 10);
      await tester.tap(moreBtn, warnIfMissed: false);
      // sheet 開著沒開＝settle 真 IO 輪詢（批次跑負載高，固定 pump 會抖）
      await settle(tester, () =>
          find.byKey(const Key('task-action-toggle')).evaluate().isNotEmpty);
      expect(find.byKey(const Key('task-action-toggle')), findsOneWidget,
          reason: '⋯ 三選單必須打開');
      // 點項＋送達等待；未送達重試一次（hit-test 在高負載下可能落空）
      await tester.tap(find.byKey(const Key('task-action-toggle')),
          warnIfMissed: false);
      await settle(tester, () => _g.payloads.containsKey('taskToggle'),
          maxRounds: 100);
      if (!_g.payloads.containsKey('taskToggle') &&
          find.byKey(const Key('task-action-toggle')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('task-action-toggle')),
            warnIfMissed: false);
        await settle(tester, () => _g.payloads.containsKey('taskToggle'));
      }

      final sent = _g.payloads['taskToggle']!.first;
      expect(sent['id'], 't1');
      expect(sent['enabled'], isFalse);
      // _comingSoon 佔位文案不得再出現
      expect(find.textContaining('接線中'), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('「立即執行一次」→ gateway 收到 taskRunNow {id}', (tester) async {
      await boot(tester);
      await goTab(tester, '任務面板');
      expect(find.text('每日簡報'), findsWidgets);

      final moreBtn2 = find.byIcon(Icons.more_vert).hitTestable().first;
      await tester.ensureVisible(moreBtn2);
      await settle(tester, () => false, maxRounds: 10);
      await tester.tap(moreBtn2, warnIfMissed: false);
      await settle(tester, () =>
          find.byKey(const Key('task-action-run-now')).evaluate().isNotEmpty);
      expect(find.byKey(const Key('task-action-run-now')), findsOneWidget,
          reason: '⋯ 三選單必須打開（立即執行一次項）');
      await tester.tap(find.byKey(const Key('task-action-run-now')),
          warnIfMissed: false);
      await settle(tester, () => _g.payloads.containsKey('taskRunNow'),
          maxRounds: 100);
      if (!_g.payloads.containsKey('taskRunNow') &&
          find.byKey(const Key('task-action-run-now')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('task-action-run-now')),
            warnIfMissed: false);
        await settle(tester, () => _g.payloads.containsKey('taskRunNow'));
      }

      final sent = _g.payloads['taskRunNow']!.first;
      expect(sent['id'], 't1');
      expect(find.textContaining('即將執行完成'), findsNothing,
          reason: '立即執行必走真通道，不得假成功');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
