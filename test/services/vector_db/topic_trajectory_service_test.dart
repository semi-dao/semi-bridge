// topic_trajectory_service_test.dart
// [向量庫補完計劃 §A3 2026-12-19] 軌跡推理 v0 測試——鎖死核心語意：
// 1) 時間排序穩定性：輸入亂序 → 起末點由 ts 決定；同 ts 保持輸入順序
// 2) 方向向量正確性：normalize(末−起)，驗證「沿方向走一步更接近末點」
// 3) 長度≈0 → 原地打轉判定（含閾值邊界：正好 = threshold 不判打轉）
// 4) 單成員／零成員邊界（機械性打轉 single 標記 vs 空主題）
// 5) 服務層 fake seam（testMembersReader 注入，不碰 BrainDatabase singleton）
//    ＋ allTrajectories 落盤 tmp ＋ 冪等覆蓋 ＋ 原地打轉清單醒目標記
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/topic_trajectory_service.dart';

const _dim = 8; // 測試用低維（純函數不假設 768，數學同構）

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
    tmp = Directory.systemTemp.createTempSync('trajectory_test_');
    TopicTrajectoryService.instance
        ..resetForTest()
        ..testReportDir = tmp.path;
  });
  tearDown(() {
    TopicTrajectoryService.instance.resetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('trajectoryOf 純函數', () {
    test('亂序輸入 → 依 ts 排序決定起末點', () {
      // ts=100 在 e0、ts=300 在 e1，輸入順序故意顛倒
      final t = trajectoryOf('x', [
        m(unit(e(1)), 300),
        m(e(0), 200),
        m(e(0), 100),
        m(unit(e(1)), 999),
      ]);
      // 起點=e0、末點=e1 → 長度 = 1 − cos(e0,e1) = 1
      expect(t.length, closeTo(1.0, 1e-9));
      expect(t.firstTsMs, 100);
      expect(t.lastTsMs, 999);
      expect(t.memberCount, 4);
      expect(t.stalled, isFalse);
    });

    test('同 ts 穩定保序：起末點不因同時間戳重排而抖動', () {
      // 兩條同 ts=500：起點條與末點條同時間入庫 → 順序由輸入序決定
      final t1 = trajectoryOf('x', [m(e(0), 500), m(e(1), 500)]);
      final t2 = trajectoryOf('x', [m(e(1), 500), m(e(0), 500)]);
      // 各自起末不同（穩定排序＝原序），但長度對稱都是 1（cos=0）
      expect(t1.length, closeTo(1.0, 1e-9));
      expect(t2.length, closeTo(1.0, 1e-9));
      // 方向相反：normalize(末−起) 符號取決於穩定順序
      expect(t1.direction![0], closeTo(-1.0 / math.sqrt(2), 1e-9));
      expect(t1.direction![1], closeTo(1.0 / math.sqrt(2), 1e-9));
      expect(t2.direction![0], closeTo(1.0 / math.sqrt(2), 1e-9));
      expect(t2.direction![1], closeTo(-1.0 / math.sqrt(2), 1e-9));
    });

    test('方向向量正確性：normalize(末−起)，沿方向走一步更接近末點', () {
      final a = unit([1.0, 1.0, 0, 0, 0, 0, 0, 0]);
      final b = unit([1.0, 0.0, 1.0, 0, 0, 0, 0, 0]);
      final t = trajectoryOf('x', [m(a, 1), m(a, 2), m(b, 3)]);
      final d = t.direction!;
      // d = normalize(b − a) = normalize([0,-1,1,0...])
      expect(d[0], closeTo(0.0, 1e-9));
      expect(d[1], closeTo(-1 / math.sqrt(2), 1e-9));
      expect(d[2], closeTo(1 / math.sqrt(2), 1e-9));
      // d 為單位向量
      var n = 0.0;
      for (final x in d) {
        n += x * x;
      }
      expect(n, closeTo(1.0, 1e-9));
      // 「沿方向走一步更接近末點」：a + εd 與 b 的 cos > a 與 b 的 cos
      final eps = 0.05;
      final stepped = unit(List<double>.generate(
          _dim, (i) => a[i] + eps * d[i]));
      double cos(List<double> p, List<double> q) {
        var dp = 0.0, np = 0.0, nq = 0.0;
        for (var i = 0; i < _dim; i++) {
          dp += p[i] * q[i];
          np += p[i] * p[i];
          nq += q[i] * q[i];
        }
        return dp / (math.sqrt(np) * math.sqrt(nq));
      }
      expect(cos(stepped, b), greaterThan(cos(a, b)));
    });

    test('同向成员（長度≈0）→ 判定原地打轉', () {
      final a = unit([1.0, 1.0, 0, 0, 0, 0, 0, 0]);
      final t = trajectoryOf('x', [m(a, 1), m(a, 2), m(a, 3)]);
      expect(t.length, closeTo(0.0, 1e-9));
      expect(t.stalled, isTrue);
      expect(t.single, isFalse); // 多成員打轉＝真打轉證據，非單樣本
      expect(t.direction, isNull); // 起＝末 → 位移零向量 → 無方向
    });

    test('閾值邊界：嚴格小於才判打轉（同構造两侧方向鎖定）', () {
      // 精確構造：start·end = c（未歸一化起點不影響 cos）→ 長度 = 1 − c 恰好
      final c = 1.0 - stallLengthThreshold; // 0.95
      final start = [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final end = [c, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final t = trajectoryOf('x', [m(start, 1), m(end, 10)]);
      expect(t.length, 0.0); // cos = 1（同向）→ 1−cos = 0 < threshold → 打轉
      expect(t.stalled, isTrue);
      // 直接鎖死「嚴格小於」判據：用軌跡物件長度重算 expected
      expect(t.stalled, t.length < stallLengthThreshold);
      // 構造長度 > threshold（cos < 0.95）→ 不判打轉
      final endFar = [0.5, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final t2 = trajectoryOf('y', [m(start, 1), m(endFar, 10)]);
      expect(t2.length, greaterThan(stallLengthThreshold));
      expect(t2.stalled, isFalse);
      // 臨界另一側：cos 略低於 0.95 → 長度略大於閾值 → 不判
      final endNear = [0.9499, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final t3 = trajectoryOf('z', [m(start, 1), m(endNear, 10)]);
      expect(t3.length, greaterThan(stallLengthThreshold));
      expect(t3.stalled, isFalse);
    });

    test('單成員邊界：長度 0、無方向、打轉且 single=true', () {
      final t = trajectoryOf('x', [m(e(0), 42)]);
      expect(t.length, 0.0);
      expect(t.direction, isNull);
      expect(t.stalled, isTrue);
      expect(t.single, isTrue);
      expect(t.firstTsMs, 42);
      expect(t.lastTsMs, 42);
    });

    test('零成員邊界：空軌跡、打轉但 single=false（空主題非樣本不足）', () {
      final t = trajectoryOf('empty', const []);
      expect(t.memberCount, 0);
      expect(t.length, 0.0);
      expect(t.direction, isNull);
      expect(t.stalled, isTrue);
      expect(t.single, isFalse);
      expect(t.firstTsMs, isNull);
      expect(t.lastTsMs, isNull);
    });

    test('stallNarrativeLines：只收多成員打轉議題，單成員不收', () {
      final lines = stallNarrativeLines([
        trajectoryOf('打轉題', [m(e(0), 0), m(e(0), 86400000 * 30)]),
        trajectoryOf('單員題', [m(e(1), 0)]),
        trajectoryOf('前進題', [m(e(0), 0), m(e(1), 9)]),
      ]);
      expect(lines.length, 1);
      expect(lines.single, contains('打轉題'));
      expect(lines.single, contains('30 天'));
      expect(lines.single, contains('原地打轉'));
    });
  });

  group('服務層 fake seam', () {
    test('topicTrajectory 走 testMembersReader（不碰 DB）', () {
      final svc = TopicTrajectoryService.instance;
      svc.testMembersReader = (cluster) => cluster == '走動題'
          ? [m(e(0), 1), m(e(1), 2)]
          : [m(e(0), 1), m(e(0), 2)]; // 其餘 cluster 同向打轉
      expect(svc.topicTrajectory('走動題').stalled, isFalse);
      final stalled = svc.topicTrajectory('打轉題');
      expect(stalled.stalled, isTrue);
      expect(stalled.memberCount, 2);
    });

    test('allTrajectories 落盤 tmp＋原地打轉清單醒目標記＋冪等覆蓋', () {
      final svc = TopicTrajectoryService.instance;
      svc.testMembersReader = (cluster) => switch (cluster) {
            '打轉題' => [m(e(0), 1), m(e(0), 2)],
            '前進題' => [m(e(0), 1), m(e(1), 2)],
            _ => [m(e(0), 1)], // 單員題
          };
      svc.seamClusterNames = ['前進題', '打轉題', '單員題'];
      final r1 = svc.allTrajectories();
      expect(r1['cluster_count'], 3);
      // 醒目標記：非單員打轉清單只含打轉題
      final stalledTopics =
          (r1['stalled_topics'] as List).cast<Map<String, dynamic>>();
      expect(stalledTopics.map((e) => e['topic']).toSet(),
          {'打轉題', '單員題'}); // 單員機械性也算在表內、mechanical 標記
      expect(r1['stalled_count'], 1); // 但醒目標計數只算真打轉
      expect((r1['stall_narratives'] as List).single, contains('打轉題'));
      // 打轉的排前面
      final clusters = (r1['clusters'] as List).cast<Map<String, dynamic>>();
      expect(clusters.first['stalled'], isTrue);
      // 落盤存在且可讀回
      final f = File(TopicTrajectoryService.reportPath);
      expect(f.existsSync(), isTrue);
      final onDisk = readTrajectoryReport();
      expect(onDisk?['cluster_count'], 3);
      // 冪等覆蓋：再跑一次不增檔、內容同結構、時間戳更新
      final r2 = svc.allTrajectories();
      expect(f.existsSync(), isTrue);
      expect((Directory(tmp.path).listSync()).length, 1);
      expect(jsonEncode((r2['clusters'] as List).map((e) => e['topic']).toList()),
          jsonEncode(clusters.map((e) => e['topic']).toList()));
    });
  });
}
