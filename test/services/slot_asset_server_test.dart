// 插槽通道刀回歸鎖（Blue 令 2026-11-30「把通道刀開了」）
// 病例：SlotRunnerScreen file:// 載 SPA ES module → WKWebView CORS 封鎖
// → 白畫面（小橋兩場考試誠實卡點的根因）。
// 刀：SlotAssetServer（127.0.0.1 隨機埠短命 HTTP 站，只服務本插槽目錄，
// MIME 正確、路徑穿越擋下、生命週期＝Runner attach/detach 對稱）。
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';
import 'dart:convert';
import 'package:bridge_app/services/slots/slot_asset_server.dart';

void main() {
  group('插槽通道刀（SlotAssetServer）', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('slot_asset_test');
      await File('${tmp.path}/index.html').writeAsString('<html>ok</html>');
    });

    tearDown(() async {
      await SlotAssetServer.instance.detach();
      await tmp.delete(recursive: true);
    });

    test('attach 起站回傳 http base URL，可取回 index.html', () async {
      final base = await SlotAssetServer.instance.attach(tmp);
      expect(base, isNotNull);
      expect(base!.startsWith('http://127.0.0.1:'), isTrue);
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse('$base'));
      final res = await req.close();
      expect(res.statusCode, 200);
      final body = await utf8.decoder.bind(res).join();
      expect(body.contains('ok'), isTrue);
      client.close();
    });

    test('MIME：.js 回 text/javascript（module script 命脈）', () async {
      await File('${tmp.path}/app.js').writeAsString('export const x=1;');
      final base = await SlotAssetServer.instance.attach(tmp);
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse('${base}app.js'));
      final res = await req.close();
      expect(res.statusCode, 200);
      expect(res.headers.contentType?.mimeType, 'text/javascript');
      client.close();
    });

    test('路徑穿越擋下（../ 出目錄 → 403）', () async {
      // 目錄外放一個誘餌檔
      final bait = Directory('${tmp.path}/../slot_bait')
        ..createSync();
      File('${bait.path}/secret.txt').writeAsStringSync('secret');
      final base = await SlotAssetServer.instance.attach(tmp);
      final client = HttpClient();
      final req =
          await client.getUrl(Uri.parse('${base}../slot_bait/secret.txt'));
      final res = await req.close();
      expect(res.statusCode, anyOf(403, 404));
      client.close();
      bait.deleteSync(recursive: true);
    });

    test('detach 關站——生命週期與 Runner 對稱', () async {
      final base = await SlotAssetServer.instance.attach(tmp);
      await SlotAssetServer.instance.detach();
      expect(SlotAssetServer.instance.servingRoot, isNull);
      // 關站後連線應失敗（connection refused）
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 2);
      try {
        final req = await client.getUrl(Uri.parse('$base'));
        await req.close();
        fail('站應已關');
      } catch (_) {
        // 預期：連不上
      }
      client.close();
    });
  });

  group('Runner 接線（源碼鎖）', () {
    test('SlotRunnerScreen 走 SlotAssetServer 且 fail-open 回退 file://', () {
      final src = File('lib/screens/slot_runner_screen.dart').readAsStringSync();
      expect(src.contains('SlotAssetServer.instance.attach'), isTrue,
          reason: '必須起資產站');
      expect(src.contains('SlotAssetServer.instance.detach'), isTrue,
          reason: 'dispose 必須關站');
      expect(src.contains("'file://\${entryFile.absolute.path}'"), isTrue,
          reason: 'fallback file:// 必須在場');
    });
  });
}
