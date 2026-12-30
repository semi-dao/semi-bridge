// tavily_browser_adapter_test.dart
// [2026-12-28 tavily-browse] Tavily 搜尋備援 adapter 的單元測試
// ——無 token→needsProvider；dio 攔截器 mock 搜尋回應＋回抓（1 成功 1 失敗）
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/models/bridge_action.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';
import 'package:bridge_app/services/bridge_adapters/tavily_browser_adapter.dart';
import 'package:bridge_app/services/storage_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    StorageService.useTestTokenDirectory(
      Directory.systemTemp.createTempSync('tavily_token_'),
    );
    StorageService.debugClearLocalOnlyCache();
  });
  tearDown(() {
    StorageService.useTestTokenDirectory(null);
  });

  const action = BridgeAction(
    type: BridgeActionType.browse,
    prompt: '宜蘭今天天氣',
    provider: 'tavily',
  );

  /// 官方文件形狀的假回應
  const fakeSearchResponse = {
    'query': '宜蘭今天天氣',
    'answer': '宜蘭今天多雲，18 到 23 度。',
    'results': [
      {
        'title': '中央氣象署 宜蘭',
        'url': 'https://example.com/weather-ok',
        'content': '宜蘭多雲時晴 18-23 度',
        'score': 0.91,
      },
      {
        'title': '失連的來源',
        'url': 'https://example.com/weather-404',
        'content': '這頁會 404',
        'score': 0.7,
      },
      {
        'title': '第三筆（不回抓）',
        'url': 'https://example.com/weather-third',
        'content': '第三筆內容',
        'score': 0.5,
      },
      {
        'title': '沒 url 的髒資料（應被丟棄）',
        'content': 'no url',
      },
    ],
    'response_time': '1.2',
  };

  /// 建 mock dio：POST /search → fakeSearchResponse；
  /// GET weather-ok → 200 HTML；GET weather-404 → 404。
  Dio mockDio({Map<String, dynamic>? searchResponse, int searchStatus = 200}) {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path == TavilyBrowseAdapter.endpoint) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: searchStatus,
                data: searchResponse ?? fakeSearchResponse,
              ),
            );
            return;
          }
          if (options.path.contains('weather-ok')) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data:
                    '<html><head><title>T</title></head><body>'
                    '<nav>導覽</nav><main><p>宜蘭縣今天多雲時晴，氣溫 18&amp;deg;C。</p></main>'
                    '<footer>版權</footer></body></html>',
              ),
            );
            return;
          }
          if (options.path.contains('weather-404')) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 404,
                data: 'Not Found',
              ),
            );
            return;
          }
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              error: 'unexpected mock url ${options.path}',
            ),
          );
        },
      ),
    );
    return dio;
  }

  group('TavilyBrowseAdapter——身分', () {
    test('id/displayName/supportedTypes/canHandle', () {
      final a = TavilyBrowseAdapter(dio: Dio());
      expect(a.id, 'tavily');
      expect(a.displayName, 'Tavily 搜尋');
      expect(a.supportedTypes, {BridgeActionType.browse});
      expect(a.canHandle(action, 'tavily'), isTrue);
      expect(a.canHandle(action, 'openai'), isFalse);
    });
  });

  group('TavilyBrowseAdapter——token 閘', () {
    test('無 token → needsProvider，setupRoute 指向金鑰設定頁', () async {
      final adapter = TavilyBrowseAdapter(dio: mockDio());
      final r = await adapter.execute(action);
      expect(r.status, BridgeActionStatus.needsProvider);
      expect(r.message, contains('Tavily API Token 尚未設定'));
      expect(r.metadata?['setupRoute'], contains('golden-keys'));
      expect(r.metadata?['provider'], 'tavily');
    });

    test('401 Unauthorized → needsProvider（invalid key）', () async {
      await StorageService.saveToken('bad-key', provider: 'tavily');
      final adapter = TavilyBrowseAdapter(
        dio: mockDio(
          searchStatus: 401,
          searchResponse: {
            'detail': {'error': 'Unauthorized: missing or invalid API key.'},
          },
        ),
      );
      final r = await adapter.execute(action);
      expect(r.status, BridgeActionStatus.needsProvider);
      expect(r.message, contains('Tavily API Token 無效或未授權'));
      expect(r.metadata?['setupRoute'], contains('golden-keys'));
    });
  });

  group('TavilyBrowseAdapter——請求形狀', () {
    test('POST 正確 endpoint／Bearer header／body 欄位', () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      Map<String, dynamic>? capturedBody;
      String? capturedAuth;
      final dio = mockDio();
      dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == TavilyBrowseAdapter.endpoint) {
              capturedBody = Map<String, dynamic>.from(options.data as Map);
              capturedAuth = options.headers['Authorization']?.toString();
            }
            handler.next(options);
          },
        ),
      );
      await TavilyBrowseAdapter(dio: dio).execute(action);
      expect(capturedAuth, 'Bearer tvly-TEST');
      expect(capturedBody?['query'], '宜蘭今天天氣');
      expect(capturedBody?['search_depth'], 'basic');
      expect(capturedBody?['max_results'], 5);
      expect(capturedBody?['include_answer'], isTrue);
      expect(capturedBody?['api_key'], 'tvly-TEST'); // 舊式相容欄位也在
    });
  });

  group('TavilyBrowseAdapter——結果解析＋證據鏈', () {
    test('results 解析正確（髒資料丟棄）＋answer 為 message', () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      final r = await TavilyBrowseAdapter(dio: mockDio()).execute(action);
      expect(r.status, BridgeActionStatus.completed);
      expect(r.message, '宜蘭今天多雲，18 到 23 度。');
      expect(r.metadata?['engine'], 'tavily');
      expect(r.metadata?['kind'], 'web_search');
      expect(r.metadata?['answer'], '宜蘭今天多雲，18 到 23 度。');
      expect(r.metadata?['resultCount'], 3); // 無 url 那筆被丟
      expect(r.metadata?['sourceHealth'], 'sources_available');

      final results = (r.metadata?['results'] as List).cast<Map<String, dynamic>>();
      expect(results.map((x) => x['title']), [
        '中央氣象署 宜蘭',
        '失連的來源',
        '第三筆（不回抓）',
      ]);
      expect(results.map((x) => x['url']), [
        'https://example.com/weather-ok',
        'https://example.com/weather-404',
        'https://example.com/weather-third',
      ]);
      expect(results[0]['content'], '宜蘭多雲時晴 18-23 度');
    });

    test('verified 旗標：第 1 筆成功（含去標籤 excerpt）、第 2 筆 404 失敗、第 3 筆未回抓=false',
        () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      final r = await TavilyBrowseAdapter(dio: mockDio()).execute(action);
      final results = (r.metadata?['results'] as List).cast<Map<String, dynamic>>();

      expect(results[0]['verified'], isTrue);
      final ex = results[0]['excerpt'] as String;
      expect(ex, contains('宜蘭縣今天多雲時晴'));
      expect(ex, contains('18°C')); // entity 已解
      expect(ex, isNot(contains('導覽'))); // nav 已剝
      expect(ex, isNot(contains('<')));
      expect(ex.length, lessThanOrEqualTo(600));

      expect(results[1]['verified'], isFalse);
      expect(results[1].containsKey('excerpt'), isFalse);

      // 第 3 個 url（weather-third）有回抓但 mock 沒定義 → reject → verified=false
      expect(results[2]['verified'], isFalse);
      expect(results[2].containsKey('excerpt'), isFalse);
      expect(r.metadata?['verifiedCount'], 1);
    });

    test('無 answer 時 message 退回前 3 標題', () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      final r = await TavilyBrowseAdapter(
        dio: mockDio(
          searchResponse: {
            'query': 'q',
            'results': [
              {'title': '標題A', 'url': 'https://example.com/weather-404'},
              {'title': '標題B', 'url': 'https://example.com/weather-404'},
              {'title': '標題C', 'url': 'https://example.com/weather-404'},
            ],
          },
        ),
      ).execute(action);
      expect(r.status, BridgeActionStatus.completed);
      expect(r.message, contains('搜尋結果：'));
      expect(r.message, contains('標題A'));
      expect(r.message, contains('標題C'));
    });

    test('results 全空 → completed 但 sourceHealth=sources_missing', () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      final r = await TavilyBrowseAdapter(
        dio: mockDio(searchResponse: {'query': 'q', 'results': <Object>[]}),
      ).execute(action);
      expect(r.status, BridgeActionStatus.completed);
      expect(r.metadata?['sourceHealth'], 'sources_missing');
      expect(r.metadata?['resultCount'], 0);
      expect(r.metadata?['verifiedCount'], 0);
    });

    test('HTTP 500 → unsupported（寧紅字不假成功）', () async {
      await StorageService.saveToken('tvly-TEST', provider: 'tavily');
      final dio = mockDio();
      dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == TavilyBrowseAdapter.endpoint) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 500,
                  data: 'server exploded',
                ),
              );
              return;
            }
            handler.next(options);
          },
        ),
      );
      final r = await TavilyBrowseAdapter(dio: dio).execute(action);
      expect(r.status, BridgeActionStatus.unsupported);
      expect(r.message, contains('網頁搜尋失敗'));
    });
  });

  group('verifySearchResults——共用回抓函數', () {
    test('鮮度：原頁有 JSON-LD 日期 → 每筆多 publishedAt/stale/freshnessSource', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              // 07/01 舊聞（病例 E3 形狀）——相對真實現在遠超過 7 天
              h.resolve(
                Response<String>(
                  requestOptions: o,
                  statusCode: 200,
                  data:
                      '<html><head><script type="application/ld+json">'
                      '{"@type":"NewsArticle","datePublished":"2026-07-01T08:30:00+08:00"}'
                      '</script></head><body><p>宜蘭高溫 34℃</p></body></html>',
                ),
              );
            },
          ),
        );
      final out = await verifySearchResults(
        dio,
        [
          {'title': 'PChome 轉載', 'url': 'https://example.com/old-news'},
        ],
      );
      expect(out[0]['verified'], isTrue);
      expect(out[0]['publishedAt'], '2026-07-01T00:30:00.000Z');
      expect(out[0]['stale'], isTrue);
      expect(out[0]['freshnessSource'], 'jsonld');
    });

    test('鮮度：原頁沒日期 → 不寫鮮度欄位（不寫 null 污染）', () async {
      final out = await verifySearchResults(
        mockDio(),
        [
          {'title': 'a', 'url': 'https://example.com/weather-ok'},
        ],
      );
      expect(out[0]['verified'], isTrue);
      expect(out[0].containsKey('publishedAt'), isFalse);
      expect(out[0].containsKey('stale'), isFalse);
      expect(out[0].containsKey('freshnessSource'), isFalse);
    });

    test('鮮度：回抓失敗（404）→ 不寫鮮度欄位', () async {
      final out = await verifySearchResults(
        mockDio(),
        [
          {'title': 'b', 'url': 'https://example.com/weather-404'},
        ],
      );
      expect(out[0]['verified'], isFalse);
      expect(out[0].containsKey('publishedAt'), isFalse);
    });

    test('limit 之外的筆數不回抓、verified=false', () async {
      final dio = mockDio();
      final out = await verifySearchResults(
        dio,
        [
          {'title': 'a', 'url': 'https://example.com/weather-ok'},
          {'title': 'b', 'url': 'https://example.com/weather-404'},
          {'title': 'c', 'url': 'https://example.com/weather-ok'},
          {'title': 'd', 'url': 'https://example.com/weather-ok'}, // 超出 limit
        ],
        limit: 3,
      );
      expect(out.length, 4);
      expect(out[0]['verified'], isTrue);
      expect(out[1]['verified'], isFalse);
      expect(out[2]['verified'], isTrue);
      expect(out[3]['verified'], isFalse); // 沒回抓
      expect(out[3].containsKey('excerpt'), isFalse);
    });

    test('非 http(s) url 直接 false，不發請求', () async {
      var called = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              called++;
              h.reject(DioException(requestOptions: o));
            },
          ),
        );
      final out = await verifySearchResults(dio, [
        {'url': 'ftp://x'},
        {'url': 'javascript:alert(1)'},
        {'url': ''},
      ]);
      expect(out.every((x) => x['verified'] == false), isTrue);
      expect(called, 0);
    });
  });

  group('fetchUrlExcerpt——單筆回抓', () {
    test('200 但空主文（純 script 頁）→ null', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) => h.resolve(
              Response<String>(
                requestOptions: o,
                statusCode: 200,
                data: '<script>only js</script>',
              ),
            ),
          ),
        );
      expect(await fetchUrlExcerpt(dio, 'https://e.com/x'), isNull);
    });

    test('回應 null data → null', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) => h.resolve(
              Response<String>(requestOptions: o, statusCode: 200, data: null),
            ),
          ),
        );
      expect(await fetchUrlExcerpt(dio, 'https://e.com/x'), isNull);
    });
  });
}
