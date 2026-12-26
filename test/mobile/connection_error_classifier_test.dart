// connection_error_classifier_test.dart
// [2026-12-26 斷線刀④] 連線錯誤分類到人話 UI 單測
//
// 借鑑：OpenCode 2.0 link.rs:22-55,116-159——錯誤分類成枚舉（Intercepted /
// SignedOut / Offline{Refused|Silent} / Slow / Incompatible），UI 顯示人話，
// 不顯示裸 exception。
//
// 對位我們現有：mobile_home_screen.dart:3073 直接顯示
//   '錯誤：${client.lastError}' → 螢幕上出現
//   「連線失敗：SocketException: Network is unreachable (OS Error: …, errno = 51),
//   address = 2001:b011:…, port = 8790」——Blue 看得懂 errno 但一般使用者不懂。
//
// 誠實鐵則不變：分類只換「說法」，不換「事實」——技術細節保留在 detail 欄
// 給除錯用，不吞掉。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/mobile/connection/connection_error_classifier.dart';

void main() {
  group('從例外物件分類', () {
    test('errno 51 Network unreachable → networkUnreachable（位址層死）', () {
      final e = SocketException('Network is unreachable',
          osError: const OSError('Network is unreachable', 51), port: 8790);
      final c = classifyConnectionError(e);
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
      expect(c.userMessage, contains('網路'));
      expect(c.userMessage, isNot(contains('errno')));
      expect(c.userMessage, isNot(contains('SocketException')));
    });

    test('errno 61 Connection refused → serverNotResponding（機器在但沒開）', () {
      final e = SocketException('Connection refused',
          osError: const OSError('Connection refused', 61), port: 8790);
      final c = classifyConnectionError(e);
      expect(c.kind, ConnectionErrorKind.serverNotResponding);
    });

    test('errno 60 timed out → networkUnreachable（NAT 黑洞／路由抖動）', () {
      final e = SocketException('Operation timed out',
          osError: const OSError('Operation timed out', 60), port: 8790);
      final c = classifyConnectionError(e);
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
    });

    test('TimeoutException → networkUnreachable', () {
      final c = classifyConnectionError(
          TimeoutException('connect 逾時（8s）'));
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
    });

    test('SocketException 無 osError（DNS 失敗等）→ networkUnreachable', () {
      final c = classifyConnectionError(
          const SocketException('Failed host lookup'));
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
    });
  });

  group('從 lastError 字串分類（UI 層實際讀到的）', () {
    test('token 失效 → authenticationFailed，人話引導重掃 QR', () {
      final c = classifyConnectionError(
          '裝置 token 已失效，請重新掃描 QR Code 配對');
      expect(c.kind, ConnectionErrorKind.authenticationFailed);
      expect(c.userMessage, contains('重新掃描'));
      expect(c.userMessage, contains('QR'));
    });

    test('re-pair 輪替訊息 → authenticationFailed', () {
      final c = classifyConnectionError(
          '此端點拒絕裝置 token（re-pair）→ 輪替下一候選');
      expect(c.kind, ConnectionErrorKind.authenticationFailed);
    });

    test('配對碼錯誤 → authenticationFailed', () {
      final c = classifyConnectionError('配對碼錯誤：invalid code');
      expect(c.kind, ConnectionErrorKind.authenticationFailed);
    });

    test('裸 errno 51 字串 → networkUnreachable，人話不含 errno', () {
      final raw = '連線失敗：SocketException: Network is unreachable '
          '(OS Error: Network is unreachable, errno = 51), '
          'address = 2001:b011:7801:d360::8cd4, port = 8790';
      final c = classifyConnectionError(raw);
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
      expect(c.userMessage, isNot(contains('errno')));
      expect(c.userMessage, isNot(contains('2001:b011')));
      // 技術細節保留在 detail（誠實不吞）
      expect(c.detail, contains('errno = 51'));
    });

    test('裸 errno 60 字串 → networkUnreachable', () {
      final c = classifyConnectionError(
          '連線失敗：TimeoutException: connect 逾時（8s）：ws://192.168.50.3:8790/bridge');
      expect(c.kind, ConnectionErrorKind.networkUnreachable);
    });

    test('「連線已關閉」→ connectionClosed（線斷了，正在重連）', () {
      final c = classifyConnectionError('連線已關閉');
      expect(c.kind, ConnectionErrorKind.connectionClosed);
      expect(c.userMessage, contains('重新連線'));
    });

    test('「達最大重連次數…慢連」→ reconnectExhausted（誠實講正在慢連）', () {
      final c = classifyConnectionError(
          '已達最大重連次數（30），降頻慢連中（60 秒一發）——網路恢復後自動重連');
      expect(c.kind, ConnectionErrorKind.reconnectExhausted);
      expect(c.userMessage, contains('60'));
    });

    test('「Gateway 錯誤」→ gatewayError', () {
      final c = classifyConnectionError('Gateway 錯誤：unknown command');
      expect(c.kind, ConnectionErrorKind.gatewayError);
    });

    test('null / 空 → unknown，人話仍誠實（不假裝沒事）', () {
      expect(classifyConnectionError(null).kind, ConnectionErrorKind.unknown);
      final c = classifyConnectionError('');
      expect(c.kind, ConnectionErrorKind.unknown);
      expect(c.userMessage, isNotEmpty);
    });

    test('「已連線到…」不是錯誤 → unknown 且 iserror=false 語意（不噴紅字）', () {
      // lastError 在 _setState 時也會被成功訊息覆蓋——UI 層顯示前要能辨識
      final c = classifyConnectionError('已連線到 Blue 的 Mac');
      expect(c.isSuccessMessage, isTrue);
    });
  });

  group('人話文案完整性（每個 kind 都有非空人話）', () {
    test('全部 kind 的 userMessage 非空且不含裸例外類名', () {
      for (final k in ConnectionErrorKind.values) {
        final msg = userMessageFor(k);
        expect(msg, isNotEmpty, reason: '$k');
        for (final bad in ['Exception', 'errno', 'Socket', 'Timeout']) {
          expect(msg.contains(bad), isFalse, reason: '$k 含 "$bad"');
        }
      }
    });
  });
}
