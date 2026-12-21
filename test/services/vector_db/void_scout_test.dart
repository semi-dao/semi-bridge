// void_scout_test.dart
// [向量庫補完計劃 §A4 2026-12-19] 孤島哨兵 v0 純函數測試——鎖死核心語意：
// 1) 兩團簇＋一條遠端孤島 → 只有孤島被標記
// 2) 自己不算自己的近鄰（同 id 自動排除）
// 3) 閾值邊界：最近鄰距離「正好 = threshold」不算孤島（嚴格大於才判）
// 4) 池裡只有一條（無近鄰可比）→ 距離 2.0 → 判孤島（誠實：無證據相連）
// 純函數不碰 BrainDatabase singleton（比照 cluster_assigner_test 慣例）。
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/void_scout_service.dart';

void main() {
  // 造 768 維「團簇方向」向量：符號圖紋由 seed 決定 → 不同 seed 彼此近正交
  //（注：原版 dirVec 分量全正＝全在同一正錐，cos≈0.95，造不出「不同簇」，12-19 實測修正）
  List<double> dirVec(int seed) {
    final rnd = math.Random(seed);
    final v = List<double>.generate(768, (_) => rnd.nextDouble() - 0.5);
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = norm > 0 ? math.sqrt(norm) : 1;
    return v.map((x) => x / norm).toList();
  }

  // 在 unit 與 other 之間線性插值的向量：t=1 → 與 unit 同向（cos=1）
  List<double> blend(List<double> unit, List<double> other, double t) {
    final v = List<double>.generate(768, (i) => unit[i] * t + other[i] * (1 - t));
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = norm > 0 ? math.sqrt(norm) : 1;
    return v.map((x) => x / norm).toList();
  }

  // 與一組方向都正交的標準基向量（真遠端：cos=0、距離=1）。
  List<double> ortho(int k) {
    final v = List<double>.filled(768, 0.0)..[k] = 1.0;
    return v;
  }

  group('nearestNeighborReport 最近鄰距離', () {
    test('兩團簇＋一條遠端孤島 → 報表各條帶最近鄰距離', () {
      final a = dirVec(1);
      final b = dirVec(2); // 與 a 不同向（不同簇）
      final island = ortho(5); // 誰都不像（正交基）
      final pool = {
        'a1': a,
        'a2': blend(a, a, 1.0), // = a（同簇副本，近鄰距離≈0）
        'b1': b,
        'b2': blend(b, b, 1.0),
        'island': island,
      };
      final report = nearestNeighborReport(
        candidates: {'island': pool['island']!},
        pool: pool,
      );
      expect(report.length, 1);
      expect(report.single.nearestId, isNotNull);
      expect(report.single.id, 'island');
      expect(report.single.nearestDistance, greaterThan(0.55));
    });

    test('同簇條目最近鄰距離≈0，不進孤島清單', () {
      final a = dirVec(1);
      final pool = {'a1': a, 'a2': a, 'a3': blend(a, dirVec(5), 0.999)};
      final report = nearestNeighborReport(
        candidates: {'a3': pool['a3']!},
        pool: pool,
      );
      expect(filterIslands(report).isEmpty, isTrue);
    });

    test('★ 只有遠端孤島被標記（兩團簇成員平安）', () {
      final a = dirVec(1);
      final b = dirVec(2);
      final pool = {
        'a1': a, 'a2': a,
        'b1': b, 'b2': b,
        'island': ortho(5),
      };
      final report = nearestNeighborReport(candidates: pool, pool: pool);
      final islands = filterIslands(report, threshold: 0.55);
      expect(islands.map((e) => e.id).toSet(), {'island'});
    });

    test('自己不算自己的近鄰：池裡唯一條目 → 距離 2.0（無證據相連）', () {
      final report = nearestNeighborReport(
        candidates: {'solo': dirVec(9)},
        pool: {'solo': dirVec(9)},
      );
      expect(report.single.nearestId, isNull);
      expect(report.single.nearestDistance, 2.0);
      expect(filterIslands(report).single.id, 'solo');
    });
  });

  group('filterIslands 閾值邊界', () {
    test('cos=1 近鄰 → 距離 0 → 不算孤島', () {
      final v = dirVec(3);
      final report = nearestNeighborReport(
        candidates: {'x': v},
        pool: {'x': v, 'y': v},
      );
      expect(report.single.nearestDistance, closeTo(0.0, 1e-9));
      expect(filterIslands(report), isEmpty);
    });

    test('最近鄰距離正好 = 閾值 → 不判（嚴格大於才孤島）', () {
      // 手工構造精確報告列（不經向量管線，直接測篩選語意）
      final edge = VoidIsland(
        id: 'edge',
        preview: '邊界條目',
        nearestDistance: 0.55,
        nearestId: 'someone',
      );
      expect(filterIslands([edge], threshold: 0.55), isEmpty);
      // 微超過即判
      final over = VoidIsland(
        id: 'over',
        preview: '超標條目',
        nearestDistance: 0.5501,
        nearestId: 'someone',
      );
      expect(filterIslands([over], threshold: 0.55).single.id, 'over');
    });

    test('正交向量（cos=0，距離=1）→ 超 0.55 → 孤島', () {
      final e0 = List<double>.filled(768, 0.0)..[0] = 1.0;
      final e1 = List<double>.filled(768, 0.0)..[1] = 1.0;
      final report = nearestNeighborReport(
        candidates: {'x': e0},
        pool: {'x': e0, 'y': e1},
      );
      expect(report.single.nearestDistance, closeTo(1.0, 1e-9));
      expect(filterIslands(report).single.id, 'x');
    });
  });
}
