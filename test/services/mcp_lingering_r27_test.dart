// mcp_lingering_r27_test.dart
// [五拍板殘項清尾隊 2026-11-27] 三個申報過未修的小殘項行為鎖（全在 MCP 層）。
//
// ① create_canvas name 不寫入 title（R3 申報）——
//    name/title 皆收（title 優先），create 後 list_canvases 回該 name。
// ② galaxy_edit kind 自動偵測（R2/R3 雙踩）——
//    不帶 kind 寫 memory tags 成功（查 memories 命中→走 gateway 路）；
//    顯式 kind 仍優先；兩表皆未命中→404。
// ③ screenshot schema 描述補清楚（D卷判）——
//    _toolSchemas 文字明寫「限畫布頁」＋導向 app_look。
//
// 手法：BrainDatabase 初始化比照 test/brain_container/memory_converge_knife4_test.dart
// （臨時庫＋FakePathProvider＋SharedPreferences mock，絕不碰真實 brain_container.db）。
// ⚠ 本 suite 需要 TestWidgetsFlutterBinding（SharedPreferences mock），而 binding
// 會把所有 HttpClient 流量截成 400（flutter_test HttpOverrides）——所以打 MCP
// server 走【原生 Socket 手寫 HTTP/1.1】（HttpServer 端不受 binding 攔截）。
// server 用 createForTesting＋OS 分配 free port，絕不撞活體 8420。

@TestOn('mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/bridge_mcp_server.dart';
import 'package:bridge_app/services/canvas_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite_vector/sqlite_vector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BridgeMcpServer server;
  late int actualPort;
  late Directory brainTmpDir;

  setUpAll(() async {
    // ── BrainDatabase 臨時庫（② 需要，比照 knife4 手法）──
    brainTmpDir = Directory.systemTemp.createTempSync('mcp_r27_brain_');
    sqlite3.loadSqliteVectorExtension();
    SharedPreferences.setMockInitialValues({'vault_db_directory': brainTmpDir.path});
    PathProviderPlatform.instance = _FakePathProvider(brainTmpDir.path);
    await BrainDatabase.instance.initialize();

    // ── MCP server（free port，不撞活體 8420）──
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    actualPort = probe.port;
    await probe.close(force: true);
    server = BridgeMcpServer.createForTesting(port: actualPort);
    await server.start();
  });

  tearDownAll(() async {
    await server.stop();
    BrainDatabase.instance.close();
    brainTmpDir.deleteSync(recursive: true);
  });

  // ── ③ schema 文字鎖（先跑，無副作用）────────────────────────
  test('殘項③ screenshot/canvas_screenshot schema 明寫限畫布頁＋導向 app_look', () async {
    final res = await _httpGet('http://127.0.0.1:$actualPort/mcp/tools');
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final tools = (body['tools'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final desc = {
      for (final t in tools) t['name'] as String: t['description'] as String,
    };
    for (final name in ['screenshot', 'canvas_screenshot']) {
      expect(desc[name], contains('限畫布頁'), reason: '$name 未聲明畫布限定');
      expect(desc[name], contains('會報錯'), reason: '$name 未聲明離頁報錯');
      expect(desc[name], contains('app_look'), reason: '$name 未導向全域截圖工具');
    }
    // ② schema 同步鎖：kind 描述補「自動偵測」
    final galaxyEdit =
        tools.firstWhere((t) => t['name'] == 'galaxy_edit');
    final kindDesc = ((galaxyEdit['inputSchema'] as Map)['properties']
            as Map)['kind'] as Map;
    expect(kindDesc['description'], contains('自動偵測'));
    // ① schema 同步鎖：create_canvas 補 name 別名
    final createCanvas =
        tools.firstWhere((t) => t['name'] == 'create_canvas');
    final props = (createCanvas['inputSchema'] as Map)['properties'] as Map;
    expect(props.containsKey('name'), isTrue,
        reason: 'create_canvas schema 未收 name 別名');
  });

  // ── ① create_canvas name 寫入 title ─────────────────────────
  group('殘項① create_canvas name→title', () {
    late Directory canvasDir;

    setUp(() async {
      canvasDir = await Directory.systemTemp.createTemp('r27_canvases');
      CanvasStore.debugSetStorageDirectory(canvasDir);
      server.onLoadCanvas = (_) {}; // create handler 的 503 守衛放行
      server.onListCanvases = null; // 走持久層 fallback（list 回真實 title）
    });

    tearDown(() {
      CanvasStore.debugSetStorageDirectory(null);
      server.onLoadCanvas = null;
      canvasDir.deleteSync(recursive: true);
    });

    Future<Map<String, dynamic>> callTool(
            String tool, Map<String, dynamic> args, int id) async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {
            'name': tool,
            'arguments': args,
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': tool,
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      return body['result'] as Map<String, dynamic>;
    }

    test('帶 name 建立 → list_canvases 回該 name（不準未命名畫布）', () async {
      final created =
          await callTool('create_canvas', {'name': 'R27命名測試'}, 7101);
      expect(created['success'], true);
      expect(created['title'], 'R27命名測試');
      final listed = await callTool('list_canvases', {}, 7102);
      final canvases = listed['canvases'] as List<dynamic>;
      expect(canvases, isNotEmpty);
      expect(
        canvases.any((c) => c['title'] == 'R27命名測試'),
        isTrue,
        reason: 'create(name) 後清單查無該標題——name 又掉了',
      );
    });

    test('title 與 name 並帶 → title 優先', () async {
      final created = await callTool(
          'create_canvas', {'title': '正宮標題', 'name': '別名標題'}, 7103);
      expect(created['title'], '正宮標題');
      // 落盤對帳（持久層 title 欄）
      final persisted = jsonDecode(
          File('${canvasDir.path}/canvases.json').readAsStringSync()) as List<dynamic>;
      final row = persisted.firstWhere(
          (c) => c['id'] == created['canvasId']) as Map<String, dynamic>;
      expect(row['title'], '正宮標題');
    });

    test('兩者皆缺 → 落「未命名畫布」；空白字串同視未命名', () async {
      final a = await callTool('create_canvas', {}, 7104);
      expect(a['title'], '未命名畫布');
      final b = await callTool('create_canvas', {'name': '   '}, 7105);
      expect(b['title'], '未命名畫布');
    });
  });

  // ── ② galaxy_edit kind 自動偵測 ─────────────────────────────
  group('殘項② galaxy_edit kind 自動偵測', () {
    // ⚠ BrainDatabase.instance.db 只在 setUpAll 後可取（group body 是
    // collect 期執行，那時尚未 initialize——遲绑定，測試體內才取）。
    Database db() => BrainDatabase.instance.db;

    void seedMemory(String id) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      db().execute(
        "INSERT OR REPLACE INTO memories (id, content, room, sub_category, "
        "agent, companion_id, source, tags, created_at, updated_at) "
        "VALUES (?, 'r27種子記憶', 'test', 'reflection', 'test', '', 'test', "
        "'[]', ?, ?)",
        [id, nowMs, nowMs],
      );
    }

    Future<Map<String, dynamic>> callTool(
            Map<String, dynamic> args, int id) async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {
            'name': 'galaxy_edit',
            'arguments': args,
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'galaxy_edit',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      return body['result'] as Map<String, dynamic>;
    }

    test('不帶 kind 寫 memory tags → 成功（自動偵測命中 memories 表）', () async {
      seedMemory('r27-mem-autodetect');
      final r = await callTool({
        'op': 'tags',
        'id': 'r27-mem-autodetect',
        'tags': ['r27', '自動偵測'],
      }, 7201);
      expect(r['ok'], true, reason: '不帶 kind 的 memory tags 寫入失敗：$r');
      // 落盤對帳：tags 真的進 memories 表（不是 asset_index 假命中）
      final row = db()
          .select('SELECT tags FROM memories WHERE id=?', ['r27-mem-autodetect'])
          .single;
      final tags = jsonDecode(row['tags'] as String) as List<dynamic>;
      expect(tags, containsAll(['r27', '自動偵測']));
    });

    test('顯式 kind 仍優先：kind=asset 打 memory id → 404（不走 memory 路）', () async {
      seedMemory('r27-mem-explicit');
      final r = await callTool({
        'op': 'tags',
        'kind': 'asset',
        'id': 'r27-mem-explicit',
        'tags': ['不該寫入'],
      }, 7202);
      expect(r['ok'], false, reason: '顯式 kind=asset 被自動偵測覆蓋：$r');
      final row = db()
          .select('SELECT tags FROM memories WHERE id=?', ['r27-mem-explicit'])
          .single;
      expect(row['tags'], '[]', reason: '顯式 asset 竟寫進 memory——優先序破了');
    });

    test('幽靈 id（兩表皆非）→ ok:false（假成功族維持零）', () async {
      final r = await callTool({
        'op': 'tags',
        'id': 'r27-ghost-does-not-exist',
        'tags': ['幽靈'],
      }, 7203);
      expect(r['ok'], false);
    });
  });
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

// ── 原生 Socket HTTP helpers ────────────────────────────────
// flutter_test binding 的 HttpOverrides 把 HttpClient 全截成 400，
// 但 raw Socket 不受影響——用最小 HTTP/1.1 手寫請求打本機 server。

Future<_HttpResponse> _httpGet(String url) async {
  final uri = Uri.parse(url);
  return _rawRequest(uri.port, 'GET', uri.path, null);
}

Future<_HttpResponse> _httpPost(
  String url, {
  required Map<String, dynamic> body,
  Map<String, String>? headers,
}) async {
  final uri = Uri.parse(url);
  return _rawRequest(
    uri.port,
    'POST',
    uri.path,
    // JSON 一律 UTF-8 bytes
    utf8.encode(jsonEncode(body)),
    headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
  );
}

Future<_HttpResponse> _rawRequest(
  int port,
  String method,
  String path,
  List<int>? bodyBytes, {
  Map<String, String>? headers,
}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
      timeout: const Duration(seconds: 5));
  try {
    final sb = StringBuffer()
      ..write('$method $path HTTP/1.1\r\n')
      ..write('host: 127.0.0.1:$port\r\n')
      ..write('connection: close\r\n');
    if (bodyBytes != null) {
      sb.write('content-length: ${bodyBytes.length}\r\n');
    }
    headers?.forEach((k, v) => sb.write('$k: $v\r\n'));
    sb.write('\r\n');
    socket.write(sb.toString());
    if (bodyBytes != null) socket.add(bodyBytes);
    await socket.flush();
    final bytes = <int>[];
    await for (final chunk in socket) {
      bytes.addAll(chunk);
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final split = text.indexOf('\r\n\r\n');
    if (split < 0) return _HttpResponse(0, '');
    final headLine = text.split('\r\n').first; // HTTP/1.1 200 OK
    final status = int.tryParse(headLine.split(' ').elementAtOrNull(1) ?? '') ?? 0;
    return _HttpResponse(status, text.substring(split + 4));
  } finally {
    socket.destroy();
  }
}

class _HttpResponse {
  final int statusCode;
  final String body;
  _HttpResponse(this.statusCode, this.body);
}

// 確保 shelf import 沒被 lint 抱怨（測試不需要直接用 Response）
// ignore: unused_element
Response _unusedShelfImport() => Response.ok('{}');
