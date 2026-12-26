// 連線錯誤分類到人話 UI（Connection error classifier）——純函數抽屜
// [2026-12-26 斷線刀④] 借鑑 OpenCode 2.0 link.rs:22-55,116-159：
// 連線失敗原因分類成枚舉、UI 顯示人話，不顯示裸 exception。
//
// 對位我們現有：mobile_home_screen.dart 直接把 client.lastError（常是
// 「連線失敗：SocketException: … errno = 51, address = 2001:b011:…」）噴到
// 畫面上。Blue 讀得懂 errno，但「產品級」要求一般人讀得懂。
//
// 誠實鐵則不變（SPEC §7）：分類只換「說法」不換「事實」——
//   - userMessage：給人看的一句話（含下一步：正在重連／請重掃 QR）。
//   - detail：原始技術訊息原樣保留（除錯用，不吞）。
//   - 寧紅字不假成功：分類後仍是錯誤，不會被洗成「一切正常」。
//
// 分類對位 OpenCode 枚舉：
//   networkUnreachable  ≈ Offline{Silent}（連不到／NAT 黑洞／位址死）
//   serverNotResponding ≈ Offline{Refused}（機器在、port 沒開／gateway 沒起）
//   authenticationFailed≈ SignedOut（401/403／token 失效／配對碼錯）
//   connectionClosed    ≈ 短斷（UI 層可配 Quiet grace 不立刻顯示）
//   reconnectExhausted  ≈ 多次重試仍離線（Slow 家族）
//   gatewayError        ≈ Incompatible／應用層錯誤
//   unknown             ≈ 其他——仍給誠實人話，不假裝沒事

import 'dart:async';
import 'dart:io';

/// 連線錯誤種類。
enum ConnectionErrorKind {
  networkUnreachable,
  serverNotResponding,
  authenticationFailed,
  connectionClosed,
  reconnectExhausted,
  gatewayError,
  unknown,
}

/// 分類結果。
class ConnectionErrorClass {
  const ConnectionErrorClass({
    required this.kind,
    required this.userMessage,
    this.detail,
    this.isSuccessMessage = false,
  });

  final ConnectionErrorKind kind;

  /// 給人看的一句話（繁中、含下一步）。
  final String userMessage;

  /// 原始技術訊息（除錯用）。
  final String? detail;

  /// 其實不是錯誤——lastError 被「已連線到…」成功訊息覆蓋的情況。
  final bool isSuccessMessage;

  @override
  String toString() => 'ConnectionErrorClass($kind, $userMessage)';
}

/// 每種 kind 的人話文案（唯一真相源——UI 只讀這裡）。
String userMessageFor(ConnectionErrorKind kind) {
  switch (kind) {
    case ConnectionErrorKind.networkUnreachable:
      return '網路不通——找不到電腦的位址（可能是行動網路切換或位址已變更），正在自動重連。';
    case ConnectionErrorKind.serverNotResponding:
      return '電腦沒有回應——主機的閘道沒開或桌面 App 未啟動，正在自動重連。';
    case ConnectionErrorKind.authenticationFailed:
      return '配對憑證失效——請重新掃描 QR Code 配對（配對一次即永久綁定，此情況僅在憑證被撤銷時發生）。';
    case ConnectionErrorKind.connectionClosed:
      return '連線中斷——正在自動重新連線，通常數秒內恢復。';
    case ConnectionErrorKind.reconnectExhausted:
      return '多次重連失敗——已改為每 60 秒慢速重試，網路恢復後會自動連回。';
    case ConnectionErrorKind.gatewayError:
      return '桌面閘道回報錯誤——請確認桌面 App 版本與手機 App 相符。';
    case ConnectionErrorKind.unknown:
      return '連線發生問題——正在自動重連；若持續失敗請重新開啟 App。';
  }
}

/// 成功訊息指紋（_setState 會用成功訊息覆蓋 lastError）。
const _successFingerprints = ['已連線到', '握手中', '連線中'];

/// 認證類指紋（細：token 字樣但不是成功）。
bool _looksAuth(String r) {
  if (r.contains('re-pair')) return true;
  if (r.contains('token 已失效') || r.contains('token已失效')) return true;
  if (r.contains('配對碼錯誤')) return true;
  if (r.contains('unauthorized') || r.contains('forbidden')) return true;
  if (r.contains(' 401') || r.contains(' 403') || r.contains('401 ') ||
      r.contains('403 ')) {
    return true;
  }
  return false;
}

/// 「位址層不可達」errno 家族（ENETUNREACH / EHOSTUNREACH / ETIMEDOUT）。
const _unreachableErrnos = {51, 60, 65, 113};

/// 「被拒」errno 家族（ECONNREFUSED）。
const _refusedErrnos = {61, 111, 107};

ConnectionErrorClass _fromKind(ConnectionErrorKind k, String? detail) =>
    ConnectionErrorClass(kind: k, userMessage: userMessageFor(k), detail: detail);

/// 分類連線錯誤——吃例外物件或 lastError 字串，回人話分類。
ConnectionErrorClass classifyConnectionError(Object? error) {
  if (error == null) return _fromKind(ConnectionErrorKind.unknown, null);

  if (error is SocketException) {
    final code = error.osError?.errorCode;
    final detail = error.toString();
    if (code != null && _unreachableErrnos.contains(code)) {
      return _fromKind(ConnectionErrorKind.networkUnreachable, detail);
    }
    if (code != null && _refusedErrnos.contains(code)) {
      return _fromKind(ConnectionErrorKind.serverNotResponding, detail);
    }
    // 無 osError（DNS 失敗等）／其他 errno → 網路層
    return _fromKind(ConnectionErrorKind.networkUnreachable, detail);
  }
  if (error is TimeoutException) {
    return _fromKind(
        ConnectionErrorKind.networkUnreachable, error.toString());
  }
  if (error is HttpException) {
    return _fromKind(
        ConnectionErrorKind.networkUnreachable, error.toString());
  }

  // 字串路：UI 層 lastError 實際讀到的東西
  final s = error.toString();
  final r = s.toLowerCase();
  if (s.isEmpty) return _fromKind(ConnectionErrorKind.unknown, null);

  // 成功訊息覆蓋 lastError 的情況——不是錯誤
  for (final f in _successFingerprints) {
    if (s.contains(f)) {
      return ConnectionErrorClass(
        kind: ConnectionErrorKind.unknown,
        userMessage: s,
        detail: s,
        isSuccessMessage: true,
      );
    }
  }

  // 認證類優先（token 被拒的字串裡也可能帶 socket 字樣——先判認證）
  if (_looksAuth(r)) {
    return _fromKind(ConnectionErrorKind.authenticationFailed, s);
  }

  // 慢連／上限
  if (r.contains('最大重連次數') || r.contains('慢連')) {
    return _fromKind(ConnectionErrorKind.reconnectExhausted, s);
  }

  // 閘道應用層錯誤
  if (r.contains('gateway 錯誤') || r.contains('gateway error')) {
    return _fromKind(ConnectionErrorKind.gatewayError, s);
  }

  // 位址死／不可達（字串帶 errno 或關鍵字）
  if (r.contains('network is unreachable') ||
      r.contains('errno = 51') ||
      r.contains('errno = 60') ||
      r.contains('errno = 113') ||
      r.contains('no route to host') ||
      r.contains('operation timed out') ||
      r.contains('逾時') ||
      r.contains('timeout')) {
    return _fromKind(ConnectionErrorKind.networkUnreachable, s);
  }

  // 被拒（字串）
  if (r.contains('connection refused') || r.contains('errno = 61') ||
      r.contains('errno = 111')) {
    return _fromKind(ConnectionErrorKind.serverNotResponding, s);
  }

  // 連線被關（短斷）
  if (s.contains('連線已關閉') || r.contains('websocket error') ||
      r.contains('connection closed')) {
    return _fromKind(ConnectionErrorKind.connectionClosed, s);
  }

  return _fromKind(ConnectionErrorKind.unknown, s);
}
