// github_lookup_tool_test.dart
// [2026-12-28 github-lookup] github_lookup 工具單元測試——dio fake adapter，零網路
//
// 覆蓋：
// - repo 解析：slug / GitHub URL（含 /tree/... 子路徑）/ 非 GitHub 網址→失敗白話
// - 四種 mode：readme（截 4000）/ tree（列名）/ release（404→無 release）/ search（列 full_name）
// - 403 rate limit：x-ratelimit-remaining=0 → 「額度用罄」
// - 註冊＋安全清單：registry 含 github_lookup、interruptSafeTools 含 github_lookup

import 'dart:convert';
import 'dart:typed_data';

import 'package:bridge_app/services/agent_loop/agent_loop_tools/github_lookup_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_safety.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 極簡 dio HttpClientAdapter fake——錄下請求、回預設 response。
/// 不依賴 http_mock_adapter（pubspec 無此 dev dep）。
class FakeAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  final void Function(RequestOptions options)? onRequest;
  final ResponseBody Function(RequestOptions options) responder;

  FakeAdapter({required this.responder, this.onRequest});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    onRequest?.call(options);
    return responder(options);
  }

  @override
  void close({bool force = false}) {}
}

/// 建測試用工具：dio 掛 FakeAdapter
GithubLookupTool _toolWith(FakeAdapter adapter) {
  final dio = Dio(BaseOptions(
    headers: {'User-Agent': 'bridge-app'},
  ));
  dio.httpClientAdapter = adapter;
  return GithubLookupTool(dio: dio);
}

ResponseBody _json(int status, Object? body, {Map<String, List<String>> headers = const {}}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: headers,
  );
}

ResponseBody _raw(int status, String text, {Map<String, List<String>> headers = const {}}) {
  return ResponseBody.fromString(text, status, headers: headers);
}

Map<String, List<String>> _rate({String remaining = '59'}) => {
      'x-ratelimit-remaining': [remaining],
      'content-type': ['application/json; charset=utf-8'],
    };

void main() {
  group('repo 解析', () {
    test("'flutter/flutter' → owner=flutter repo=flutter", () {
      final r = GithubLookupTool.parseRepo('flutter/flutter');
      expect(r, isNotNull);
      expect(r!.owner, 'flutter');
      expect(r.repo, 'flutter');
      expect(r.slug, 'flutter/flutter');
    });

    test('GitHub URL 含 /tree/master/packages → 取前兩段', () {
      final r = GithubLookupTool.parseRepo(
          'https://github.com/flutter/flutter/tree/master/packages');
      expect(r, isNotNull);
      expect(r!.slug, 'flutter/flutter');
    });

    test('GitHub URL 帶 .git 尾 → 去尾', () {
      final r = GithubLookupTool.parseRepo('https://github.com/flutter/flutter.git');
      expect(r!.slug, 'flutter/flutter');
    });

    test("'https://gitlab.com/x/y' → null（非 GitHub）", () {
      expect(GithubLookupTool.parseRepo('https://gitlab.com/x/y'), isNull);
    });

    test("'flutter'（單段）→ null", () {
      expect(GithubLookupTool.parseRepo('flutter'), isNull);
    });

    test("空字串 → null", () {
      expect(GithubLookupTool.parseRepo('   '), isNull);
    });

    test("mode=readme 傳 gitlab 網址 → success:false 白話，且零 HTTP 請求", () async {
      final adapter = FakeAdapter(responder: (o) => _raw(200, 'should not be called'));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'https://gitlab.com/x/y', 'mode': 'readme'});
      expect(res.success, isFalse);
      expect(res.content, contains('無法辨識 repo'));
      expect(res.content, contains('owner/repo'));
      expect(adapter.requests, isEmpty);
    });
  });

  group('mode=readme', () {
    test('raw markdown → 成功，含 slug 標題，未截斷', () async {
      final adapter = FakeAdapter(
        responder: (o) => _raw(200, '# Hello\n\nWorld.', headers: _rate()),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'flutter/flutter'});

      expect(res.success, isTrue);
      expect(res.content, contains('# flutter/flutter README'));
      expect(res.content, contains('# Hello'));
      expect(res.metadata?['mode'], 'readme');
      expect(res.metadata?['repo'], 'flutter/flutter');
      expect(res.metadata?['truncated'], isFalse);
      expect(res.metadata?['rateRemaining'], 59);

      // 打到正確 endpoint，帶 raw Accept
      final req = adapter.requests.single;
      expect(req.uri.toString(), 'https://api.github.com/repos/flutter/flutter/readme');
      expect(req.headers['Accept'], 'application/vnd.github.raw');
    });

    test('超過 4000 字 → 截斷並標註「(已截斷)」', () async {
      final longText = 'x' * 4500;
      final adapter = FakeAdapter(responder: (o) => _raw(200, longText, headers: _rate()));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'readme'});

      expect(res.success, isTrue);
      expect(res.content, contains('(已截斷)'));
      expect(res.content, isNot(contains('x' * 4001)));
      expect(res.metadata?['truncated'], isTrue);
    });

    test('404 → success:false，白話「不存在或私有」', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(404, {'message': 'Not Found'}),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'nope/nope'});
      expect(res.success, isFalse);
      expect(res.content, contains('404'));
      expect(res.content, contains('不存在或私有'));
    });
  });

  group('mode=tree', () {
    test('根目錄 → 列 name/type/size', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, [
              {'name': 'packages', 'type': 'dir'},
              {'name': 'README.md', 'type': 'file', 'size': 2048},
            ], headers: _rate(remaining: '30')),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'flutter/flutter', 'mode': 'tree'});

      expect(res.success, isTrue);
      expect(res.content, contains('# flutter/flutter 目錄樹 /'));
      expect(res.content, contains('[dir] packages/'));
      expect(res.content, contains('[file] README.md'));
      expect(res.content, contains('2.0 KB'));
      expect(res.metadata?['mode'], 'tree');
      expect(res.metadata?['rateRemaining'], 30);

      final req = adapter.requests.single;
      expect(req.uri.toString(), 'https://api.github.com/repos/flutter/flutter/contents');
    });

    test("path='packages' → endpoint 帶子路徑", () async {
      final adapter = FakeAdapter(responder: (o) => _json(200, [], headers: _rate()));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'tree', 'path': '/packages/'});

      expect(res.success, isTrue);
      expect(res.content, contains('此目錄為空'));
      expect(adapter.requests.single.uri.toString(),
          'https://api.github.com/repos/a/b/contents/packages');
    });

    test('path 不是目錄（回 Map）→ 白話失敗', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, {'name': 'README.md', 'type': 'file'}),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'tree', 'path': 'README.md'});
      expect(res.success, isFalse);
      expect(res.content, contains('不是目錄'));
    });
  });

  group('mode=release', () {
    test('有 release → tag/published/body', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, {
              'tag_name': 'v3.44.0',
              'published_at': '2026-12-01T00:00:00Z',
              'body': 'Bug fixes and performance improvements.',
            }, headers: _rate()),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'flutter/flutter', 'mode': 'release'});

      expect(res.success, isTrue);
      expect(res.content, contains('# flutter/flutter 最新 release'));
      expect(res.content, contains('tag: v3.44.0'));
      expect(res.content, contains('published: 2026-12-01'));
      expect(res.content, contains('Bug fixes'));
      expect(res.metadata?['truncated'], isFalse);

      expect(adapter.requests.single.uri.toString(),
          'https://api.github.com/repos/flutter/flutter/releases/latest');
    });

    test('body 超 800 字 → 截斷', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, {'tag_name': 'v1', 'published_at': 'x', 'body': 'y' * 900},
            headers: _rate()),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'release'});
      expect(res.success, isTrue);
      expect(res.content, contains('(已截斷)'));
      expect(res.metadata?['truncated'], isTrue);
    });

    test('404 → 「無 release」白話', () async {
      final adapter = FakeAdapter(responder: (o) => _json(404, {'message': 'Not Found'}));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'release'});
      expect(res.success, isFalse);
      expect(res.content, contains('404'));
      expect(res.content, contains('不存在或私有'));
      expect(res.content, contains('無 release'));
    });
  });

  group('mode=search', () {
    test('items → 列 full_name/stars/description/html_url', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, {
              'total_count': 2,
              'items': [
                {
                  'full_name': 'flutter/flutter',
                  'stargazers_count': 170000,
                  'description': 'Flutter makes it easy',
                  'html_url': 'https://github.com/flutter/flutter',
                },
                {
                  'full_name': 'dart-lang/sdk',
                  'stargazers_count': 10000,
                  'description': null,
                  'html_url': 'https://github.com/dart-lang/sdk',
                },
              ],
            }, headers: _rate(remaining: '10')),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'mode': 'search', 'query': 'flutter framework'});

      expect(res.success, isTrue);
      expect(res.content, contains('# GitHub 搜尋「flutter framework」'));
      expect(res.content, contains('1. flutter/flutter'));
      expect(res.content, contains('⭐170000'));
      expect(res.content, contains('Flutter makes it easy'));
      expect(res.content, contains('https://github.com/flutter/flutter'));
      expect(res.content, contains('2. dart-lang/sdk'));
      expect(res.content, contains('（無描述）'));
      expect(res.metadata?['mode'], 'search');
      expect(res.metadata?['repo'], isNull);
      expect(res.metadata?['rateRemaining'], 10);

      final req = adapter.requests.single;
      expect(req.uri.path, '/search/repositories');
      expect(req.queryParameters['q'], 'flutter framework');
      expect(req.queryParameters['sort'], 'stars');
      expect(req.queryParameters['per_page'], 5);
    });

    test('items 空 → 「沒有找到」', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(200, {'total_count': 0, 'items': []}, headers: _rate()),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'mode': 'search', 'query': 'zzzznothingzzzz'});
      expect(res.success, isTrue);
      expect(res.content, contains('沒有找到'));
    });

    test('缺 query → 失敗白話，零 HTTP', () async {
      final adapter = FakeAdapter(responder: (o) => _raw(200, ''));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'mode': 'search'});
      expect(res.success, isFalse);
      expect(res.content, contains('query'));
      expect(adapter.requests, isEmpty);
    });
  });

  group('錯誤處理', () {
    test('403 且 x-ratelimit-remaining=0 → 「額度用罄」＋ 分鐘數', () async {
      final resetEpoch = DateTime.now().add(const Duration(minutes: 7)).millisecondsSinceEpoch ~/ 1000;
      final adapter = FakeAdapter(
        responder: (o) => _json(403, {'message': 'API rate limit exceeded'}, headers: {
          'x-ratelimit-remaining': ['0'],
          'x-ratelimit-reset': ['$resetEpoch'],
        }),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'flutter/flutter'});

      expect(res.success, isFalse);
      expect(res.content, contains('額度用罄'));
      expect(res.content, contains('分鐘後再試'));
      expect(res.content, contains('工具執行失敗（github_lookup）'));
    });

    test('403 但 remaining≠0（例如 UA 被拒）→ 一般錯誤，不誤報額度', () async {
      final adapter = FakeAdapter(
        responder: (o) => _json(403, {'message': 'Forbidden'}, headers: {
          'x-ratelimit-remaining': ['42'],
        }),
      );
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b'});
      expect(res.success, isFalse);
      expect(res.content, contains('HTTP 403'));
      expect(res.content, isNot(contains('額度用罄')));
    });

    test('未知 mode → 失敗白話', () async {
      final adapter = FakeAdapter(responder: (o) => _raw(200, ''));
      final tool = _toolWith(adapter);
      final res = await tool.execute({'repo': 'a/b', 'mode': 'nope'});
      expect(res.success, isFalse);
      expect(res.content, contains('未知 mode'));
      expect(adapter.requests, isEmpty);
    });

    test('連線逾時 → 逾時白話', () async {
      final adapter = FakeAdapter(responder: (o) => throw Exception('unused'));
      final dio = Dio(BaseOptions(headers: {'User-Agent': 'bridge-app'}))
        ..httpClientAdapter = adapter;
      // 攔截器直接拋 connectionTimeout
      dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        h.reject(DioException.connectionTimeout(
          timeout: const Duration(seconds: 15),
          requestOptions: o,
          error: 'timeout',
        ));
      }));
      final tool = GithubLookupTool(dio: dio);
      final res = await tool.execute({'repo': 'a/b'});
      expect(res.success, isFalse);
      expect(res.content, contains('逾時'));
    });
  });

  group('註冊＋安全清單', () {
    test('AgentSafety.interruptSafeTools 含 github_lookup', () {
      expect(AgentSafetyConstraints.isInterruptSafe('github_lookup'), isTrue);
    });

    test('AgentToolRegistry 預設工具集含 github_lookup，且介面正確', () {
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      expect(registry.has('github_lookup'), isTrue);
      final tools = registry.active;
      final names = tools.map((t) => t.name).toSet();
      expect(names, contains('github_lookup'));
      final tool = tools.firstWhere((t) => t.name == 'github_lookup');
      expect(tool.description, contains('GitHub'));
      final specNames = tool.paramSpecs.map((p) => p.name).toList();
      expect(specNames, containsAll(['repo', 'mode', 'path', 'query']));
      final mode = tool.paramSpecs.firstWhere((p) => p.name == 'mode');
      expect(mode.defaultValue, 'readme');
    });
  });
}
