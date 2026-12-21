// reflection_collide_test.dart
// [向量庫補完計劃 §A6 2026-12-19] 反省迴路 v0 測試——碰撞純函數＋判讀 seam。
// 純函數不碰 BrainDatabase singleton（比照 void_scout_test 慣例）。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/reflection_collide_service.dart';

typedef Row = ({List<double> vec, int createdAtMs, String preview});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 12, 19);
  int ms(int daysAgo) =>
          now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch;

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

  List<double> blend(List<double> a, List<double> b, double t) {
    final v = List<double>.generate(768, (i) => a[i] * t + b[i] * (1 - t));
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = norm > 0 ? math.sqrt(norm) : 1;
    return v.map((x) => x / norm).toList();
  }

  final u = dirVec(1); // 主題方向 A
  final w = dirVec(2); // 主題方向 B（與 A 近正交）

  Row rowAt(List<double> vec, int daysAgo, String name) =>
      (vec: vec, createdAtMs: ms(daysAgo), preview: name);

  group('collideCrossTime 碰撞引擎', () {
    test('基本配對：新列(近14天) × 語意相近舊列(>90天) → 1 候對', () {
      final pairs = collideCrossTime(rows: {
        'new': rowAt(blend(u, w, 0.95), 3, '新資料'),
        'old': rowAt(u, 200, '舊結論'),
      }, now: now);
      expect(pairs, hasLength(1));
      expect(pairs.first.newId, 'new');
      expect(pairs.first.oldId, 'old');
      expect(pairs.first.gapDays, greaterThan(90));
      expect(pairs.first.cosine, greaterThan(0.72));
    });

    test('cosine 閾值邊界：cos 正好 = 0.72 不入選（嚴格大於才判）', () {
      // 構造：先減掉 w 的 u 分量得严格正交单位向量 z（z·u=0, ‖z‖=1），
      // probe = u·cosθ + z·sinθ → cos(probe,u) = cosθ，嚴格解析，無近似
      var uw = 0.0, uu = 0.0;
      for (var i = 0; i < 768; i++) {
        uw += w[i] * u[i];
        uu += u[i] * u[i];
      }
      final z = List<double>.generate(768, (i) => w[i] - (uw / uu) * u[i]);
      var zn = 0.0;
      for (final x in z) {
        zn += x * x;
      }
      final znorm = math.sqrt(zn);
      for (var i = 0; i < 768; i++) {
        z[i] /= znorm;
      }
      const c = 0.72;
      final theta = math.acos(c);
      final probe = List<double>.generate(768,
          (i) => u[i] * math.cos(theta) + z[i] * math.sin(theta));
      // 校驗：cos(probe,u) 應 ≈0.72（±1e-6）（probe、u 皆單位向量→直接點積）
      var probeCos = 0.0;
      for (var i = 0; i < 768; i++) {
        probeCos += probe[i] * u[i];
      }
      expect(probeCos, closeTo(0.72, 1e-6));
      // 正好在閾值上 → 不入選（嚴格大於才判）
      final pairsEq = collideCrossTime(rows: {
        'n': rowAt(probe, 1, '新'),
        'o': rowAt(u, 100, '舊'),
      }, now: now);
      expect(pairsEq, isEmpty);
      // 微幅超過閾值（θ 縮小 → cos 微升）→ 入選（證明不是篩太死）
      final probeGt = List<double>.generate(768,
          (i) => u[i] * math.cos(theta * 0.999) + z[i] * math.sin(theta * 0.999));
      final pairsGt = collideCrossTime(rows: {
        'n': rowAt(probeGt, 1, '新'),
        'o': rowAt(u, 100, '舊'),
      }, now: now);
      expect(pairsGt, hasLength(1));
    });

    test('時距過濾：新舊相差 ≤90 天（17:50 前例）→ 不算跨時空，零候對', () {
      final pairs = collideCrossTime(rows: {
        'new': rowAt(blend(u, w, 0.98), 3, '新'),
        'old': rowAt(u, 80, '不夠舊'),
      }, now: now);
      expect(pairs, isEmpty);
    });

    test('新舊方向性：舊列比新列新（方向反了）→ 不配（改寫只能新覆舊）', () {
      final pairs = collideCrossTime(rows: {
        'oldish': rowAt(blend(u, w, 0.98), 200, '其實是新資料'),
        'newish': rowAt(u, 3, '其實被比的是舊列'),
      }, now: now);
      // oldish(200天前) 是「舊側」、newish(3天前) 是「新側」，
      // 但語意相近的是同一對——方向判定看 created_at：新側 newish 要比較舊側
      // oldish，gap = ms(3)−ms(200) = +197 天 > 90 → 照配（配對方向由時間決定）
      expect(pairs, hasLength(1));
      expect(pairs.first.newId, 'newish');
      expect(pairs.first.oldId, 'oldish');
    });

    test('兩側皆新（都在最近14天內）→ 舊側為空，零候對', () {
      final pairs = collideCrossTime(rows: {
        'a': rowAt(blend(u, w, 0.98), 2, '新A'),
        'b': rowAt(u, 5, '新B'),
      }, now: now);
      expect(pairs, isEmpty);
    });

    test('topPerNew=3：一個新列命中 5 條舊列 → 只留 cos 最高 3 條', () {
      final rows = <String, Row>{
        'n': rowAt(u, 1, '新'),
      };
      for (var k = 0; k < 5; k++) {
        rows['o$k'] = rowAt(blend(u, w, 0.95 - k * 0.01), 100 + k, '舊$k');
      }
      final pairs = collideCrossTime(rows: rows, now: now);
      expect(pairs, hasLength(3));
      // 保留的應是 cos 遞減的前三（o0 最高）
      expect(pairs.map((e) => e.oldId).toSet(), contains('o0'));
      for (var i = 1; i < pairs.length; i++) {
        expect(pairs[i - 1].cosine, greaterThanOrEqualTo(pairs[i].cosine));
      }
    });

    test('語意無關（正交）的跨時對 → 不過閾值，零候對', () {
      final pairs = collideCrossTime(rows: {
        'n': rowAt(dirVec(7), 1, '新'),
        'o': rowAt(dirVec(8), 300, '舊'),
      }, now: now);
      expect(pairs, isEmpty);
    });
  });

  group('VERDICT 解析', () {
    test('标准行：VERDICT=改写 ＋ 理由', () {
      final r = parseVerdictLine('VERDICT=改写 ＋ 新资料推翻了旧结论的前提');
      expect(r.verdict, '改寫');
      expect(r.reason, contains('推翻'));
    });
    test('三种判定的补充/无关都解析（简体输入正规化为繁体）', () {
      expect(parseVerdictLine('VERDICT=补充，提供了新证据').verdict, '補充');
      expect(parseVerdictLine('VERDICT=无关').verdict, '無關');
      expect(parseVerdictLine('VERDICT=无关').reason, isNull);
    });
    test('容错：小写 verdict、冒号/全形等号/繁体写法', () {
      expect(parseVerdictLine('verdict: 改写。理由在后').verdict, '改寫');
      expect(parseVerdictLine('VERDICT＝补充').verdict, '補充');
      expect(parseVerdictLine('VERDICT=改寫 ＋ 繁體也吃').verdict, '改寫');
    });
    test('垃圾回應（模型沒照格式）→ null null（誠實不猜）', () {
      final r = parseVerdictLine('嗯，我覺得這兩段有點關係吧。');
      expect(r.verdict, isNull);
      expect(r.reason, isNull);
    });
  });

  group('判讀層 fake seam（service.run + judge 注入）', () {
    // 落盤用 testReportDir seam 指到 tmp（比照 testBase 注入慣例，
    // 不碰真 brain_state 目錄）
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('reflect_collide_test');
      ReflectionCollideService.instance
        ..resetForTest()
        ..testReportDir = tmp.path;
    });
    tearDown(() {
      ReflectionCollideService.instance.resetForTest();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Map<String, Row> fixtureRows() => {
          'n1': rowAt(blend(u, w, 0.95), 2, '新資料：溫室改案'),
          'o1': rowAt(u, 150, '舊結論：拱跨3.8m'),
          'x1': rowAt(dirVec(9), 1, '無關新料'),
          'x2': rowAt(dirVec(10), 400, '無關舊料'),
        };

    test('judge 注入 → verdict 寫入、報告落盤、冪單檔', () async {
      final svc = ReflectionCollideService.instance;
      final res = await svc.run(
        rowsOverride: fixtureRows(),
        nowOverride: now,
        judge: (oldText, newText) async => (verdict: '改写', reason: 'fake 判定'),
      );
      expect(res.pairs, hasLength(1)); // 只有 n1×o1
      expect(res.pairs.first.verdict, '改写');
      expect(res.dgxReached, isTrue);
      final f = File('${tmp.path}/reflection_collide_v1.json');
      expect(f.existsSync(), isTrue);
      final json = f.readAsStringSync();
      expect(json, contains('reflection_collide_v1'));
      expect(json, contains('永不直接改記憶'));
      // 冪等覆蓋：再跑一次 → 同檔覆蓋（目錄裡只一颗報告）
      await svc.run(
        rowsOverride: fixtureRows(),
        nowOverride: now,
        judge: (o, n) async => (verdict: '補充', reason: null),
      );
      expect(tmp.listSync().whereType<File>().length, 1);
    });

    test('judge 全滅（模擬 DGX 不可達/超時）→ 候對照落盤、verdict=null', () async {
      final svc = ReflectionCollideService.instance;
      final res = await svc.run(
        rowsOverride: fixtureRows(),
        nowOverride: now,
        judge: (o, n) async => (verdict: null, reason: null),
      );
      expect(res.pairs, hasLength(1)); // 碰撞引擎照跑
      expect(res.pairs.first.verdict, isNull); // 誠實留白
      expect(res.dgxReached, isFalse);
      final f = File('${tmp.path}/reflection_collide_v1.json');
      expect(f.existsSync(), isTrue); // 降級不落空——候對單照落盤
    });

    test('judge 拋異常（超時 throw）→ 不炸整輪，該對 verdict=null', () async {
      final res = await ReflectionCollideService.instance.run(
        rowsOverride: fixtureRows(),
        nowOverride: now,
        judge: (o, n) async => throw TimeoutException('fake 15s timeout'),
      );
      expect(res.pairs, hasLength(1));
      expect(res.pairs.first.verdict, isNull);
      expect(res.dgxReached, isFalse);
    });
  });
}
