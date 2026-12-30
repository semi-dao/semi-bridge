// local_browser_adapter.dart
// [2026-12-28 local-browse] 本地瀏覽器搜尋橋——無 OpenAI key 使用者的 browse 主路。
//
// 設計決定（指揮官 2026-12-28 派工）：
// - **不呼叫 localOnlyGate**。斷網模式（M6 localOnly）擋的是「雲端 API」，
//   不擋本機 Chrome。本地瀏覽器是斷網模式下「唯一還能用的 browse 路」——
//   使用者的機器自己上網抓公開網頁，不出任何雲端 API key、不花任何額度。
//   若在這裡加 localOnlyGate，斷網模式的 browse 會變成全滅（openai 被閘擋、
//   local_browser 也被閘擋）——那不是斷網模式承諾的「本機還能用」語意。
//
// 連線兩段式（OpenCode Browse 精神：優先用使用者自己的瀏覽器登入態）：
// 1. attach：puppeteer.connect(browserURL: http://127.0.0.1:9222)
//    → 使用者已開遠端偵錯的 Chrome（有登入態、有 cookies）。用完**不關**。
// 2. launch：puppeteer.launch(headless) 自己起一個系統 Chrome
//    → 零依賴（無登入態）。用完 close。
// 兩條都失敗 → status unsupported＋白話訊息（寧紅字不假成功）。
//
// 搜尋引擎（無 key）：
// - 主路：DuckDuckGo html 版（派工規格）。免 key、無 JS 必要。
//   ⚠️ 實證（2026-12-28 本機探針）：這台機器對 html.duckduckgo.com /
//   lite.duckduckgo.com 一律回 HTTP 202 anomaly-modal（bot 挑戰頁），
//   curl 與真 headless Chrome 皆然。selector 等不到 → 判定為「被擋」。
// - 備路：Bing（www.bing.com/search）。實證 200＋li.b_algo 可解析；
//   href 是 bing.com/ck/a?...&u=a1<base64url>，可本機解碼回真實網址
//   （不必多一次 302 回抓）。
// - 兩路都試，成功者記在 metadata.searchEngine，誠實標示用的是哪一家。
//
// 回抓驗證（證據鏈）：前 3 個 URL 各 page.goto（timeout 10s）→ 去 HTML 標籤
// 取純文字前 600 字 → 成功者 verified:true。
// [2026-12-28 page-freshness] 同頁多跑一段 evaluate 拿 outerHTML 前 20 萬字
// → detectFreshness 抽發布日期 → 每筆多 publishedAt/stale/freshnessSource（沒日期不寫）。
// 登入/付款頁偵測（沿用 browser_automation_service._detectPageType 思路，
// 自己判斷：password input / checkout / 2fa）→ 該 URL handedBack:true 不硬闖。
//
// ⚠️ puppeteer-dart 坑（實證）：page.evaluate 的字串若不是 petitparser
// 認得的 function declaration / shorthand，會被當「純運算式」丟進
// Runtime.evaluate → `Unexpected token ':'`。因此所有 JS 一律寫成明確的
// `function(){ ... }`，不用 `() => ({...})`。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:puppeteer/puppeteer.dart';

import '../../models/bridge_action.dart';
import '../bridge_action_executor.dart';
import 'bridge_action_adapter.dart';
import 'page_freshness.dart';

class LocalBrowserAdapter implements BridgeActionAdapter {
  LocalBrowserAdapter({
    this.debugPort = 9222,
    this.debugHosts = const ['127.0.0.1', 'localhost', '[::1]'],
    this.searchTimeout = const Duration(seconds: 15),
    this.fetchTimeout = const Duration(seconds: 10),
    this.maxResults = 5,
    this.verifyCount = 3,
    this.excerptChars = 600,
    this.connectTimeout = const Duration(seconds: 3),
  });

  /// 使用者 Chrome 遠端偵錯埠（`open -a "Google Chrome" --args --remote-debugging-port=9222`）。
  final int debugPort;
  /// attach 嘗試的主機清單。實證（2026-12-28）：本機有常駐 Chrome 佔住
  /// 127.0.0.1:9222 但 /json/version 回 404（非以遠端偵錯啟動的 Chrome 會綁埠
  /// 但拒絕探索），另一顆只綁 [::1]——三個輪流試，別被單一假陽性擋死。
  final List<String> debugHosts;
  final Duration searchTimeout;
  final Duration fetchTimeout;
  final Duration connectTimeout;
  final int maxResults;
  final int verifyCount;
  final int excerptChars;

  static const String tag = '[2026-12-28 local-browse]';

  /// [page-freshness] outerHTML 抽取上限（防超大頁；日期都在頂部，20 萬字夠）。
  static const int freshnessHtmlChars = 200000;

  @override
  String get id => 'local_browser';

  @override
  String get displayName => '本地瀏覽器';

  @override
  Set<BridgeActionType> get supportedTypes => {BridgeActionType.browse};

  /// 明確覆寫（與介面預設同語意）：type=browse 且 provider='local_browser' 才接；
  /// provider='openai' 等其他家一律 false（各走各的 adapter）。
  @override
  bool canHandle(BridgeAction action, String provider) {
    return supportedTypes.contains(action.type) && provider == id;
  }

  @override
  Future<BridgeActionResult> execute(BridgeAction action) async {
    final query = action.prompt.trim();
    if (query.isEmpty) {
      return BridgeActionResult(
        status: BridgeActionStatus.unsupported,
        message: '本地瀏覽器搜尋需要關鍵字，目前沒有收到搜尋內容。',
        metadata: {'type': action.type.legacyType, 'provider': id, 'adapter': displayName},
      );
    }

    _BrowserSession? session;
    try {
      session = await _openBrowser();
      final page = await session.browser.newPage();
      try {
        await _preparePage(page);
        final search = await _search(page, query);
        if (search == null) {
          return BridgeActionResult(
            status: BridgeActionStatus.unsupported,
            message:
                '本地瀏覽器有起來，但搜尋頁沒有回傳結果（可能被搜尋站的機器人檢查擋下）。'
                '請換關鍵字再試，或設定 OpenAI 金鑰改走雲端搜尋。',
            metadata: {
              'type': action.type.legacyType,
              'kind': 'web_search',
              'provider': id,
              'adapter': displayName,
              'engine': 'local_browser',
              'query': query,
              'connectMode': session.mode,
              'sourceHealth': 'blocked_or_empty',
              'connectAttempts': session.attempts,
              'searchAttempts': _lastAttempts,
            },
          );
        }

        final results = <Map<String, dynamic>>[];
        final handedBack = <Map<String, dynamic>>[];
        for (var i = 0; i < search.results.length; i++) {
          final hit = search.results[i];
          if (i < verifyCount) {
            final verified = await _verifyUrl(session, hit['url'].toString());
            if (verified != null) {
              if (verified.handedBack) {
                handedBack.add({
                  'url': hit['url'],
                  'title': hit['title'],
                  'reason': verified.reason,
                });
              } else {
                hit['verified'] = true;
                hit['excerpt'] = verified.excerpt;
                // [page-freshness] 有抽到日期才寫——不寫 null 污染下游
                final fr = verified.freshness;
                if (fr != null && fr.publishedAt != null) {
                  hit['publishedAt'] = fr.publishedAt!.toIso8601String();
                  hit['stale'] = fr.stale;
                  hit['freshnessSource'] = fr.source;
                }
              }
            }
          }
          results.add(hit);
        }

        final verifiedCount = results.where((r) => r['verified'] == true).length;
        return BridgeActionResult(
          status: BridgeActionStatus.completed,
          message: _summaryMessage(query, search),
          metadata: {
            'type': action.type.legacyType,
            'kind': 'web_search',
            'provider': id,
            'adapter': displayName,
            'engine': 'local_browser',
            'searchEngine': search.engine,
            'query': query,
            'fetchedAt': DateTime.now().toIso8601String(),
            'results': results,
            'handedBack': handedBack,
            'connectMode': session.mode,
            'connectAttempts': session.attempts,
            'searchAttempts': _lastAttempts,
            // 與既有搜尋證據卡（search_evidence_card / chat_controller.searchSourceMaps）
            // 相容：它們讀 searchSources[{title,url}]＋sourceCount＋sourceHealth。
            'searchSources': [
              for (final r in results)
                {
                  'title': r['title'],
                  'url': r['url'],
                  if (r['verified'] == true) 'verified': true,
                },
            ],
            'sourceCount': results.length,
            'verifiedCount': verifiedCount,
            'sourceHealth': verifiedCount > 0 ? 'sources_verified' : 'sources_unverified',
            if (verifiedCount == 0)
              'sourceWarning': '搜尋結果的網頁都沒能回抓驗證（可能需登入或拒絕自動存取）；以下僅為搜尋摘要。',
          },
        );
      } finally {
        await _safeClosePage(page);
      }
    } on _NoBrowserException catch (e) {
      return BridgeActionResult(
        status: BridgeActionStatus.unsupported,
        message: e.message,
        metadata: {
          'type': action.type.legacyType,
          'kind': 'web_search',
          'provider': id,
          'adapter': displayName,
          'engine': 'local_browser',
          'query': query,
          'sourceHealth': 'no_browser',
          'connectAttempts': e.attempts,
        },
      );
    } catch (e) {
      return BridgeActionResult(
        status: BridgeActionStatus.unsupported,
        message: '本地瀏覽器搜尋失敗：$e',
        metadata: {
          'type': action.type.legacyType,
          'kind': 'web_search',
          'provider': id,
          'adapter': displayName,
          'engine': 'local_browser',
          'query': query,
          'sourceHealth': 'error',
        },
      );
    } finally {
      // [browser-reuse 2026-12-29] launch 模式的 session 不立刻關，交給共用池保管（閒置逾時自動關）。
      // 起因：每次 execute 都新啟一個 Chrome → macOS code sign 驗證 → clonefile 一份 2.25G，
      // 12-26 一天堆 16 份。attach 模式照舊立刻 disconnect（那是使用者的瀏覽器）。
      if (session != null && session.ownBrowser) {
        _BrowserPool.release(session);
      } else {
        await session?.dispose();
      }
    }
  }

  // ─────────────────────────────────────────────────────────
  // 瀏覽器連線
  // ─────────────────────────────────────────────────────────

  Future<_BrowserSession> _openBrowser() async {
    // [browser-reuse] 共用池有活的 launch session 就直接用，省一次 Chrome 啟動。
    final pooled = _BrowserPool.acquire();
    if (pooled != null) {
      return pooled;
    }
    final attempts = <String>[];
    // 1) attach 使用者的 Chrome（有登入態）
    for (final host in debugHosts) {
      final endpoint = 'http://$host:$debugPort';
      try {
        // 在 guarded zone 裡 connect：puppeteer 的 CDP 事件 stream 訂閱會綁在這個 zone，
        // 之後 disconnect 的殘響（Bad state）才接得到（見 _BrowserSession.dispose 註解）。
        final connectFuture = runZonedGuarded<Future<Browser>>(
          () => puppeteer.connect(browserUrl: endpoint).timeout(connectTimeout),
          (_, _) {},
        );
        if (connectFuture == null) throw StateError('connect 回 null（zone 內出錯）');
        final browser = await connectFuture;
        attempts.add('attach:ok($host)');
        debugPrint('$tag attach 成功（$host:$debugPort，使用者瀏覽器）');
        return _BrowserSession(browser, 'attach', ownBrowser: false, attempts: attempts);
      } catch (e) {
        attempts.add('attach:fail($host,${e.runtimeType})');
        debugPrint('$tag attach 失敗（$host）→ 換下一個 / 改 launch：$e');
      }
    }
    // 2) 自己起一個 headless Chrome（零依賴）
    final executable = findSystemChrome();
    if (executable == null) {
      attempts.add('launch:fail(no-chrome');
      throw _NoBrowserException(
        '本機找不到 Chrome，請安裝 Google Chrome 或開啟遠端偵錯'
        '（終端機執行：open -a "Google Chrome" --args --remote-debugging-port=$debugPort）。',
        attempts,
      );
    }
    try {
      final browser = await puppeteer.launch(
        executablePath: executable,
        headless: true,
        args: const [
          '--headless=new',
          '--no-first-run',
          '--no-default-browser-check',
          '--disable-gpu',
        ],
      );
      attempts.add('launch:ok');
      debugPrint('$tag launch 成功（$executable，headless）');
      return _BrowserSession(browser, 'launch', ownBrowser: true, attempts: attempts);
    } catch (e) {
      attempts.add('launch:fail(${e.runtimeType})');
      throw _NoBrowserException(
        '本機找不到可啟動的 Chrome，請安裝 Google Chrome 或開啟遠端偵錯'
        '（終端機執行：open -a "Google Chrome" --args --remote-debugging-port=$debugPort）。',
        attempts,
      );
    }
  }

  /// 測試用：清空 launch session 共用池（關掉閒置 Chrome）。
  @visibleForTesting
  static Future<void> debugDrainBrowserPool() => _BrowserPool.debugDrain();

  /// 找系統 Chrome（與 browser_automation_service._findSystemChrome 同清單，獨立實作不改它）。
  @visibleForTesting
  static String? findSystemChrome() {
    const candidates = [
      '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
      '/Applications/Chromium.app/Contents/MacOS/Chromium',
      '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    final home = Platform.environment['HOME'];
    if (home != null) {
      final userChrome = '$home/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
      if (File(userChrome).existsSync()) return userChrome;
    }
    return null;
  }

  Future<void> _preparePage(Page page) async {
    try {
      await page.setUserAgent(
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      );
    } catch (_) {}
    try {
      await page.setViewport(DeviceViewport(width: 1280, height: 900));
    } catch (_) {}
  }

  Future<void> _safeClosePage(Page page) async {
    try {
      await page.close();
    } catch (_) {}
  }

  // ─────────────────────────────────────────────────────────
  // 搜尋
  // ─────────────────────────────────────────────────────────

  List<String> _lastAttempts = const [];

  Future<_SearchResult?> _search(Page page, String query) async {
    final attempts = <String>[];
    // 主路：DuckDuckGo html（派工規格）。被擋（202 anomaly / 無 selector）→ 備路。
    final ddg = await _tryEngine(
      page,
      engine: 'duckduckgo_html',
      url: 'https://duck.duckduckgo.com/html/?q=${Uri.encodeQueryComponent(query)}',
      readySelector: '.result__a',
      extractJs: _ddgExtractJs,
      attempts: attempts,
      postProcess: canonicalizeUrl,
    );
    if (ddg != null) {
      _lastAttempts = attempts;
      return ddg;
    }
    // 備路：Bing（本機實證可用；href 需 base64 解碼）
    // 冷啟動競態（活體實證 2026-12-28）：剛 launch 的 Chrome 第一個請求偶發
    // DNS 未就緒（ERR_NAME_NOT_RESOLVED）或空頁——備路是最後一道，失敗重試一次。
    _SearchResult? bing;
    for (var attempt = 1; attempt <= 2; attempt++) {
      bing = await _tryEngine(
        page,
        engine: attempt == 1 ? 'bing' : 'bing#retry',
        url: 'https://www.bing.com/search?q=${Uri.encodeQueryComponent(query)}&setlang=zh-Hant',
        readySelector: 'li.b_algo',
        extractJs: _bingExtractJs,
        attempts: attempts,
        postProcess: canonicalizeUrl,
      );
      if (bing != null) break;
      await Future<dynamic>.delayed(const Duration(milliseconds: 800));
    }
    _lastAttempts = attempts;
    return bing;
  }

  Future<_SearchResult?> _tryEngine(
    Page page, {
    required String engine,
    required String url,
    required String readySelector,
    required String extractJs,
    required List<String> attempts,
    String Function(String)? postProcess,
  }) async {
    try {
      final resp = await page.goto(url, wait: Until.domContentLoaded, timeout: searchTimeout);
      final status = resp.status;
      try {
        await page.waitForSelector(readySelector, timeout: searchTimeout);
      } on TimeoutException {
        attempts.add('$engine:no-selector(status=$status)');
        debugPrint('$tag $engine 等不到 $readySelector（status=$status）→ 判定被擋');
        return null;
      }
      // evaluate<T> 回非 nullable T；頁面回 null 時會被 cast 成 T → 用 dynamic 接再防。
      final raw = await page.evaluate<dynamic>(extractJs);
      final rows = (raw is List ? raw : const [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((m) => (m['url'] ?? '').toString().trim().isNotEmpty)
          .toList();
      if (rows.isEmpty) {
        attempts.add('$engine:empty(status=$status)');
        return null;
      }
      attempts.add('$engine:ok(${rows.length})');
      return _SearchResult(
        engine: engine,
        results: [
          for (final r in rows.take(maxResults))
            {
              'title': _cleanText(r['title']?.toString()),
              'url': postProcess == null
                  ? r['url'].toString().trim()
                  : postProcess(r['url'].toString().trim()),
              'snippet': _cleanText(r['snippet']?.toString()),
              'verified': false,
              'excerpt': '',
            },
        ],
      );
    } catch (e) {
      attempts.add('$engine:error(${e.runtimeType})');
      debugPrint('$tag $engine 失敗：$e');
      return null;
    }
  }

  static String get _ddgExtractJs => '''
function() {
  return Array.from(document.querySelectorAll('.result')).slice(0, 10).map(function(r) {
    var a = r.querySelector('.result__a');
    var s = r.querySelector('.result__snippet');
    return {
      title: a ? a.textContent.trim() : '',
      url: a ? (a.getAttribute('href') || '') : '',
      snippet: s ? s.textContent.trim() : ''
    };
  });
}''';

  static String get _bingExtractJs => '''
function() {
  return Array.from(document.querySelectorAll('li.b_algo')).slice(0, 10).map(function(r) {
    var h = r.querySelector('h2');
    var a = r.querySelector('h2 a');
    var s = r.querySelector('.b_caption p, .b_lineclamp2, .b_paractl');
    return {
      title: h ? h.textContent.trim() : '',
      url: a ? (a.getAttribute('href') || '') : '',
      snippet: s ? s.textContent.trim() : ''
    };
  });
}''';

  /// DuckDuckGo html 的 result__a href 是 `//duckduckgo.com/l/?uddg=<url-encoded>&rut=...` 跳轉。
  /// Bing 的 href 是 `https://www.bing.com/ck/a?...&u=a1<base64url>`；解 base64 回真實網址。
  /// 兩家搜尋的跳轉 href 都解回真實網址；非跳轉原樣回傳。
  @visibleForTesting
  static String canonicalizeUrl(String href) {
    var value = href.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('//')) value = 'https:$value';
    final uri = Uri.tryParse(value);
    if (uri == null) return value;
    // DuckDuckGo 跳轉
    if (uri.host.endsWith('duckduckgo.com') && uri.path.startsWith('/l/')) {
      final target = uri.queryParameters['uddg'];
      if (target != null && target.trim().isNotEmpty) return target.trim();
    }
    // Bing 跳轉
    if (uri.host.endsWith('bing.com') && uri.path.startsWith('/ck/a')) {
      final u = uri.queryParameters['u'];
      final decoded = u == null ? null : decodeBingRedirect(u);
      if (decoded != null) return decoded;
    }
    return value;
  }

  /// 解 Bing `ck/a?...&u=a1<base64url>` 的 u 值（含 a1 前綴）→ 真實網址。
  /// 非 a1 前綴或 base64 非法 → 回 null（呼叫端 fallback 回原 href）。
  @visibleForTesting
  static String? decodeBingRedirect(String uParam) {
    if (!uParam.startsWith('a1')) return null;
    var b64 = uParam.substring(2).replaceAll('-', '+').replaceAll('_', '/');
    b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
    try {
      final decoded = utf8.decode(base64.decode(b64));
      return decoded.startsWith('http') ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static String _cleanText(String? s) {
    if (s == null) return '';
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // ─────────────────────────────────────────────────────────
  // 回抓驗證
  // ─────────────────────────────────────────────────────────

  Future<_Verification?> _verifyUrl(_BrowserSession session, String url) async {
    if (!url.startsWith('http')) return null;
    Page? page;
    try {
      page = await session.browser.newPage();
      await _preparePage(page);
      await page.goto(url, wait: Until.domContentLoaded, timeout: fetchTimeout);
      // 登入/付款/2FA 偵測——不硬闖，交回人
      final pageType = await _detectPageType(page);
      if (pageType != null) {
        return _Verification(handedBack: true, reason: pageType);
      }
      final excerpt = await page.evaluate<String>(
        'function() { return (document.body && document.body.innerText ? document.body.innerText : "").substring(0, $excerptChars); }',
      );
      final clean = _cleanText(excerpt);
      // 空內容＝沒驗到（JS 渲染頁/被擋/空殼）——不可標 verified:true，否則證據卡
      // 會拿一張空白卡冒充「已查證」。
      if (clean.isEmpty) return null;
      // [page-freshness] 同一頁再抽 outerHTML 前 20 萬字跑日期偵測。
      // 失敗不影響 verified——鮮度是加值，不是門檻。
      PageFreshness? fresh;
      try {
        final html = await page.evaluate<String>(
          'function() { return (document.documentElement && document.documentElement.outerHTML ? document.documentElement.outerHTML : "").substring(0, $freshnessHtmlChars); }',
        );
        if (html.isNotEmpty) fresh = detectFreshness(html);
      } catch (e) {
        debugPrint('$tag 鮮度抽取失敗 $url：${e.runtimeType}');
      }
      return _Verification(
        handedBack: false,
        excerpt: clean,
        freshness: fresh?.publishedAt == null ? null : fresh,
      );
    } catch (e) {
      debugPrint('$tag 回抓失敗 $url：${e.runtimeType}');
      return null;
    } finally {
      if (page != null) await _safeClosePage(page);
    }
  }

  /// 回傳 null＝一般頁；非 null＝登入/付款/2FA 類型名（ handedBack 用）。
  Future<String?> _detectPageType(Page page) async {
    try {
      final url = (page.url ?? '').toLowerCase();
      const loginPatterns = [
        '/login', '/signin', '/sign-in', '/auth', '/account/login',
        '/users/login', '/session/new', '/connect/login',
      ];
      const paymentPatterns = [
        '/payment', '/checkout', '/billing', '/cart/checkout', '/order/payment',
      ];
      const twoFactorPatterns = ['/2fa', '/twofactor', '/two-factor', '/otp', '/mfa', '/verify'];
      if (loginPatterns.any(url.contains)) return 'login';
      if (paymentPatterns.any(url.contains)) return 'payment';
      if (twoFactorPatterns.any(url.contains)) return '2fa';

      final flags = await page.evaluate<Map<String, dynamic>>(
        '''
function() {
  var password = document.querySelector('input[type="password"]') !== null;
  var card = false;
  var otp = false;
  var inputs = document.querySelectorAll('input');
  for (var i = 0; i < inputs.length; i++) {
    var el = inputs[i];
    var hay = ((el.name || '') + ' ' + (el.id || '') + ' ' + (el.placeholder || '')).toLowerCase();
    if (hay.indexOf('card') >= 0 || hay.indexOf('ccnumber') >= 0 || hay.indexOf('cc-number') >= 0 || hay.indexOf('creditcard') >= 0 || hay.indexOf('credit-card') >= 0) card = true;
    if (hay.indexOf('otp') >= 0 || hay.indexOf('one-time') >= 0 || hay.indexOf('verification') >= 0 || el.autocomplete === 'one-time-code') otp = true;
  }
  return { password: password, card: card, otp: otp };
}''',
      );
      if (flags['otp'] == true) return '2fa';
      if (flags['password'] == true) return 'login';
      if (flags['card'] == true) return 'payment';
    } catch (_) {
      // 偵測失敗不影響結果，當一般頁
    }
    return null;
  }

  // ─────────────────────────────────────────────────────────
  // 訊息
  // ─────────────────────────────────────────────────────────

  String _summaryMessage(String query, _SearchResult search) {
    final top = search.results.take(3).toList();
    final engineLabel = search.engine == 'bing' ? 'Bing' : 'DuckDuckGo';
    final lines = <String>[
      '已用本機瀏覽器搜尋「$query」（$engineLabel），前 ${search.results.length} 筆：',
      for (var i = 0; i < top.length; i++)
        '${i + 1}. ${top[i]['title']}（${_hostOf(top[i]['url'].toString())}）',
      '',
      '資料可能隨時變動；以上為搜尋結果摘要，詳細內容見下方證據卡。',
    ];
    return lines.join('\n');
  }

  static String _hostOf(String url) {
    final uri = Uri.tryParse(url);
    return uri?.host.isNotEmpty == true ? uri!.host : url;
  }
}

class _SearchResult {
  final String engine;
  final List<Map<String, dynamic>> results;
  _SearchResult({required this.engine, required this.results});
}

class _Verification {
  final bool handedBack;
  final String reason;
  final String excerpt;
  // [page-freshness] 原頁鮮度（抽不到日期＝null）。stale 門檻單一真相源在
  // PageFreshness.stale（>7 天），這裡不重複算。
  final PageFreshness? freshness;
  _Verification({
    required this.handedBack,
    this.reason = '',
    this.excerpt = '',
    this.freshness,
  });
}

class _NoBrowserException implements Exception {
  final String message;
  final List<String> attempts;
  _NoBrowserException(this.message, this.attempts);
  @override
  String toString() => message;
}

/// 一次 execute 內的瀏覽器把手。attach 的不關（那是使用者的瀏覽器）；自己起的 close。
class _BrowserSession {
  final Browser browser;
  final String mode; // 'attach' | 'launch'
  final bool ownBrowser;
  /// 連線嘗試軌跡（attach 哪些主機失敗、launch 是否成功）——寫進 metadata 供驗屍。
  final List<String> attempts;
  _BrowserSession(this.browser, this.mode, {required this.ownBrowser, required this.attempts});

  Future<void> dispose() async {
    try {
      if (ownBrowser) {
        await browser.close();
      } else {
        // puppeteer-dart 坑（活體實證 2026-12-28）：disconnect() 後 Chrome 仍會補送
        // Target.detachedFromTarget，套件往已 close 的 stream controller add → 未處理
        // 「Bad state: Cannot add new events after calling close」。用 zone 吞掉這個
        // 非同步雜訊（它是斷線後的殘響，不是我們的錯誤）。
        runZonedGuarded(() {
          browser.disconnect();
        }, (_, _) {});
        // 給殘響一個 tick 進 zone，別漏到下一個 execute 的錯誤處理。
        await Future<dynamic>.delayed(const Duration(milliseconds: 50));
      }
    } catch (_) {}
  }
}

/// [browser-reuse 2026-12-29] launch 模式 Chrome 的進程級共用池。
///
/// 病根：`execute()` 每次都新啟一個 headless Chrome、用完即關 → macOS 每次 launch 都跑一次
/// code sign 驗證並 clonefile 一份 ~2.25G 到 `/var/folders/*/X/com.google.Chrome.code_sign_clone/`；
/// 12-26 subagent 連續呼叫一天堆 16 份、累積 26 份（du 邏輯量 60G）。
///
/// 規則：
/// - 只保管 `ownBrowser == true`（launch）的 session；attach 的是使用者的瀏覽器，不碰。
/// - 單一槽位（同時只一個 client 用）；`acquire()` 命中就把槽位清空（獨佔借出）。
/// - `release()` 放回並起閒置計時；[idleTimeout] 內沒人借就關掉 Chrome。
/// - Chrome 若自己死掉（isConnected false），acquire 會丟棄並回 null 讓呼叫端走正常 launch。
class _BrowserPool {
  _BrowserPool._();

  /// 閒置多久自動關 Chrome。搜尋/查證通常連續好幾刀，3 分鐘涵蓋絕大多數批次。
  static const Duration idleTimeout = Duration(minutes: 3);

  static _BrowserSession? _slot;
  static Timer? _idleTimer;

  /// 借一個活的 launch session；沒有或已死就回 null。
  static _BrowserSession? acquire() {
    final s = _slot;
    _slot = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    if (s == null) return null;
    if (!s.browser.isConnected) {
      // Chrome 自己死了，丟棄。dispose 自己吞錯。
      unawaited(s.dispose());
      return null;
    }
    return s;
  }

  /// 還回槽位並起閒置計時。
  static void release(_BrowserSession s) {
    _idleTimer?.cancel();
    // 若槽位已被別人佔了（理論上不會：acquire 清空、release 才填），關掉多的。
    if (_slot != null && !identical(_slot, s)) {
      unawaited(s.dispose());
      return;
    }
    _slot = s;
    _idleTimer = Timer(idleTimeout, () {
      final cur = _slot;
      _slot = null;
      _idleTimer = null;
      if (cur != null) unawaited(cur.dispose());
    });
  }

  /// 測試用：清空池。
  static Future<void> debugDrain() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    final s = _slot;
    _slot = null;
    await s?.dispose();
  }
}
