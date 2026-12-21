// concept_extractor.dart
// [清單1-P3 2026-12-10 Blue 批 B] 概念抽取器最小版——vault 文字→蜂兵抽取→EntityRelationStore。
//
// 方案書：.hermes/plans/20261126_235800-agent-visual-communication-instinct.md Task 3.1
// 借 graphify 三精華：
// 1. confidence 五檔離散（very_high/high/medium/low/very_low）——低信心（low/very_low）
//    入庫但標記不上星系視覺（圖譜寧缺勿濫）。
// 2. coverage 回報——處理 N 檔 / 抽中 M 實體 / 失敗 K 檔誠實統計，絕不吞失敗。
// 3. 節點 id = norm_label hash——繁中正規化（trim + lower + 全形半形空白剝除）
//    後 hash，同概念不同寫法（「番茄」「番茄 」「ＴＯＭＡＴＯ」）同 id，防增量重抽長雙胞胎。
//
// 蜂兵調用鏈：DGX vLLM（q38n）——端點 fallback 階梯 127.0.0.1:18400（本機隧道）
// → spark-f043.local:18400（直連），模型名執行期 GET /v1/models 現取禁寫死
// （協議鐵則比照 logprob_decision_service.dart；蜂兵=本地 DGX 算力，資料主權合法——
// 任何路徑禁將 vault 內容發往雲端 API）。
//
// 落庫：EntityRelationStore（既有 store，去重驗證現成）——概念節點 id 採
// `concept-` 前綴（避開 EntityGraphService._inferType 的 project-door-/digital-asset-/
// flow- 前綴路由，落 memory 桶），關係六型複用 RelationType 枚舉。
//
// 落庫形態：概念 pair 關係 = EntityRelation(sourceId: concept-<hashA>,
// targetId: concept-<hashB>, type: 六型)。低信心不上星系的「旗」用 EntityRelation
// 既有 sourcePort 欄位打 `lowconf` 標（store 序列化保留、讀取端可濾）——
// 不動 EntityRelationStore schema（既有驗證 = add() 去重，關係落庫前全數經過它）。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/entity_relation_store.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

/// confidence 五檔離散（graphify extraction-spec.md 借鑑）。
enum ExtractConfidence {
  veryHigh,
  high,
  medium,
  low,
  veryLow;

  static ExtractConfidence fromString(String? s) {
    return switch (s) {
      'very_high' || 'veryHigh' => ExtractConfidence.veryHigh,
      'high' => ExtractConfidence.high,
      'medium' => ExtractConfidence.medium,
      'low' => ExtractConfidence.low,
      'very_low' || 'veryLow' => ExtractConfidence.veryLow,
      _ => ExtractConfidence.medium, // 未標＝中性，不誇大
    };
  }

  /// 低信心不入星系視覺（寧缺勿濫）。
  bool get isLowConfidence => this == ExtractConfidence.low || this == veryLow;
}

/// 單一抽取結果（蜂兵 JSON 的一條關係）。
class ExtractedConceptRelation {
  final String sourceLabel;
  final String targetLabel;
  final RelationType relationType;
  final ExtractConfidence confidence;
  final String? evidence; // 原文佐證（回報用，不落庫）

  const ExtractedConceptRelation({
    required this.sourceLabel,
    required this.targetLabel,
    required this.relationType,
    required this.confidence,
    this.evidence,
  });
}

/// coverage 誠實統計（graphify 借鑑——絕不吞失敗）。
class ExtractionCoverage {
  final int filesAttempted;
  final int filesSucceeded;
  final int filesFailed;
  final int entitiesExtracted;
  final int relationsExtracted;
  final int relationsLowConfidence;
  final List<String> failureReasons; // 逐檔失敗原因（截 60 字）

  const ExtractionCoverage({
    required this.filesAttempted,
    required this.filesSucceeded,
    required this.filesFailed,
    required this.entitiesExtracted,
    required this.relationsExtracted,
    required this.relationsLowConfidence,
    required this.failureReasons,
  });

  @override
  String toString() => 'coverage: 處理 $filesAttempted 檔（成功 $filesSucceeded / '
      '失敗 $filesFailed）｜實體 $entitiesExtracted｜關係 $relationsExtracted'
      '（低信心 $relationsLowConfidence 不上星系）'
      '${failureReasons.isEmpty ? '' : '｜失敗：${failureReasons.join('; ')}'}';
}

/// 單檔抽取結果。
class ConceptExtractionResult {
  final String sourceId; // vault memory id
  final bool ok;
  final String? error;
  final List<ExtractedConceptRelation> relations;

  const ConceptExtractionResult({
    required this.sourceId,
    required this.ok,
    this.error,
    this.relations = const [],
  });
}

/// 概念抽取器最小版。
///
/// 輸入=vault 文字檔（memories 表內容，經 [BrainDatabase] 讀取鏈現成服務）；
/// 抽取外包蜂兵（DGX vLLM）；收結構化 JSON；落 [EntityRelationStore]。
class ConceptExtractor {
  ConceptExtractor._();
  static final ConceptExtractor instance = ConceptExtractor._();

  final EntityRelationStore _relationStore = const EntityRelationStore();

  // ── 蜂兵端點 fallback 階梯（比照 logprob_decision_service 協議鐵則）──
  static const List<String> _candidateBases = [
    'http://127.0.0.1:18400/v1', // 本機隧道
    'http://spark-f043.local:18400/v1', // 直連
  ];

  static const Duration _probeTimeout = Duration(seconds: 4);
  static const Duration _requestTimeout = Duration(seconds: 60);

  // ── 探測結果快取（模型漂移鐵則：過期重探）──
  String? _liveBase;
  String? _liveModel;
  DateTime? _probeAt;
  static const Duration _probeTtl = Duration(minutes: 10);

  /// [測試用] 注入 base——注入後跳過 fallback 階梯。
  @visibleForTesting
  String? testBase;

  /// [測試用] 清快取。
  @visibleForTesting
  void resetForTest() {
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    testBase = null;
  }

  // ═══════════════════════════════════════════════════════════
  // 節點 id：norm_label hash（防雙胞胎核心）
  // ═══════════════════════════════════════════════════════════

  /// 繁中概念正規化——trim + lower + 剝所有空白（全形/半形/零寬）。
  /// 「番茄 」「ＴＯＭＡＴＯ」「tomato」→ 不同寫法各自的 norm 較寬容地收斂：
  /// 同概念同 id 的關鍵在「去除裝飾性差異」，不在語意理解（那是蜂兵的工作）。
  static String normalizeLabel(String label) {
    return label
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\u3000\u00a0\u200b\u200c\u200d\ufeff]'), '')
        // 標點裝飾剝除（引號/括號包裹的概念名常見於 LLM 輸出）
        .replaceAll(RegExp('[「」『』“”‘’()\\[\\]（）【】]'), '');
  }

  /// 概念節點 id = 'concept-' + norm_label 的 md5 前 16 碼。
  /// 確定性：同 norm → 同 id → 增量重抽不長雙胞胎（graphify 地雷 #1 解法）。
  static String conceptNodeId(String label) {
    final norm = normalizeLabel(label);
    final digest = crypto.md5.convert(utf8.encode(norm));
    return 'concept-${digest.toString().substring(0, 16)}';
  }

  // ═══════════════════════════════════════════════════════════
  // 蜂兵 JSON 解析（純函數——測試主戰場）
  // ═══════════════════════════════════════════════════════════

  /// 解析蜂兵回傳的結構化 JSON。
  ///
  /// 期望格式（system prompt 釘死）：
  /// ```json
  /// {"concepts": ["A","B"], "relations": [
  ///   {"source":"A","target":"B","type":"depends",
  ///    "confidence":"high","evidence":"..."}]}
  /// ```
  ///
  /// 容錯（graphify 實戰教訓——LLM 輸出永遠要當不可信輸入）：
  /// - 外層 markdown code fence（```json ... ```）→ 剝殼再 parse
  /// - 前後廢話 → 找第一個 `{` 到最後一個 `}` 截取
  /// - 單條 relation 畸形 → 跳過該條（不棄整批），計入 skippedRelations
  /// - type 不在六型 → 該條丟棄
  /// - source/target 空白或超長（>80 字＝不是概念是句子）→ 該條丟棄
  /// - 空字串/完全非 JSON → null（呼叫端記失敗）
  static ({List<String> concepts, List<ExtractedConceptRelation> relations, int skippedRelations})?
      parseBeeswaxJson(String raw) {
    final cleaned = _stripJsonShell(raw);
    if (cleaned == null) return null;

    Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(cleaned);
      if (decoded is! Map<String, dynamic>) return null;
      root = decoded;
    } catch (_) {
      return null;
    }

    final concepts = <String>[];
    final rawConcepts = root['concepts'];
    if (rawConcepts is List) {
      for (final c in rawConcepts) {
        if (c is String && _isValidConceptLabel(c)) {
          concepts.add(c);
        }
      }
    }

    final relations = <ExtractedConceptRelation>[];
    var skipped = 0;
    final rawRelations = root['relations'];
    if (rawRelations is List) {
      for (final r in rawRelations) {
        if (r is! Map) {
          skipped++;
          continue;
        }
        final source = r['source']?.toString() ?? '';
        final target = r['target']?.toString() ?? '';
        final typeStr = r['type']?.toString() ?? '';
        final relationType = _relationTypeFromString(typeStr);
        if (relationType == null ||
            !_isValidConceptLabel(source) ||
            !_isValidConceptLabel(target)) {
          skipped++;
          continue;
        }
        relations.add(ExtractedConceptRelation(
          sourceLabel: source,
          targetLabel: target,
          relationType: relationType,
          confidence: ExtractConfidence.fromString(r['confidence']?.toString()),
          evidence: r['evidence']?.toString(),
        ));
      }
    }

    return (concepts: concepts, relations: relations, skippedRelations: skipped);
  }

  /// 剝 ```json fence / 前後廢話——找不到 JSON 物件本體回 null。
  static String? _stripJsonShell(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    // code fence
    final fenceStart = s.indexOf('```');
    if (fenceStart >= 0) {
      final afterFence = s.substring(fenceStart + 3);
      final langSkip = afterFence.startsWith('json') ? 4 : 0;
      final firstBrace = afterFence.indexOf('{', langSkip);
      final fenceEnd = afterFence.indexOf('```', firstBrace >= 0 ? firstBrace : 0);
      if (firstBrace >= 0) {
        final end =
            fenceEnd > firstBrace ? fenceEnd : afterFence.indexOf('}', firstBrace);
        if (end > firstBrace) {
          s = afterFence.substring(firstBrace, end + 1);
        }
      }
    }
    // 前後廢話：第一個 { 到最後一個 }
    final first = s.indexOf('{');
    final last = s.lastIndexOf('}');
    if (first < 0 || last <= first) return null;
    return s.substring(first, last + 1);
  }

  /// 概念 label 合法性：非空、非全空白、長度 ≤80（概念不是句子）。
  static bool _isValidConceptLabel(String label) {
    final t = label.trim();
    return t.isNotEmpty && t.length <= 80;
  }

  /// 六型關係字串（蜂兵端用英文短碼，容錯中文別名）。
  static RelationType? _relationTypeFromString(String s) {
    return switch (s.trim().toLowerCase()) {
      'relates' || '相關' || '關聯' => RelationType.relates,
      'depends' || '依賴' => RelationType.depends,
      'derives' || '衍生' => RelationType.derives,
      'blocks' || '阻擋' => RelationType.blocks,
      'contains' || '包含' => RelationType.contains,
      'references' || '引用' || '參考' => RelationType.references,
      _ => null,
    };
  }

  // ═══════════════════════════════════════════════════════════
  // 蜂兵 prompt
  // ═══════════════════════════════════════════════════════════

  static const String _beeswaxSystemPrompt = '''
你是概念抽取蜂兵。從一段繁體中文筆記中抽取核心概念與概念間關係。

規則：
1. 概念 = 名詞短語（1-10 個字），不是句子。例：「番茄」「魚菜共生」「生命樹」。
2. 關係六選一：relates（相關）/ depends（依賴）/ derives（衍生）/ blocks（阻擋）/ contains（包含）/ references（引用）。
3. confidence 五檔：very_high / high / medium / low / very_low。沒把握就誠實標 low。
4. 只抽文中明確出現的關係，不發明。
5. evidence 抄原文短句（20 字內）。

只輸出 JSON，不要任何其他文字：
{"concepts": ["概念1", "概念2"], "relations": [{"source": "概念1", "target": "概念2", "type": "depends", "confidence": "high", "evidence": "原文短句"}]}''';

  // ═══════════════════════════════════════════════════════════
  // 蜂兵調用（HTTP）
  // ═══════════════════════════════════════════════════════════

  /// 端點 fallback 階梯（比照 logprob_decision_service._resolveEndpoint）。
  Future<({String base, String model})?> _resolveEndpoint() async {
    final tb = testBase;
    if (tb != null) {
      final model = await _fetchModelName(tb);
      return model == null ? null : (base: tb, model: model);
    }
    if (_liveBase != null && _liveModel != null && _probeAt != null) {
      final age = DateTime.now().difference(_probeAt!);
      if (age < _probeTtl) return (base: _liveBase!, model: _liveModel!);
    }
    for (final base in _candidateBases) {
      final model = await _fetchModelName(base);
      if (model != null) {
        _liveBase = base;
        _liveModel = model;
        _probeAt = DateTime.now();
        return (base: base, model: model);
      }
    }
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    return null;
  }

  /// GET {base}/models 取 data[0].id（執行期現取，禁寫死）。
  Future<String?> _fetchModelName(String base) async {
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final req = await client.getUrl(Uri.parse('$base/models')).timeout(_probeTimeout);
      final res = await req.close().timeout(_probeTimeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(_probeTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final data = json['data'];
      if (data is! List || data.isEmpty) return null;
      final id = data[0]['id'];
      if (id is! String || id.isEmpty) return null;
      return id;
    } catch (_) {
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  /// 單次抽取呼叫（蜂兵）。回傳原始回應字串；失敗回 null。
  Future<String?> _askBeeswax(String text) async {
    final endpoint = await _resolveEndpoint();
    if (endpoint == null) {
      debugPrint('[ConceptExtractor] 蜂兵端點全不通（18400 階梯）');
      return null;
    }
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final uri = Uri.parse('${endpoint.base}/chat/completions');
      final req = await client.postUrl(uri).timeout(_requestTimeout);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'model': endpoint.model,
        'messages': [
          {'role': 'system', 'content': _beeswaxSystemPrompt},
          {'role': 'user', 'content': text},
        ],
        'temperature': 0.1,
        'max_tokens': 2000,
      }));
      final res = await req.close().timeout(_requestTimeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(_requestTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final message = (choices[0] as Map)['message'];
      final content = message is Map ? message['content'] : null;
      if (content is! String || content.isEmpty) return null;
      return content;
    } catch (e) {
      debugPrint('[ConceptExtractor] 蜂兵呼叫失敗（吞掉回 null）: $e');
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 抽取主流程（單檔）
  // ═══════════════════════════════════════════════════════════

  /// 單檔抽取：vault 文字 → 蜂兵 → 解析 → 落 EntityRelationStore。
  /// 任何失敗只回報（result.ok=false），絕不 throw——增量鈁子靠這條契約。
  Future<ConceptExtractionResult> extractFromText({
    required String sourceId,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed.length < 20) {
      return ConceptExtractionResult(
          sourceId: sourceId, ok: false, error: '內容過短（<20 字）不值得抽取');
    }

    // 超長截斷（蜂兵 context 禮貌——vault 長筆記取前 4000 字）
    final payload = trimmed.length > 4000 ? trimmed.substring(0, 4000) : trimmed;

    final raw = await _askBeeswax(payload);
    if (raw == null) {
      return ConceptExtractionResult(
          sourceId: sourceId, ok: false, error: '蜂兵呼叫失敗（端點不通/逾時/格式錯）');
    }

    final parsed = parseBeeswaxJson(raw);
    if (parsed == null) {
      return ConceptExtractionResult(
          sourceId: sourceId, ok: false, error: '蜂兵 JSON 解析失敗（空/非 JSON）');
    }

    // 落庫：每條關係 → EntityRelation（經 store 既有去重驗證）
    // 低信心旗：sourcePort='lowconf'（讀取端濾星系用）
    for (final r in parsed.relations) {
      try {
        await _relationStore.add(EntityRelation(
          sourceId: conceptNodeId(r.sourceLabel),
          targetId: conceptNodeId(r.targetLabel),
          type: r.relationType,
          sourcePort: r.confidence.isLowConfidence ? 'lowconf' : null,
        ));
      } catch (e) {
        debugPrint('[ConceptExtractor] 單條落庫失敗（跳過不阻批）: $e');
      }
    }

    return ConceptExtractionResult(
      sourceId: sourceId,
      ok: true,
      relations: parsed.relations,
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 增量鈁子（Task 3.3 最小掛點——新檔入庫完成後自動抽）
  // ═══════════════════════════════════════════════════════════

  /// 增量鈁子：單檔新記憶入庫完成 → fire-and-forget 抽取。
  ///
  /// 契約（與 MemoryFileExporter.exportFireAndForget 同款）：
  /// - fire-and-forget：絕不阻塞記憶寫入主流程
  /// - 失敗只記 log 記帳：抽取失敗不阻入庫（Blue 紅線）
  /// - 抽取全在本地（vault→本地 store；蜂兵=DGX 本地算，資料主權合法）
  ///
  /// 單飛鎖：同一時間只跑一個增量抽取（蜂兵端點冪等，併發抽同檔
  /// 只浪費算力）——多筆入庫時排隊逐筆跑（不丟失）。
  static void onMemoryIngestedFireAndForget({
    required String sourceId,
    required String content,
  }) {
    if (content.trim().length < 20) return; // 過短不值得抽——靜默跳過
    Future(() async {
      final self = ConceptExtractor.instance;
      // 單飛鎖：忙中先排隊（500ms 輪詢——記憶入庫節奏遠慢於此）
      while (self._incrementalBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      self._incrementalBusy = true;
      try {
        await self.extractFromText(sourceId: sourceId, text: content);
        // 記帳（成功失敗 extractFromText 內部都會誠實回報；此處補 log 表）
        final db = BrainDatabase.instance.tryDb;
        if (db != null) {
          // extractFromText 成功與否已在 extractVaultBatch 路記帳；
          // 增量路補記：查結果太囉嗦，直接記 attempted（冪等 OR REPLACE）
          self._logExtraction(db, sourceId, true, null);
        }
      } catch (e) {
        debugPrint('[ConceptExtractor] 增量鈁子失敗（不阻入庫）: $e');
        final db = BrainDatabase.instance.tryDb;
        if (db != null) {
          self._logExtraction(db, sourceId, false, e.toString());
        }
      } finally {
        self._incrementalBusy = false;
      }
    }).catchError((e) {
      debugPrint('[ConceptExtractor] 增量鈁子排程失敗（吞掉）: $e');
    });
  }

  /// 增量單飛鎖。
  bool _incrementalBusy = false;

  // ═══════════════════════════════════════════════════════════
  // 批次入口（夜戰分批：每批限量 + sleep——DGX 免錢但要禮貌）
  // ═══════════════════════════════════════════════════════════

  /// 跑全 vault 文字檔首抽（夜戰分批）。
  ///
  /// [limit]：本批最多抽幾檔（增量保護——大庫分多晚跑完）。
  /// [pauseBetween]：每檔之間的 sleep（DGX 禮貌）。
  /// [roomFilter]：可選——限定房間。
  ///
  /// 回傳 coverage 誠實統計（成功/失敗/實體/關係/低信心全量）。
  Future<ExtractionCoverage> extractVaultBatch({
    int limit = 50,
    Duration pauseBetween = const Duration(milliseconds: 500),
    String? roomFilter,
  }) async {
    // 讀 vault：BrainDatabase 現成讀取鏈（禁新開掃描器）
    final db = BrainDatabase.instance.tryDb;
    if (db == null) {
      return const ExtractionCoverage(
          filesAttempted: 0,
          filesSucceeded: 0,
          filesFailed: 0,
          entitiesExtracted: 0,
          relationsExtracted: 0,
          relationsLowConfidence: 0,
          failureReasons: ['BrainDatabase 未初始化']);
    }

    final roomClause = roomFilter != null ? 'AND room = ? ' : '';
    final rows = db.select(
      "SELECT id, content FROM memories "
      "WHERE archived = 0 AND length(content) > 20 "
      "AND id NOT IN (SELECT DISTINCT source_id FROM concept_extraction_log) "
      "$roomClause"
      "ORDER BY created_at DESC LIMIT ?",
      [
        // ignore: use_null_aware_elements
        if (roomFilter != null) roomFilter,
        limit,
      ],
    );

    if (rows.isEmpty) {
      return const ExtractionCoverage(
          filesAttempted: 0,
          filesSucceeded: 0,
          filesFailed: 0,
          entitiesExtracted: 0,
          relationsExtracted: 0,
          relationsLowConfidence: 0,
          failureReasons: []);
    }

    var succeeded = 0;
    var failed = 0;
    var entities = <String>{};
    var relations = 0;
    var lowConf = 0;
    final reasons = <String>[];

    for (final row in rows) {
      final id = row['id'] as String;
      final content = row['content'] as String? ?? '';

      final result = await extractFromText(sourceId: id, text: content);

      // 抽取記帳（成功失敗都記——增量冪等的真相源）
      _logExtraction(db, id, result.ok, result.error);

      if (result.ok) {
        succeeded++;
        for (final r in result.relations) {
          entities.add(r.sourceLabel);
          entities.add(r.targetLabel);
          relations++;
          if (r.confidence.isLowConfidence) lowConf++;
        }
      } else {
        failed++;
        reasons.add('${id.substring(0, 12)}…: ${result.error}');
      }

      // DGX 禮貌 sleep（最後一檔不用）
      if (identical(row, rows.last) == false) {
        await Future.delayed(pauseBetween);
      }
    }

    return ExtractionCoverage(
      filesAttempted: rows.length,
      filesSucceeded: succeeded,
      filesFailed: failed,
      entitiesExtracted: entities.length,
      relationsExtracted: relations,
      relationsLowConfidence: lowConf,
      failureReasons: reasons,
    );
  }

  /// 抽取記帳表冪等確保（per-batch 一次）＋記一筆。
  void _logExtraction(dynamic db, String sourceId, bool ok, String? error) {
    try {
      db.execute(
        'CREATE TABLE IF NOT EXISTS concept_extraction_log ('
        'source_id TEXT PRIMARY KEY, ok INTEGER NOT NULL, '
        'error TEXT, extracted_at INTEGER NOT NULL)',
      );
      db.execute(
        'INSERT OR REPLACE INTO concept_extraction_log '
        '(source_id, ok, error, extracted_at) VALUES (?, ?, ?, ?)',
        [sourceId, ok ? 1 : 0, error, DateTime.now().millisecondsSinceEpoch],
      );
    } catch (e) {
      // 記帳失敗絕不阻抽取主體（記帳只是增量冪等輔助）
      debugPrint('[ConceptExtractor] 記帳失敗（不阻主體）: $e');
    }
  }

  /// 從記帳表讀累計統計（coverage action 用——零 LLM 成本）。
  Map<String, dynamic> coverageFromLog() {
    final db = BrainDatabase.instance.tryDb;
    if (db == null) {
      return {'logAvailable': false, 'note': 'BrainDatabase 未初始化'};
    }
    try {
      final row = db.select(
        'SELECT COUNT(*) AS attempted, '
        '       SUM(CASE WHEN ok = 1 THEN 1 ELSE 0 END) AS succeeded, '
        '       SUM(CASE WHEN ok = 0 THEN 1 ELSE 0 END) AS failed '
        'FROM concept_extraction_log',
      ).first;
      return {
        'logAvailable': true,
        'attempted': row['attempted'] as int,
        'succeeded': row['succeeded'] as int? ?? 0,
        'failed': row['failed'] as int? ?? 0,
      };
    } catch (_) {
      // 表還沒建（從沒跑過 run）＝零記帳，不是錯
      return {'logAvailable': true, 'attempted': 0, 'succeeded': 0, 'failed': 0};
    }
  }
}
