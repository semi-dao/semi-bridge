// semantic_arithmetic_service.dart
// [向量庫補完計劃 §A2 2026-12-19 Blue 開案] 語義算術查詢 v0。
//
// 算術原語：embed(A) − embed(B) + embed(C) 組合檢索（純向量數學、零新依賴）。
// 案卷 §A2 首發場景三例：
//   「農場日記 − 日期 ＋ 客戶X」＝跨域遷移查詢
//   「這件事的三年前的版本」＝時標減法
//   「兩個不相干項目的共同點」＝取中點近鄰（midpointQuery）
//
// 嵌入通道（禁另起爐鐵則）：走現成 EmbeddingService.embedQuery——
// 庫向量 100% eg2-300m-v1（llama-server EG2 :18890），查詢必須同血型
// （T6/D1 血型鐵則）。12-19 派工當下 DGX ollama :11434 實測 PORT CLOSED
// （且 bge-m3 與 eg2 庫向量跨血型，打庫距離無意義）→ 不接 DGX，
// 誠實標註：本服務嵌入＝EG2 現成通道，非案卷預設的 bge-m3。
//
// 檢索實作：不用 vector_full_scan（其輸入經 sqlite_vector 擴充，算術合成
// 向量塞 JSON 字串路徑未驗證）→ 比照 void_scout_service 慣例：輕欄位直讀
// 全庫 blob（vecOfBlob 解碼）＋ Dart 內 cosine top-K。12-19 活庫 13,798 列
// 全掃 < 1 秒，查詢面承受得住。
//
// 誠實邊界：
//   - 只掃 asset_index 有向量列（memories/agent_memories 屬後續刀）
//   - 嵌入端失敗（EG2 未掛／embedQuery throw／零向量）→ ok:false 錯誤物件，
//     不假成功、不降級全文（算術語意沒有全文降級這回事）
//   - 不接 UI（案卷明示純 API 先）；MCP/REST 入口未掛（見完工回報）

import 'dart:math' as math;

import '../brain_container/brain_database.dart';
import '../brain_container/embedding/embedding_service.dart';
import 'cluster_assigner_service.dart' show vecOfBlob;

/// 合成向量：a − b + c 後 L2 正規化（純函數，不碰 IO／模型）。
///
/// 防呆：長度取三者最短路徑（正常三者同 768 維）；結果 norm=0 → 回零向量
///（a−b+c 恰好抵消時 cosine 無定義，由呼叫端 topK 自然打 0 分）。
List<double> combineQuery(List<double> a, List<double> b, List<double> c) {
  final n = math.min(a.length, math.min(b.length, c.length));
  final v = List<double>.generate(n, (i) => a[i] - b[i] + c[i]);
  return _l2Normalize(v);
}

/// 中點合成向量：(a + b) / 2 後 L2 正規化（「共同點」場景）。
List<double> midpointQuery(List<double> a, List<double> b) {
  final n = math.min(a.length, b.length);
  final v = List<double>.generate(n, (i) => (a[i] + b[i]) / 2.0);
  return _l2Normalize(v);
}

/// top-K cosine 檢索純函數：[query] 對 [pool]（id → 向量）按 cosine
/// 相似度（= 點積，池向量與查詢皆 L2 正規化血型）由大到小取前 [limit]。
/// 零 norm 池列相似度記 0（不拋）。純函數，注入 fake 池鎖死測試用。
List<ArithmeticHit> topKByCosine({
  required List<double> query,
  required Map<String, List<double>> pool,
  Map<String, String> names = const {},
  int limit = 10,
}) {
  var qn = 0.0;
  for (final x in query) {
    qn += x * x;
  }
  qn = math.sqrt(qn);
  final scored = <ArithmeticHit>[];
  for (final e in pool.entries) {
    var dot = 0.0;
    final v = e.value;
    final len = math.min(query.length, v.length);
    for (var i = 0; i < len; i++) {
      dot += query[i] * v[i];
    }
    var vn = 0.0;
    for (final x in v) {
      vn += x * x;
    }
    vn = math.sqrt(vn);
    final sim = (qn > 0 && vn > 0) ? dot / (qn * vn) : 0.0;
    scored.add(ArithmeticHit(
      id: e.key,
      name: names[e.key] ?? e.key,
      score: sim,
    ));
  }
  scored.sort((x, y) => y.score.compareTo(x.score));
  return scored.take(limit).toList();
}

List<double> _l2Normalize(List<double> v) {
  var n = 0.0;
  for (final x in v) {
    n += x * x;
  }
  n = math.sqrt(n);
  if (n == 0) return v;
  return v.map((x) => x / n).toList();
}

/// 一條檢索命中。
class ArithmeticHit {
  final String id;
  final String name; // 檔名（無則回落 id）
  final double score; // cosine similarity（-1~1）

  const ArithmeticHit({required this.id, required this.name, required this.score});

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'score': double.parse(score.toStringAsFixed(4)),
      };
}

/// arithmeticSearch 回傳——失敗时 ok:false ＋ reason（絕不假成功）。
class ArithmeticSearchResult {
  final bool ok;
  final String? failureReason;
  final List<ArithmeticHit> hits;
  final int poolSize;
  final Duration elapsed;

  const ArithmeticSearchResult({
    required this.ok,
    this.failureReason,
    this.hits = const [],
    this.poolSize = 0,
    required this.elapsed,
  });

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'failure_reason': failureReason,
        'pool_size': poolSize,
        'elapsed_ms': elapsed.inMilliseconds,
        'hits': hits.map((e) => e.toJson()).toList(),
      };
}

/// 嵌入器注入 seam：預設 EmbeddingService.embedQuery（EG2 血型通道），
/// 測試注入 fake（比照 void_scout_service 純函數＋注入寫法）。
typedef VectorEmbedder = Future<List<double>> Function(String text);

/// 庫池注入 seam：預設讀 asset_index（DB 未開 → throw → ok:false 誠實報）。
typedef VectorPoolReader = ArithmeticPool Function();

/// 可注入的庫池（fake 測試用）。
class ArithmeticPool {
  final Map<String, List<double>> vectors;
  final Map<String, String> names;
  const ArithmeticPool({required this.vectors, this.names = const {}});
}

/// 語義算術查詢服務。
class SemanticArithmeticService {
  SemanticArithmeticService._();
  static final SemanticArithmeticService instance = SemanticArithmeticService._();

  /// 三段文字 → 嵌入 → a−b+c → 庫內 top-K。
  /// [embedder] 注入點（測試用 fake；預設 EG2 embedQuery 現成通道）。
  Future<ArithmeticSearchResult> arithmeticSearch(
    String textA,
    String textB,
    String textC, {
    int limit = 10,
    VectorEmbedder? embedder,
    VectorPoolReader? poolReader, // 測試注入 fake 池（不碰 BrainDatabase singleton）
  }) async {
    final sw = Stopwatch()..start();
    final embed = embedder ?? _defaultEmbedder;
    final readPool = poolReader ?? _readPool;
    List<double> va, vb, vc;
    try {
      va = await embed(textA);
      vb = await embed(textB);
      vc = await embed(textC);
    } catch (e) {
      // 嵌入端失敗（EG2 未掛／DGX 不可達同理）→ 誠實錯誤物件
      return ArithmeticSearchResult(
        ok: false,
        failureReason: '嵌入失敗（嵌入端點不可用）: $e',
        elapsed: sw.elapsed,
      );
    }
    final q = combineQuery(va, vb, vc);
    if (q.isEmpty || q.every((v) => v == 0.0)) {
      return ArithmeticSearchResult(
        ok: false,
        failureReason: '合成向量為零向量（嵌入輸出無效或三段恰好抵消）',
        elapsed: sw.elapsed,
      );
    }
    try {
      final rows = readPool();
      final hits = topKByCosine(
        query: q,
        pool: rows.vectors,
        names: rows.names,
        limit: limit,
      );
      return ArithmeticSearchResult(
        ok: true,
        hits: hits,
        poolSize: rows.vectors.length,
        elapsed: sw.elapsed,
      );
    } catch (e) {
      return ArithmeticSearchResult(
        ok: false,
        failureReason: '庫讀取失敗: $e',
        elapsed: sw.elapsed,
      );
    }
  }

  Future<List<double>> _defaultEmbedder(String text) =>
      EmbeddingService.instance.embedQuery(text);

  /// 讀庫：asset_index 有向量列（輕欄位，比照 void_scout_service._readRows）。
  static ArithmeticPool _readPool() {
    final db = BrainDatabase.instance.db;
    final vectors = <String, List<double>>{};
    final names = <String, String>{};
    for (final r in db.select(
        'SELECT id, file_name, embedding FROM asset_index '
        'WHERE embedding IS NOT NULL '
        'AND (ghost_at IS NULL OR ghost_at = 0) '
        "AND COALESCE(index_status, '') != 'missing'")) {
      final v = vecOfBlob(r['embedding']);
      if (v == null) continue;
      final id = r['id'] as String;
      vectors[id] = v;
      names[id] = r['file_name'] as String? ?? id;
    }
    return ArithmeticPool(vectors: vectors, names: names);
  }
}
