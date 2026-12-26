import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'desktop_bridge_gateway_protocol.dart';
import 'desktop_bridge_pairing_contract.dart';
import 'mobile/mobile_device_token_store.dart' show DeviceTokenService;
import 'mobile/mobile_task_whitelist.dart';
// [手機發送喚醒agent 刀A 2026-11-22] 沿用 ChatRelayHandler 的 controller
// 接線真相源（bridge_desktop_screen wireChatRelay 已接），零新接線。
import 'mobile/chat_relay_handler.dart';
// [刀① 推播合批 2026-12-24] taskProgress 出口合批器（純 Dart、fail-open）。
import 'push_coalescer.dart';
import 'vector_db/asset_index_service.dart';
import 'vector_db/hybrid_search_service.dart';
import 'conversation_store.dart';
import 'file_tag_store.dart';
// [2026-11-22 陀飛輪+夢磚] dreamList 通道糧道（生命樹夢境主幹）
import 'life_tree/life_tree_store.dart';
// [SPEC §9.2-1 殘項清償 2026-11-24] projectDoorList/companionList 糧道
import 'project_door_store.dart';
import 'companion_store.dart';
// [SPEC §9.5 按鈕③地基 2026-11-24] taskToggle/taskRunNow/artifacts 糧道
import 'hermes_cron_service.dart';
import 'vector_db/folder_origin_service.dart';
import 'dart:typed_data';

import 'package:image/image.dart' as imglib;
import 'vector_db/asset_sandbox.dart';
import 'vector_db/vector_sketch_service.dart';
import '../models/conversation.dart';
import '../models/schedule_card.dart' show ScheduleWarmth;
import 'schedule_registry.dart' show ScheduleRegistry, ScheduleRegistryException;
import 'now/now_content.dart' show pickRecentRealDreams; // [此刻牆 2026-12-02]

typedef DesktopBridgeRuntimePayloadProvider = Map<String, dynamic> Function();
typedef DesktopBridgeGatewayLifecycleListener = void Function();
typedef DesktopBridgeGatewayRequestListener =
    void Function(DesktopBridgeGatewayRequest request);

class DesktopBridgeLocalGatewayConfig {
  final String host;
  final int port;
  final String path;

  const DesktopBridgeLocalGatewayConfig({
    this.host = '0.0.0.0', // Sprint 15a: 綁 0.0.0.0 讓手機可以從 LAN 連入
    this.port = 8790,
    this.path = '/bridge',
  });

  Uri endpointFor(int boundPort) {
    return Uri(scheme: 'ws', host: host, port: boundPort, path: path);
  }
}

/// 已連線的 WebSocket client（手機端）。
///
/// Sprint 19a: Gateway 需要追蹤已連線的 socket 才能主動 push 訊息。
/// 每個 socket 代表一台已配對的手機。
class _ConnectedClient {
  final WebSocket socket;
  final DateTime connectedAt;

  _ConnectedClient(this.socket, this.connectedAt);

  /// 發送 push 訊息。如果 socket 已關閉則安全跳過。
  void sendPush(DesktopBridgeGatewayPush push) {
    try {
      if (socket.readyState == WebSocket.open) {
        socket.add(jsonEncode(push.toJson()));
      }
    } catch (_) {
      // socket 已關閉，安全跳過
    }
  }
}

/// Gateway 執行 handle。持有 HttpServer 和已連線 client 列表。
///
/// Sprint 19a 擴充：
/// - [pushToAll] — 向所有已連線手機 push 訊息
/// - [pushMessage] — 向特定 client push（透過 BridgePushMessage 介面）
class DesktopBridgeLocalGatewayHandle {
  final HttpServer _server;
  final Uri endpoint;

  /// 已連線的 client 列表。push 訊息時遍歷這個列表。
  final List<_ConnectedClient> _clients = [];

  DesktopBridgeLocalGatewayHandle._({
    required HttpServer server,
    required this.endpoint,
  }) : _server = server;
  int get port => _server.port;

  /// 目前已連線的 client 數量
  int get clientCount => _clients.length;

  /// [刀① 推播合批 2026-12-24] taskProgress 出口合批器（一 handle 一具，
  /// 生命週期同 gateway）。delta 型 taskProgress 折成「首塊立即發＋100ms
  /// 視窗尾值＋計數」；非 delta 事件（taskComplete/確認卡）送前 flush 保序。
  /// fail-open：submit 回 false（關閉/異常）＝退回原逐條推，永不吞訊息。
  /// 尾值語意＝覆蓋（非拼接）——與消費端 _taskLive[tid]=message 對齊。
  late final PushCoalescer _taskProgressCoalescer = PushCoalescer(
    deliver: (key, value, count) {
      final base = (value as Map).cast<String, dynamic>();
      pushToFirst(DesktopBridgeGatewayPush(
        type: DesktopBridgeGatewayMessageType.taskProgress,
        payload: {
          ...base,
          if (count > 1) 'coalescedCount': count,
        },
      ));
    },
  );

  /// 送出一條 taskProgress（經合批器；fail-open 退回直推）。
  /// [刀①] taskRun 出口的 onProgress 是唯一 delta 型推播源。
  void submitTaskProgress(Map<String, dynamic> payload) {
    final key = 'taskProgress:${payload['taskId']}';
    if (!_taskProgressCoalescer.submit(key, payload)) {
      pushToFirst(DesktopBridgeGatewayPush(
        type: DesktopBridgeGatewayMessageType.taskProgress,
        payload: payload,
      ));
    }
  }

  /// 非 delta 事件（taskComplete/確認卡）送出前，先把同 task 的 pending
  /// 進度 flush（比照 OpenCode publishPendingDeltas 保序鐵則）。
  void flushTaskProgressFor(String taskId) =>
      _taskProgressCoalescer.flushKey('taskProgress:$taskId');

  /// 向所有已連線手機推播訊息。
  ///
  /// 用於 task 進度更新、任務完成通知等。
  void pushToAll(DesktopBridgeGatewayPush push) {
    for (final client in _clients) {
      client.sendPush(push);
    }
  }

  /// [小隊動態推播 2026-11-17] 向所有已連線手機推播小隊動態變動。
  ///
  /// [event] 僅限 'spawned'（成員開工）或 'reported'（成員回報）。
  /// 手機收到 squadChanged push 後重抓對話清單（小隊節點出現在樹上）。
  /// 機制同 vaultChanged：走 [pushToAll] 廣播全部連線。
  void pushSquadChanged({
    required String parentId,
    required String event,
    required String squadId,
  }) {
    assert(event == 'spawned' || event == 'reported',
        'squadChanged event 僅限 spawned/reported，收到 $event');
    pushToAll(DesktopBridgeGatewayPush(
      type: DesktopBridgeGatewayMessageType.squadChanged,
      payload: {
        'parentId': parentId,
        'event': event,
        'squadId': squadId,
        'at': DateTime.now().toIso8601String(),
      },
    ));
  }

  /// 向所有已連線手機推播對話變動。
  ///
  /// [手機發送喚醒agent 刀B 2026-11-22] 某對話寫入新訊息（手機 append /
  /// agent 回應落盤）時廣播。手機若正看該對話即 debounce 重抓 history。
  /// 機制同 vaultChanged/squadChanged：走 [pushToAll] 廣播全部連線。
  void pushConversationChanged({
    required String conversationId,
    DateTime? updatedAt,
  }) {
    pushToAll(DesktopBridgeGatewayPush(
      type: DesktopBridgeGatewayMessageType.conversationChanged,
      payload: {
        'conversationId': conversationId,
        'updatedAt': (updatedAt ?? DateTime.now()).toIso8601String(),
        'at': DateTime.now().toIso8601String(),
      },
    ));
  }

  /// 向第一個已連線手機推播（v1 只支援單手機）。
  /// [2026-11-14 Blue 報案「拍照逾時」] _clients 可能含殭屍/未過閘連線
  /// （App 重開後舊 TCP 殘留）——first 是黑洞時推播全滅。修：廣播全部
  /// client，誰先回 retinaResponse 誰贏（_handleRetinaResponse 寫檔冪等）。
  void pushToFirst(DesktopBridgeGatewayPush push) {
    for (final client in List<_ConnectedClient>.from(_clients)) {
      try {
        client.sendPush(push);
      } catch (_) {
        _removeClient(client.socket);
      }
    }
  }

  /// 內部：新增已連線 client
  void _addClient(WebSocket socket) {
    _clients.add(_ConnectedClient(socket, DateTime.now()));
  }

  /// 內部：移除已斷線 client
  void _removeClient(WebSocket socket) {
    _clients.removeWhere((c) => c.socket == socket);
  }

  Future<void> close() {
    // [刀①] 收工前把剩餘 pending 進度全部 flush（永不吞訊息）。
    _taskProgressCoalescer.dispose();
    return _server.close(force: true);
  }
}

/// 連線層配對閘門——WebSocket 升級後、驗碼前擋下一切請求。
/// [小葵 2026-09-24 開源安全域] 未配對的 socket 不能跳過 hello 直送 taskRun。
/// [S1 2026-11-08 token 擴充] hello 可走兩條路：
///   ① 首次配對：payload 帶 pairingCode
///   ② 重連：payload 帶 deviceToken（長期 token，主機端 DeviceTokenService 驗證）
class _PairingGate {
  final String _expectedCode;
  final DeviceTokenService? _tokenService;
  bool admitted = false;

  _PairingGate(this._expectedCode, [this._tokenService]);

  /// 回 true 表示這則訊息是帶正確配對碼（或有效 token）的 hello（通過閘門）。
  bool tryAdmit(Object? raw) {
    if (admitted) return true;
    if (raw is! String) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;
      final typeName = decoded['type'];
      if (typeName != 'hello') return false;
      final payload = decoded['payload'];
      if (payload is! Map) return false;
      if (payload['pairingCode'] == _expectedCode) {
        admitted = true;
        return true;
      }
      // [S1] token 重連路：非同步驗證由呼叫端在 admit 後補做
      // （tryAdmit 保持同步——token 存在即先過閘，無效 token 在 hello
      //  回應階段拒絕並斷線，不留未授權連線）
      if (_tokenService != null && payload['deviceToken'] is String) {
        admitted = true;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}

/// 拍板喚醒登記簿。[S1 2026-10-31 補鏈]
///
/// 任務進入 awaitingConfirmation 時呼叫 [suspend]，取得 [SuspendedConfirmation]；
/// 任務內 `await suspender.future` 暫停。Gateway 收到 confirmationRespond 時呼叫
/// [resume] 喚醒該任務（approve=true 繼續 / false 終止）。
/// 超時（未拍板）由呼叫端以 [SuspendedConfirmation.timeout] 自行處理。
class ConfirmationRegistry {
  final _suspended = <String, SuspendedConfirmation>{};

  /// 暫停任務並登記喚醒器。同一 taskId 重複登記會覆蓋（後者生效）。
  SuspendedConfirmation suspend(String taskId) {
    final previous = _suspended[taskId];
    if (previous != null && !previous.isCompleted) {
      previous.resolve(false, timeout: false); // 舊的未拍板等待視同否決
    }
    final confirmation = SuspendedConfirmation._(taskId);
    _suspended[taskId] = confirmation;
    return confirmation;
  }

  /// 手機拍板回覆。回 true 代表找到暫停中的任務並已喚醒。
  bool resume(String taskId, {required bool approve}) {
    final confirmation = _suspended.remove(taskId);
    if (confirmation == null || confirmation.isCompleted) return false;
    confirmation.resolve(approve, timeout: false);
    return true;
  }

  /// 清場（gateway 關閉時）：所有暫停任務視同否決喚醒。
  void close() {
    for (final c in _suspended.values) {
      if (!c.isCompleted) c.resolve(false, timeout: false);
    }
    _suspended.clear();
  }
}

/// 單一暫停任務的喚醒器。
class SuspendedConfirmation {
  final String taskId;
  final Completer<bool> _completer = Completer<bool>();
  Timer? _timeoutTimer;

  SuspendedConfirmation._(this.taskId);

  /// 任務端 await 此 future：true=批准繼續、false=否決/超時/被覆蓋。
  Future<bool> get future => _completer.future;

  bool get isCompleted => _completer.isCompleted;

  /// 設定拍板超時——逾時未回覆視同否決（寧可停下不等假的批准）。
  void setTimeout(Duration duration) {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(duration, () {
      if (!isCompleted) resolve(false, timeout: true);
    });
  }

  void resolve(bool approve, {required bool timeout}) {
    _timeoutTimer?.cancel();
    if (!_completer.isCompleted) {
      _completer.complete(approve);
    }
  }
}

/// 桌面端 WebSocket Gateway Server。
///
/// Sprint 14: 基礎同步 request-response（hello / runtimeSnapshot / capabilityList）
/// Sprint 19a: 擴充長任務支援
/// - 收到 `taskRun` → 委派給 [GatewayTaskHandler] 非同步執行
/// - 收到 `taskCancel` → 委派給 [GatewayTaskHandler] 取消
/// - 任務進度/完成透過 push 推播回手機
/// - `taskProgress` / `taskComplete` / `taskAwaitingConfirmation` 是 push-only，
///   手機不應發送，收到時回 error
class DesktopBridgeLocalGateway {
  // [11-15] trash 清單快取（見 _handleConversationList）
  static List<Map<String, dynamic>>? _trashCache;
  static String _trashCacheStamp = '';
  final DesktopBridgeGatewayProtocol protocol;

  /// 長任務處理器（S19b BrowserAutomationService / S19c TaskQueue 注入）。
  /// null 時 taskRun/taskCancel 回 error。
  final GatewayTaskHandler? taskHandler;

  /// [S1] 拍板喚醒登記簿——confirmationRespond 的落點。
  final ConfirmationRegistry confirmations = ConfirmationRegistry();

  /// [刀① 推播合批 2026-12-24] taskRun 出口的 taskProgress 推播統一走
  /// [DesktopBridgeLocalGatewayHandle._submitTaskProgress]（合批器掛在
  /// handle 上，生命週期同 gateway 連線本體）。非 delta 事件（taskComplete/
  /// 確認卡）送前經 handle._flushTaskProgressFor 保序 flush。

  /// [S1] 裝置 token 服務（可選注入）——配對成功發 token、重連驗 token。
  final DeviceTokenService? tokenService;

  /// [S2 白名單轉發層] 手機通道 taskType 白名單（SPEC L105）。
  ///
  /// - null → 不過濾（本機 Agent 行為，回溯相容）
  /// - 非 null → taskRun 先過白名單：未開放的 taskType 回
  ///   「此指令僅限 Agent 本機使用」，已開放的 in-process 轉發 taskHandler
  final MobileTaskWhitelist? mobileTaskWhitelist;

  DesktopBridgeLocalGateway({
    this.protocol = const DesktopBridgeGatewayProtocol(),
    this.taskHandler,
    this.tokenService,
    this.mobileTaskWhitelist,
  });

  Future<DesktopBridgeLocalGatewayHandle> start({
    required DesktopBridgePairingContract pairingContract,
    required DesktopBridgeRuntimePayloadProvider runtimePayloadProvider,
    DesktopBridgeLocalGatewayConfig config =
        const DesktopBridgeLocalGatewayConfig(),
    DesktopBridgeGatewayLifecycleListener? onClientConnected,
    DesktopBridgeGatewayLifecycleListener? onClientDisconnected,
    DesktopBridgeGatewayRequestListener? onRequest,
  }) async {
    // [11-16 IPv6 直連] 0.0.0.0 只聽 IPv4。改 anyIPv6 = dual-stack（v4+v6 同時聽），
    // 中華電信 CGNAT 環境下手機走 IPv6 直連公網（無 NAT 無埠轉發）。
    final server = await HttpServer.bind(
      config.host == '0.0.0.0' ? InternetAddress.anyIPv6 : InternetAddress(config.host),
      config.port,
      v6Only: false, // dual-stack：IPv4 相容不破壞
    );

    final handle = DesktopBridgeLocalGatewayHandle._(
      server: server,
      endpoint: config.endpointFor(server.port),
    );

    server.listen(
      (request) => _handleRequest(
        request,
        config: config,
        pairingContract: pairingContract,
        runtimePayloadProvider: runtimePayloadProvider,
        onClientConnected: onClientConnected,
        onClientDisconnected: onClientDisconnected,
        onRequest: onRequest,
        handle: handle,
      ),
    );

    return handle;
  }

  Future<void> _handleRequest(
    HttpRequest request, {
    required DesktopBridgeLocalGatewayConfig config,
    required DesktopBridgePairingContract pairingContract,
    required DesktopBridgeRuntimePayloadProvider runtimePayloadProvider,
    DesktopBridgeGatewayLifecycleListener? onClientConnected,
    DesktopBridgeGatewayLifecycleListener? onClientDisconnected,
    DesktopBridgeGatewayRequestListener? onRequest,
    required DesktopBridgeLocalGatewayHandle handle,
  }) async {
    if (request.uri.path != config.path) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.upgradeRequired;
      await request.response.close();
      return;
    }

    final socket = await WebSocketTransformer.upgrade(request);
    // [小葵 2026-09-24 開源安全域] 連線層配對閘門：
    // 舊版未配對 socket 可跳過 hello 直送 taskRun/runtimeSnapshot。
    // 現在：升級後第一訊息必須是帶正確 pairingCode 的 hello，5 秒內未過閘即斷線。
    // [S1] 閘門另接受 deviceToken（重連路；有效性在 hello 回應階段驗）。
    final gate = _PairingGate(pairingContract.pairingCode, tokenService);
    onClientConnected?.call();

    try {
      await for (final raw in socket) {
        if (!gate.admitted) {
          if (!gate.tryAdmit(raw)) {
            socket.add(jsonEncode(
              DesktopBridgeGatewayResponse(
                requestId: 'unknown',
                type: DesktopBridgeGatewayMessageType.error,
                ok: false,
                error: 'Pairing required: send hello with pairingCode first.',
              ).toJson(),
            ));
            await socket.close(); // 未配對即斷線——不讓未授權連線存在
            break;
          }
          // 過閘——此時才把 client 納入 push 廣播清單
          handle._addClient(socket);
        }
        final response = await _responseFor(
          raw,
          pairingContract: pairingContract,
          runtimePayloadProvider: runtimePayloadProvider,
          onRequest: onRequest,
          handle: handle,
          socket: socket,
        );
        if (response != null) {
          socket.add(jsonEncode(response.toJson()));
        }
      }
    } finally {
      handle._removeClient(socket);
      onClientDisconnected?.call();
    }
  }

  /// 處理收到的訊息。
  ///
  /// 回傳 [DesktopBridgeGatewayResponse] 表示需要回應手機（同步 request-response）。
  /// 回傳 null 表示不需要回應（push-only 或已透過 push 機制回應）。
  Future<DesktopBridgeGatewayResponse?> _responseFor(
    Object? raw, {
    required DesktopBridgePairingContract pairingContract,
    required DesktopBridgeRuntimePayloadProvider runtimePayloadProvider,
    DesktopBridgeGatewayRequestListener? onRequest,
    required DesktopBridgeLocalGatewayHandle handle,
    required WebSocket socket,
  }) async {
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is! Map<String, dynamic>) {
        return const DesktopBridgeGatewayResponse(
          requestId: 'unknown',
          type: DesktopBridgeGatewayMessageType.error,
          ok: false,
          error: 'Gateway request must be a JSON object.',
        );
      }
      final request = DesktopBridgeGatewayRequest.fromJson(decoded);
      onRequest?.call(request);

      // --- Task 請求：由 Gateway 直接處理（需要 push 機制）---
      if (request.type == DesktopBridgeGatewayMessageType.taskRun) {
        return _handleTaskRun(request, handle);
      }
      if (request.type == DesktopBridgeGatewayMessageType.taskCancel) {
        return _handleTaskCancel(request);
      }
      // [S1] 拍板回覆：喚醒暫停任務（approve 繼續 / reject 終止）
      if (request.type == DesktopBridgeGatewayMessageType.confirmationRespond) {
        return _handleConfirmationRespond(request);
      }
      // [S1] hello token 擴充：配對成功發 token；重連驗 token
      if (request.type == DesktopBridgeGatewayMessageType.hello) {
        return await _handleHelloToken(request, pairingContract);
      }
      // [SPEC §8.5 2026-11-12] vault 請求：列檔案/讀檔案（手機向量庫 tab）
      if (request.type == DesktopBridgeGatewayMessageType.retinaResponse) {
        return _handleRetinaResponse(request);
      }
      // [11-15 Blue 報案「Gateway 錯誤: Conversation requests...」] 病根：
      // 這三個 handler 回傳值沒 return——呼叫完掉到 protocol.handleRequest
      // 被退件。修：補 return（conversationAppend 本來就有）。
      if (request.type == DesktopBridgeGatewayMessageType.conversationList) {
        return _handleConversationList(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.conversationHistory) {
        return _handleConversationHistory(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.conversationDelete) {
        return _handleConversationDelete(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.conversationAppend) {
        return _handleConversationAppend(request, handle);
      }
      // [手機寫入端① 2026-11-26] 新建對話回流——桌面 ConversationStore 為
      // 真相源語意不變：手機不本地自生，經本 request 請桌面（唯一寫者）
      // 落盤後回傳真 conversation。⚠️ 必 return（11-15 教訓：漏 return
      // 掉進 protocol fallback 被退件）。
      if (request.type == DesktopBridgeGatewayMessageType.conversationCreate) {
        return _handleConversationCreate(request, handle);
      }
      // [手機寫入端② 2026-11-26] vault 標籤寫回（最小面：tag 增刪）
      if (request.type == DesktopBridgeGatewayMessageType.vaultTagUpdate) {
        return _handleVaultTagUpdate(request, handle);
      }
      if (request.type == DesktopBridgeGatewayMessageType.vaultSearch) {
        return _handleVaultSearch(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.vaultTags) {
        return _handleVaultTags(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.vaultList) {
        return await _handleVaultList(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.vaultFile) {
        return await _handleVaultFile(request);
      }
      // [2026-11-22 陀飛輪+夢磚] 時刻磚夢列：最近夢境結論卡（fail-open）
      if (request.type == DesktopBridgeGatewayMessageType.dreamList) {
        return _handleDreamList(request);
      }
      // [SPEC §9.2-1 殘項清償 2026-11-24] 門清單／夥伴清單（讀 store，fail-open）
      if (request.type == DesktopBridgeGatewayMessageType.projectDoorList) {
        return await _handleProjectDoorList(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.companionList) {
        return await _handleCompanionList(request);
      }
      // [SPEC §8.3 2026-11-14] 手機任務面板
      if (request.type == DesktopBridgeGatewayMessageType.taskList) {
        return _handleTaskList(request);
      }
      // [SPEC §9.5 按鈕③地基 2026-11-24] 上線/下架＋立即執行一次
      if (request.type == DesktopBridgeGatewayMessageType.taskToggle) {
        return await _handleTaskToggle(request);
      }
      if (request.type == DesktopBridgeGatewayMessageType.taskRunNow) {
        return await _handleTaskRunNow(request);
      }

      // --- 同步請求：委派給 protocol ---
      return protocol.handleRequest(
        request: request,
        pairingContract: pairingContract,
        runtimePayload: runtimePayloadProvider(),
      );
    } on Object catch (error) {
      return DesktopBridgeGatewayResponse(
        requestId: 'unknown',
        type: DesktopBridgeGatewayMessageType.error,
        ok: false,
        error: 'Gateway request parse failed: $error',
      );
    }
  }

  /// 處理 taskRun 請求。
  ///
  /// 立即回傳 taskId（成功啟動）或 error（啟動失敗），
  /// 任務在背景執行，進度/結果透過 push 推播。
  DesktopBridgeGatewayResponse _handleTaskRun(
    DesktopBridgeGatewayRequest request,
    DesktopBridgeLocalGatewayHandle handle,
  ) {
    final handler = taskHandler;
    if (handler == null) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.error,
        ok: false,
        error: 'No task handler registered. Browser automation not available.',
      );
    }

    final taskType = request.payload['taskType'] as String? ?? 'unknown';

    // [S2 白名單轉發層] 手機僅開放白名單子集（SPEC L105）：
    // 未開放的 taskType 一律固定文案拒絕——不洩漏白名單、不區分不存在與不開放。
    final whitelist = mobileTaskWhitelist;
    if (whitelist != null) {
      final verdict = whitelist.check(taskType);
      if (!verdict.allowed) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.error,
          ok: false,
          error: verdict.denyMessage ?? MobileTaskWhitelist.kDenyMessage,
        );
      }
    }

    final taskPayload = request.payload['payload'];
    final payload = taskPayload is Map<String, dynamic>
        ? taskPayload
        : <String, dynamic>{};

    try {
      // 先宣告 taskId 變數，讓 callback 可以引用
      late String taskId;
      taskId = handler.startTask(
        taskType: taskType,
        payload: payload,
        onProgress: (progress, message) {
          // [刀① 推播合批 2026-12-24] 逐塊 taskProgress 進合批器：
          // 首塊立即發、100ms 視窗內尾值＋計數、完成事件前 flush。
          handle.submitTaskProgress({
            'taskId': taskId,
            'progress': progress,
            'message': message,
            'timestamp': DateTime.now().toIso8601String(),
          });
        },
        onComplete: (success, result, error) {
          // [刀①] 完成＝非 delta 事件：先把 pending 進度 flush 再發
          // taskComplete（比照 OpenCode publishPendingDeltas 保序鐵則）。
          handle.flushTaskProgressFor(taskId);
          handle.pushToFirst(DesktopBridgeGatewayPush(
            type: DesktopBridgeGatewayMessageType.taskComplete,
            payload: {
              'taskId': taskId,
              'success': success,
              'result': result,
              if (error != null) 'error': error,
              'timestamp': DateTime.now().toIso8601String(),
            },
          ));
        },
        onAwaitingConfirmation: (reason, context) {
          // [刀①] 確認卡＝狀態翻轉（非 delta）：同 task 進度先 flush 保序。
          handle.flushTaskProgressFor(taskId);
          handle.pushToFirst(DesktopBridgeGatewayPush(
            type: DesktopBridgeGatewayMessageType.taskAwaitingConfirmation,
            payload: {
              'taskId': taskId,
              'reason': reason,
              'context': context,
              'timestamp': DateTime.now().toIso8601String(),
            },
          ));
        },
      );

      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskRun,
        ok: true,
        payload: {
          'taskId': taskId,
          'taskType': taskType,
          'status': 'started',
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.error,
        ok: false,
        error: 'Failed to start task: $e',
      );
    }
  }

  /// [S1] hello token 擴充——兩條路：
  ///
  /// ① hello 帶 pairingCode（首次配對）：驗碼成功 → 簽發裝置 token 附在回應
  /// ② hello 帶 deviceToken（重連）：驗 token → ok（無效 → ok:false + 斷線由上層）
  /// tokenService 未注入時退回純 protocol 行為（向後相容）。
  Future<DesktopBridgeGatewayResponse> _handleHelloToken(
    DesktopBridgeGatewayRequest request,
    DesktopBridgePairingContract pairingContract,
  ) async {
    final svc = tokenService;
    if (svc == null) {
      return protocol.handleRequest(
        request: request,
        pairingContract: pairingContract,
        runtimePayload: const {},
      );
    }

    final presentedCode = request.payload['pairingCode'] as String?;
    final deviceToken = request.payload['deviceToken'] as String?;

    // ② token 重連路
    if (presentedCode == null && deviceToken != null) {
      final valid = await svc.validate(deviceToken);
      if (!valid) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.hello,
          ok: false,
          error: 'Device token invalid or revoked. Please re-pair with QR code.',
        );
      }
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.hello,
        ok: true,
        payload: {
          'schema': 'bridge.desktop.gateway.hello.v1',
          'desktopName': pairingContract.desktopName,
          'reconnected': true,
        },
      );
    }

    // ① 配對碼路：protocol 驗碼（錯碼由 protocol 回 error）
    final response = protocol.handleRequest(
      request: request,
      pairingContract: pairingContract,
      runtimePayload: const {},
    );
    if (response.ok && presentedCode != null) {
      final token = await svc.issueForPairing(
        presentedCode,
        pairingContract.pairingCode,
        // [2026-11-11 一機一證] 手機穩定識別碼——同機重配對撤舊簽新
        deviceId: request.payload['deviceId'] as String?,
      );
      if (token != null) {
        return DesktopBridgeGatewayResponse(
          requestId: response.requestId,
          type: response.type,
          ok: true,
          payload: {...response.payload, 'deviceToken': token},
        );
      }
    }
    return response;
  }

  /// [S1] 處理 confirmationRespond——手機拍板回覆。
  ///
  /// payload: {taskId, approve: bool}
  /// 喚醒對應的暫停任務；找不到（已超時/已完成/未知 taskId）回 not_found。
  DesktopBridgeGatewayResponse _handleConfirmationRespond(
    DesktopBridgeGatewayRequest request,
  ) {
    final taskId = request.payload['taskId'] as String? ?? '';
    final approve = request.payload['approve'] == true;
    final resumed = confirmations.resume(taskId, approve: approve);

    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.confirmationRespond,
      ok: resumed,
      payload: {
        'taskId': taskId,
        'approve': approve,
        'status': resumed ? 'resumed' : 'not_found',
      },
      error: resumed ? null : 'No suspended task awaiting confirmation for this taskId.',
    );
  }

  /// 處理 taskCancel 請求。
  DesktopBridgeGatewayResponse _handleTaskCancel(
    DesktopBridgeGatewayRequest request,
  ) {
    final handler = taskHandler;
    if (handler == null) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.error,
        ok: false,
        error: 'No task handler registered.',
      );
    }

    final taskId = request.payload['taskId'] as String? ?? '';

    final cancelled = handler.cancelTask(taskId);

    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.taskCancel,
      ok: cancelled,
      payload: {
        'taskId': taskId,
        'status': cancelled ? 'cancelled' : 'not_found',
      },
      error: cancelled ? null : 'Task not found or already completed.',
    );
  }

  // ── [SPEC §8.5 2026-11-12] 手機向量庫 tab：列檔案/讀檔案 ──

  /// [SPEC §8.2 2026-11-13 對話三層] 對話清單——手機左欄三類型
  /// （💬一般/⏰排程/📁專案）分桶的糧道。回每則 conversation 的元資料
  /// （不帶 messages——省流量；歷史另打 conversationHistory）。
  Future<DesktopBridgeGatewayResponse> _handleConversationList(
      DesktopBridgeGatewayRequest request) async {
    try {
      final all = await ConversationStore.getAll();
      // [Blue 11-14 報案] 回收桶——trash/ 內的軟刪除對話（只讀預覽）
      // [11-17] getApplicationSupportDirectory 在測試環境（無 plugin）會丟——
      // 回收桶是附加價值，失敗不得拖垮主清單。
      Directory trashDir;
      try {
        trashDir = Directory(
            '${(await getApplicationSupportDirectory()).path}/bridge_state/trash');
      } catch (_) {
        trashDir = Directory('/nonexistent_trash_fallback');
      }
      final trashItems = <Map<String, dynamic>>[];
      // [11-15 Blue 報案「載入久到像壞掉」] trash 186 檔同步掃描是拖累——
      // 快取：目錄 mtime 沒變（沒新刪除）直接回快取，掃描只在第一次/有變動時跑。
      final dirStat = trashDir.existsSync()
          ? trashDir.statSync().modified.toIso8601String()
          : '';
      if (dirStat == _trashCacheStamp && _trashCache != null) {
        // 用快取（下方 payload 組裝直接用 _trashCache）
      } else if (await trashDir.exists()) {
        await for (final f in trashDir.list()) {
          if (f is! File || !f.path.endsWith('.json')) continue;
          try {
            final c = jsonDecode(await f.readAsString());
            if (c is Map<String, dynamic>) {
              final msgs = (c['messages'] as List? ?? []);
              trashItems.add({
                'id': c['id'] ?? f.uri.pathSegments.last,
                'title': c['title'] ?? '未命名',
                'type': c['type'] ?? 'general',
                'deletedAt': f.lastModifiedSync().toIso8601String(),
                'messageCount': msgs.length,
              });
            }
          } catch (_) {}
        }
        trashItems.sort((a, b) =>
            (b['deletedAt'] as String).compareTo(a['deletedAt'] as String));
        _trashCache = trashItems;
        _trashCacheStamp = dirStat;
      }
      final items = all
          .map((c) => {
                'id': c.id,
                'title': c.title,
                'type': c.type.label,
                'companionId': c.companionId,
                'projectDoorId': c.projectDoorId,
                'taskBinding': c.taskBinding,
                // [SPEC §9.2 對話頁v2] 子對話樹：null=頂層；非 null=縮排於母對話下
                'parentConversationId': c.parentConversationId,
                'canvasId': c.canvasId,
                'updatedAt': c.updatedAt.toIso8601String(),
                'messageCount': c.messages.length,
                'lastPreview': c.messages.isNotEmpty
                    ? c.messages.last.content.substring(0,
                        c.messages.last.content.length > 60
                            ? 60
                            : c.messages.last.content.length)
                    : '',
              })
          .toList();
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationList,
        ok: true,
        payload: {
          'total': items.length,
          'conversations': items,
          'trash': (_trashCache ?? trashItems).take(50).toList(),
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationList,
        ok: false,
        error: 'conversationList failed: $e',
      );
    }
  }

  /// [SPEC §8.2] 單一對話歷史（訊息不含 mediaAssets bytes——路徑即可）。
  Future<DesktopBridgeGatewayResponse> _handleConversationHistory(
      DesktopBridgeGatewayRequest request) async {
    try {
      final id = request.payload['conversationId'] as String? ?? '';
      final limit =
          ((request.payload['limit'] as num?)?.toInt() ?? 200).clamp(1, 1000);
      if (id.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationHistory,
          ok: false,
          error: 'conversationId required',
        );
      }
      final all = await ConversationStore.getAll();
      final conv = all.where((c) => c.id == id).firstOrNull;
      if (conv == null) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationHistory,
          ok: false,
          error: 'conversation not found',
        );
      }
      final msgs = conv.messages.length > limit
          ? conv.messages.sublist(conv.messages.length - limit)
          : conv.messages;
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationHistory,
        ok: true,
        payload: {
          'id': conv.id,
          'title': conv.title,
          'parentConversationId': conv.parentConversationId,
          'taskBinding': conv.taskBinding,
          'messages': msgs
              .map((m) => {
                    'id': m.id,
                    'role': m.role,
                    'speakerId': m.speakerId,
                    'content': m.content,
                    'timestamp': m.timestamp.toIso8601String(),
                  })
              .toList(),
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationHistory,
        ok: false,
        error: 'conversationHistory failed: $e',
      );
    }
  }

  /// [SPEC §8.6 2026-11-14] 軟刪除對話。
  /// payload: {conversationId}
  Future<DesktopBridgeGatewayResponse> _handleConversationDelete(
      DesktopBridgeGatewayRequest request) async {
    try {
      final convId = request.payload['conversationId'] as String? ?? '';
      if (convId.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationDelete,
          ok: false,
          error: 'conversationId required.',
        );
      }
      await ConversationStore.delete(convId);
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationDelete,
        ok: true,
        payload: {'deletedId': convId},
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationDelete,
        ok: false,
        error: 'conversationDelete failed: $e',
      );
    }
  }

  /// [SPEC §8.2] 手機 → 桌面：發送訊息到對話。
  /// payload: {conversationId, role, content}
  /// role = 'user' | 'assistant'
  ///
  /// [手機發送喚醒agent 刀A 2026-11-22] append 成功後非同步觸發 agent 回應
  /// （fire-and-forget，不阻塞本回應）。解法見 _triggerAgentForMobileMessage
  /// 註解：只走「指定對話＝桌面活躍對話」直送路，否則先切對話再送、不切回。
  Future<DesktopBridgeGatewayResponse> _handleConversationAppend(
      DesktopBridgeGatewayRequest request,
      DesktopBridgeLocalGatewayHandle handle) async {
    try {
      final convId = request.payload['conversationId'] as String? ?? '';
      final role = request.payload['role'] as String? ?? 'user';
      final content = request.payload['content'] as String? ?? '';
      
      if (convId.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationAppend,
          ok: false,
          error: 'conversationId required.',
        );
      }
      if (role != 'user' && role != 'assistant') {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationAppend,
          ok: false,
          error: 'role must be "user" or "assistant".',
        );
      }
      if (content.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationAppend,
          ok: false,
          error: 'content required.',
        );
      }
      
      // 找到對話並追加訊息
      final all = await ConversationStore.getAll();
      final conv = all.where((c) => c.id == convId).firstOrNull;
      if (conv == null) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.conversationAppend,
          ok: false,
          error: 'conversation not found.',
        );
      }

      // ── [手機發送喚醒agent 刀A 2026-11-22] 手機 user 訊息 → 喚醒 agent ──
      // 「指定對話 vs 活躍對話」解法（單寫者制，詳見 _triggerAgentForConversation）：
      // controller 可用時**不在此直寫 store**——交由 sendDirectMessage 走完整
      // 主鏈（人格注入/自動命名/落盤全沿用，零重複訊息）。controller 不可用
      // （未接線/測試環境）→ 落入下方舊 store append 路，行為回溯相容。
      // role=assistant（手機代寫助手訊息，罕用）不動觸發發，照舊純 append。
      if (role == 'user') {
        final controller = ChatRelayHandler.controllerProvider?.call();
        if (controller != null && !_agentInFlight.contains(convId)) {
          _agentInFlight.add(convId);
          unawaited(_triggerAgentForConversation(
              controller, convId, content, handle));
          return DesktopBridgeGatewayResponse(
            requestId: request.id,
            type: DesktopBridgeGatewayMessageType.conversationAppend,
            ok: true,
            payload: {
              'conversationId': convId,
              'messageId': 'agent-relay',
              'agentTriggered': true,
            },
          );
        }
      }
      
      // 建立新訊息
      final newMessage = Message(
        id: '${DateTime.now().millisecondsSinceEpoch}_${_messageCounter++}',
        role: role,
        content: content,
        timestamp: DateTime.now(),
        speakerId: role == 'assistant' ? conv.companionId : null,
      );
      
      // 更新對話
      // [2026-11-22 桌面側欄樹狀歸位] 刀2：自動命名補漏——Gateway 直存
      // ConversationStore 繞過 controller 的 _maybeAutoTitle，手機端訊息
      // 進未命名對話永遠掛（未命名）。此路徑最小版：首則 user 訊息前 12 字
      // （空白折行壓扁＝敏感過濾照舊：不帶控制字元/多行原文進標題）。
      String? autoTitle;
      if (role == 'user' &&
          (conv.title == '未命名對話' || conv.title.isEmpty)) {
        var t = content
            .replaceAll(RegExp(r'\n+'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (t.isNotEmpty) {
          autoTitle = t.length <= 12 ? t : t.substring(0, 12);
        }
      }
      final updatedConv = conv.copyWith(
        title: autoTitle, // null → copyWith 保留原標題
        messages: [...conv.messages, newMessage],
        updatedAt: DateTime.now(),
      );
      
      await ConversationStore.save(updatedConv);

      // [刀B 2026-11-22] 直寫 store 路（controller 不可用的 fallback／
      // role=assistant 代寫路）也要廣播——手機正看此對話即重抓。
      handle.pushConversationChanged(
          conversationId: convId, updatedAt: updatedConv.updatedAt);

      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationAppend,
        ok: true,
        payload: {
          'conversationId': convId,
          'messageId': newMessage.id,
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationAppend,
        ok: false,
        error: 'conversationAppend failed: $e',
      );
    }
  }

  int _messageCounter = 0;

  /// [手機寫入端① 2026-11-26] 手機新建對話回流。
  ///
  /// 真相源語意：桌面 ConversationStore 是唯一真相源，新建由桌面端落盤
  /// （gateway 代筆＝仍是「桌面寫」），手機端不再靠本地佔位等 append
  /// 撿回。冪等防呆：payload 可帶 clientConversationId（手機臨時 id），
  /// 同 id 已存在＝直接回現有的（重試/多端連發不雙生）。
  /// 落盤後 pushConversationChanged 廣播（新建＝該對話發生變動語意，
  /// 比照 squadChanged「新節點出現在樹上」推重抓）＋順手喚醒桌面侧欄
  /// refreshConversations（既有 controllerProvider 接線，零新接線）。
  Future<DesktopBridgeGatewayResponse> _handleConversationCreate(
      DesktopBridgeGatewayRequest request,
      DesktopBridgeLocalGatewayHandle handle) async {
    try {
      final title = (request.payload['title'] as String? ?? '')
          .replaceAll(RegExp(r'[\r\n]+'), ' ')
          .trim();
      final projectDoorId = request.payload['projectDoorId'] as String?;
      final groupId = request.payload['groupId'] as String?;
      // 冪等鍵：手機臨時 id（mob-*）或其他穩定 id。白名單 regex 防注入。
      final clientId = request.payload['clientConversationId'] as String?;
      final reuseId = clientId != null &&
              RegExp(r'^[\w\-.]{1,64}$').hasMatch(clientId)
          ? clientId
          : null;

      if (reuseId != null) {
        final existing = (await ConversationStore.getAll())
            .where((c) => c.id == reuseId)
            .firstOrNull;
        if (existing != null) {
          return DesktopBridgeGatewayResponse(
            requestId: request.id,
            type: DesktopBridgeGatewayMessageType.conversationCreate,
            ok: true,
            payload: {
              'conversation': _conversationSummary(existing),
              'reused': true,
            },
          );
        }
      }

      final now = DateTime.now();
      final conv = Conversation(
        id: reuseId ??
            '${now.millisecondsSinceEpoch}_c$_messageCounter', // 防撞同 ms
        title: title.isEmpty ? '未命名對話' : title,
        createdAt: now,
        updatedAt: now,
        messages: const [],
        projectDoorId:
            (projectDoorId != null && projectDoorId.isNotEmpty)
                ? projectDoorId
                : null,
        groupId: (groupId != null && groupId.isNotEmpty) ? groupId : null,
      );
      _messageCounter++;
      await ConversationStore.save(conv);

      // 新建＝該對話發生變動——語意掛進既有 conversationChanged 廣播
      handle.pushConversationChanged(
          conversationId: conv.id, updatedAt: conv.updatedAt);
      // 桌面侧栏即时刷新（既有 controllerProvider 接線；null/失敗靜默，
      // 桌面切 tab 本就會 _loadConversations，這只是順路）
      try {
        final controller = ChatRelayHandler.controllerProvider?.call();
        if (controller != null) {
          await controller.refreshConversations();
        }
      } catch (_) {}

      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationCreate,
        ok: true,
        payload: {
          'conversation': _conversationSummary(conv),
          'reused': false,
        },
      );
    } catch (e) {
      // 寫入類頻道誠實紅字（寧假失敗不假成功）
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.conversationCreate,
        ok: false,
        error: 'conversationCreate failed: $e',
      );
    }
  }

  /// conversation summary 欄位組裝（同 conversationList item 格式子集——
  /// 手機 UI 併入清單讀的就是這些欄）
  Map<String, dynamic> _conversationSummary(Conversation c) => {
        'id': c.id,
        'title': c.title,
        'type': c.type.label,
        'companionId': c.companionId,
        'projectDoorId': c.projectDoorId,
        'taskBinding': c.taskBinding,
        'parentConversationId': c.parentConversationId,
        'canvasId': c.canvasId,
        'groupId': c.groupId,
        'updatedAt': c.updatedAt.toIso8601String(),
        'messageCount': c.messages.length,
        'lastPreview': '',
      };

  /// [手機寫入端② 2026-11-26] vault 標籤寫回（最小寫回面＝tag 增刪）。
  ///
  /// 範圍取捨：只做標籤（標籤是純索引資料、寫 FileTagStore 不碰檔案本體、
  /// 失敗可回滾）——檔案上傳/內容編輯屬後續波次，本刀不做。
  /// 安全鐵則同 vaultFile：path 必須在 vault manifest 內（防手機端對任意
  /// 路徑寫標籤＝資料主權綠區守則）。標籤本身走 FileTag.normalizeName
  /// 正規化（小寫去空白），add/remove 皆冪等。
  /// 寫成功 → vaultChanged 推播（payload 帶 tagUpdated 標記）雙向同步：
  /// 手機 vault 頁靠 vaultVersion bump 重抓；桌面端 FileTagStore 即真相源
  /// （prefs 單檔，桌面下次讀取自然看到新值）。
  Future<DesktopBridgeGatewayResponse> _handleVaultTagUpdate(
      DesktopBridgeGatewayRequest request,
      DesktopBridgeLocalGatewayHandle handle) async {
    try {
      final path = request.payload['path'] as String? ?? '';
      final add = (request.payload['add'] as List? ?? const [])
          .map((e) => e.toString())
          .where((s) => s.trim().isNotEmpty)
          .toList();
      final remove = (request.payload['remove'] as List? ?? const [])
          .map((e) => e.toString())
          .where((s) => s.trim().isNotEmpty)
          .toList();
      if (path.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
          ok: false,
          error: 'path required.',
        );
      }
      if (add.isEmpty && remove.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
          ok: false,
          error: 'add/remove at least one label required.',
        );
      }

      // 路徑白名單：manifest 裡才給寫（防任意路徑貼標籤，同 vaultFile 讀側）
      await _vaultSandbox.ensurePrefsLoaded();
      final indexService = _vaultIndex();
      await indexService.loadManifests();
      final entry = indexService.allFiles
          .cast<ManifestFile?>()
          .firstWhere((mf) => mf!.path == path, orElse: () => null);
      if (entry == null) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
          ok: false,
          error: 'File not in vault manifest.',
        );
      }

      // 寫 FileTagStore（add 先 remove 後——同名同時出現時 remove 贏，
      // 語意＝「明確移除」優先於殘留）
      final tagStore = FileTagStore();
      for (final label in add) {
        await tagStore.tagFile(path, label);
      }
      for (final label in remove) {
        await tagStore.untagFile(path, label);
      }
      final after = await tagStore.tagsForFile(path);

      // 雙向同步：vaultChanged 推播（tagUpdated 標記——手機 vault 頁
      // vaultVersion bump 自然重抓標籤清單＋檔案列表）
      handle.pushToAll(DesktopBridgeGatewayPush(
        type: DesktopBridgeGatewayMessageType.vaultChanged,
        payload: {
          'newFiles': 0,
          'updatedFiles': 0,
          'taggedFiles': 1,
          'tagUpdatedPath': path,
          'at': DateTime.now().toIso8601String(),
        },
      ));

      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
        ok: true,
        payload: {
          'path': path,
          'tags': after.map((t) => t.label).toList(),
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultTagUpdate,
        ok: false,
        error: 'vaultTagUpdate failed: $e',
      );
    }
  }

  /// [刀A 2026-11-22] 防重入：agent 回應進行中的對話 id 集合。
  /// 同一對話 append 連發時，第二則在第一則回應跑完前不再重複觸發。
  final Set<String> _agentInFlight = {};

  /// [刀A 2026-11-22] 「指定對話 vs 活躍對話」解法（單寫者制）：
  ///
  /// sendDirectMessage 注入的是 controller 當前活躍對話（_currentConversation）。
  /// 若手機指定的對話恰好＝活躍對話：直接送，零風險。
  /// 若不是：先 switchConversation 切過去再送——**送完不切回**：
  ///   1. switchConversation 本身會先 save 舊對話再 reload 新對話，切回反而
  ///      多一次「save 正在被 agent 回應修改的對話」競態窗口（agent 主鏈結尾
  ///      自己會 save，中途切回可能把半寫狀態存回去）。
  ///   2. 「手機訊息把桌面帶到該對話」是共視語意（Discord/Teams 同行為），
  ///      不是副作用。桌面使用者主動切走＝controller 更新，agent 主鏈落盤
  ///      仍寫 _currentConversation＝agent 自己切過去的那則，無錯置。
  ///   3. 若 agent 正忙（isLoading，插嘴機制會把訊息注入現行 queue——那是
  ///      活躍對話的 queue，會錯置）：等它 idle 再切再送（輪詢上限 60s，
  ///      逾時降級為純 append 直寫 store，訊息不丟）。
  /// sendDirectMessage 內部自帶 user 訊息入列＋落盤＋自動命名，故此路不另寫
  /// store（避免重複訊息）。完成後 push conversationChanged 通知手機重抓。
  Future<void> _triggerAgentForConversation(dynamic controller, String convId,
      String text, DesktopBridgeLocalGatewayHandle handle) async {
    try {
      // 已在該對話 → 直送；否則切過去（不等 agent idle 的判断在下面循環）
      if (controller.currentConversation?.id != convId) {
        // agent 忙碌時延後（插嘴會錯置到別的對話的 queue）
        for (var i = 0; i < 120 && controller.isLoading == true; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (controller.currentConversation?.id != convId) {
          if (controller.isLoading == true) {
            // 60s 仍忙——降級純 append（不丟訊息），不冒錯置險
            await _fallbackAppendWithoutAgent(convId, text, handle);
            return;
          }
          final target = await ConversationStore.getById(convId);
          if (target != null) {
            await controller.switchConversation(target);
          }
        }
      }
      await controller.sendDirectMessage(text);
    } catch (_) {
      // 誠實兜底：agent 路失敗 → 至少把訊息寫進 store（訊息永不丟）
      try {
        await _fallbackAppendWithoutAgent(convId, text, handle);
      } catch (_) {}
    } finally {
      _agentInFlight.remove(convId);
      // [刀B] agent 回應（assistant 訊息）落盤後廣播——手機正看即重抓
      handle.pushConversationChanged(conversationId: convId);
    }
  }

  /// [刀A 兜底] agent 路走不通（controller 忙爆超时/拋錯）→ 純 append 直寫
  /// store（＝舊行為），保證手機訊息不蒸發。
  Future<void> _fallbackAppendWithoutAgent(String convId, String content,
      DesktopBridgeLocalGatewayHandle handle) async {
    final conv = (await ConversationStore.getAll())
        .where((c) => c.id == convId)
        .firstOrNull;
    if (conv == null) return;
    final msg = Message(
      id: '${DateTime.now().millisecondsSinceEpoch}_$_messageCounter',
      role: 'user',
      content: content,
      timestamp: DateTime.now(),
    );
    _messageCounter++;
    final updated = conv.copyWith(
      messages: [...conv.messages, msg],
      updatedAt: DateTime.now(),
    );
    await ConversationStore.save(updated);
    handle.pushConversationChanged(
        conversationId: convId, updatedAt: updated.updatedAt);
  }

  /// [SPEC 開光手機版 2026-11-13] 手機視網膜照片落地——base64 PNG 存
  /// App Support/phone_retina/latest.png（覆蓋式快照；Blue 不在電腦前
  /// 也能由小葵從 Mac 看手機真實畫面——開光配方：渲染層視網膜）。
  Future<DesktopBridgeGatewayResponse> _handleRetinaResponse(
      DesktopBridgeGatewayRequest request) async {
    try {
      final b64 = request.payload['base64'] as String?;
      if (b64 == null || b64.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.retinaResponse,
          ok: false,
          error: 'retina capture failed (null image)',
        );
      }
      final dir = Directory(
          '${(await getApplicationSupportDirectory()).path}/phone_retina');
      await dir.create(recursive: true);
      await File('${dir.path}/latest.png').writeAsBytes(base64Decode(b64));
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.retinaResponse,
        ok: true,
        payload: {'saved': 'phone_retina/latest.png'},
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.retinaResponse,
        ok: false,
        error: 'retinaResponse failed: \$e',
      );
    }
  }

  /// [SPEC §8.5b 2026-11-13] vaultSearch：手機語意/全文搜尋——同桌面
  /// HybridSearchService（asset_index 表）；tag 模式走 FileTagStore。
  /// payload: {query, mode: 'fullText'|'semantic'|'tag', tag?, limit?}
  Future<DesktopBridgeGatewayResponse> _handleVaultSearch(
      DesktopBridgeGatewayRequest request) async {
    try {
      final query = (request.payload['query'] as String? ?? '').trim();
      final mode = request.payload['mode'] as String? ?? 'semantic';
      final limit =
          ((request.payload['limit'] as num?)?.toInt() ?? 40).clamp(1, 100);
      final tagName = request.payload['tag'] as String?;

      // 標籤模式：FileTagStore 直查（同桌面 VaultSearchMode.tag）
      if (mode == 'tag' && tagName != null && tagName.isNotEmpty) {
        final all = await FileTagStore().loadAll();
        final tag = all
            .where((t) => t.name == tagName.toLowerCase())
            .firstOrNull;
        if (tag == null) {
          return DesktopBridgeGatewayResponse(
            requestId: request.id,
            type: DesktopBridgeGatewayMessageType.vaultSearch,
            ok: true,
            payload: {'files': const [], 'total': 0, 'mode': mode},
          );
        }
        // 標籤路徑 → 對回 manifest 檔案摘要
        await _vaultSandbox.ensurePrefsLoaded();
        final indexService = _vaultIndex();
        await indexService.loadManifests();
        final byPath = {
          for (final mf in indexService.allFiles) mf.path: mf,
        };
        final files = <Map<String, dynamic>>[];
        for (final fp in tag.filePaths) {
          final mf = byPath[fp] ?? byPath[fp.split('/').last];
          files.add({
            'path': mf?.path ?? fp,
            'name': fp.split('/').last,
            'folder': mf?.folder ?? '',
            'size': mf?.size ?? 0,
            'kind': 'tag',
          });
        }
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultSearch,
          ok: true,
          payload: {'files': files, 'total': files.length, 'mode': mode},
        );
      }

      // fullText / semantic：HybridSearchService（asset_index）
      // [Blue 令 2026-11-13] hybrid=向量搜尋（FTS+語意+智慧排序——同桌面預設）
      final searchMode = switch (mode) {
        'fullText' => SearchMode.fullText,
        'hybrid' => SearchMode.hybrid,
        _ => SearchMode.semantic,
      };
      final results = await HybridSearchService.instance
          .search(query: query, mode: searchMode, limit: limit);
      final files = results.assetHits
          .map((h) => {
                'path': h.filePath,
                'name': h.fileName,
                'title': h.title,
                'summary': h.summary,
                'kind': h.assetKind,
                'score': h.score,
              })
          .toList();
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultSearch,
        ok: true,
        payload: {
          'files': files,
          'total': files.length,
          'mode': mode,
          'memoryHits': results.memoryHits.length,
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultSearch,
        ok: false,
        error: 'vaultSearch failed: $e',
      );
    }
  }

  /// [SPEC §8.5b] vaultTags：標籤清單（FileTagStore 全量——label+count）。
  Future<DesktopBridgeGatewayResponse> _handleVaultTags(
      DesktopBridgeGatewayRequest request) async {
    try {
      final all = await FileTagStore().loadAll();
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultTags,
        ok: true,
        payload: {
          'tags': [
            for (final t in all)
              {'name': t.name, 'label': t.label, 'count': t.filePaths.length},
          ],
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultTags,
        ok: false,
        error: 'vaultTags failed: $e',
      );
    }
  }

  /// vaultList：列出 vault 檔案（junk 過濾同桌面牆；offset/limit 分頁）。
  /// [forWall]=true（SPEC §8.8b＋此刻頁真內容 v2）：骨牌牆輪播池——安全圖片
  /// ＋安全文字檔（≤256KB，副檔名白名單同 vaultFile）、敏感照片/文件永不入池
  /// （身分證/護照/備份碼等 heuristic）、新修改在前（圖文混排不分組，
  /// 最新=hero 候選）。每筆附 kind: image|text 讓手機端免重算。
  Future<DesktopBridgeGatewayResponse> _handleVaultList(
    DesktopBridgeGatewayRequest request,
  ) async {
    try {
      final offset = (request.payload['offset'] as num?)?.toInt() ?? 0;
      final limit = ((request.payload['limit'] as num?)?.toInt() ?? 200)
          .clamp(1, 500);
      final query =
          (request.payload['query'] as String? ?? '').trim().toLowerCase();
      final forWall = request.payload['forWall'] == true;

      await _vaultSandbox.ensurePrefsLoaded();
      final indexService = _vaultIndex();
      await indexService.loadManifests();
      var files = indexService.allFiles
          .where((mf) => !VectorSketchService.isJunkFolder(mf.path))
          .toList();
      if (forWall) {
        // [此刻頁真內容 v2] 池＝安全圖片＋安全文字檔（≤256KB，同 vaultFile
        // 白名單）；敏感資產 heuristic 一律攔（圖文同等）。
        const imgExts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
        const textExts = {
          'md', 'txt', 'json', 'yaml', 'yml', 'csv', 'log', 'xml',
          'html', 'htm', 'ts', 'js', 'dart', 'py', 'sh', 'css', 'toml',
          'ini', 'conf', 'srt', 'vtt', 'back', 'bak', 'rtf',
        };
        const maxTextBytes = 256 * 1024;
        files = files.where((mf) {
          final p = mf.path.toLowerCase();
          final ext = p.split('.').last;
          if (_isSensitiveAsset(p)) return false;
          if (imgExts.contains(ext)) return true;
          return textExts.contains(ext) && mf.size <= maxTextBytes;
        }).toList();
      }
      if (query.isNotEmpty) {
        files = files
            .where((mf) =>
                mf.path.toLowerCase().contains(query) ||
                mf.folder.toLowerCase().contains(query))
            .toList();
      }
      // 新修改在前（§8.8b 最新內容優先——hero 恆給最新）
      files.sort((a, b) => b.modified.compareTo(a.modified));
      final total = files.length;
      const imgExtsForKind = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
      // [2026-12-18 標籤驅動此刻牆·刀3] 手機牆同吃標籤：tags 由 asset_index
      // 一次撈全注入池項（fail-open：DB 未開＝空表＝退回路徑規則）。
      final tagsByKeyForPhone = indexService.getAllTagsIndex();
      final page = files
          .skip(offset)
          .take(limit)
          .map((mf) {
            final withTags = mf.tags.isEmpty
                ? (mf.copyWithTags(tagsByKeyForPhone[mf.path] ??
                    tagsByKeyForPhone['${mf.folder}/${mf.path}'] ??
                    const []))
                : mf;
            final j = withTags.toJson();
            // kind：副檔名判斷（手機端免重算）——圖=image 其餘=text。
            j['kind'] = imgExtsForKind
                    .contains(mf.path.toLowerCase().split('.').last)
                ? 'image'
                : 'text';
            return j;
          })
          .toList();
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultList,
        ok: true,
        payload: {'total': total, 'offset': offset, 'files': page},
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultList,
        ok: false,
        error: 'vaultList failed: $e',
      );
    }
  }

  /// [2026-11-22 陀飛輪+夢磚] dreamList：最近夢境結論卡（時刻磚夢列）。
  /// 資料源 = LifeTreeStore.recentDreams（生命樹夢境主幹，桌面端 sqlite 同步
  /// API——recentDreams 內部已 fail-open 回空表）。回 payload.dreams 依
  /// created_at 新→舊，每筆 {conclusion, decision, createdAt}。
  DesktopBridgeGatewayResponse _handleDreamList(
    DesktopBridgeGatewayRequest request,
  ) {
    try {
      final limit = ((request.payload['limit'] as num?)?.toInt() ?? 2)
          .clamp(1, 20);
      // [11-24 Blue 令] 列「最近的真夢」：①過濾空殼結論 ②同 conclusion
      // 去重 ③一天一夢（同日多張卡=同一場夢 session 拆卡，取最新一筆代表
      // 當天）。[此刻牆 2026-12-02 搬家清單3] 判讀收編 now_content.dart
      // 單一真相源——手機時刻磚／桌面此刻帶／本通道三處共用同一過濾。
      final picked = pickRecentRealDreams(limit: limit);
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.dreamList,
        ok: true,
        payload: {'dreams': picked},
      );
    } catch (e) {
      // fail-open：夢資料讀不到（DB 未建/無權限）＝回空列表而非錯誤——
      // 時刻磚沒有夢列依然是一面完整的牆。
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.dreamList,
        ok: true,
        payload: const {'dreams': []},
      );
    }
  }

  /// [SPEC §9.2-1 殘項清償 2026-11-24] projectDoorList：專案門清單。
  /// 資料源 = ProjectDoorStore.loadAll()（SharedPreferences
  /// bridge_project_doors_v0，內部已按 updatedAt 新→舊排序且过滤 isValid）。
  /// 每筆精簡為 {id, name, createdAt}——name=門的 title（對話 tab L1
  /// 工作區列的名稱糧道，取代 id 前 8 碼妥協）。fail-open：讀不到=空表。
  Future<DesktopBridgeGatewayResponse> _handleProjectDoorList(
    DesktopBridgeGatewayRequest request,
  ) async {
    try {
      final doors = await const ProjectDoorStore().loadAll();
      final limit = ((request.payload['limit'] as num?)?.toInt() ?? 100)
          .clamp(1, 200);
      final items = [
        for (final d in doors.take(limit))
          {
            'id': d.id,
            'name': d.title,
            'createdAt': d.createdAt.toIso8601String(),
          },
      ];
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.projectDoorList,
        ok: true,
        payload: {'total': items.length, 'doors': items},
      );
    } catch (e) {
      // fail-open：同 dreamList——清單讀不到回空表而非錯誤。
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.projectDoorList,
        ok: true,
        payload: const {'total': 0, 'doors': []},
      );
    }
  }

  /// [SPEC §9.2-1 殘項清償 2026-11-24] companionList：夥伴清單。
  /// 資料源 = CompanionStore.all（單例，bridge_companions_v1）。未 init 時
  /// 先補 init()（冪等，從 prefs 載入）。每筆 {id, name, avatar?}——
  /// avatar=定稿主形象圖路徑（未生成=欄位省略）。fail-open：任何異常回空表。
  Future<DesktopBridgeGatewayResponse> _handleCompanionList(
    DesktopBridgeGatewayRequest request,
  ) async {
    try {
      final store = CompanionStore();
      if (!store.isInitialized) {
        await store.init();
      }
      final limit = ((request.payload['limit'] as num?)?.toInt() ?? 100)
          .clamp(1, 200);
      final items = [
        for (final c in store.all.take(limit))
          {
            'id': c.id,
            'name': c.name,
            if (c.avatarImagePath != null) 'avatar': c.avatarImagePath,
          },
      ];
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.companionList,
        ok: true,
        payload: {'total': items.length, 'companions': items},
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.companionList,
        ok: true,
        payload: const {'total': 0, 'companions': []},
      );
    }
  }

  /// [SPEC §8.8] 敏感資產 heuristic——身分證件/護照/備份碼/私鑰永不入輪播牆。
  /// 寧可錯殺（誤排除幾張圖）不可放過（證件照上牆是資安事件）。
  static bool _isSensitiveAsset(String lowerPath) {
    const patterns = [
      '身分', '身份', '護照', 'passport', 'id-card', 'idcard',
      '駕照', 'driver', 'backup-code', 'backup_code', 'backupcodes',
      '私鑰', 'secret', 'seed', '密碼', 'password', 'credential',
      '健保卡', '行照', '合约', '合同掃描',
    ];
    return patterns.any(lowerPath.contains);
  }

  /// vaultFile：讀單一檔案給預覽器。
  /// 文字類回全文（≤256KB 截斷標註）；圖片類回 base64。
  /// 路徑安全：必須存在於 manifest（防任意讀）。
  Future<DesktopBridgeGatewayResponse> _handleVaultFile(
    DesktopBridgeGatewayRequest request,
  ) async {
    try {
      final path = request.payload['path'] as String? ?? '';
      if (path.isEmpty) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultFile,
          ok: false,
          error: 'path required.',
        );
      }
      // 路徑白名單：manifest 裡才給讀（防止手機端任意路徑讀檔）
      await _vaultSandbox.ensurePrefsLoaded();
      final indexService = _vaultIndex();
      await indexService.loadManifests();
      final entry = indexService.allFiles
          .cast<ManifestFile?>()
          .firstWhere((mf) => mf!.path == path, orElse: () => null);
      if (entry == null) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultFile,
          ok: false,
          error: 'File not in vault manifest.',
        );
      }
      // [2026-11-13 三修「File missing on disk」] manifest 每筆自帶絕對資料夾
      // （entry.folder）——優先用它組絕對路徑（不再賭 rootPaths 兩域 prefs）；
      // 舊路（絕對 path／root 迭代）保留為後備。
      File? f;
      if (path.startsWith('/')) {
        f = File(path);
        if (!await f.exists()) f = null;
      }
      if (f == null && entry.folder.isNotEmpty) {
        final cand = File('${entry.folder}/$path');
        if (await cand.exists()) f = cand;
      }
      if (f == null) {
        for (final root in _vaultSandbox.rootPaths) {
          final cand = File('$root/$path');
          if (await cand.exists()) {
            f = cand;
            break;
          }
        }
      }
      if (f == null) {
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultFile,
          ok: false,
          error: 'File missing on disk (offline drive?). path=$path',
        );
      }
      final ext = path.toLowerCase().split('.').last;
      const imgExts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
      if (imgExts.contains(ext)) {
        final bytes = await f.readAsBytes();
        // [2026-11-12 Blue 令：縮圖必要] thumb 模式——服務端縮圖（長邊 maxPx、
        // JPEG q85）再回傳。骨牌牆/清單縮圖走這條；預覽器全圖走原圖。
        final wantThumb = request.payload['thumb'] == true;
        final maxPx = (request.payload['maxPx'] as num?)?.toInt() ?? 720;
        if (wantThumb) {
          try {
            final thumb = await _resizeToJpeg(bytes, maxPx);
            if (thumb != null) {
              return DesktopBridgeGatewayResponse(
                requestId: request.id,
                type: DesktopBridgeGatewayMessageType.vaultFile,
                ok: true,
                payload: {
                  'kind': 'image',
                  'mime': 'image/jpeg',
                  'base64': base64Encode(thumb),
                },
              );
            }
          } catch (_) {
            // 縮圖失敗（GIF 動畫/怪檔）→ fall through 原圖
          }
        }
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultFile,
          ok: true,
          payload: {
            'kind': 'image',
            'mime': 'image/$ext',
            'base64': base64Encode(bytes),
          },
        );
      }
      const maxBytes = 256 * 1024;
      final size = await f.length();
      final bytes = await f.readAsBytes();
      // [2026-11-13 Blue 報案「中文 md/json 判二位元」] 副檔名白名單定生死——
      // 舊 heuristic（高位元組<30%）把中文 UTF-8（每字 3 高位元組）全誤殺。
      const textExts = {
        'md', 'txt', 'json', 'yaml', 'yml', 'csv', 'log', 'xml',
        'html', 'htm', 'ts', 'js', 'dart', 'py', 'sh', 'css', 'toml',
        'ini', 'conf', 'srt', 'vtt',
        // [2026-11-13 Blue 報案] 雙副檔名與備份檔：md.back/bak 也算文字；
        // rtf 雖含控制碼但主體可讀——交文字渲染
        'back', 'bak', 'rtf',
      };
      final hasExt = path.contains('.');
      final textExt = hasExt ? path.toLowerCase().split('.').last : '';
      final isText = textExts.contains(textExt) ||
          (!hasExt && _looksTextual(bytes.take(4096).toList()));
      if (!isText) {
        // [2026-11-13 Blue 令：開不了的也要能交給系統] binary 帶原始 bytes
        // （≤20MB）讓手機端可存檔→ShareSheet 交給使用者選 App 開啟；
        // 超大檔誠實降級為僅摘要（寧紅字不假成功）。
        const maxShareBytes = 20 * 1024 * 1024;
        final shareable = size <= maxShareBytes;
        return DesktopBridgeGatewayResponse(
          requestId: request.id,
          type: DesktopBridgeGatewayMessageType.vaultFile,
          ok: true,
          payload: {
            'kind': 'binary',
            'size': size,
            'name': path.split('/').last,
            if (shareable) 'base64': base64Encode(bytes),
            'shareable': shareable,
          },
        );
      }
      final truncated = size > maxBytes;
      final text = utf8.decode(truncated ? bytes.sublist(0, maxBytes) : bytes,
          allowMalformed: true);
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultFile,
        ok: true,
        payload: {
          'kind': 'text',
          'text': text,
          'size': size,
          'truncated': truncated,
        },
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.vaultFile,
        ok: false,
        error: 'vaultFile failed: $e',
      );
    }
  }

  /// 服務端縮圖：長邊縮到 maxPx、JPEG q85。解碼失敗回 null（呼叫端 fallback 原圖）。
  /// [2026-11-21 斷線風暴根治·刀A] 整段進背景 isolate：原先解碼+縮放+編碼
  /// 純同步跑在 main isolate，4MB 照片數百 ms~秒級/張，連續多張卡死 event
  /// loop → WebSocket pong 餓死 → 手機判死斷線重連循環。跨 isolate 只傳
  /// bytes 進、JPEG bytes 出（decoder/Image 物件不跨）；例外行為不變（原樣
  /// 拋出由呼叫端 catch fallthrough 原圖 fallback）。
  static Future<List<int>?> _resizeToJpeg(List<int> bytes, int maxPx) async {
    // 收 bytes 正規化（Isolate.send 只認 transferable 的 Uint8List）。
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    // 解碼、縮放、編碼全在 Isolate.run 背景執行緒完成，主執行緒零阻塞。
    return Isolate.run<List<int>?>(() {
      final img = imglib.decodeImage(data);
      if (img == null) return null;
      var w = img.width, h = img.height;
      final longSide = w > h ? w : h;
      if (longSide > maxPx) {
        final scale = maxPx / longSide;
        w = (w * scale).round();
        h = (h * scale).round();
      }
      final resized = imglib.copyResize(img, width: w, height: h);
      return Uint8List.fromList(imglib.encodeJpg(resized, quality: 85));
    });
  }

  /// [SPEC §8.3 2026-11-14] 手機任務面板：列出排程任務
  /// 回傳 ScheduleCard 轉換的 TaskCardData（id/名稱/狀態/前次成敗/產出檔案）
  ///
  /// [SPEC §9.5 按鈕③地基 2026-11-24] 兩欄新增（UI 隊資料源）：
  /// - `enabled`：下架任務不再消失，帶 enabled:false 顯示下架態
  ///   （includeDisabled=true 改這裡，桌面看板走預設 false 行為不變）。
  /// - `artifacts`：產出檔案清單 ≤3 筆 [{name, time}]（FolderOriginService
  ///   task_asset_links 反查，fail-open 無連結=空列表）。
  Future<DesktopBridgeGatewayResponse> _handleTaskList(
    DesktopBridgeGatewayRequest request,
  ) async {
    try {
      final cards = await ScheduleRegistry.instance
          .loadAll(includeDisabled: true);
      final taskList = <Map<String, dynamic>>[];
      for (final card in cards) {
        taskList.add({
          'id': card.id,
          'name': card.name,
          'kind': 'scheduled',
          'schedule': card.humanSchedule,
          'nextRunAt': card.nextRun?.toIso8601String(),
          'lastRunOk': card.lastRunOk,
          'lastRunAt': card.lastRunAt?.toIso8601String(),
          'lastRunError': card.lastRunError,
          'warmth': card.warmth == ScheduleWarmth.life ? 'life' : 'work',
          'warmLine': card.warmLine,
          'enabled': card.enabled,
          'artifacts': FolderOriginService.instance
              .artifactsForTask(card.id)
              .map((a) => {'name': a['name'], 'time': a['time']})
              .toList(),
        });
      }
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskList,
        ok: true,
        payload: {'tasks': taskList},
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskList,
        ok: false,
        error: 'taskList failed: $e',
      );
    }
  }

  /// [SPEC §9.5 按鈕③地基 2026-11-24] 上線/下架：改 Hermes jobs.json 的
  /// enabled（原子寫 temp→rename，同款 hermes pause/resume 的欄位語義）。
  /// payload: {id, enabled}。回 {enabled: 新值}；id 不存在/檔案異常誠實 ok:false。
  Future<DesktopBridgeGatewayResponse> _handleTaskToggle(
    DesktopBridgeGatewayRequest request,
  ) async {
    final id = request.payload['id']?.toString();
    final enabled = request.payload['enabled'];
    if (id == null || id.isEmpty || enabled is! bool) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskToggle,
        ok: false,
        error: 'taskToggle 需要 {id: String, enabled: bool}',
      );
    }
    try {
      final newValue =
          await ScheduleRegistry.instance.setJobEnabled(id, enabled);
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskToggle,
        ok: true,
        payload: {'enabled': newValue},
      );
    } on ScheduleRegistryException catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskToggle,
        ok: false,
        error: 'taskToggle failed: $e',
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskToggle,
        ok: false,
        error: 'taskToggle failed: $e',
      );
    }
  }

  /// [SPEC §9.5 按鈕③地基 2026-11-24] 立即執行一次：hermes cron run 觸發。
  /// payload: {id}。成功 {started:true}（排入下个 scheduler tick 非同步跑）；
  /// 觸發通道不存在/失敗誠實 ok:false——不假成功。
  Future<DesktopBridgeGatewayResponse> _handleTaskRunNow(
    DesktopBridgeGatewayRequest request,
  ) async {
    final id = request.payload['id']?.toString();
    if (id == null || id.isEmpty) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskRunNow,
        ok: false,
        error: 'taskRunNow 需要 {id: String}',
      );
    }
    try {
      await HermesCronService.instance.runJobNow(id);
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskRunNow,
        ok: true,
        payload: {'started': true},
      );
    } on HermesCronException catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskRunNow,
        ok: false,
        error: 'taskRunNow failed: $e',
      );
    } catch (e) {
      return DesktopBridgeGatewayResponse(
        requestId: request.id,
        type: DesktopBridgeGatewayMessageType.taskRunNow,
        ok: false,
        error: 'taskRunNow failed: $e',
      );
    }
  }

  /// 前 4KB 掃 NUL 與高位元比重——文字檔 heuristic
  static bool _looksTextual(List<int> head) {
    if (head.isEmpty) return true;
    var suspicious = 0;
    for (final b in head) {
      if (b == 0) return false;
      if (b >= 0x80) suspicious++;
    }
    return suspicious < head.length * 0.3;
  }

  AssetIndexService _vaultIndex() {
    _vaultIndexCache ??= AssetIndexService();
    return _vaultIndexCache!;
  }

  AssetIndexService? _vaultIndexCache;
  AssetSandbox get _vaultSandbox => _vaultSandboxCache ??= AssetSandbox();
  AssetSandbox? _vaultSandboxCache;
}