// Ticket: T2-埠真相源
// SPEC: §6.1 紅隊修訂：「8787」為歷史慣稱；實際埠以配對 QR payload 的 port 參數為唯一真相源（目前預設 8790），禁 hardcode。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';

// TODO(T2): Replace this draft oracle with the production parser API.
// Expected production signature:
//   class ConnectionSettingsParser {
//     static const int defaultPort = 8790;
//     int parsePortFromQrPayload(String qrPayload);
//   }
class ConnectionSettingsParser {
  static const int defaultPort = 8790;

  int parsePortFromQrPayload(String qrPayload) {
    final Object? payload = jsonDecode(qrPayload);
    if (payload is Map && payload.containsKey('port')) {
      final Object? port = payload['port'];
      if (port is int) return port;
      if (port is String) return int.parse(port);
    }
    return defaultPort;
  }
}

void main() {
  group('T2 埠真相源', () {
    final parser = ConnectionSettingsParser();

    test('QR payload with port=9000 resolves to 9000', () {
      expect(parser.parsePortFromQrPayload('{"port":9000}'), 9000);
    });

    test('QR payload without port falls back to default 8790', () {
      expect(parser.parsePortFromQrPayload('{"host":"127.0.0.1"}'), 8790);
    });

    test('QR payload with historical port=8787 still resolves to 8787', () {
      expect(parser.parsePortFromQrPayload('{"port":8787}'), 8787);
    });

    test('default port is 8790 and not historical 8787', () {
      expect(ConnectionSettingsParser.defaultPort, 8790);
      expect(ConnectionSettingsParser.defaultPort, isNot(8787));
    });
  });
}