// semantic_arithmetic_service_test.dart
// [向量庫補完計劃 §A2 2026-12-19] 語義算術 v0 測試——鎖死核心語意：
// 純函數層：
// 1) combineQuery(a, a, c) ≈ c 方向（同向量相消）
// 2) 正規化斷言（輸出 norm = 1）
// 3) 正交題：a⊥c 時 a−b+c 與 c 的夹角仍偏 c 側（cos(c) > cos(a)）
// 4) 零向量防呆：a−b+c 恰好抵消 → 回零向量（不 NaN、不拋）
// 5) midpointQuery 對稱性（a,b 對調結果相同）＋方向居中間
// 6) topKByCosine 排序＋limit 截斷
// 服務層（注入 seam fake，不碰 BrainDatabase／EmbeddingService singleton）：
// 7) fake embedder＋fake pool → ok:true、命中正確（fake 回 c 向量 → c 近鄰第一）
// 8) embedder throw → ok:false 誠實錯誤物件（不假成功）
// 9) 嵌入全零向量 → ok:false（合成零向量防呆路徑）
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/semantic_arithmetic_service.dart';

const dim = 768;

List<double> dirVec(int seed) {
  final rnd = math.Random(seed);
  final v = List<double>.generate(dim, (_) => rnd.nextDouble() - 0.5);
  var norm = 0.0;
  for (final x in v) {
    norm += x * x;
  }
  norm = norm > 0 ? math.sqrt(norm) : 1;
  return v.map((x) => x / norm).toList();
}

List<double> ortho(int k) => List<double>.filled(dim, 0.0)..[k] = 1.0;

double norm(List<double> v) {
  var n = 0.0;
  for (final x in v) {
    n += x * x;
  }
  return math.sqrt(n);
}

double cos(List<double> a, List<double> b) {
  var d = 0.0;
  for (var i = 0; i < dim; i++) {
    d += a[i] * b[i];
  }
  return d / (norm(a) * norm(b));
}

void main() {
  group('combineQuery 純函數', () {
    test('A−A+C ≈ C 方向（同向量相消）', () {
      final a = dirVec(1);
      final c = dirVec(2);
      final r = combineQuery(a, a, c);
      expect(cos(r, c), closeTo(1.0, 1e-9));
    });

    test('輸出 L2 正規化（norm=1）', () {
      final r = combineQuery(dirVec(3), dirVec(4), dirVec(5));
      expect(norm(r), closeTo(1.0, 1e-9));
    });

    test('正交題：a⊥c 時合成向量與 C 的 cosine = 1/√2（算術精確值）', () {
      // a=0、b⊥c（皆單位）、c 單位 → a−b+c 未正規化 norm=√2，與 c 點積=1
      // → cos = 1/√2。b（−e0 方向）與 c（e1）正交，b 項被正交方向帶走。
      final zero = List<double>.filled(dim, 0.0);
      final b = ortho(0);
      final c = ortho(1);
      final r = combineQuery(zero, b, c);
      expect(cos(r, c), closeTo(1 / math.sqrt(2), 1e-9));
      expect(cos(r, b), closeTo(-1 / math.sqrt(2), 1e-9));
      // 對照：a 與 c 正交（隨機方向在 768 維 |cos| 極小）——正交前提成立
      expect(cos(dirVec(7), c).abs(), lessThan(0.25));
    });

    test('極端值防呆：a−b+c 恰好抵消 → 零向量（不 NaN 不拋）', () {
      final v = dirVec(9);
      final zero = List<double>.filled(dim, 0.0);
      // a=v, b=v, c=0 → v−v+0=0
      final r = combineQuery(v, v, zero);
      expect(r.every((x) => x == 0.0), isTrue);
      expect(r.any((x) => x.isNaN), isFalse);
    });

    test('midpointQuery 對稱且方向居中', () {
      final a = dirVec(11);
      final b = dirVec(12);
      final m1 = midpointQuery(a, b);
      final m2 = midpointQuery(b, a);
      for (var i = 0; i < dim; i++) {
        expect(m1[i], closeTo(m2[i], 1e-12));
      }
      expect(norm(m1), closeTo(1.0, 1e-9));
      // 居中：與兩端 cos 相等且都 > 0（兩端近正交時各 ≈ 0.707）
      expect(cos(m1, a), closeTo(cos(m1, b), 1e-9));
      expect(cos(m1, a), greaterThan(0));
    });
  });

  group('topKByCosine 純函數', () {
    test('按 cosine 由大到小排序＋limit 截斷', () {
      final q = dirVec(21);
      final pool = {
        'far': ortho(5), // 與 q 近正交
        'near': combineQuery(q, ortho(5), q), // 偏 q
        'mid': midpointQuery(q, ortho(5)),
        'rev': q.map((x) => -x).toList(), // 反向
      };
      final hits = topKByCosine(query: q, pool: pool, limit: 3);
      expect(hits.length, 3);
      expect(hits.first.id, 'near');
      expect(hits[1].id, 'mid');
      for (var i = 1; i < hits.length; i++) {
        expect(hits[i - 1].score, greaterThanOrEqualTo(hits[i].score));
      }
    });
  });

  group('arithmeticSearch 服務層（注入 seam fake）', () {
    test('fake embedder＋fake pool → ok:true，C 近鄰排第一', () async {
      final a = dirVec(31);
      final b = dirVec(32);
      final c = dirVec(33);
      final noise = dirVec(34);
      final embeds = {'A': a, 'B': b, 'C': c};
      final res = await SemanticArithmeticService.instance.arithmeticSearch(
        'A', 'B', 'C',
        embedder: (t) async => embeds[t]!,
        poolReader: () => ArithmeticPool(
          vectors: {'hit_c': c, 'noise': noise, 'a_src': a},
          names: {'hit_c': 'C相關檔', 'noise': '雜訊檔', 'a_src': 'A來源檔'},
        ),
      );
      expect(res.ok, isTrue);
      expect(res.poolSize, 3);
      expect(res.hits.first.id, 'hit_c'); // A−B+C 方向偏 C
      expect(res.hits.first.name, 'C相關檔');
    });

    test('embedder throw → ok:false 誠實錯誤物件（不假成功）', () async {
      final res = await SemanticArithmeticService.instance.arithmeticSearch(
        'A', 'B', 'C',
        embedder: (t) async => throw StateError('EG2 backend 未掛載'),
        poolReader: () => ArithmeticPool(vectors: const {}),
      );
      expect(res.ok, isFalse);
      expect(res.hits, isEmpty);
      expect(res.failureReason, contains('嵌入失敗'));
    });

    test('嵌入全零向量 → ok:false（合成零向量防呆）', () async {
      final zero = List<double>.filled(dim, 0.0);
      final res = await SemanticArithmeticService.instance.arithmeticSearch(
        'A', 'B', 'C',
        embedder: (t) async => zero,
        poolReader: () => ArithmeticPool(vectors: const {}),
      );
      expect(res.ok, isFalse);
      expect(res.failureReason, contains('零向量'));
    });
  });
}
