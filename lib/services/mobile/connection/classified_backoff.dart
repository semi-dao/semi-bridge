// 分類 backoff（Classified backoff）——純函數抽屜
// [2026-12-26 斷線刀③] 借鑑 OpenCode 2.0 worker.rs:40-45：
//
//   transport（傳輸層：逾時/socket/errno/關閉）→ flat 1s——NAT 抖動一發就
//     回，快試快回；多候選輪替要快（v6 在後面排隊）。
//   auth（認證/授權：token 被拒/配對碼錯/401/403）→ 5→15→30→60s 階梯封頂
//     60s——重試不遮蓋認證問題：1 req/s 對「token 真的失效」毫無幫助，只會
//     洗電、洗 log、讓使用者以為 App 在忙。
//
// 對位我們既有：單一階梯 2s/4s/4s…（mobile_bridge_client._scheduleReconnect）
// ，認證類與傳輸類一視同仁。本檔把「延遲決策」抽成純函數，掛點只換一行。
//
// 設計鐵則：
//   - 純函數：不吃 Timer、不吃網路；attempt 由呼叫端傳入。
//   - 分類保守：認不出的一律 transport（快試）——寧可多試，不可把網路抖動
//     誤判成認證問題而拖 60s。

/// backoff 類別。
enum BackoffClass { transport, auth }

/// auth 階梯（OpenCode 實測值）：5→15→30→60s，之後封頂 60s。
const List<Duration> _authLadder = [
  Duration(seconds: 5),
  Duration(seconds: 15),
  Duration(seconds: 30),
  Duration(seconds: 60),
];

/// 傳輸層 flat 間隔（OpenCode 實測值 1s）。
const Duration _transportFlat = Duration(seconds: 1);

/// 依類別與第 n 發（1 起算）回延遲。
Duration backoffFor(BackoffClass cls, int attempt) {
  final n = attempt < 1 ? 1 : attempt;
  switch (cls) {
    case BackoffClass.transport:
      return _transportFlat;
    case BackoffClass.auth:
      final idx = (n - 1).clamp(0, _authLadder.length - 1);
      return _authLadder[idx];
  }
}

/// 認證類訊息指紋（小寫比對）。
///
/// ⚠️ 必須對位 mobile_bridge_client.dart 實際寫入 lastError 的字串：
///   - '此端點拒絕裝置 token（re-pair）→ 輪替下一候選'
///   - '裝置 token 已失效，請重新掃描 QR Code 配對'
///   - '配對碼錯誤：…'
/// 以及 gateway 可能回的 HTTP 401/403 / 'unauthorized' / 'forbidden'。
const _authFingerprints = [
  're-pair',
  'token 已失效',
  'token已失效',
  '配對碼',
  '401',
  '403',
  'unauthorized',
  'forbidden',
  '憑證',
];

/// 依斷線原因字串判 backoff 類別。
///
/// 認不出 → transport（快試）。大小寫不敏感。
BackoffClass classifyBackoffClass(String? reason) {
  if (reason == null || reason.isEmpty) return BackoffClass.transport;
  final r = reason.toLowerCase();
  for (final f in _authFingerprints) {
    if (r.contains(f.toLowerCase())) return BackoffClass.auth;
  }
  return BackoffClass.transport;
}
