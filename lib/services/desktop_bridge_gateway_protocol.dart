import 'desktop_bridge_pairing_contract.dart';

/// Gateway 訊息類型。
///
/// Sprint 14 基礎：hello / runtimeSnapshot / capabilityList / error
/// Sprint 19a 擴充：taskRun / taskCancel / taskProgress / taskComplete / taskAwaitingConfirmation
enum DesktopBridgeGatewayMessageType {
  // --- Sprint 14: 同步 request-response ---
  hello,
  runtimeSnapshot,
  capabilityList,
  error,

  // --- Sprint 19a: 長任務生命週期 ---
  /// 手機 → 桌面：啟動一個長任務（瀏覽器操作、檔案下載等）
  taskRun,
  /// 手機 → 桌面：取消進行中的任務
  taskCancel,
  /// 桌面 → 手機（push）：任務進度更新
  taskProgress,
  /// 桌面 → 手機（push）：任務完成（成功或失敗）
  taskComplete,
  /// 桌面 → 手機（push）：任務暫停，等待使用者確認（如偵測到登入頁）
  taskAwaitingConfirmation,
  /// 手機 → 桌面：回覆拍板請求（approve / reject）。
  /// [S1 2026-10-31 補鏈] 任務暫停等待確認後，手機端拍板結果經此訊息回傳，
  /// 桌面喚醒暫停中的任務繼續執行（approve）或終止（reject）。
  /// 對 taskAwaitingConfirmation 的每個 taskId，_confirmationResponders 持有喚醒器。
  confirmationRespond,

  // --- [SPEC §8.3 2026-11-14] 手機任務面板 ---
  /// 手機 → 桌面：列出任務卡（排程任務）
  taskList,
  // --- [SPEC §8.5 2026-11-12] 手機向量資料庫 tab ---
  /// 手機 → 桌面：列出 vault 檔案（ManifestFile 摘要，含 junk 過濾）
  vaultList,
  /// 手機 → 桌面：讀單一檔案內容（預覽器用——文字類全文/圖片 base64）
  vaultFile,
  /// [SPEC §8.5b 2026-11-13] 手機 → 桌面：語意/全文/標籤搜尋（同桌面 facade）
  vaultSearch,
  /// [SPEC §8.5b] 手機 → 桌面：標籤清單（FileTagStore 聯集）
  vaultTags,
  /// [手機寫入端② 2026-11-26] 手機 → 桌面 request：vault 標籤寫回（最小
  /// 寫回面＝tag 增刪起步，不做檔案上傳）。
  /// payload: {path, add?: [label...], remove?: [label...]}。
  /// 路徑白名單鐵則同 vaultFile：path 必須存在於 vault manifest（防任意
  /// 路徑寫標籤）。寫完走既有 vaultChanged 推播雙向同步（桌面 vault 頁
  /// 與手機 vault 頁皆自然重抓）。
  /// 回 payload: {path, tags: [label...]}（寫後該檔最新標籤集）。
  vaultTagUpdate,
  /// [SPEC §8.5c 2026-11-13] 桌面 → 手機推播：vault 內容變動（新檔/更新）
  /// ——手機收到即自動重抓（免重啟免下拉；Blue 令「縮小不關」情境）
  vaultChanged,
  /// [SPEC 開光手機版 2026-11-13] 桌面 → 手機推播：請手機拍視網膜
  /// （AppRetina.capture 全域 RepaintBoundary）——手機回 retinaResponse
  retinaRequest,
  /// [SPEC 開光手機版] 手機 → 桌面 request：視網膜照片回傳
  /// （payload: {requestId, base64|null}）
  retinaResponse,
  /// [SPEC §8.2 2026-11-13 對話三層] 手機 → 桌面 request：
  /// 對話清單（左欄三類型圓標的糧道——回所有 conversation 元資料）
  conversationList,
  /// [SPEC §8.2] 手機 → 桌面 request：單一對話歷史
  /// （payload: {conversationId, limit}）
  conversationHistory,
  /// [SPEC §8.2] 手機 → 桌面 request：發送訊息到對話
  /// （payload: {conversationId, role, content}）
  conversationAppend,
  /// [SPEC §8.6 2026-11-14] 手機 → 桌面 request：軟刪除對話
  /// （payload: {conversationId}）
  conversationDelete,
  /// [手機寫入端① 2026-11-26] 手機 → 桌面 request：新建對話（真相源在桌面
  /// ConversationStore——桌面端為唯一寫者語意不變，gateway 代手機落盤）。
  /// payload: {title?, type?('general'), projectDoorId?, groupId?}
  /// 回 payload: {conversation: {id,title,type,updatedAt,...}}（同
  /// conversationList 欄位格式）。新建成功即廣播 conversationChanged（新建
  /// ＝該對話發生變動）→ 桌面 conversationList 側與手機端皆自然刷新。
  conversationCreate,

  // --- 小隊動態推播 2026-11-17 ---
  /// 桌面 → 手機（push）：小隊動態變動（成員開工/回報）。
  /// payload: {parentId, event('spawned'|'reported'), squadId, at}
  /// ——手機收到即重抓對話清單（小隊節點出現在樹上）。
  squadChanged,

  // --- 對話變動推播 2026-11-22 [手機發送喚醒agent 刀B] ---
  /// 桌面 → 手機（push）：某對話寫入新訊息（手機 append / agent 回應落盤）。
  /// payload: {conversationId, updatedAt, at}
  /// ——手機若正看該對話即 debounce 重抓 conversationHistory 更新畫面。
  conversationChanged,

  // --- [2026-11-22 陀飛輪+夢磚] 時刻磚夢列 ---
  /// 手機 → 桌面 request：最近夢境結論卡（LifeTreeStore.recentDreams）。
  /// 回 payload: {dreams: [{conclusion, decision, createdAt(iso8601)}]}
  dreamList,

  // --- [SPEC §9.5 按鈕③地基 2026-11-24] 任務面板動作 ---
  /// 手機 → 桌面 request：上線/下架排程任務（改 Hermes jobs.json 的 enabled）。
  /// payload: {id, enabled}。回 payload: {ok 於 response.ok, enabled: 新值}。
  /// ⚠️ 下架≠消失：taskList 保留 disabled 卡＋enabled:false 欄（UI 顯示下架態）。
  taskToggle,
  /// 手機 → 桌面 request：立即執行一次（hermes cron run 觸發通道）。
  /// payload: {id}。成功回 {started:true}；觸發通道不存在時誠實回 ok:false。
  taskRunNow,

  // --- [SPEC §9.2-1 殘項清償 2026-11-24] 工作區門清單／夥伴清單 ---
  /// 手機 → 桌面 request：專案門清單（對話 tab L1 工作區列的名稱糧道——
  /// 根因：門清單此前只能從 conversations.projectDoorId 去重 derives，
  /// 名稱顯示 id 前 8 碼）。資料源 = ProjectDoorStore.loadAll()。
  /// 回 payload: {total, doors: [{id, name, createdAt(iso8601)}]}
  projectDoorList,
  /// 手機 → 桌面 request：夥伴清單（頭像/名稱糧道）。
  /// 資料源 = CompanionStore.all（bridge_companions_v1）。
  /// 回 payload: {total, companions: [{id, name, avatar?}]}
  companionList,
}

/// 桌面端長任務處理器介面。
///
/// 由 S19b BrowserAutomationService 和 S19c TaskQueue 實作。
/// Gateway 收到 `taskRun` 請求時呼叫 [startTask]，立即回傳 taskId，
/// 任務在背景非同步執行，透過 callback 推播進度/結果到手機。
abstract class GatewayTaskHandler {
  /// 啟動一個長任務，回傳唯一 taskId。
  ///
  /// [taskType] 任務類型，如 "browser.navigate"、"browser.fillForm"
  /// [payload] 任務參數
  /// [onProgress] 推播進度更新 (0.0–1.0)
  /// [onComplete] 推播最終結果
  /// [onAwaitingConfirmation] 推播「需要使用者確認」（如偵測到登入/付款頁）
  String startTask({
    required String taskType,
    required Map<String, dynamic> payload,
    required void Function(double progress, String message) onProgress,
    required void Function(bool success, Map<String, dynamic> result, String? error) onComplete,
    required void Function(String reason, Map<String, dynamic> context) onAwaitingConfirmation,
  });

  /// 取消進行中的任務。回傳 true 代表找到並已取消。
  bool cancelTask(String taskId);
}

/// 桌面主動推播給手機的訊息（非 request-response）。
///
/// 與 [DesktopBridgeGatewayResponse] 的區別：
/// - Response 有 `requestId`，是對手機請求的回應
/// - Push 沒有 `requestId`，是桌面主動發起
class DesktopBridgeGatewayPush {
  final DesktopBridgeGatewayMessageType type;
  final Map<String, dynamic> payload;

  const DesktopBridgeGatewayPush({
    required this.type,
    this.payload = const {},
  });

  Map<String, Object?> toJson() {
    return {
      'schema': 'bridge.desktop.gateway.push.v1',
      'type': type.name,
      'payload': payload,
    };
  }
}

// ─────────────────────────────────────────────────────────
// Request / Response（Sprint 14 既有，S19a 不改結構）
// ─────────────────────────────────────────────────────────

class DesktopBridgeGatewayRequest {
  final String id;
  final DesktopBridgeGatewayMessageType type;
  final Map<String, dynamic> payload;

  const DesktopBridgeGatewayRequest({
    required this.id,
    required this.type,
    this.payload = const {},
  });

  factory DesktopBridgeGatewayRequest.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'];
    final type = DesktopBridgeGatewayMessageType.values.firstWhere(
      (item) => item.name == typeName,
      orElse: () => DesktopBridgeGatewayMessageType.error,
    );
    return DesktopBridgeGatewayRequest(
      id: json['id'] is String ? json['id'] as String : 'unknown',
      type: type,
      payload: json['payload'] is Map
          ? Map<String, dynamic>.from(json['payload'] as Map)
          : const {},
    );
  }

  Map<String, Object?> toJson() {
    return {
      'schema': 'bridge.desktop.gateway.request.v1',
      'id': id,
      'type': type.name,
      'payload': payload,
    };
  }
}

class DesktopBridgeGatewayResponse {
  final String requestId;
  final DesktopBridgeGatewayMessageType type;
  final bool ok;
  final Map<String, dynamic> payload;
  final String? error;

  const DesktopBridgeGatewayResponse({
    required this.requestId,
    required this.type,
    required this.ok,
    this.payload = const {},
    this.error,
  });

  Map<String, Object?> toJson() {
    return {
      'schema': 'bridge.desktop.gateway.response.v1',
      'requestId': requestId,
      'type': type.name,
      'ok': ok,
      if (payload.isNotEmpty) 'payload': payload,
      if (error != null) 'error': error,
    };
  }
}

/// 同步請求處理器（hello / runtimeSnapshot / capabilityList）。
///
/// taskRun / taskCancel 由 Gateway 直接處理（需要 push 機制），
/// 不走這裡。push 類型（taskProgress / taskComplete / taskAwaitingConfirmation）
/// 是桌面 → 手機單向，也不走這裡。
class DesktopBridgeGatewayProtocol {
  const DesktopBridgeGatewayProtocol();

  DesktopBridgeGatewayResponse handleRequest({
    required DesktopBridgeGatewayRequest request,
    required DesktopBridgePairingContract pairingContract,
    required Map<String, dynamic> runtimePayload,
  }) {
    return switch (request.type) {
      DesktopBridgeGatewayMessageType.hello => _hello(request, pairingContract),
      DesktopBridgeGatewayMessageType.runtimeSnapshot => _runtimeSnapshot(
          request,
          runtimePayload,
        ),
      DesktopBridgeGatewayMessageType.capabilityList => _capabilityList(
          request,
          pairingContract,
        ),
      // Task 請求由 Gateway 直接處理，走到這裡代表程式邏輯錯誤
      DesktopBridgeGatewayMessageType.taskRun ||
      DesktopBridgeGatewayMessageType.taskCancel =>
        _error(request, 'Task requests are handled by the gateway, not the protocol.'),
      // [SPEC §8.3 2026-11-14] taskList 同樣由 gateway 直接處理
      DesktopBridgeGatewayMessageType.taskList ||
      // [SPEC §9.5 按鈕③地基 2026-11-24] taskToggle/taskRunNow 同 pattern
      // 由 Gateway 直接處理（寫 jobs.json／spawn hermes cron run）
      DesktopBridgeGatewayMessageType.taskToggle ||
      DesktopBridgeGatewayMessageType.taskRunNow =>
        _error(request, 'Task list requests are handled by the gateway, not the protocol.'),
      // Push 類型是桌面 → 手機單向，手機不應發送
      DesktopBridgeGatewayMessageType.taskProgress ||
      DesktopBridgeGatewayMessageType.taskComplete ||
      DesktopBridgeGatewayMessageType.taskAwaitingConfirmation ||
      // [SPEC §8.5c] vaultChanged 同為 push-only（桌面→手機）
      DesktopBridgeGatewayMessageType.vaultChanged ||
      // [小隊動態 2026-11-17] squadChanged 同為 push-only（桌面→手機）
      DesktopBridgeGatewayMessageType.squadChanged ||
      // [手機發送喚醒agent 刀B 2026-11-22] conversationChanged 同為 push-only
      DesktopBridgeGatewayMessageType.conversationChanged ||
      // [SPEC 開光] retinaRequest 同為 push-only
      DesktopBridgeGatewayMessageType.retinaRequest =>
        _error(request, 'Push-only message type cannot be sent from mobile.'),
      // [S1] confirmationRespond 由 Gateway 直接處理（需要喚醒暫停任務），不走同步 protocol
      DesktopBridgeGatewayMessageType.confirmationRespond =>
        _error(request, 'Confirmation responses are handled by the gateway, not the protocol.'),
      DesktopBridgeGatewayMessageType.error => _error(
          request,
          'Unsupported gateway request type.',
        ),
      // [SPEC 開光] retinaResponse 由 Gateway 直接處理（存檔），不走同步 protocol
      DesktopBridgeGatewayMessageType.retinaResponse =>
        _error(request, 'Retina responses are handled by the gateway, not the protocol.'),
      // [SPEC §8.2] conversationList/conversationHistory/conversationDelete/conversationAppend 由 Gateway 直接處理
      DesktopBridgeGatewayMessageType.conversationList ||
      DesktopBridgeGatewayMessageType.conversationHistory ||
      DesktopBridgeGatewayMessageType.conversationDelete ||
      // [手機寫入端① 2026-11-26] conversationCreate 同 pattern 由 Gateway
      // 直接處理（寫 ConversationStore 走 return 分派，絕不落到這裡）
      DesktopBridgeGatewayMessageType.conversationCreate ||
      DesktopBridgeGatewayMessageType.conversationAppend =>
        _error(request, 'Conversation requests are handled by the gateway, not the protocol.'),
      // [SPEC §8.5] vault 請求由 Gateway 直接處理（讀磁碟），不走同步 protocol
      DesktopBridgeGatewayMessageType.vaultList ||
      DesktopBridgeGatewayMessageType.vaultFile ||
      DesktopBridgeGatewayMessageType.vaultSearch ||
      DesktopBridgeGatewayMessageType.vaultTags ||
      // [手機寫入端② 2026-11-26] vaultTagUpdate 同 pattern 由 Gateway
      // 直接處理（寫 FileTagStore＋manifest 路徑白名單）
      DesktopBridgeGatewayMessageType.vaultTagUpdate ||
      // [2026-11-22 陀飛輪+夢磚] dreamList 同 pattern 由 Gateway 直接處理
      DesktopBridgeGatewayMessageType.dreamList ||
      // [SPEC §9.2-1 殘項清償 2026-11-24] projectDoorList/companionList
      // 同 pattern 由 Gateway 直接處理（讀 store 不讀磁碟）
      DesktopBridgeGatewayMessageType.projectDoorList ||
      DesktopBridgeGatewayMessageType.companionList =>
        _error(request, 'Vault requests are handled by the gateway, not the protocol.'),
    };
  }

  DesktopBridgeGatewayResponse _hello(
    DesktopBridgeGatewayRequest request,
    DesktopBridgePairingContract pairingContract,
  ) {
    final code = request.payload['pairingCode'];
    if (code != pairingContract.pairingCode) {
      return _error(request, 'Pairing code does not match.');
    }
    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.hello,
      ok: true,
      payload: {
        'schema': 'bridge.desktop.gateway.hello.v1',
        'desktopName': pairingContract.desktopName,
        'runtimeChannel': pairingContract.runtimeChannel,
        'readyForMobilePairing': pairingContract.readyForMobilePairing,
        'capabilities': [
          for (final capability in pairingContract.capabilities)
            capability.toJson(),
        ],
      },
    );
  }

  DesktopBridgeGatewayResponse _runtimeSnapshot(
    DesktopBridgeGatewayRequest request,
    Map<String, dynamic> runtimePayload,
  ) {
    if (runtimePayload.isEmpty) {
      return _error(request, 'Runtime payload is not available.');
    }
    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.runtimeSnapshot,
      ok: true,
      payload: {
        'schema': 'bridge.desktop.gateway.runtime_snapshot.v1',
        'runtimePayload': runtimePayload,
      },
    );
  }

  DesktopBridgeGatewayResponse _capabilityList(
    DesktopBridgeGatewayRequest request,
    DesktopBridgePairingContract pairingContract,
  ) {
    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.capabilityList,
      ok: true,
      payload: {
        'schema': 'bridge.desktop.gateway.capabilities.v1',
        'capabilities': [
          for (final capability in pairingContract.capabilities)
            capability.toJson(),
        ],
      },
    );
  }

  DesktopBridgeGatewayResponse _error(
    DesktopBridgeGatewayRequest request,
    String message,
  ) {
    return DesktopBridgeGatewayResponse(
      requestId: request.id,
      type: DesktopBridgeGatewayMessageType.error,
      ok: false,
      error: message,
    );
  }
}
