// canvas_mcp_server_test.dart
// L1 驗證 — Bridge App Canvas MCP Server (MCP 2026-07-28 標準)
//
// [小葵 2026-08-05] MCP 2026-07-28 升級驗證測試
//
// 測試範圍：
// 1. 舊 REST 端點向後相容：GET /health, GET /state
// 2. 升級後的 tools/list：resultType=complete + ttlMs + cacheScope + _meta.serverInfo
// 3. 升級後的 /mcp/discover：protocolVersion: 2026-07-28
// 4. POST /mcp JSON-RPC 2.0 dispatch：server/discover, tools/list, tools/call
// 5. 標準錯誤碼：-32020 HeaderMismatch、-32022 UnsupportedProtocolVersion、
//                 -32021 MissingRequiredClientCapability
//
// 實作策略：
// 用 `createForTesting(port: 0)` 建立獨立 instance，server 啟動後 shelf 會把 OS 分配的
// 實際 port 寫回 `_server.port`。測試結束後 stop() 釋放。
//
// 為什麼用 E2E (HTTP) 而非直接呼叫 handler？
// BridgeMcpServer 的 handler 都是 library-private (`_` 開頭)，外部無法 import 訪問。
// 透過 HttpClient 打真實 endpoint 是最真實的驗證路徑，且 port=0 確保不撞 8420。

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/bridge_mcp_server.dart';
import 'package:bridge_app/services/canvas_store.dart'; // [夜戰修復①] debugSetStorageDirectory 注入持久層
import 'package:bridge_app/services/conversation_activity_store.dart'; // [急救刀 E4 2026-12-25] loop_vitals 登記表
import 'package:bridge_app/services/conversation_store.dart'; // [夜戰修復②] 對話流持久層注入
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart';

void main() {
  group('BridgeMcpServer — L1 MCP 2026-07-28 驗證', () {
    late BridgeMcpServer server;
    late int actualPort;

    setUpAll(() async {
      // 用一個短暫 HttpServer 探測 OS 分配的 free port，再關掉
      // 這避免 port 8420（Flutter App 佔用）衝突
      final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = probe.port;
      await probe.close(force: true);

      server = BridgeMcpServer.createForTesting(port: freePort);
      await server.start();
      actualPort = freePort;
    });

    tearDownAll(() async {
      await server.stop();
    });

    // ── 舊 REST 端點（向後相容）──────────────────────
    test('GET /health → 200 + status: ok', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/health');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['status'], 'ok');
      expect(body['service'], 'bridge-mcp');
    });

    test('GET /state → callback 未接線時 503', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/state');
      expect(res.statusCode, 503);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error'], contains('Canvas controller not connected'));
    });

    test('GET /state → 接線 onGetState callback 後回傳 state', () async {
      server.onGetState = () async => {
            'nodes': [
              {'id': 'n1', 'type': 'llm', 'x': 100, 'y': 200},
            ],
            'connections': <Map<String, dynamic>>[],
            'viewport': {'x': 0, 'y': 0, 'zoom': 1.0},
          };
      final res = await _httpGet('http://127.0.0.1:$actualPort/state');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['nodes'], isA<List<dynamic>>());
      expect((body['nodes'] as List).length, 1);
      expect((body['nodes'] as List).first['id'], 'n1');
      // 清掉 callback 避免污染後續測試
      server.onGetState = null;
    });

    // ── 升級後的 tools/list（CacheableResult）──────────
    test('GET /mcp/tools → 帶 resultType=complete + ttlMs + cacheScope + _meta.serverInfo', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/mcp/tools');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;

      // MCP 2026-07-28 必填欄位
      expect(body['resultType'], 'complete');
      expect(body['ttlMs'], 60000);
      expect(body['cacheScope'], 'private');

      // _meta.serverInfo（SEP-2549）
      final meta = body['_meta'] as Map<String, dynamic>;
      expect(meta, isNotNull);
      final serverInfo = meta['io.modelcontextprotocol/serverInfo'] as Map<String, dynamic>;
      expect(serverInfo['name'], 'bridge-mcp');
      expect(serverInfo['version'], '2.0.0');
      expect(serverInfo['title'], 'Bridge App Canvas MCP Server');

      // 至少要有 tools 列表（持續新增工具；2026-09-22 實際 14）
      final tools = body['tools'] as List<dynamic>;
      expect(tools.length, greaterThanOrEqualTo(11));
    });

    // ── GET /mcp/discover（MCP 2026-07-28）────────────
    test('GET /mcp/discover → 帶 protocolVersion: 2026-07-28', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/mcp/discover');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['resultType'], 'complete');
      expect(body['protocolVersion'], '2026-07-28');
      expect(body['supportedVersions'], ['2026-07-28']);
      expect(body['capabilities'], isA<Map<String, dynamic>>());
      expect((body['capabilities'] as Map)['tools'], isNotNull);
      expect(body['serverInfo']['name'], 'bridge-mcp');
    });

    // ── POST /mcp JSON-RPC 2.0 dispatch ─────────────
    test('POST /mcp server/discover → 回 protocolVersion + capabilities', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'server/discover',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'server/discover',
        },
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['jsonrpc'], '2.0');
      expect(body['id'], 1);
      final result = body['result'] as Map<String, dynamic>;
      expect(result['protocolVersion'], '2026-07-28');
    });

    // [開光 P0 2026-09-26] 22 → 28：app_view/render_layer/vector_search/get_agent_debug
    // 首次納入 + auto_layout/get_last_response 補收錄。發現新工具時更新此數字。
    // [開光 P1 2026-09-26] 28 → 30：app_look（語意化視網膜）+ window_map（心之地圖）。
    // [開光 P2 2026-09-26] 30 → 32：app_tap（語意點擊）+ canvas_zoom（縮放讀寫）
    // [開光 P3 2026-09-26] 32 → 34：app_permissions（權限即地圖）+ window_control（視窗管理）
    // [S1+S2 合併 2026-10-12] 48（app_look/app_tap 雙 schema 重複註冊）→ 43：
    // app_look 與 app_tap 各自雙 schema 合併為一份，重複註冊終結。
    test('POST /mcp tools/list → 50 tools + 每個有 inputSchema (JSON Schema 2020-12)', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/list',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
        },
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final result = body['result'] as Map<String, dynamic>;
      expect(result['resultType'], 'complete');
      expect(result['ttlMs'], 60000);
      expect(result['cacheScope'], 'private');
      final tools = result['tools'] as List<dynamic>;
      // [開光 P0 2026-09-26] 22 → 28（見 test 名稱註解）
      // [開光 P1 2026-09-26] 28 → 30：app_look + window_map
      // [開光 P3 2026-09-26] 32 → 34：app_permissions + window_control
      // [S1+S2 合併 2026-10-12] 48 → 43：app_look/app_tap 雙 schema 合併
      expect(tools.length, 51); // [A線 1022] 48→49→50；[夜戰修復③ 2026-11-26] canvas_screenshot 別名 50→51

      // 每個 tool 都必須有 inputSchema（JSON Schema 2020-12 結構）
      for (final t in tools) {
        final tool = t as Map<String, dynamic>;
        expect(tool['name'], isA<String>());
        expect(tool['inputSchema'], isA<Map<String, dynamic>>());
        expect((tool['inputSchema'] as Map)['type'], 'object');
      }
    });

    test('POST /mcp tools/call list_canvases → 接線 callback 後回 canvases', () async {
      server.onListCanvases = () => [
            {'id': 'c1', 'name': '主畫布', 'tabIndex': 0},
            {'id': 'c2', 'name': '測試畫布', 'tabIndex': 1},
          ];
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'list_canvases',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'list_canvases',
        },
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final result = body['result'] as Map<String, dynamic>;
      expect(result['resultType'], 'complete');
      final canvases = result['canvases'] as List<dynamic>;
      expect(canvases.length, 2);
      expect(canvases.first['id'], 'c1');
      server.onListCanvases = null;
    });

    test('POST /mcp tools/call navigate_to_canvas → 觸發 callback', () async {
      var triggered = false;
      server.onNavigateToCanvas = () {
        triggered = true;
      };
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'tools/call',
          'params': {
            'name': 'navigate_to_canvas',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'navigate_to_canvas',
        },
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['result']['success'], true);
      expect(body['result']['message'], contains('畫布'));
      expect(triggered, isTrue);
    });

    // ── [開光 P0 · 小葵 2026-09-26] 單一真相源 + 眼/腦工具 ──────────
    test('開光：GET /mcp/tools 與 tools/list 同源（單一真相源）', () async {
      final restRes = await _httpGet('http://127.0.0.1:$actualPort/mcp/tools');
      final rpcRes = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 100,
          'method': 'tools/list',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
        },
      );
      final restBody = jsonDecode(restRes.body) as Map<String, dynamic>;
      final rpcBody = jsonDecode(rpcRes.body) as Map<String, dynamic>;
      final restNames = (restBody['tools'] as List<dynamic>).map((t) => t['name']).toSet();
      final rpcNames = (rpcBody['result']['tools'] as List<dynamic>).map((t) => t['name']).toSet();
      expect(restNames.length, greaterThanOrEqualTo(26)); // 22 + 開光新增 4（等於 tools/list 同步）
      expect(restNames, equals(rpcNames)); // 同源鐵則：兩份清單完全一致
    });

    test('開光：dispatch schema 全收錄——清單列出的每個工具都必須有 case（反 get_last_response 蟲）', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/mcp/tools');
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final names = (body['tools'] as List<dynamic>).map((t) => t['name'] as String).toList();
      // 2026-09-26 開光後：27 個工具全部收錄
      expect(names, containsAll(<String>[
        'get_canvas_state', 'screenshot', 'add_node', 'connect', 'remove_node',
        'execute', 'navigate_to_canvas', 'send_chat', 'send_user_message',
        'send_canvas_message', 'inject_message', 'navigate', 'get_app_state',
        'list_canvases', 'load_canvas', 'get_annotations', 'get_latest_messages',
        'brain_reindex', 'set_node_params', 'get_node_params', 'clear_canvas',
        'load_template', 'auto_layout', 'get_last_response', 'app_view',
        'render_layer', 'vector_search', 'get_agent_debug',
        'app_look', 'window_map',
        'app_tap', 'canvas_zoom',
        'app_permissions', 'window_control',
        'create_canvas', // [T8①] 收編
        'app_type', // [A線 2026-10-22] 文字注入收編
        'diagnostic_report', // [小葵 2026-10-31 黑盒子] 刀二
        'canvas_screenshot', // [夜戰修復③ 2026-11-26] screenshot 官方別名
      ]));
      expect(names.length, 51); // [夜戰修復③ 2026-11-26] canvas_screenshot 別名（50→51）
    });

    test('開光：app_view（無 UI 測試環境）→ available:false 不炸', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 101,
          'method': 'tools/call',
          'params': {
            'name': 'app_view',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_view',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['result']['resultType'], 'complete');
      // 無渲染環境 AppRetina.capture 回 null → available:false（不是 throw）
      expect(body['result']['available'], false);
    });

    // ── [開光 P1 · 2026-09-26] app_look / window_map 專屬測試 ──────
    test('開光 P1：app_look 給無效 target → -32602 帶合法清單（不猜）', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 201,
          'method': 'tools/call',
          'params': {
            'name': 'app_look',
            'arguments': {'target': '不存在的頁面'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_look',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32602);
      expect(body['error']['message'], contains('home'));
      expect(body['error']['message'], contains('canvas'));
    });

    test('開光 P1：app_look target=app（不導航，拍當下）→ 測試環境 available:false', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 202,
          'method': 'tools/call',
          'params': {
            'name': 'app_look',
            'arguments': {'target': 'app'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_look',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      // 測試環境無 UI：導航不觸發（target=app），拍照優雅降級 available:false
      expect(body['result']['resultType'], 'complete');
      expect(body['result']['available'], false);
      expect(body['result']['target'], 'app');
    });

    test('開光 P1：window_map（無 window_manager 測試環境）→ 地圖優雅降級不炸', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 203,
          'method': 'tools/call',
          'params': {
            'name': 'window_map',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'window_map',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['result']['resultType'], 'complete');
      // 測試環境：window_manager 未初始化 → available:false 帶原因（誠實降級）
      expect(body['result']['mainWindow']['available'], false);
      // PID 必須有——地圖的基本盤
      expect(body['result']['pid'], isA<int>());
    });

    // ── [開光 P2 · 2026-09-26] app_tap / canvas_zoom 專屬測試 ──────
    test('開光 P2：app_tap 給無效 target → -32602 帶合法按鈕清單', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 301,
          'method': 'tools/call',
          'params': {
            'name': 'app_tap',
            'arguments': {'target': 'canvas_toolbar:爆炸按鈕'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_tap',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32602);
      expect(body['error']['message'], contains('canvas_toolbar:save'));
      expect(body['error']['message'], contains('canvas_toolbar:run'));
    });

    test('開光 P2：app_tap 未接線（測試環境無 workspace）→ -32603 誠實降級', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 302,
          'method': 'tools/call',
          'params': {
            'name': 'app_tap',
            'arguments': {'target': 'canvas_toolbar:save'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_tap',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      // 測試環境 onTap == null → -32603（不是 crash）
      expect(body['error']['code'], -32603);
      expect(body['error']['message'], contains('not connected'));
    });

    test('開光 P2：canvas_zoom 未接畫布（測試環境）→ -32603 誠實降級', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 303,
          'method': 'tools/call',
          'params': {
            'name': 'canvas_zoom',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'canvas_zoom',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      // 測試環境無前景 controller → -32603（誠實，不假成功）
      expect(body['error']['code'], -32603);
      expect(body['error']['message'], contains('Canvas controller not connected'));
    });

    // ── [開光 P3 · 2026-09-26] app_permissions / window_control 測試 ──
    test('開光 P3：app_permissions → 必含 entitlements 八欄 + dependencies 探測', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 401,
          'method': 'tools/call',
          'params': {
            'name': 'app_permissions',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_permissions',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final r = body['result'];
      expect(r['resultType'], 'complete');
      // entitlements 八欄齊全（codesign 在 CI 可能失敗→available:false 也是合法，但欄位必在）
      expect(r['entitlements'], isA<Map<String, dynamic>>());
      expect(r['dependencies'], isA<Map<String, dynamic>>());
      expect(r['dependencies'].containsKey('osascript'), true);
      expect(r['pid'], isA<int>());
    });

    test('開光 P3：window_control 無效 action → -32602 帶合法清單', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 402,
          'method': 'tools/call',
          'params': {
            'name': 'window_control',
            'arguments': {'action': '爆炸'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'window_control',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32602);
      expect(body['error']['message'], contains('focus'));
      expect(body['error']['message'], contains('restore'));
    });

    test('開光 P3：window_control focus（測試環境 window_manager 未初始化）→ success:false 誠實降級', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 403,
          'method': 'tools/call',
          'params': {
            'name': 'window_control',
            'arguments': {'action': 'focus'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'window_control',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final r = body['result'];
      expect(r['resultType'], 'complete');
      // 測試環境 window_manager 未初始化 → success:false 帶原因（UI 誠實鐵則）
      expect(r['success'], false);
      expect(r['message'], contains('window_manager'));
    });

    test('開光：vector_search 缺 q → -32602（參數驗證不靠撞）', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 102,
          'method': 'tools/call',
          'params': {
            'name': 'vector_search',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'vector_search',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32602);
      expect(body['error']['message'], contains('q required'));
    });

    test('開光：get_agent_debug（callback 未接線）→ available:false', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 103,
          'method': 'tools/call',
          'params': {
            'name': 'get_agent_debug',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'get_agent_debug',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['result']['resultType'], 'complete');
      expect(body['result']['available'], isFalse);
    });

    // ── 標準錯誤碼 ──────────────────────────────────
    test('POST /mcp HeaderMismatch (Mcp-Method 跟 body method 不一致) → -32020', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 5,
          'method': 'tools/list', // body 說 tools/list
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call', // header 說 tools/call → 不一致！
        },
      );
      expect(res.statusCode, 200); // JSON-RPC error 仍回 200
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32020);
      expect(body['error']['message'], contains('Header mismatch'));
    });

    test('POST /mcp UnsupportedProtocolVersion (header 帶 2025-11-25) → -32022', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 6,
          'method': 'tools/list',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2025-11-25', // 不支援的舊版
          'Mcp-Method': 'tools/list',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32022);
      expect(body['error']['message'], contains('Unsupported protocol version'));
    });

    test('POST /mcp MissingRequiredClientCapability (_meta 沒帶 clientCapabilities) → -32021', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 7,
          'method': 'tools/list',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              // 故意不帶 clientCapabilities
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32021);
      expect(body['error']['message'], contains('Missing required'));
      expect(body['error']['data']['requiredCapabilities'], contains('clientCapabilities'));
    });

    test('POST /mcp 不合法 JSON → -32700 (Parse error)', () async {
      final res = await _httpPostRaw(
        'http://127.0.0.1:$actualPort/mcp',
        '{ not json',
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32700);
    });

    test('POST /mcp Method not found → -32601', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 8,
          'method': 'nonexistent/method',
          'params': {
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'nonexistent/method',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], -32601);
    });

    // ── [夜戰修復 2026-11-26] 四件修復行為鎖 ──────────────────────

    test('夜戰① list_canvases 未開畫布頁（callback 未接線）→ fallback 持久層非空', () async {
      // 模擬「畫布活著但 canvas 頁沒開」：onListCanvases=null，
      // 持久層 CanvasStore（canvases.json）有貨。
      server.onListCanvases = null;
      final dir = await Directory.systemTemp.createTemp('nightfix_canvases');
      CanvasStore.debugSetStorageDirectory(dir);
      try {
        final now = DateTime.now().toIso8601String();
        File('${dir.path}/canvases.json').writeAsStringSync(jsonEncode([
          {'id': 'canvas-persisted-1', 'title': '持久層畫布', 'createdAt': now, 'updatedAt': now},
        ]));
        final res = await _httpPost(
          'http://127.0.0.1:$actualPort/mcp',
          body: {
            'jsonrpc': '2.0',
            'id': 9001,
            'method': 'tools/call',
            'params': {
              'name': 'list_canvases',
              'arguments': <String, dynamic>{},
              '_meta': {
                'io.modelcontextprotocol/protocolVersion': '2026-07-28',
                'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
              },
            },
          },
          headers: {
            'MCP-Protocol-Version': '2026-07-28',
            'Mcp-Method': 'tools/call',
            'Mcp-Name': 'list_canvases',
          },
        );
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final result = body['result'] as Map<String, dynamic>;
        expect(result['resultType'], 'complete');
        final canvases = result['canvases'] as List<dynamic>;
        expect(canvases, isNotEmpty, reason: '持久層有貨就絕不回空清單');
        expect(canvases.first['id'], 'canvas-persisted-1');
        expect(result['source'], contains('persisted'));
      } finally {
        CanvasStore.debugSetStorageDirectory(null);
        dir.deleteSync(recursive: true);
      }
    });

    test('夜戰①b list_canvases 頁面清單回空 → 同樣回落持久層', () async {
      server.onListCanvases = () => [];
      final dir = await Directory.systemTemp.createTemp('nightfix_canvases2');
      CanvasStore.debugSetStorageDirectory(dir);
      try {
        final now = DateTime.now().toIso8601String();
        File('${dir.path}/canvases.json').writeAsStringSync(jsonEncode([
          {'id': 'canvas-persisted-2', 'title': '空頁回落', 'createdAt': now, 'updatedAt': now},
        ]));
        final res = await _httpPost(
          'http://127.0.0.1:$actualPort/mcp',
          body: {
            'jsonrpc': '2.0',
            'id': 9002,
            'method': 'tools/call',
            'params': {
              'name': 'list_canvases',
              'arguments': <String, dynamic>{},
              '_meta': {
                'io.modelcontextprotocol/protocolVersion': '2026-07-28',
                'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
              },
            },
          },
          headers: {
            'MCP-Protocol-Version': '2026-07-28',
            'Mcp-Method': 'tools/call',
            'Mcp-Name': 'list_canvases',
          },
        );
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final result = body['result'] as Map<String, dynamic>;
        expect(result['resultType'], 'complete');
        expect(result['canvases'], isNotEmpty);
        expect(result['canvases'].first['id'], 'canvas-persisted-2');
      } finally {
        server.onListCanvases = null;
        CanvasStore.debugSetStorageDirectory(null);
        dir.deleteSync(recursive: true);
      }
    });

    test('夜戰② get_latest_messages limit → 真對話流（role/content/timestamp）', () async {
      final dir = await Directory.systemTemp.createTemp('nightfix_conv');
      ConversationStore.debugSetStorageDirectory(dir);
      try {
        final t0 = DateTime.now().subtract(const Duration(minutes: 3));
        File('${dir.path}/conversations.json').writeAsStringSync(jsonEncode([
          {
            'id': 'conv-nightfix',
            'title': '對話流測試',
            'createdAt': t0.toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
            'type': 'general',
            'messages': [
              for (int i = 0; i < 4; i++)
                {
                  'id': 'm$i',
                  'role': i.isEven ? 'user' : 'assistant',
                  'content': '訊息 $i',
                  'timestamp': t0.add(Duration(minutes: i)).toIso8601String(),
                },
            ],
          },
        ]));
        final res = await _httpPost(
          'http://127.0.0.1:$actualPort/mcp',
          body: {
            'jsonrpc': '2.0',
            'id': 9003,
            'method': 'tools/call',
            'params': {
              'name': 'get_latest_messages',
              'arguments': {'limit': 3},
              '_meta': {
                'io.modelcontextprotocol/protocolVersion': '2026-07-28',
                'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
              },
            },
          },
          headers: {
            'MCP-Protocol-Version': '2026-07-28',
            'Mcp-Method': 'tools/call',
            'Mcp-Name': 'get_latest_messages',
          },
        );
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final result = body['result'] as Map<String, dynamic>;
        expect(result['resultType'], 'complete');
        // 新欄位：最近 3 則（末 3 條、正序）
        final msgs = result['messages'] as List<dynamic>;
        expect(msgs.length, 3);
        expect(result['limit'], 3);
        expect(result['count'], 3);
        expect(msgs.last['role'], 'assistant');
        expect(msgs.last['content'], '訊息 3');
        expect(msgs.last['timestamp'], isA<String>());
        // 舊欄位相容：hasNewReply 仍在（lastAgentReply 空 → false＋message）
        expect(result.containsKey('hasNewReply'), isTrue);
      } finally {
        ConversationStore.debugSetStorageDirectory(null);
        dir.deleteSync(recursive: true);
      }
    });

    test('夜戰②b get_latest_messages 不足 limit 誠實回現有數（含 note）', () async {
      final dir = await Directory.systemTemp.createTemp('nightfix_conv2');
      ConversationStore.debugSetStorageDirectory(dir);
      try {
        final now = DateTime.now();
        File('${dir.path}/conversations.json').writeAsStringSync(jsonEncode([
          {
            'id': 'conv-short',
            'title': '短對話',
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
            'type': 'general',
            'messages': [
              {'id': 'm0', 'role': 'user', 'content': 'Only one', 'timestamp': now.toIso8601String()},
            ],
          },
        ]));
        final res = await _httpPost(
          'http://127.0.0.1:$actualPort/mcp',
          body: {
            'jsonrpc': '2.0',
            'id': 9004,
            'method': 'tools/call',
            'params': {
              'name': 'get_latest_messages',
              'arguments': <String, dynamic>{}, // 不給 limit → 預設 10
              '_meta': {
                'io.modelcontextprotocol/protocolVersion': '2026-07-28',
                'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
              },
            },
          },
          headers: {
            'MCP-Protocol-Version': '2026-07-28',
            'Mcp-Method': 'tools/call',
            'Mcp-Name': 'get_latest_messages',
          },
        );
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final result = body['result'] as Map<String, dynamic>;
        final msgs = result['messages'] as List<dynamic>;
        expect(msgs.length, 1); // 誠實：只有 1 則就回 1
        expect(result['limit'], 10);
        expect(result['note'], contains('不足'));
      } finally {
        ConversationStore.debugSetStorageDirectory(null);
        dir.deleteSync(recursive: true);
      }
    });

    test('夜戰③ canvas_screenshot 別名＝screenshot 同處理', () async {
      server.onScreenshot = () async => 'AUNqaW1nX2FsaWFz'; // 'AUimg_alias' base64
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 9005,
          'method': 'tools/call',
          'params': {
            'name': 'canvas_screenshot',
            'arguments': <String, dynamic>{},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'canvas_screenshot',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final result = body['result'] as Map<String, dynamic>;
      expect(result['resultType'], 'complete');
      expect(result['image'], 'AUNqaW1nX2FsaWFz');
      expect(result['format'], 'png');
      server.onScreenshot = null;
    });

    test('夜戰⑤ app_look target=brain → 指引在 message 主欄＋hint 欄＋alternativeTool', () async {
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/mcp',
        body: {
          'jsonrpc': '2.0',
          'id': 9006,
          'method': 'tools/call',
          'params': {
            'name': 'app_look',
            'arguments': {'target': 'brain'},
            '_meta': {
              'io.modelcontextprotocol/protocolVersion': '2026-07-28',
              'io.modelcontextprotocol/clientCapabilities': <String, dynamic>{},
            },
          },
        },
        headers: {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'app_look',
        },
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final result = body['result'] as Map<String, dynamic>;
      expect(result['resultType'], 'complete');
      expect(result['available'], false);
      // 醒目化三面夾擊：message 主欄 + hint（照 app_permissions 先例）+ alternativeTool
      expect(result['message'], contains('galaxy_view'));
      expect(result['hint'], contains('galaxy_view'));
      expect(result['alternativeTool'], 'galaxy_view');
    });

    // ── [abort route 2026-12-04 Blue 令] 遠端斷頭台 POST /abort_turn ──
    // 病例：DGX 長回合掛死吞訊息、畫面停在 home 儀表板＝UI 紅鈕不存在，
    // 需要不吃畫面的收場機制。鎖兩件事：未接線 503、接線後 200＋stopped 布爾。
    test('POST /abort_turn → onStopAgent 未接線時 503', () async {
      server.onStopAgent = null; // 明示未接線（setUpAll 全新實例本即 null，防前置測試殘留）
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 503);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error'], contains('stop handler not available'));
    });

    test('POST /abort_turn → 接線後 200 + stopped（true/false 都如實回報）', () async {
      server.onStopAgent = () => true;
      final resStopped = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(resStopped.statusCode, 200);
      final bodyStopped = jsonDecode(resStopped.body) as Map<String, dynamic>;
      expect(bodyStopped['success'], true);
      expect(bodyStopped['stopped'], true);

      server.onStopAgent = () => false; // 本來就沒在跑——不是錯誤，stopped:false
      final resIdle = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(resIdle.statusCode, 200);
      final bodyIdle = jsonDecode(resIdle.body) as Map<String, dynamic>;
      expect(bodyIdle['success'], true);
      expect(bodyIdle['stopped'], false);
      // [急救刀 E4 2026-12-25] stopped:false 自動附診斷 note——把盲訊變診斷訊。
      // 測試環境無記帳無登記迴路 → 應為「皆閒置」分支（或資料源全掛時不附欄）。
      final note = bodyIdle['note'];
      if (note != null) {
        expect(note, isA<String>());
        expect(note, contains('閒置'));
      }
      server.onStopAgent = null;
    });

    // ── [急救刀 E4 2026-12-25] 斷頭台診斷面 GET /loop_vitals ──
    // 病例：/abort_turn 回 {success:true, stopped:false} 時指揮官無法分辨
    // 「真閒置」vs「有迴路在跑但不可控」。鎖三態：200 全欄、503 全滅、
    // /abort_turn stopped:false 帶 note。
    test('GET /loop_vitals → 200 + 四欄齊（單例資料源在，fail-open 不炸）', () async {
      final res = await _httpGet('http://127.0.0.1:$actualPort/loop_vitals');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['success'], true);
      expect(body['activeChains'], isA<Map<String, dynamic>>());
      expect(body['registeredLoops'], isA<List<dynamic>>());
      // recentCallsPerMin/ledgerLastAt 允許 null（fail-open 欄位），但鍵必須在場。
      expect(body.containsKey('recentCallsPerMin'), true);
      expect(body.containsKey('ledgerLastAt'), true);
    });

    test('GET /loop_vitals → 登記表非空如實回報（ConversationActivityStore 在冊）', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      final owner = Object();
      store.start('e4-ghost-loop', owner);
      store.setStage('e4-ghost-loop', 'thinking');
      final res = await _httpGet('http://127.0.0.1:$actualPort/loop_vitals');
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final loops = body['registeredLoops'] as List;
      expect(loops.any((l) =>
          l['conversationId'] == 'e4-ghost-loop' &&
          l['stage'] == 'thinking' &&
          l['hasOwner'] == true), true);
      expect((body['activeChains'] as Map)['activityStoreRegistered'],
          greaterThanOrEqualTo(1));
      store.clearAllForTest();
    });

    test('POST /abort_turn → stopped:false 時 registeredLoops 非空 → note 指認幽靈迴路', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      store.start('e4-ghost-2', Object()); // 幽靈迴路：在冊但不在三個受控 controller 冊上
      server.onStopAgent = () => false; // 三 controller 輪詢打空
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['stopped'], false);
      final note = body['note'] as String?;
      // 幽靈分支（在冊 N 條）或記帳分支（近 60 秒有 call）都算如實指認。
      expect(note, isNotNull);
      expect(note!.contains('在冊') || note.contains('記帳'), isTrue);
      store.clearAllForTest();
      server.onStopAgent = null;
    });

    // ── [急救刀 E5 2026-12-25] 幽靈清場：/abort_turn × abortAllExternalRuns ──
    // 病例：/abort_turn stopped:false 只能看不能殺——E3 已讓外部迴路有可停的
    // run 註冊表，本刀補 MCP 側扳機（經 onAbortExternalRuns callback）。
    // 鎖三態：未接線跳過（欄位缺席不紅）、接線命中>0（欄位＋清場文案）、
    // 接線打空 0（欄位在、走原 idle note）。
    test('POST /abort_turn → onAbortExternalRuns 未接線：跳過，abortedExternalRuns 欄位缺席', () async {
      server.onAbortExternalRuns = null; // 明示未接線（fail-open，行為同 E4）
      server.onStopAgent = () => false;
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['success'], true);
      expect(body['stopped'], false);
      expect(body.containsKey('abortedExternalRuns'), false);
      server.onStopAgent = null;
    });

    test('POST /abort_turn → 假 callback 命中 N 條：abortedExternalRuns 欄位＋清場文案', () async {
      var calls = 0;
      server.onAbortExternalRuns = () {
        calls++;
        return 3; // 假裝打停 3 條未納管外部迴路
      };
      server.onStopAgent = () => false; // 三 controller 輪詢打空 → 幽靈清場路
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(calls, 1, reason: 'callback 應恰被打一次');
      expect(body['stopped'], false);
      expect(body['abortedExternalRuns'], 3);
      expect(body['note'], contains('已對 3 條未納管外部迴路補發中止'));
      server.onAbortExternalRuns = null;
      server.onStopAgent = null;
    });

    test('POST /abort_turn → 幽靈清場回 0：欄位如實回報 0＋回落原 idle note', () async {
      server.onAbortExternalRuns = () => 0; // 註冊表也空——真閒置
      server.onStopAgent = () => false;
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['abortedExternalRuns'], 0);
      final note = body['note'] as String?;
      if (note != null) {
        // 清場命中 0 → 不走清場文案，回到 E4 原三分支（idle/記帳/在冊）。
        expect(note.contains('補發中止'), false);
      }
      server.onAbortExternalRuns = null;
      server.onStopAgent = null;
    });

    test('POST /abort_turn → stopped:true 不觸發幽靈清場（受控路已停，零多餘副作用）', () async {
      var calls = 0;
      server.onAbortExternalRuns = () {
        calls++;
        return 1;
      };
      server.onStopAgent = () => true; // 有受控 controller 被喊停
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['stopped'], true);
      expect(calls, 0, reason: 'stopped:true 走受控路，不得再幽靈清場');
      expect(body.containsKey('abortedExternalRuns'), false);
      server.onAbortExternalRuns = null;
      server.onStopAgent = null;
    });

    // ── [收尾刀 K2 2026-12-26] 第三層：/abort_turn × ActivityStore.requestStop ──
    // 病例：E5 後 /abort_turn 仍回 {stopped:false, abortedExternalRuns:0,
    // note:"在冊 1 條（幽靈迴路不在三個受控 controller 冊上）"}——該迴路已在
    // ConversationActivityStore 登記 stop 鉤子（E3 registerStop），但
    // /abort_turn 沒走 requestStop 這條現成路。鎖四態：在冊有鉤子（欄位＋
    // 文案＋鉤子真被呼）、在冊無鉤子（如實 0）、stopped:true 不觸發、
    // 與 E5 疊加（兩欄並存、K2 文案優先）。
    // 衛生：clearAllForTest 不清 _runningStops，測試尾巴用 finish() 除名鉤子。
    test('POST /abort_turn → 在冊迴路有 stop 鉤子：abortedRegisteredLoops＋清場文案＋鉤子被呼', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      var stopCalls = 0;
      final owner = Object();
      store.start('k2-ghost-loop', owner);
      store.setStage('k2-ghost-loop', 'thinking');
      store.registerStop('k2-ghost-loop', () => stopCalls++); // E3 registerStop 鉤子
      server.onStopAgent = () => false; // 三 controller 輪詢打空
      server.onAbortExternalRuns = () => 0; // E5 run 註冊表也空（病例實錄）
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['stopped'], false);
      expect(body['abortedExternalRuns'], 0);
      expect(body['abortedRegisteredLoops'], 1);
      expect(stopCalls, 1, reason: '在冊 stop 鉤子應恰被呼一次');
      expect(body['note'], contains('已對 1 條在冊迴路補發中止'));
      expect(body['note'], contains('ConversationActivityStore.requestStop'));
      store.finish('k2-ghost-loop', owner: owner); // 除名鉤子＋銷帳
      store.clearAllForTest();
      server.onAbortExternalRuns = null;
      server.onStopAgent = null;
    });

    test('POST /abort_turn → 在冊但無 stop 鉤子：requestStop 打空，如實回 0', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      final owner = Object();
      store.start('k2-no-hook', owner); // 在冊但沒人 registerStop
      server.onStopAgent = () => false;
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['abortedRegisteredLoops'], 0);
      final note = body['note'] as String?;
      if (note != null) {
        // 打空 → 不走 K2 清場文案，回 E4 原三分支（在冊 N 條）。
        expect(note.contains('補發中止'), false);
      }
      store.finish('k2-no-hook', owner: owner);
      store.clearAllForTest();
      server.onStopAgent = null;
    });

    test('POST /abort_turn → stopped:true 不觸發第三層（在冊鉤子不得被呼）', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      var stopCalls = 0;
      final owner = Object();
      store.start('k2-stopped-true', owner);
      store.registerStop('k2-stopped-true', () => stopCalls++);
      server.onStopAgent = () => true; // 受控路已停
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['stopped'], true);
      expect(stopCalls, 0, reason: 'stopped:true 走受控路，不得再打在冊鉤子');
      expect(body.containsKey('abortedRegisteredLoops'), false);
      store.finish('k2-stopped-true', owner: owner);
      store.clearAllForTest();
      server.onStopAgent = null;
    });

    test('POST /abort_turn → E5＋K2 疊加：兩欄並存，K2 在冊文案優先', () async {
      final store = ConversationActivityStore.instance;
      store.clearAllForTest();
      var stopCalls = 0;
      final owner = Object();
      store.start('k2-both', owner);
      store.registerStop('k2-both', () => stopCalls++);
      server.onStopAgent = () => false;
      server.onAbortExternalRuns = () => 2; // E5 打停 2 條未納管
      final res = await _httpPost(
        'http://127.0.0.1:$actualPort/abort_turn',
        body: <String, dynamic>{},
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['abortedExternalRuns'], 2);
      expect(body['abortedRegisteredLoops'], 1);
      expect(stopCalls, 1);
      final note = body['note'] as String;
      expect(note, contains('已對 1 條在冊迴路補發中止'));
      expect(note, isNot(contains('未納管外部迴路')),
          reason: 'note 一句一支：K2 命中時走 K2 文案');
      store.finish('k2-both', owner: owner);
      store.clearAllForTest();
      server.onAbortExternalRuns = null;
      server.onStopAgent = null;
    });
  });
}

// ── HTTP helpers（stdlib dart:io HttpClient）──────────

Future<_HttpResponse> _httpGet(String url) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    return _HttpResponse(res.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

Future<_HttpResponse> _httpPost(
  String url, {
  required Map<String, dynamic> body,
  Map<String, String>? headers,
}) async {
  return _httpPostRaw(
    url,
    jsonEncode(body),
    headers: {
      'Content-Type': 'application/json',
      ...?headers,
    },
  );
}

Future<_HttpResponse> _httpPostRaw(
  String url,
  String body, {
  Map<String, String>? headers,
}) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse(url));
    // [開光 P1 2026-09-26] ContentType.json 預設 charset=latin-1，req.write(中文) 會炸
    // （Invalid argument (string): Contains invalid characters.）——JSON 一律 UTF-8 bytes。
    req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
    headers?.forEach((k, v) => req.headers.set(k, v));
    req.add(utf8.encode(body));
    final res = await req.close();
    final resBody = await res.transform(utf8.decoder).join();
    return _HttpResponse(res.statusCode, resBody);
  } finally {
    client.close(force: true);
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
