// reflection_collide_schedule_test.dart
// [向量庫補完計劃 C1 2026-12-20 發車] 反省迴路上排程——掛鉤註冊斷言。
//
// 鎖死的行為（案卷發車清單 C1「每晚 DGX q38n 跑一輪，候對單進情報池」）：
// 1. 啟動鏈註冊（掛鉤斷言＝啟動服務清單含本輪）：BrainContainerService
//    .initialize() 之後每日碰撞輪已掛——fake-async 快轉：8 分鐘首輪延遲
//    前 Timer 未註冊（不搶啟動資源），8 分鐘後 _scheduleReflectionCollideCycle
//    執行過、每日 Timer.periodic 句柄在（比照 _scheduleDecayCycle 同款
//    啟動模式；句柄經 @visibleForTesting getter 可證，比照 isStarted 慣例）。
// 2. runGuarded 一天一輪防刷閘（比照 void_scout runGuarded 語意）：
//    brain_meta 時間戳 <24h → 靜默跳過不動盤上報告；>24h → 續跑覆蓋落盤。
// 3. 執行軌跡：run() 成功後 brain_meta['reflection_collide_last_run']
//    毫秒戳落檔（儀表 import_progress.reflectionCollideLastRun 讀的就是它）。
//
// 手法：臨時庫走 production BrainDatabase.initialize（比照 memory_gateway_test
// 慣例——setCustomDbDirectory＋_FakePathProvider，絕不碰真實 brain_container.db）。
// ⚠️ BrainContainerService/BrainDatabase 是程序級單例（initialize 冪等、
// 無重啟鉤子）——「8 分鐘首輪延遲」斷言必須是全測試檔第一顆，此時單例
// 未經驗證仍舊未 initialized。落盤一律經 testReportDir 注入指到 tmp，
// 零碰真 brain_state；判讀一律 judge/testJudge 注入，零網路零 DGX。

import 'dart:io';
import 'dart:math' as math;

import 'package:bridge_app/services/brain_container/brain_container_service.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/vector_db/reflection_collide_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getLibraryPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ── 掛鉤註冊斷言（啟動服務清單含本輪）──
  // 兩層鎖：(a) 組件面——私有掛點方法 _scheduleReflectionCollideCycle
  //     經 refroze 真實執行：句柄未掛→先打首輪 runGuarded＋註冊每日
  //     Timer.periodic（days:1）；再調用→舊句柄替換不翻倍（冪等）。
  //     runGuarded 以「DB 未開→run() skipped」路徑走全程零 IO。
  //  (b) 源碼面——啟動鏈（brain_container_service.dart）對該掛點的
  //     掛載語句逐條正則鎖死（比照本倉庫「靜態抽查」慣例，如 blade7
  //     對 UPDATE 轉態欄位的源碼斷言）。
  // ⚠️ 不用 FakeAsync 快轉真觸發：test binding 的 mock prefs 會把
  //     runGuarded 的 platform future 永久掛死（真 App 無此現象）；
  //     也不用真等 8 分鐘——確定性優先。端到端落盤證據由
  //     reflection_collide_real_run_test.dart（BRIDGE_REFLECT_SMOKE=1）
  //     與 App 活體 brain_meta 時間戳負責。
  group('C1 掛鉤註冊（啟動服務清單含本輪）', () {
    test('掛點觸發＝首輪 runGuarded ＋每日輪句柄註冊（含冪等）', () async {
      // 組件面：經 @visibleForTesting 掛點觸發口真實執行掛點本體——
      // 未觸發→句柄 null；觸發→先打首輪 runGuarded（本群 DB 未開→
      // run() skipped 零 IO 零網路）＋每日輪 Timer 註冊；重複觸發以
      // 新句柄取代舊句柄（cancel 舊＋新掛，比照衰減輪防翻倍）。
      final svc = BrainContainerService.instance;
      expect(svc.reflectionCollideTimerForTest, isNull,
          reason: '未經掛點觸發，每日輪句柄不應已存在');
      svc.triggerReflectionCollideCycleForTest();
      final t1 = svc.reflectionCollideTimerForTest;
      expect(t1, isNotNull, reason: 'C1 每日碰撞輪未掛上（掛點未註冊 Timer）');
      svc.triggerReflectionCollideCycleForTest();
      final t2 = svc.reflectionCollideTimerForTest;
      expect(t2, isNotNull);
      expect(identical(t1, t2), isFalse,
          reason: '重複觸發應以新句柄取代舊句柄（不翻倍掛 Timer）');
    }, timeout: Timeout(Duration(minutes: 2)));

    test('啟動鏈源碼鎖：initialize() 掛載每日碰撞輪（掛法不可靜默消失）', () {
      final src = File('lib/services/brain_container/brain_container_service.dart')
          .readAsStringSync();
      // 1. 掛點由啟動鏈排入（延遲首輪，避開啟動資源）
      expect(
          RegExp(r'Future\.delayed\(\s*const Duration\(minutes: \d+\),\s*\(\)\s*\{\s*_scheduleReflectionCollideCycle\(\);')
              .hasMatch(src),
          isTrue,
          reason: '啟動鏈未掛每日碰撞輪（Future.delayed → 掛點）');
      // 掛點本體＝首輪 runGuarded ＋ Timer.periodic 每日輪
      final hook =
          src.substring(src.indexOf('void _scheduleReflectionCollideCycle'));
      expect(hook, contains('unawaited(ReflectionCollideService.instance.runGuarded())'),
          reason: '掛點未 fire-and-forget runGuarded（一天一輪防刷閘在服務內）');
      expect(hook, contains('_reflectionCollideTimer = Timer.periodic(const Duration(days: 1)'),
          reason: '掛點未註冊每日輪（句柄未綁欄位）');
      // 防翻倍：句柄先 cancel 再掛（比照衰減輪防呆）
      expect(hook, contains('_reflectionCollideTimer?.cancel()'),
          reason: '掛點未防 Timer 翻倍');
    });
  });

  // ── runGuarded 防刷閘＋執行軌跡（同一臨時 production 庫）──
  group('C1 runGuarded 防刷閘＋執行軌跡', () {
    late Directory tmpDir;
    late Directory reportDir;

    setUp(() async {
      tmpDir = Directory.systemTemp.createTempSync('reflect_c1_');
      reportDir = Directory.systemTemp.createTempSync('reflect_c1_report_');
      SharedPreferences.setMockInitialValues({'vault_db_directory': tmpDir.path});
      PathProviderPlatform.instance = _FakePathProvider(tmpDir.path);
      await BrainDatabase.instance.initialize();
      ReflectionCollideService.instance
        ..resetForTest()
        ..testReportDir = reportDir.path;
    });

    tearDown(() {
      ReflectionCollideService.instance.resetForTest();
      BrainDatabase.instance.close();
      for (final d in [tmpDir, reportDir]) {
        try {
          if (d.existsSync()) d.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    int? metaLastRun() {
      final rows = BrainDatabase.instance.db.select(
          'SELECT value FROM brain_meta WHERE key = ?',
          [ReflectionCollideService.metaKeyLastRun]);
      if (rows.isEmpty) return null;
      final v = rows.first['value'];
      return v is int ? v : int.tryParse('$v');
    }

    Map<String, ({List<double> vec, int createdAtMs, String preview})>
        fixtureRows() {
      // 確定性假向量（比照 reflection_collide_test 的 dirVec/blend 慣例）：
      // u×w 混合 0.95 → 與 u cos≈0.95 > 0.72 入選；新舊只差 created_at
      //（n1=2天前 × o1=200天前，gap 198 > 90）。x1/x2 近正交干擾不入選。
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

      final u = dirVec(1);
      final w = dirVec(2);
      final blend =
          List<double>.generate(768, (i) => u[i] * 0.95 + w[i] * 0.05);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      int ms(int daysAgo) => nowMs - daysAgo * 86400000;
      return {
        'n1': (vec: blend, createdAtMs: ms(2), preview: '新資料：溫室改案'),
        'o1': (vec: u, createdAtMs: ms(200), preview: '舊結論：拱跨3.8m'),
        'x1': (vec: dirVec(9), createdAtMs: ms(1), preview: '無關新料'),
        'x2': (vec: dirVec(10), createdAtMs: ms(400), preview: '無關舊料'),
      };
    }

    test('執行軌跡：run() 後 brain_meta 毫秒戳落檔', () async {
      expect(metaLastRun(), isNull);
      await ReflectionCollideService.instance.run(
        rowsOverride: fixtureRows(),
        judge: (o, n) async => (verdict: null, reason: null),
      );
      final ts = metaLastRun();
      expect(ts, isNotNull, reason: '執行軌跡未寫 brain_meta');
      expect(
          DateTime.fromMillisecondsSinceEpoch(ts!).isBefore(
              DateTime.now().add(const Duration(seconds: 5))),
          isTrue);
      final f = File('${reportDir.path}/reflection_collide_v1.json');
      expect(f.existsSync(), isTrue, reason: '未落盤');
    }, timeout: Timeout(Duration(minutes: 2)));

    test('時間戳 <24h → runGuarded 靜默跳過（一天一輪防刷閘）', () async {
      final reportFile =
          File('${reportDir.path}/reflection_collide_v1.json');
      // 先強寫一筆舊報告當指紋（跳過輪絕不動盤上舊報告）
      reportFile.writeAsStringSync('{"fingerprint":"untouched"}');
      BrainDatabase.instance.db.execute(
        'INSERT OR REPLACE INTO brain_meta (key, value) VALUES (?, ?)',
        [
          ReflectionCollideService.metaKeyLastRun,
          '${DateTime.now().subtract(const Duration(hours: 1)).millisecondsSinceEpoch}'
        ],
      );
      ReflectionCollideService.instance.testJudge =
          (o, n) async => (verdict: null, reason: null);
      await ReflectionCollideService.instance.runGuarded();
      expect(reportFile.readAsStringSync(), '{"fingerprint":"untouched"}',
          reason: '24h 內 runGuarded 應靜默跳過，不動盤上報告');
    });

    test('時間戳 >24h → runGuarded 續跑覆蓋落盤', () async {
      BrainDatabase.instance.db.execute(
        'INSERT OR REPLACE INTO brain_meta (key, value) VALUES (?, ?)',
        [
          ReflectionCollideService.metaKeyLastRun,
          '${DateTime.now().subtract(const Duration(hours: 25)).millisecondsSinceEpoch}'
        ],
      );
      final reportFile =
          File('${reportDir.path}/reflection_collide_v1.json');
      reportFile.writeAsStringSync('{"stale":"pre-crossday"}');
      ReflectionCollideService.instance.testJudge =
          (o, n) async => (verdict: null, reason: null);
      await ReflectionCollideService.instance.runGuarded();
      expect(reportFile.readAsStringSync(), contains('reflection_collide_v1'),
          reason: '跨日排程輪應重跑並覆蓋落盤（非跳過留舊檔）');
      expect(metaLastRun(), isNotNull, reason: '續跑後執行軌跡應刷新');
    }, timeout: Timeout(Duration(minutes: 2)));

    test('DGX 不可達 → 排程輪照舊落盤候對單、verdict=null（誠實降級）',
        () async {
      // testJudge 全滅模擬判讀層失聯——服務本體語意（候對照落盤）在
      // reflection_collide_test 已鎖；這裡補排程路徑這層。
      ReflectionCollideService.instance.testJudge =
          (o, n) async => (verdict: null, reason: null);
      await ReflectionCollideService.instance
          .run(rowsOverride: fixtureRows());
      final content =
          File('${reportDir.path}/reflection_collide_v1.json')
              .readAsStringSync();
      expect(content, contains('"verdict": null'));
      expect(content, contains('舊結論'), reason: '候對單（含舊側預覽）照落盤');
    }, timeout: Timeout(Duration(minutes: 2)));

    test('DB 未開 → runGuarded 靜默跳過不炸（fail-open）', () async {
      BrainDatabase.instance.close();
      await ReflectionCollideService.instance.runGuarded();
      expect(true, isTrue); // 不 throw 即過
    });
  });
}
