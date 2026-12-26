// classified_backoff_test.dart
// [2026-12-26 斷線刀③] 分類 backoff 單測
//
// 借鑑：OpenCode 2.0 worker.rs:40-45——
//   傳輸層錯誤（transport）：flat 1s 快速重試（NAT 抖動一發就回，快試快回）
//   認證/授權錯誤（auth）：   5→15→30→60s 階梯，封頂 60s（重試不遮蓋認證
//                             問題、不洗電、不對鎖定的 server 1 req/s 轟）
//
// 對位我們現有：單一階梯 2s/4s/4s…（_scheduleReconnect），認證類與傳輸類
// 一視同仁——token 被拒也 4s 一發洗 30 次。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/mobile/connection/classified_backoff.dart';

void main() {
  group('transport 類 backoff', () {
    test('第 1~5 發全 1s（flat，不退避）', () {
      for (var n = 1; n <= 5; n++) {
        expect(backoffFor(BackoffClass.transport, n), const Duration(seconds: 1),
            reason: 'attempt $n');
      }
    });

    test('第 30 發仍 1s（永遠 flat）', () {
      expect(backoffFor(BackoffClass.transport, 30), const Duration(seconds: 1));
    });
  });

  group('auth 類 backoff', () {
    test('序列 5→15→30→60s', () {
      expect(backoffFor(BackoffClass.auth, 1), const Duration(seconds: 5));
      expect(backoffFor(BackoffClass.auth, 2), const Duration(seconds: 15));
      expect(backoffFor(BackoffClass.auth, 3), const Duration(seconds: 30));
      expect(backoffFor(BackoffClass.auth, 4), const Duration(seconds: 60));
    });

    test('第 5 發起封頂 60s', () {
      for (var n = 5; n <= 12; n++) {
        expect(backoffFor(BackoffClass.auth, n), const Duration(seconds: 60),
            reason: 'attempt $n');
      }
    });

    test('attempt 0 / 負數防呆 → 當第 1 發', () {
      expect(backoffFor(BackoffClass.auth, 0), const Duration(seconds: 5));
      expect(backoffFor(BackoffClass.transport, 0), const Duration(seconds: 1));
    });
  });

  group('classifyBackoffClass', () {
    test('token 被拒（re-pair）/ 配對碼錯 / 401 / 403 → auth', () {
      expect(classifyBackoffClass('此端點拒絕裝置 token（re-pair）→ 輪替下一候選'),
          BackoffClass.auth);
      expect(classifyBackoffClass('裝置 token 已失效，請重新掃描 QR Code 配對'),
          BackoffClass.auth);
      expect(classifyBackoffClass('配對碼錯誤：invalid code'), BackoffClass.auth);
      expect(classifyBackoffClass('Unauthorized 401'), BackoffClass.auth);
      expect(classifyBackoffClass('HTTP 403 Forbidden'), BackoffClass.auth);
      expect(classifyBackoffClass('憑證錯誤'), BackoffClass.auth);
    });

    test('逾時 / socket / errno / 連線關閉 → transport', () {
      expect(classifyBackoffClass('連線已關閉'), BackoffClass.transport);
      expect(classifyBackoffClass('WebSocket error: SocketException: ...'),
          BackoffClass.transport);
      expect(
          classifyBackoffClass(
              '連線失敗：TimeoutException: connect 逾時（8s）'),
          BackoffClass.transport);
      expect(
          classifyBackoffClass(
              'SocketException: Network is unreachable, errno = 51'),
          BackoffClass.transport);
    });

    test('null / 空字串 → transport（預設快試）', () {
      expect(classifyBackoffClass(null), BackoffClass.transport);
      expect(classifyBackoffClass(''), BackoffClass.transport);
    });

    test('大小寫不敏感（RE-PAIR / Token）', () {
      expect(classifyBackoffClass('RE-PAIR 拒絕'), BackoffClass.auth);
      expect(classifyBackoffClass('TOKEN 已失效'), BackoffClass.auth);
    });
  });

  group('累計時間合理性（對位 OpenCode 規格意圖）', () {
    test('transport 10 發 ≈ 10s（快速輪替候選）', () {
      var total = Duration.zero;
      for (var n = 1; n <= 10; n++) {
        total += backoffFor(BackoffClass.transport, n);
      }
      expect(total, const Duration(seconds: 10));
    });

    test('auth 4 發 ≈ 110s（不洗電、給使用者看見認證問題的時間）', () {
      var total = Duration.zero;
      for (var n = 1; n <= 4; n++) {
        total += backoffFor(BackoffClass.auth, n);
      }
      expect(total, const Duration(seconds: 110));
    });
  });
}
