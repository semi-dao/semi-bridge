// local_browser_adapter_test.dart
// [2026-12-28 local-browse] LocalBrowserAdapter 單元測試——canHandle / registry / router /
// 純函數（URL 正規化）。真 Chrome 連線與 9222 attach 不在這裡測（見戰報「沒測到的欄」）。
//
// 測試環境坑（沿用 capability_default_picker_test.dart 先例）：
// - StorageService.getToken 在 macOS 走 golden_keys.json → 問 path_provider →
//   純 test() 環境掛住。注入臨時目錄繞過。
// - SharedPreferences 用 setMockInitialValues 隔離每個測試。

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bridge_app/models/bridge_action.dart';
import 'package:bridge_app/services/bridge_adapters/bridge_adapter_registry.dart';
import 'package:bridge_app/services/bridge_adapters/local_browser_adapter.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';
import 'package:bridge_app/services/capability_router.dart';
import 'package:bridge_app/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    StorageService.useTestTokenDirectory(
      Directory.systemTemp.createTempSync('local_browser_adapter_test_'),
    );
  });
  tearDownAll(() {
    StorageService.useTestTokenDirectory(null);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.debugClearLocalOnlyCache();
  });

  group('LocalBrowserAdapter.canHandle', () {
    final adapter = LocalBrowserAdapter();
    const browse = BridgeAction(type: BridgeActionType.browse, prompt: '宜蘭 天氣');

    test('id / displayName / supportedTypes 契約', () {
      expect(adapter.id, 'local_browser');
      expect(adapter.displayName, '本地瀏覽器');
      expect(adapter.supportedTypes, {BridgeActionType.browse});
    });

    test('type=browse + provider=local_browser → true', () {
      expect(adapter.canHandle(browse, 'local_browser'), isTrue);
    });

    test('type=browse + provider=openai → false', () {
      expect(adapter.canHandle(browse, 'openai'), isFalse);
    });

    test('type≠browse + provider=local_browser → false', () {
      const doc = BridgeAction(type: BridgeActionType.document, prompt: 'x');
      expect(adapter.canHandle(doc, 'local_browser'), isFalse);
    });
  });

  group('BridgeAdapterRegistry 註冊', () {
    test('預設清單含 local_browser，且排在 openai 之後', () {
      final registry = BridgeAdapterRegistry();
      final browseIds = registry
          .adaptersFor(BridgeActionType.browse)
          .map((a) => a.id)
          .toList();
      expect(browseIds, contains('local_browser'));
      expect(
        browseIds.indexOf('openai'),
        lessThan(browseIds.indexOf('local_browser')),
      );
      expect(registry.adapterById('local_browser'), isA<LocalBrowserAdapter>());
    });

    test('adaptersFor(browse) 含它、findAdapter 抓得到', () {
      final registry = BridgeAdapterRegistry();
      const browse = BridgeAction(type: BridgeActionType.browse, prompt: 'q');
      final adapters = registry.adaptersFor(BridgeActionType.browse);
      expect(adapters.map((a) => a.id), contains('local_browser'));
      expect(registry.findAdapter(browse, 'local_browser')?.id, 'local_browser');
    });

    test('withSharedDio 清單也含 local_browser', () {
      final registry = BridgeAdapterRegistry.withSharedDio(Dio());
      expect(
        registry.adaptersFor(BridgeActionType.browse).map((a) => a.id),
        contains('local_browser'),
      );
    });
  });

  group('CapabilityRouter 路由', () {
    test('openai 無 token → reason 含 capability_provider 且選到 local_browser', () async {
      // 隔離：provider 設成非 openai（避免 current_provider 誤判）、無 role 預設、無 token。
      await StorageService.saveProvider('kimi');
      final registry = BridgeAdapterRegistry();
      final router = CapabilityRouter(registry: registry);
      const browse = BridgeAction(type: BridgeActionType.browse, prompt: '宜蘭 天氣');

      final route = await router.route(browse);

      expect(route.reason, contains('capability_provider'));
      expect(route.adapter?.id, 'local_browser');
      expect(route.candidateProviders, containsAll(['openai', 'local_browser']));
    });

    test('openai 有 token → 仍優先 openai（registry 順序：有 key 走 openai）', () async {
      await StorageService.saveProvider('kimi');
      await StorageService.saveToken('test-openai-token', provider: 'openai');
      final registry = BridgeAdapterRegistry();
      final router = CapabilityRouter(registry: registry);
      const browse = BridgeAction(type: BridgeActionType.browse, prompt: 'q');

      final route = await router.route(browse);

      expect(route.adapter?.id, 'openai');
    });

    test('明確指定 provider=local_browser → requested_provider 直達', () async {
      final registry = BridgeAdapterRegistry();
      final router = CapabilityRouter(registry: registry);
      const browse = BridgeAction(
        type: BridgeActionType.browse,
        prompt: 'q',
        provider: 'local_browser',
      );

      final route = await router.route(browse);

      expect(route.reason, 'requested_provider');
      expect(route.adapter?.id, 'local_browser');
    });
  });

  group('BridgeActionExecutor 整合（不開 Chrome）', () {
    test('adapter==null 分支的 supportedProviders 清單會含 local_browser', () async {
      // 指定一個不存在的 provider → executor 進 adapter==null 分支，
      // 其 supportedProviders 來自 registry.adaptersFor(browse) → 應含 local_browser。
      final executor = BridgeActionExecutor();
      const browse = BridgeAction(
        type: BridgeActionType.browse,
        prompt: 'q',
        provider: 'no_such_provider_xyz',
      );
      final result = await executor.execute(browse);
      expect(result.status, BridgeActionStatus.unsupported);
      final supported = (result.metadata?['supportedProviders'] as List?)?.cast<String>();
      expect(supported, contains('local_browser'));
      expect(result.message, contains('local_browser'));
    });
  });

  group('純函數：URL 正規化（canonicalizeUrl）', () {
    test('DuckDuckGo /l/?uddg= 跳轉 → 解回原始網址', () {
      const href =
          '//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.cwa.gov.tw%2FV8%2FC%2FW%2FCounty%2FCounty.html%3FCID%3D10002&rut=abc';
      expect(
        LocalBrowserAdapter.canonicalizeUrl(href),
        'https://www.cwa.gov.tw/V8/C/W/County/County.html?CID=10002',
      );
    });

    test('Bing ck/a?u=a1<base64url> → 解回原始網址（本機實證值）', () {
      const href =
          'https://www.bing.com/ck/a?!&&p=55586621af1634ad386dc33e03d8f40ddf38db449339cd0c6d619ff3dac97e00JmltdHM9MTc5ODQxNjAwMA&ptn=3&ver=2&hsh=4&fclid=x&u=a1aHR0cHM6Ly93d3cuY3dhLmdvdi50dy9WOC9DL1cvQ291bnR5L0NvdW50eS5odG1sP0NJRD0xMDAwMg&ntb=1';
      expect(
        LocalBrowserAdapter.canonicalizeUrl(href),
        'https://www.cwa.gov.tw/V8/C/W/County/County.html?CID=10002',
      );
    });

    test('Bing base64url 含 - 與 _（xn-- 網域）也能解', () {
      const href =
          'https://www.bing.com/ck/a?!&&p=e4d340737ef3799c663fff4487abfb7bf668dfe20e6ba6be55276e24e0a35b3fJmltdHM9MTc5ODQxNjAwMA&ptn=3&ver=2&hsh=4&fclid=x&u=a1aHR0cHM6Ly94bi0tcnNzbzU1Yi50dy90b3duLzEwMDAyMDEw&ntb=1';
      expect(
        LocalBrowserAdapter.canonicalizeUrl(href),
        'https://xn--rsso55b.tw/town/10002010',
      );
    });

    test('一般 http(s) 網址原樣回傳；空字串回空', () {
      expect(
        LocalBrowserAdapter.canonicalizeUrl('https://example.com/a?b=1'),
        'https://example.com/a?b=1',
      );
      expect(LocalBrowserAdapter.canonicalizeUrl(''), '');
      expect(
        LocalBrowserAdapter.canonicalizeUrl('  https://example.com  '),
        'https://example.com',
      );
    });

    test('Bing 非法 base64 → 回原 href（不丟例外）', () {
      const href = 'https://www.bing.com/ck/a?u=a1%%%notbase64%%&ntb=1';
      expect(LocalBrowserAdapter.canonicalizeUrl(href), href);
      expect(LocalBrowserAdapter.decodeBingRedirect('a1%%%notbase64%%'), isNull);
    });

    test('decodeBingRedirect：非 a1 前綴 → null', () {
      expect(LocalBrowserAdapter.decodeBingRedirect('https://x'), isNull);
      expect(LocalBrowserAdapter.decodeBingRedirect(''), isNull);
    });
  });

  group('純函數：findSystemChrome', () {
    test('回傳 null 或存在的檔案路徑', () {
      final path = LocalBrowserAdapter.findSystemChrome();
      if (path != null) {
        expect(File(path).existsSync(), isTrue, reason: '回傳的路徑必須真的存在');
      }
    });
  });

  // [browser-reuse 2026-12-29] 共用池行為鎖：這裡不開真 Chrome（CI 無 Chrome、也避免
  // 每次測試都觸發一次 code sign clone）。只驗「清池不炸」＋「pool 是進程級單例」的契約。
  group('launch session 共用池（browser-reuse）', () {
    test('debugDrainBrowserPool 在空池上不丟例外', () async {
      await LocalBrowserAdapter.debugDrainBrowserPool();
      await LocalBrowserAdapter.debugDrainBrowserPool(); // 連兩次：冪等
    });

    test('debugDrainBrowserPool 回傳 Future<void>（契約穩定）', () {
      final f = LocalBrowserAdapter.debugDrainBrowserPool();
      expect(f, isA<Future<void>>());
    });
  });
}
