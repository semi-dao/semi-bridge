// drift_observer_service_test.dart
// [向量庫補完計劃 §A5 2026-12-19] 意義漂移觀測 v0 測試——鎖死核心語意：
// 1) 分桶正確性：固定格線（ts ~/ bucketMs）、空桶留位、負 ts 合法
// 2) 漂移速率已知向量題：rate = 1 − cos(c0, c1) 精確構造
// 3) 平穩序列 ≈ 0（全同向量 → 所有速率 0、significant=false）
// 4) centroid = normalize(mean)：桶內多向量平均方向
// 5) 跨空桶速率：bucket_gap 如實標記
// 6) 服務層 fake seam（testMembersReader 注入，不碰 BrainDatabase singleton）
//    ＋ runOnce 落盤 tmp ＋ 冪等覆蓋 ＋ 漂移顯著清單
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/drift_observer_service.dart';

const _dim = 8; // 測試用低維（純函數不假設 768，數學同構）
const _day = 86400000;

List<double> unit(List<double> v) {
  var n = 0.0;
  for (final x in v) {
    n += x * x;
  }
  n = n > 0 ? math.sqrt(n) : 1;
  return v.map((x) => x / n).toList();
}

List<double> e(int k) => List<double>.filled(_dim, 0.0)..[k] = 1.0;

({List<double> v, int ts}) m(List<double> v, int ts) => (v: v, ts: ts);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('drift_test_');
    DriftObserverService.instance
        ..resetForTest()
        ..testReportDir = tmp.path;
  });
  tearDown(() {
    DriftObserverService.instance.resetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('driftSeries 純函數', () {
    test('分桶正確性：固定格線整數除法、同季同桶、跨季分桶', () {
      const q = 90 * _day;
      final s = driftSeries('x', [
        m(e(0), 0), // 桶 0
        m(e(0), q - 1), // 仍桶 0（整數除法 floor）
        m(e(1), q), // 桶 1 起點
        m(e(1), q * 3 + 5), // 桶 3
      ], bucketMs: q);
      // 桶 0..3 全留位（中間桶 2 空 → centroid=null）
      expect(s.buckets.length, 4);
      expect(s.buckets.map((b) => b.bucketStartTs).toList(),
          [0, q, q * 2, q * 3]);
      expect(s.buckets[0].memberCount, 2);
      expect(s.buckets[1].memberCount, 1);
      expect(s.buckets[2].centroid, isNull); // 空桶留位
      expect(s.buckets[2].memberCount, 0);
      expect(s.buckets[3].memberCount, 1);
    });

    test('負 ts 合法：向零整數除法桶序（-1 ms 落桶 0，-bucketMs 落桶 -1）', () {
      const q = 90 * _day;
      final s = driftSeries('neg', [m(e(0), -q), m(e(1), -1)], bucketMs: q);
      // -1 ~/ q == 0（Dart 整數除法向零截斷），-q ~/ q == -1
      expect(s.buckets.first.bucketStartTs, -q);
      expect(s.buckets.last.bucketStartTs, 0);
      expect(s.buckets.length, 2);
    });

    test('漂移速率已知向量題：rate = 1 − cos(c0, c1) 精確構造', () {
      const q = 1000; // 任意桶寬，ts 直接用桶號×1000
      // 桶0 質心 = e0；桶1 質心 = [cosθ, sinθ, 0...]，θ=60° → cos=0.5
      final b1 = List<double>.filled(_dim, 0.0)
        ..[0] = 0.5
        ..[1] = math.sqrt(3) / 2;
      final s = driftSeries('x', [
        m(e(0), 0),
        m(unit(b1), q), // 單向量桶：質心=unit(b1)=b1（已單位化）
      ], bucketMs: q);
      expect(s.rates.length, 1);
      expect(s.rates.single.rate, closeTo(0.5, 1e-9));
      expect(s.rates.single.bucketGap, 1);
      expect(s.rates.single.significant, isTrue); // 0.5 > 0.03
      expect(s.significant, isTrue);
      expect(s.maxRate, closeTo(0.5, 1e-9));
    });

    test('平穩序列 ≈ 0：全同向量跨多季 → 所有速率 0、不顯著', () {
      const q = 90 * _day;
      final a = unit([1.0, 1.0, 0, 0, 0, 0, 0, 0]);
      final s = driftSeries('平穩', [
        m(a, 0),
        m(a, q),
        m(a, q * 2),
        m(a, q * 3 + 7),
      ], bucketMs: q);
      expect(s.buckets.length, 4);
      expect(s.rates.length, 3);
      for (final r in s.rates) {
        expect(r.rate, closeTo(0.0, 1e-9));
        expect(r.significant, isFalse);
      }
      expect(s.significant, isFalse);
      expect(s.maxRate, closeTo(0.0, 1e-9));
    });

    test('centroid = normalize(mean)：桶內兩向量平均方向（非取其一）', () {
      const q = 1000;
      // 桶0：e0 與 e1 → 質心 = unit([1,1,0...]) = 45° 對角線
      final s = driftSeries('x', [
        m(e(0), 0),
        m(e(1), 500),
        m(e(2), q), // 桶1：e2 → 質心 e2
      ], bucketMs: q);
      final c0 = s.buckets[0].centroid!;
      expect(c0[0], closeTo(1 / math.sqrt(2), 1e-9));
      expect(c0[1], closeTo(1 / math.sqrt(2), 1e-9));
      // rate = 1 − cos(45°, e2) = 1 − 0 = 1
      expect(s.rates.single.rate, closeTo(1.0, 1e-9));
    });

    test('跨空桶速率：bucket_gap 如實標記、序列跳位不虛增速率段', () {
      const q = 1000;
      // 桶0、桶2（桶1 空）→ 一段速率，gap=2
      final s = driftSeries('x', [m(e(0), 0), m(e(1), q * 2)], bucketMs: q);
      expect(s.buckets.length, 3); // 桶 0,1,2
      expect(s.buckets[1].centroid, isNull);
      expect(s.rates.length, 1);
      expect(s.rates.single.bucketGap, 2);
      expect(s.rates.single.rate, closeTo(1.0, 1e-9));
    });

    test('邊界：單成員/空輸入 → 速率序列空、significant=false', () {
      final s1 = driftSeries('單', [m(e(0), 123)]);
      expect(s1.buckets.length, 1);
      expect(s1.rates, isEmpty);
      expect(s1.maxRate, isNull);
      expect(s1.significant, isFalse);
      final s0 = driftSeries('空', const []);
      expect(s0.buckets, isEmpty);
      expect(s0.rates, isEmpty);
      expect(s0.significant, isFalse);
    });

    test('顯著閾值兩側鎖定：平穩側不標、顯著側才標（嚴格大於語意）', () {
      const q = 1000;
      // 平穩側：同向量 → rate=0 ≯ 0.03 → 不標
      final calm = driftSeries('calm', [
        m(e(0), 0),
        m(e(0), q),
      ], bucketMs: q);
      expect(calm.rates.single.rate, closeTo(0.0, 1e-9));
      expect(calm.rates.single.significant, isFalse);
      // 閾值內側（cos=0.999 → rate=0.001）→ 不標
      const cIn = 0.999;
      final inner = driftSeries('inner', [
        m(e(0), 0),
        m([cIn, math.sqrt(1 - cIn * cIn), 0, 0, 0, 0, 0, 0], q),
      ], bucketMs: q);
      expect(inner.rates.single.rate, closeTo(0.001, 1e-6));
      expect(inner.rates.single.significant, isFalse);
      // 顯著側（cos=0.9 → rate=0.1）→ 標記
      const cOut = 0.9;
      final outer = driftSeries('outer', [
        m(e(0), 0),
        m([cOut, math.sqrt(1 - cOut * cOut), 0, 0, 0, 0, 0, 0], q),
      ], bucketMs: q);
      expect(outer.rates.single.rate, closeTo(0.1, 1e-6));
      expect(outer.rates.single.significant, isTrue);
      // 嚴格大於語意直接鎖死：significant ≡ rate > threshold
      expect(outer.rates.single.significant,
          outer.rates.single.rate > driftSignificantThreshold);
    });
  });

  group('服務層 fake seam', () {
    test('topicDrift 走 testMembersReader（不碰 DB）', () {
      final svc = DriftObserverService.instance..testBucketMs = 1000;
      svc.testMembersReader = (cluster) => cluster == '漂移題'
          ? [m(e(0), 0), m(e(1), 2000)]
          : [m(e(0), 0), m(e(0), 2000)]; // 其餘 cluster 平穩
      expect(svc.topicDrift('漂移題').significant, isTrue);
      final calm = svc.topicDrift('平穩題');
      expect(calm.significant, isFalse);
      expect(calm.memberCount, 2);
      for (final r in calm.rates) {
        expect(r.rate, closeTo(0.0, 1e-9));
      }
    });

    test('runOnce 落盤 tmp＋漂移顯著清單＋冪等覆蓋', () {
      final svc = DriftObserverService.instance..testBucketMs = 1000;
      svc.testMembersReader = (cluster) => switch (cluster) {
            '漂移題' => [m(e(0), 0), m(e(1), 2000)],
            '平穩題' => [m(e(0), 0), m(e(0), 2000)],
            _ => [m(e(0), 500)], // 單員題：無速率
          };
      svc.seamClusterNames = ['平穩題', '漂移題', '單員題'];
      final r1 = svc.runOnce();
      expect(r1['cluster_count'], 3);
      expect(r1['significant_count'], 1);
      expect(r1['bucket_ms'], 1000);
      final sig = (r1['significant_topics'] as List).cast<Map<String, dynamic>>();
      expect(sig.single['topic'], '漂移題');
      expect(sig.single['max_rate'], closeTo(1.0, 1e-6));
      // 顯著的排前面
      final clusters = (r1['clusters'] as List).cast<Map<String, dynamic>>();
      expect(clusters.first['significant'], isTrue);
      // 落盤存在且可讀回
      final f = File(DriftObserverService.reportPath);
      expect(f.existsSync(), isTrue);
      final onDisk = readDriftReport();
      expect(onDisk?['cluster_count'], 3);
      expect((onDisk?['significant_topics'] as List).length, 1);
      // 冪等覆蓋：再跑一次不增檔、同結構
      final r2 = svc.runOnce();
      expect(f.existsSync(), isTrue);
      expect(Directory(tmp.path).listSync().length, 1);
      expect(jsonEncode((r2['clusters'] as List).map((e) => e['topic']).toList()),
          jsonEncode(clusters.map((e) => e['topic']).toList()));
    });
  });
}
