// concept_extractor_test.dart
// [清單1-P3 2026-12-10] 概念抽取器最小版測試。
//
// 五大驗收（任務卡釘死）：
// ①抽取 JSON 解析純函數（正規/畸形/空）
// ②norm_label hash 防雙胞胎斷言（繁中變體同 id）
// ③低信心標記不上星系旗斷言
// ④增量鈁子失敗不阻入庫
// ⑤coverage 統計斷言
//
// 手法比照 logprob_decision_service_test：假 vLLM server + testBase 注入，
// 不碰真實 DGX 端點。

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/entity_graph/concept_extractor.dart';
import 'package:bridge_app/services/entity_relation_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 起假 vLLM（比照 logprob_decision_service_test.dart 手法）。
Future<HttpServer> startFakeVllm(
  Future<String> Function(HttpRequest req) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    try {
      final body = await handler(req);
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(body);
      await req.response.close();
    } catch (_) {
      // handler 自己決定不回（模擬斷線）
    }
  });
  return server;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ConceptExtractor.instance.resetForTest();
  });

  tearDown(() {
    ConceptExtractor.instance.resetForTest();
  });

  // ═══════════════════════════════════════════════════════
  // ① 抽取 JSON 解析純函數（正規/畸形/空）
  // ═══════════════════════════════════════════════════════

  group('① parseBeeswaxJson 純函數', () {
    test('正規 JSON → concepts + relations 全收', () {
      final raw = jsonEncode({
        'concepts': ['魚菜共生', '番茄', '生命樹'],
        'relations': [
          {
            'source': '魚菜共生',
            'target': '番茄',
            'type': 'depends',
            'confidence': 'high',
            'evidence': '番茄依賴魚菜共生系統的養分',
          },
          {
            'source': '生命樹',
            'target': '番茄',
            'type': 'references',
            'confidence': 'low',
          },
        ],
      });
      final r = ConceptExtractor.parseBeeswaxJson(raw);
      expect(r, isNotNull);
      expect(r!.concepts, hasLength(3));
      expect(r.relations, hasLength(2));
      expect(r.relations[0].relationType, RelationType.depends);
      expect(r.relations[0].confidence, ExtractConfidence.high);
      expect(r.relations[1].confidence, ExtractConfidence.low);
      expect(r.skippedRelations, 0);
    });

    test('markdown code fence 包裹 → 剝殼照 parse', () {
      final raw = '好的，以下是抽取結果：\n'
          '```json\n'
          '{"concepts":["A","B"],"relations":[{"source":"A","target":"B","type":"relates","confidence":"medium"}]}\n'
          '```\n以上。';
      final r = ConceptExtractor.parseBeeswaxJson(raw);
      expect(r, isNotNull);
      expect(r!.concepts, ['A', 'B']);
      expect(r.relations, hasLength(1));
    });

    test('單條畸形（type 不在六型/label 超長/非 Map）→ 跳該條不棄整批', () {
      final raw = jsonEncode({
        'concepts': ['A', 'B', 'C'],
        'relations': [
          {'source': 'A', 'target': 'B', 'type': 'depends', 'confidence': 'high'},
          // ① type 不在六型
          {'source': 'A', 'target': 'B', 'type': 'causes', 'confidence': 'high'},
          // ② label 是句子（>80 字）——不是概念
          {
            'source':
                '這是一段刻意寫得非常非常長的句子它根本就不是一個概念標籤而是一整個完整的句子因此長度超過八十個字元的上限所以必須被驗證函式丟棄不得收進圖譜之中，這裡繼續加長文字務必要超過八十個字元的門檻才能測出丟棄行為',
            'target': 'B',
            'type': 'relates',
            'confidence': 'high',
          },
          // ③ 非 Map
          'not-a-map',
          // ④ source 空白
          {'source': '   ', 'target': 'B', 'type': 'contains', 'confidence': 'low'},
          // ⑤ 合法的中文別名型別
          {'source': 'B', 'target': 'C', 'type': '包含', 'confidence': 'very_high'},
        ],
      });
      final r = ConceptExtractor.parseBeeswaxJson(raw);
      expect(r, isNotNull);
      expect(r!.relations, hasLength(2)); // 第1條 + 中文別名那條
      expect(r.relations[1].relationType, RelationType.contains);
      expect(r.skippedRelations, 4); // 四條畸形各有計數
    });

    test('空字串 → null', () {
      expect(ConceptExtractor.parseBeeswaxJson(''), isNull);
    });

    test('純文字非 JSON → null', () {
      expect(ConceptExtractor.parseBeeswaxJson('你好我是蜂兵我沒有輸出JSON'), isNull);
    });

    test('null / 沒有 relations 鍵 → 空 relations', () {
      final r = ConceptExtractor.parseBeeswaxJson('{"concepts":["A"]}');
      expect(r, isNotNull);
      expect(r!.relations, isEmpty);
      expect(r.concepts, ['A']);
    });

    test('confidence 未標 / 未知值 → medium（不誇大）', () {
      final raw = jsonEncode({
        'concepts': [],
        'relations': [
          {'source': 'A', 'target': 'B', 'type': 'relates'},
          {'source': 'B', 'target': 'C', 'type': 'relates', 'confidence': 'whatever'},
        ],
      });
      final r = ConceptExtractor.parseBeeswaxJson(raw);
      expect(r!.relations.every((x) => x.confidence == ExtractConfidence.medium), isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════
  // ② norm_label hash 防雙胞胎（繁中變體同 id）
  // ═══════════════════════════════════════════════════════

  group('② conceptNodeId 防雙胞胎', () {
    test('繁中變體（空白/全形空白/大小寫/引號）→ 同 id', () {
      final a = ConceptExtractor.conceptNodeId('番茄');
      final b = ConceptExtractor.conceptNodeId('番茄 '); // 尾空白
      final c = ConceptExtractor.conceptNodeId(' 番茄'); // 首空白
      final d = ConceptExtractor.conceptNodeId('番　茄'); // 全形空白中插
      final e = ConceptExtractor.conceptNodeId('「番茄」'); // 引號包裹
      final f = ConceptExtractor.conceptNodeId('番茄\u200b'); // 零寬空白
      expect(a, b);
      expect(a, c);
      expect(a, d);
      expect(a, e);
      expect(a, f);
    });

    test('英文大小寫變體 → 同 id', () {
      expect(
        ConceptExtractor.conceptNodeId('Flutter'),
        ConceptExtractor.conceptNodeId('flutter'),
      );
      expect(
        ConceptExtractor.conceptNodeId(' Flutter '),
        ConceptExtractor.conceptNodeId('FLUTTER'),
      );
    });

    test('不同概念 → 不同 id（不會過度收斂）', () {
      expect(
        ConceptExtractor.conceptNodeId('番茄'),
        isNot(ConceptExtractor.conceptNodeId('馬鈴薯')),
      );
      expect(
        ConceptExtractor.conceptNodeId('depends'),
        isNot(ConceptExtractor.conceptNodeId('blocks')),
      );
    });

    test('id 格式：concept- 前綴 + 16 碼 hex（穩定不漂）', () {
      final id = ConceptExtractor.conceptNodeId('魚菜共生');
      expect(id.startsWith('concept-'), isTrue);
      expect(id.length, 'concept-'.length + 16);
      expect(id.substring(8), matches(RegExp(r'^[0-9a-f]{16}$')));
      // 確定性：同輸入同輸出（冪等）
      expect(id, ConceptExtractor.conceptNodeId('魚菜共生'));
    });

    test('normalizeLabel 剝除全形空白與零寬字元', () {
      expect(ConceptExtractor.normalizeLabel('A B'), 'ab');
      expect(ConceptExtractor.normalizeLabel('A　B'), 'ab');
      expect(ConceptExtractor.normalizeLabel('A\u200bB'), 'ab');
      expect(ConceptExtractor.normalizeLabel('A\u3000B'), 'ab');
    });
  });

  // ═══════════════════════════════════════════════════════
  // ③ 低信心標記不上星系旗
  // ═══════════════════════════════════════════════════════

  group('③ 低信心旗（isLowConfidence / 落庫 sourcePort）', () {
    test('五檔離散只有 low/very_low 是低信心', () {
      expect(ExtractConfidence.veryHigh.isLowConfidence, isFalse);
      expect(ExtractConfidence.high.isLowConfidence, isFalse);
      expect(ExtractConfidence.medium.isLowConfidence, isFalse);
      expect(ExtractConfidence.low.isLowConfidence, isTrue);
      expect(ExtractConfidence.veryLow.isLowConfidence, isTrue);
    });

    test('fromString 五檔 + 別名 + 未知', () {
      expect(ExtractConfidence.fromString('very_high'), ExtractConfidence.veryHigh);
      expect(ExtractConfidence.fromString('high'), ExtractConfidence.high);
      expect(ExtractConfidence.fromString('medium'), ExtractConfidence.medium);
      expect(ExtractConfidence.fromString('low'), ExtractConfidence.low);
      expect(ExtractConfidence.fromString('very_low'), ExtractConfidence.veryLow);
      expect(ExtractConfidence.fromString(null), ExtractConfidence.medium);
      expect(ExtractConfidence.fromString('garbage'), ExtractConfidence.medium);
    });

    test('extractFromText：低信心條落庫帶 lowconf 旗，高信心不帶', () async {
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({'data': [{'id': 'test-model'}]});
        }
        return jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'concepts': ['A', 'B', 'C'],
                  'relations': [
                    {'source': 'A', 'target': 'B', 'type': 'depends', 'confidence': 'high'},
                    {'source': 'B', 'target': 'C', 'type': 'relates', 'confidence': 'low'},
                    {'source': 'A', 'target': 'C', 'type': 'references', 'confidence': 'very_low'},
                  ],
                }),
              },
            },
          ],
        });
      });
      ConceptExtractor.instance.testBase = 'http://127.0.0.1:${server.port}/v1';

      const store = EntityRelationStore();
      await store.clear();

      final result = await ConceptExtractor.instance.extractFromText(
        sourceId: 'mem-test-1',
        text: '這是一段關於魚菜共生系統與番茄種植的筆記，內容足夠長可以抽取。',
      );

      expect(result.ok, isTrue);
      expect(result.relations, hasLength(3));

      final all = await store.getAll();
      expect(all, hasLength(3));

      // 高信心：無 lowconf 旗
      final high = all.firstWhere((r) =>
          r.sourceId == ConceptExtractor.conceptNodeId('A') &&
          r.targetId == ConceptExtractor.conceptNodeId('B'));
      expect(high.sourcePort, isNull);

      // 低信心：帶 lowconf 旗（星系讀取端濾除用）
      final lowRel = all.firstWhere((r) =>
          r.sourceId == ConceptExtractor.conceptNodeId('B') &&
          r.targetId == ConceptExtractor.conceptNodeId('C'));
      expect(lowRel.sourcePort, 'lowconf');

      final veryLowRel = all.firstWhere((r) =>
          r.sourceId == ConceptExtractor.conceptNodeId('A') &&
          r.targetId == ConceptExtractor.conceptNodeId('C'));
      expect(veryLowRel.sourcePort, 'lowconf');

      await store.clear();
      await server.close();
    });

    test('防雙胞胎斷言（落庫層）：同概念 pair 兩次抽取 → store 去重後仍 1 條', () async {
      final beeswax = jsonEncode({
        'concepts': ['魚菜共生', '番茄'],
        'relations': [
          {'source': '魚菜共生', 'target': '番茄', 'type': 'depends', 'confidence': 'high'},
        ],
      });
      var call = 0;
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({'data': [{'id': 'm'}]});
        }
        call++;
        // 兩次抽取的 label 有輕微變體（空白差異）——測 norm hash 收斂
        final content = call == 1
            ? beeswax
            : beeswax.replaceAll('魚菜共生', ' 魚菜共生 ').replaceAll('番茄', '番茄 ');
        return jsonEncode({
          'choices': [
            {'message': {'content': content}},
          ],
        });
      });
      ConceptExtractor.instance.testBase = 'http://127.0.0.1:${server.port}/v1';

      const store = EntityRelationStore();
      await store.clear();

      const text = '魚菜共生系統的番茄種植筆記，內容足夠長可以抽取概念。';
      await ConceptExtractor.instance.extractFromText(sourceId: 'm1', text: text);
      await ConceptExtractor.instance.extractFromText(sourceId: 'm2', text: text);

      final all = await store.getAll();
      // 繁中變體 norm 收斂 → EntityRelationStore 去重 → 不長雙胞胎
      expect(all, hasLength(1));
      expect(all.first.sourceId, ConceptExtractor.conceptNodeId('魚菜共生'));
      expect(all.first.targetId, ConceptExtractor.conceptNodeId('番茄'));

      await store.clear();
      await server.close();
    });
  });

  // ═══════════════════════════════════════════════════════
  // ④ 增量鈁子失敗不阻入庫（fire-and-forget 契約）
  // ═══════════════════════════════════════════════════════

  group('④ 失敗吞掉不 throw', () {
    test('蜂兵端點全斷（連線拒絕）→ ok=false，不 throw', () async {
      // 注入一個「已死」的 port——連線直接拒絕（絕不打到真實 DGX）
      ConceptExtractor.instance.testBase = 'http://127.0.0.1:9/v1';
      final result = await ConceptExtractor.instance.extractFromText(
        sourceId: 'm-x',
        text: '這是一段很長的筆記內容，關於很多概念的討論，絕對超過二十個字。',
      );
      expect(result.ok, isFalse);
      expect(result.error, isNotNull);
    });

    test('蜂兵回非 JSON → ok=false error 帶原因，不 throw', () async {
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({'data': [{'id': 'm'}]});
        }
        return jsonEncode({
          'choices': [
            {'message': {'content': '我今天不想輸出 JSON 呢'}},
          ],
        });
      });
      ConceptExtractor.instance.testBase = 'http://127.0.0.1:${server.port}/v1';

      final result = await ConceptExtractor.instance.extractFromText(
        sourceId: 'm-y',
        text: '這是一段很長的筆記內容，關於很多概念的討論，絕對超過二十個字。',
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('JSON 解析失敗'));
      await server.close();
    });

    test('內容過短 → ok=false（不值得抽取）', () async {
      final result = await ConceptExtractor.instance.extractFromText(
        sourceId: 'm-z',
        text: '太短',
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('過短'));
    });
  });

  // ═══════════════════════════════════════════════════════
  // ⑤ coverage 統計（誠實回報——絕不吞失敗）
  // ═══════════════════════════════════════════════════════

  group('⑤ ExtractionCoverage', () {
    test('統計欄位齊全 + toString 人類可讀', () {
      const c = ExtractionCoverage(
        filesAttempted: 10,
        filesSucceeded: 7,
        filesFailed: 3,
        entitiesExtracted: 25,
        relationsExtracted: 18,
        relationsLowConfidence: 4,
        failureReasons: ['17963908…: 蜂兵呼叫失敗', '17963814…: JSON 解析失敗'],
      );
      expect(c.filesAttempted, 10);
      expect(c.filesSucceeded, 7);
      expect(c.filesFailed, 3);
      expect(c.entitiesExtracted, 25);
      expect(c.relationsExtracted, 18);
      expect(c.relationsLowConfidence, 4);
      expect(c.failureReasons, hasLength(2));
      final s = c.toString();
      expect(s, contains('處理 10 檔'));
      expect(s, contains('成功 7'));
      expect(s, contains('失敗 3'));
      expect(s, contains('低信心 4'));
      expect(s, contains('蜂兵呼叫失敗'));
    });

    test('零失敗時 failureReasons 空、字串不帶失敗段', () {
      const c = ExtractionCoverage(
        filesAttempted: 5,
        filesSucceeded: 5,
        filesFailed: 0,
        entitiesExtracted: 10,
        relationsExtracted: 8,
        relationsLowConfidence: 0,
        failureReasons: [],
      );
      expect(c.toString(), isNot(contains('失敗：')));
    });
  });
}
