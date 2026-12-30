// browse_tool_evidence_chain_test.dart
// [2026-12-28 web_search 證據鏈] BrowseTool 回抓原頁的單元測試
// ——拿到搜尋結果後前 3 URL 回抓；成功摘錄附進 content＋metadata.evidenceVerified=true
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/models/bridge_action.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/bridge_action_tool.dart';
import 'package:bridge_app/services/bridge_action_execution_decision_service.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';

/// Fake executor——不碰 registry/storage，直接回指定結果（模擬 Tavily/OpenAI adapter）
class _FakeExecutor implements BridgeActionExecutor {
  _FakeExecutor(this._result, {void Function(BridgeAction)? onExec})
      : _onExec = onExec;
  final BridgeActionResult _result;
  final void Function(BridgeAction)? _onExec;

  @override
  Future<BridgeActionResult> execute(
    BridgeAction action, {
    bool confirmed = false,
    BridgeActionExecutionOverride executionOverride =
        BridgeActionExecutionOverride.none,
  }) async {
    _onExec?.call(action);
    return _result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('fake: ${invocation.memberName}');
}

/// 模擬 Tavily adapter 回的 completed 結果（3 筆結果）
BridgeActionResult _tavilyOk() => BridgeActionResult(
  status: BridgeActionStatus.completed,
  message: '宜蘭今天多雲。',
  metadata: {
    'engine': 'tavily',
    'results': [
      {'title': '中央氣象署 宜蘭', 'url': 'https://example.com/ok', 'content': 'c1'},
      {'title': '失連', 'url': 'https://example.com/dead', 'content': 'c2'},
      {'title': '失連2', 'url': 'https://example.com/dead', 'content': 'c3'},
    ],
  },
);

/// 回抓 mock：/ok → 200 HTML；其餘 → 404
Dio _mockDio() {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (o, h) {
        if (o.path.contains('/ok')) {
          h.resolve(
            Response<String>(
              requestOptions: o,
              statusCode: 200,
              data:
                  '<html><body><script>var x=1;</script>'
                  '<main><p>原頁正文：&amp;quot;宜蘭多雲&amp;quot; 18&amp;deg;C</p></main>'
                  '<footer>f</footer></body></html>',
            ),
          );
          return;
        }
        h.resolve(
          Response<String>(requestOptions: o, statusCode: 404, data: 'nf'),
        );
      },
    ),
  );
  return dio;
}

void main() {
  test('工具名 web_search、參數 query', () {
    final t = BrowseTool(_FakeExecutor(_tavilyOk()), dio: Dio());
    expect(t.name, 'web_search');
    expect(t.paramSpecs.map((p) => p.name), contains('query'));
  });

  test('query 參數優先於 prompt', () async {
    BridgeAction? captured;
    final fake = _FakeExecutor(_tavilyOk(), onExec: (a) => captured = a);
    await BrowseTool(fake, dio: _mockDio()).execute({'query': 'Q1', 'prompt': 'P1'});
    expect(captured?.prompt, 'Q1');
    expect(captured?.type, BridgeActionType.browse);
  });

  test('回抓成功 → evidenceVerified=true、verifiedCount、摘錄附進 content', () async {
    final tool = BrowseTool(_FakeExecutor(_tavilyOk()), dio: _mockDio());
    final r = await tool.execute({'query': '宜蘭天氣'});

    expect(r.success, isTrue);
    expect(r.metadata?['engine'], 'tavily'); // 原 metadata 保留
    expect(r.metadata?['evidenceVerified'], isTrue);
    expect(r.metadata?['verifiedCount'], 1);
    expect(r.content, contains('宜蘭今天多雲。')); // 原 answer
    expect(r.content, contains('【已回抓原頁驗證（1 筆）】'));
    expect(r.content, contains('中央氣象署 宜蘭'));
    expect(r.content, contains('原頁正文："宜蘭多雲" 18°C')); // entity 已解、script 已剝
    expect(r.content, isNot(contains('var x=1')));
    expect(r.content, isNot(contains('<p>')));

    final vs = (r.metadata?['verifiedSources'] as List).cast<Map<String, dynamic>>();
    expect(vs[0]['verified'], isTrue);
    expect(vs[1]['verified'], isFalse);
    expect(vs[2]['verified'], isFalse);
  });

  test('全部回抓失敗 → evidenceVerified=false，content 不變（搜尋仍成功）', () async {
    final fake = _FakeExecutor(
      BridgeActionResult(
        status: BridgeActionStatus.completed,
        message: '摘要文字',
        metadata: {
          'engine': 'openai',
          'searchSources': [
            {'title': 'A', 'url': 'https://example.com/dead-1'},
            {'title': 'B', 'url': 'https://example.com/dead-2'},
          ],
        },
      ),
    );
    final r = await BrowseTool(fake, dio: _mockDio()).execute({'query': 'q'});
    expect(r.success, isTrue);
    expect(r.content, '摘要文字');
    expect(r.metadata?['evidenceVerified'], isFalse);
    expect(r.metadata?['verifiedCount'], 0);
    expect((r.metadata?['verifiedSources'] as List).length, 2);
  });

  test('OpenAI 形 searchSources 也吃（url_citation）', () async {
    final fake = _FakeExecutor(
      BridgeActionResult(
        status: BridgeActionStatus.completed,
        message: 'openai 摘要',
        metadata: {
          'kind': 'web_search',
          'searchSources': [
            {'title': 'OK 來源', 'url': 'https://example.com/ok-page'},
          ],
        },
      ),
    );
    final r = await BrowseTool(fake, dio: _mockDio()).execute({'query': 'q'});
    expect(r.metadata?['evidenceVerified'], isTrue);
    expect(r.metadata?['verifiedCount'], 1);
    expect(r.content, contains('OK 來源'));
  });

  // [2026-12-28 page-freshness] 病例 E3：07/01 舊聞被當「今天宜蘭天氣」照抄。
  // BrowseTool 禁改——它消費 verifySearchResults 回傳 list，鮮度欄須自然帶進
  // metadata.verifiedSources（模型才看得到「這篇是半年前的」）。
  test('原頁有日期 → verifiedSources 帶 publishedAt/stale/freshnessSource（舊聞 stale:true）',
      () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            if (o.path.contains('/dead')) {
              h.resolve(
                Response<String>(requestOptions: o, statusCode: 404, data: 'nf'),
              );
              return;
            }
            h.resolve(
              Response<String>(
                requestOptions: o,
                statusCode: 200,
                data:
                    '<html><head><script type="application/ld+json">'
                    '{"@type":"NewsArticle","datePublished":"2026-07-01T08:30:00+08:00"}'
                    '</script></head><body><main><p>宜蘭高溫 34℃</p></main></body></html>',
              ),
            );
          },
        ),
      );
    final r = await BrowseTool(_FakeExecutor(_tavilyOk()), dio: dio)
        .execute({'query': '今天宜蘭天氣'});

    final vs = (r.metadata?['verifiedSources'] as List).cast<Map<String, dynamic>>();
    expect(vs[0]['verified'], isTrue);
    expect(vs[0]['publishedAt'], '2026-07-01T00:30:00.000Z');
    expect(vs[0]['stale'], isTrue); // 07/01 相對真實現在遠超過 7 天
    expect(vs[0]['freshnessSource'], 'jsonld');
    // 回抓失敗的兩筆：不寫鮮度欄位（不寫 null 污染）
    expect(vs[1].containsKey('publishedAt'), isFalse);
    expect(vs[2].containsKey('stale'), isFalse);
    // 工具本身仍成功、content 仍帶摘錄（鮮度是加值，不改既有行為）
    expect(r.success, isTrue);
    expect(r.content, contains('宜蘭高溫 34℃'));
    // [模型可讀] content 必須把日期與新舊寫白——模型看不到 metadata，只看 content。
    // E3 重考病根：stale 只在 metadata → 模型照抄「今天 7/1 高溫 35℃」。
    expect(r.content, contains('[發布 2026-07-01 ⚠️ 舊聞'));
  });

  test('adapter 無來源 → evidenceVerified=false、不發任何 GET', () async {
    var gets = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            gets++;
            h.reject(DioException(requestOptions: o));
          },
        ),
      );
    final fake = _FakeExecutor(
      const BridgeActionResult(
        status: BridgeActionStatus.completed,
        message: '無來源摘要',
      ),
    );
    final r = await BrowseTool(fake, dio: dio).execute({'query': 'q'});
    expect(r.success, isTrue);
    expect(r.content, '無來源摘要');
    expect(r.metadata?['evidenceVerified'], isFalse);
    expect(r.metadata?['verifiedCount'], 0);
    expect(gets, 0);
  });

  test('adapter 回失敗（needsProvider）→ 直接失敗，不回抓', () async {
    final fake = _FakeExecutor(
      BridgeActionResult.needsProvider(
        const BridgeAction(type: BridgeActionType.browse, prompt: 'q'),
        'Tavily API Token 尚未設定',
        provider: 'tavily',
      ),
    );
    final r = await BrowseTool(fake, dio: _mockDio()).execute({'query': 'q'});
    expect(r.success, isFalse);
    expect(r.content, contains('服務未設定'));
    expect(r.metadata?['evidenceVerified'], isNull);
  });

  // ── 證據鏈計分端對接 ──
  test('回抓成功 → gradeForTurns（寬鬆＝凍結檔現行呼叫）web_search 成功 = 1 觀測', () async {
    final r = await BrowseTool(_FakeExecutor(_tavilyOk()), dio: _mockDio())
        .execute({'query': 'q'});
    final g = CausalLedger.gradeForTurns([('web_search', r.success)]);
    expect(g.level, greaterThan(0));
    expect(g, EvidenceGrade.observed);
  });

  test('回抓成功 → gradeForTurns 嚴格模式（verifiedFlags）= 1；回抓全失敗 = 0', () async {
    final ok = await BrowseTool(_FakeExecutor(_tavilyOk()), dio: _mockDio())
        .execute({'query': 'q'});
    final okVerified = ok.metadata?['evidenceVerified'] == true;
    expect(
      CausalLedger.gradeForTurns([('web_search', ok.success)], verifiedFlags: [okVerified]).level,
      1,
    );

    final dead = _FakeExecutor(
      BridgeActionResult(
        status: BridgeActionStatus.completed,
        message: 'm',
        metadata: {
          'results': [
            {'title': 'x', 'url': 'https://example.com/dead'},
          ],
        },
      ),
    );
    final r2 = await BrowseTool(dead, dio: _mockDio()).execute({'query': 'q'});
    final r2Verified = r2.metadata?['evidenceVerified'] == true;
    expect(r2Verified, isFalse);
    expect(
      CausalLedger.gradeForTurns([('web_search', r2.success)], verifiedFlags: [r2Verified]).level,
      0,
    );
  });
}
