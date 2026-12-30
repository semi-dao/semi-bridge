// tavily_browser_adapter.dart
// [2026-12-28 tavily-browse] Tavily 搜尋備援 adapter（id 'tavily'）。
//
// 定位：OpenAI web_search 的備援——OpenAI 額度用罄／無 key 時，CapabilityRouter
// 可改選此 adapter。金鑰：golden_keys.json `api_token_v2_tavily`
// （StorageService.getToken(provider: 'tavily')）。
//
// API（官方文件 2026-12-28 核實）：
//   POST https://api.tavily.com/search
//   header Authorization: Bearer <key>（舊式 body api_key 仍相容——兩者都帶）
//   body { query, search_depth:'basic', max_results:5, include_answer:true }
//   回應 { query, answer, results:[{title,url,content,score,...}], response_time }
//
// 證據鏈（本檔核心）：搜尋結果前 N 個 url 各 GET 回抓原頁，去標籤取前 600 字
// → verified:true/false。沒回抓到的結果標 verified:false——寧誠實不虛報。
// 回抓邏輯抽成 [verifySearchResults] 頂層函數，供 web_search 工具複用。
// [2026-12-28 page-freshness] 回抓成功後、去標籤前先跑 detectFreshness 抽發布日期
// → 每筆多 publishedAt/stale/freshnessSource（沒日期不寫欄位）。病例 E3：07/01 舊聞
// 被當「今天宜蘭天氣」照抄。

import 'dart:async';

import 'package:dio/dio.dart';

import '../../models/bridge_action.dart';
import '../bridge_action_executor.dart';
import 'local_only_gate.dart'; // [T12-⑤] localOnly 總閘
import '../storage_service.dart';
import 'bridge_action_adapter.dart';
import 'html_text_extractor.dart';
import 'page_freshness.dart';

/// 回抓一筆搜尋結果的原頁 HTML——成功回原文，失敗回 null。
///
/// 純 HTTP GET（dio），不去 OpenAI。任何例外（逾時/404/非 HTML/空主文）＝null。
/// [fetchUrlExcerpt] 與 [verifySearchResults] 共用——後者要在去標籤前抽日期。
Future<String?> _fetchHtml(
  Dio dio,
  String url, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final trimmed = url.trim();
  if (!trimmed.startsWith(RegExp(r'https?://'))) return null;
  try {
    final res = await dio
        .get<String>(
          trimmed,
          options: Options(
            sendTimeout: timeout,
            receiveTimeout: timeout,
            responseType: ResponseType.plain,
            headers: {
              'Accept': 'text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.8',
              'User-Agent':
                  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
                  'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15',
            },
            // 不跟 12xx 大檔——只要文字
            maxRedirects: 5,
          ),
        )
        .timeout(timeout);
    final body = res.data;
    if (res.statusCode != 200 || body == null || body.isEmpty) return null;
    return body;
  } on TimeoutException {
    return null;
  } on DioException {
    return null;
  } catch (_) {
    return null;
  }
}

/// 回抓一筆搜尋結果的原頁——成功回 excerpt（前 [maxChars] 字），失敗回 null。
///
/// 純 HTTP GET（dio），不去 OpenAI。任何例外（逾時/404/非 HTML/空主文）＝null。
Future<String?> fetchUrlExcerpt(
  Dio dio,
  String url, {
  Duration timeout = const Duration(seconds: 10),
  int maxChars = 600,
}) async {
  final body = await _fetchHtml(dio, url, timeout: timeout);
  if (body == null) return null;
  try {
    final text = extractMainText(body, maxChars: maxChars);
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}

/// 證據鏈：對搜尋結果前 [limit] 筆逐筆回抓，附 verified/excerpt。
///
/// 輸入 [results]：`[{title, url, content?, ...}]`（Tavily 或 OpenAI url_citation
/// 皆可）。輸出：同形 list，每筆多 `verified`（bool）＋ `excerpt`（String?，
/// 僅成功時有）＋鮮度欄 `publishedAt`（ISO 字串）/`stale`（bool）/
/// `freshnessSource`（jsonld|time|meta|text；僅原頁抽得到日期時有——沒日期不寫欄位）。
/// url 非法或回抓失敗＝verified:false（不丟例外）。
Future<List<Map<String, dynamic>>> verifySearchResults(
  Dio dio,
  List<Map<String, dynamic>> results, {
  int limit = 3,
  Duration timeout = const Duration(seconds: 10),
  int maxChars = 600,
  DateTime? now,
}) async {
  final out = <Map<String, dynamic>>[];
  var fetched = 0;
  for (final r in results) {
    final url = r['url']?.toString().trim() ?? '';
    final item = Map<String, dynamic>.from(r);
    if (fetched < limit && url.isNotEmpty) {
      fetched += 1;
      final html = await _fetchHtml(dio, url, timeout: timeout);
      String? excerpt;
      PageFreshness? fresh;
      if (html != null) {
        try {
          // 去標籤**之前**抽日期——<time>/meta/JSON-LD 都在標籤裡，剝了就沒了
          fresh = detectFreshness(html, now: now);
          final text = extractMainText(html, maxChars: maxChars);
          if (text.isNotEmpty) excerpt = text;
        } catch (_) {
          excerpt = null;
        }
      }
      item['verified'] = excerpt != null;
      if (excerpt != null) item['excerpt'] = excerpt;
      if (excerpt != null && fresh != null && fresh.publishedAt != null) {
        item['publishedAt'] = fresh.publishedAt!.toIso8601String();
        item['stale'] = fresh.stale;
        item['freshnessSource'] = fresh.source;
      }
    } else {
      item['verified'] = false;
    }
    out.add(item);
  }
  return out;
}

class TavilyBrowseAdapter extends BridgeActionAdapter {
  TavilyBrowseAdapter({
    Dio? dio,
    Duration timeout = const Duration(seconds: 30),
    Duration fetchTimeout = const Duration(seconds: 10),
    int maxResults = 5,
    int verifyLimit = 3,
    int excerptChars = 600,
  }) : _dio = dio ?? Dio(),
       _timeout = timeout,
       _fetchTimeout = fetchTimeout,
       _maxResults = maxResults,
       _verifyLimit = verifyLimit,
       _excerptChars = excerptChars;

  final Dio _dio;
  final Duration _timeout;
  final Duration _fetchTimeout;
  final int _maxResults;
  final int _verifyLimit;
  final int _excerptChars;

  static const String endpoint = 'https://api.tavily.com/search';

  @override
  String get id => 'tavily';

  @override
  String get displayName => 'Tavily 搜尋';

  @override
  Set<BridgeActionType> get supportedTypes => {BridgeActionType.browse};

  @override
  Future<BridgeActionResult> execute(BridgeAction action) async {
    // [T12-⑤] localOnly 總閘——斷網模式擋雲端
    final gated = await localOnlyGate(action, capability: '網頁搜尋');
    if (gated != null) return gated;

    final token = await StorageService.getToken(provider: id);
    if (token == null || token.trim().isEmpty) {
      return BridgeActionResult.needsProvider(
        action,
        'Tavily API Token 尚未設定，無法執行網頁搜尋',
        provider: id,
      );
    }

    final query = action.prompt.trim();
    try {
      final response = await _dio
          .post(
            endpoint,
            options: Options(
              sendTimeout: _timeout,
              receiveTimeout: _timeout,
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              // 不讓 4xx/5xx 直接丟例外——下面統一判讀
              validateStatus: (s) => s != null && s < 500,
            ),
            data: {
              'api_key': token, // 舊式相容（官方現行吃 Bearer）
              'query': query,
              'search_depth': 'basic',
              'max_results': _maxResults,
              'include_answer': true,
            },
          )
          .timeout(_timeout);

      final data = response.data;
      if (response.statusCode != 200 || data is! Map) {
        final detail = data is Map
            ? (data['detail']?.toString() ?? data['error']?.toString())
            : null;
        return _searchFailed(action, query, detail ?? 'HTTP ${response.statusCode}');
      }

      final answer = data['answer']?.toString().trim() ?? '';
      final rawResults = data['results'];
      final parsed = <Map<String, dynamic>>[];
      if (rawResults is List) {
        for (final r in rawResults) {
          if (r is! Map) continue;
          final url = r['url']?.toString().trim() ?? '';
          if (url.isEmpty) continue;
          parsed.add({
            'title': r['title']?.toString().trim() ?? '',
            'url': url,
            if (r['content'] != null) 'content': r['content'].toString().trim(),
            if (r['published_date'] != null)
              'publishedDate': r['published_date'].toString(),
          });
        }
      }

      // 證據鏈：前 N 筆回抓原頁
      final verified = await verifySearchResults(
        _dio,
        parsed,
        limit: _verifyLimit,
        timeout: _fetchTimeout,
        maxChars: _excerptChars,
      );
      final verifiedCount = verified.where((r) => r['verified'] == true).length;

      final message = answer.isNotEmpty
          ? answer
          : _formatTitles(verified);

      return BridgeActionResult(
        status: BridgeActionStatus.completed,
        message: message,
        metadata: {
          'type': action.type.legacyType,
          'provider': id,
          'adapter': displayName,
          'kind': 'web_search',
          'engine': 'tavily',
          'query': query,
          'answer': answer,
          'results': verified,
          'resultCount': verified.length,
          'verifiedCount': verifiedCount,
          'sourceHealth': verified.isEmpty
              ? 'sources_missing'
              : 'sources_available',
          'fetchedAt': DateTime.now().toIso8601String(),
        },
      );
    } on TimeoutException {
      return BridgeActionResult(
        status: BridgeActionStatus.unsupported,
        message: '網頁搜尋逾時：Tavily 沒有在 ${_timeout.inSeconds} 秒內回應。請稍後重試。',
        metadata: {
          'type': action.type.legacyType,
          'kind': 'web_search',
          'provider': id,
          'adapter': displayName,
          'query': query,
          'sourceHealth': 'timeout',
        },
      );
    } on DioException catch (e) {
      final detail = e.response?.data is Map
          ? (e.response?.data['detail'] ?? e.response?.data['error'] ?? e.message)
          : e.message;
      return _searchFailed(action, query, detail?.toString() ?? '連線失敗');
    } catch (e) {
      return _searchFailed(action, query, e.toString());
    }
  }

  /// 失敗收口——401/403/invalid key 類 → needsProvider（指向金鑰設定頁）；
  /// 其餘 → unsupported（寧紅字不假成功）。
  BridgeActionResult _searchFailed(
    BridgeAction action,
    String query,
    String detail,
  ) {
    final lower = detail.toLowerCase();
    final isAuth = [
      'unauthorized',
      'invalid api key',
      'missing or invalid',
      'api key',
      'forbidden',
      '401',
      '403',
    ].any(lower.contains);
    return BridgeActionResult(
      status: isAuth
          ? BridgeActionStatus.needsProvider
          : BridgeActionStatus.unsupported,
      message: isAuth
          ? 'Tavily API Token 無效或未授權：$detail'
          : '網頁搜尋失敗：$detail',
      metadata: {
        'type': action.type.legacyType,
        'kind': isAuth ? 'capability_gap' : 'web_search',
        'provider': id,
        'adapter': displayName,
        'engine': 'tavily',
        'query': query,
        'setupRoute': '/golden-keys?returnTo=/chat',
      },
    );
  }

  /// 無 answer 時的前 3 標題列（給聊天的 fallback 文案）
  static String _formatTitles(List<Map<String, dynamic>> results) {
    final lines = results.take(3).map((r) {
      final t = r['title']?.toString() ?? '';
      final u = r['url']?.toString() ?? '';
      return t.isNotEmpty ? '• $t' : '• $u';
    }).where((l) => l != '• ');
    final out = lines.toList();
    if (out.isEmpty) return '搜尋完成，但沒有取得可讀結果。';
    return ['搜尋結果：', ...out].join('\n');
  }
}
