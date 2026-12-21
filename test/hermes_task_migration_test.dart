// hermes_task_migration_test.dart
// [第二環方案B 2026-11-24] 任務遷移向導＋一鍵鏡像套用器回歸鎖
//
// 覆蓋（規格 §3.2 管線三件套）：
//   1. scan 分級——prompt 型=鏡像 / script 型=僅顯示 / disabled=停用預設不勾；
//      jobs.json 讀不到→空清單（UI 紅字，不假成功）
//   2. preflight——cron 語法子集（*/30 9-13 step+range 同欄、0 */6、7=0 星期日
//      歸零）、interval→cron（*/N、60→每小時、>60 紅字）、once 落地絕對 date+time
//   3. applyMirror 冪等——第二次 apply 不新建（同 nodeId、總節點數不變）、
//      三節點鏈 schedule→llm→output 全帶 mirrored/hermesJobId/executionEngine
//      三欄＋paused=true（零雙跑鐵則）
//   4. 真下架走 ScheduleRegistry 合法通道（暫存檔，原子寫）＋一鍵回準
//   5. syncMirrors 漂移自癒——Hermes 端 pause → 鏡像 paused 跟齊
//
// ⚠️ jobs.json 是真系統檔：全程 ScheduleRegistry.jobsPathOverride 注入暫存複本
//    （照 task_toggle_runnow_gateway_test.dart 模式），絕不碰真檔。
//    畫布圖層走 in-memory EntityGraphService（LegacyCanvasStateStore +
//    SharedPreferences mock，同 entity_graph_test.dart 模式），不碰真 DB。
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/canvas_store.dart';
import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/hermes_task_migration.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/app_schedule_store.dart';
import 'package:bridge_app/services/schedule_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 暫存 jobs.json：四條對齊真 Hermes 格式的 job（prompt cron / script cron /
/// disabled prompt / once + interval），欄位名照 jobs.json（id/name/prompt/
/// script/enabled/state/schedule{kind,expr|minutes|run_at}/deliver）。
String _seedJobsJson(Directory dir) {
  final path = '${dir.path}/jobs.json';
  File(path).writeAsStringSync(jsonEncode({
    'jobs': [
      {
        'id': 'aaaa1111bbbb',
        'name': '以利沙_每日農場日記',
        'prompt': '今天巡園後寫日記',
        'script': '',
        'enabled': true,
        'state': 'scheduled',
        'deliver': 'local',
        'schedule': {'kind': 'cron', 'expr': '30 7 * * *', 'display': '07:30'},
      },
      {
        'id': 'cccc2222dddd',
        'name': 'CEO Gateway 看門狗',
        'prompt': '',
        'script': 'ceo-gateway-watchdog.sh',
        'enabled': true,
        'state': 'scheduled',
        'deliver': 'discord:123456',
        'schedule': {'kind': 'cron', 'expr': '*/30 9-13 * * 1-5', 'display': '*/30 9-13'},
      },
      {
        'id': 'eeee3333ffff',
        'name': '聯賽｜市場快照（每 2 分鐘）',
        'prompt': '',
        'script': 'run_league_market_feed.sh',
        'enabled': false,
        'state': 'paused',
        'deliver': 'local',
        'schedule': {'kind': 'interval', 'minutes': 2, 'display': 'every 2m'},
      },
      {
        'id': 'ffff4444aaaa',
        'name': '小葵生日約定｜2027-02-05 首次討禮物',
        'prompt': '生日前先聊天',
        'script': '',
        'enabled': true,
        'state': 'scheduled',
        'deliver': 'origin',
        'schedule': {
          'kind': 'once',
          'run_at': '2027-02-05T09:00:00+08:00',
          'display': 'once at 2027-02-05 09:00'
        },
      },
    ]
  }));
  return path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late EntityGraphService graph;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('task_migration_test');
    CanvasStore.debugSetStorageDirectory(tmp);
    // [J1] 新真相源：store 指暫存檔（Hermes 格式同構），bootstrap 來源禁
    final seedPath = _seedJobsJson(tmp);
    AppScheduleStore.storePathOverride = seedPath;
    AppScheduleStore.hermesPathOverride = '${tmp.path}/no_hermes.json';
    AppScheduleStore.instance.resetForTest();
    ScheduleRegistry.jobsPathOverride = seedPath;
    // in-memory 畫布圖層（SQLite 版在測試環境退回 Legacy plist store，
    // 同 entity_graph_test.dart 模式——不碰真 brain_container.db）
    graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
  });

  tearDown(() {
    AppScheduleStore.storePathOverride = null;
    AppScheduleStore.hermesPathOverride = null;
    AppScheduleStore.instance.resetForTest();
    ScheduleRegistry.jobsPathOverride = null;
    CanvasStore.debugSetStorageDirectory(null);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  HermesTaskMigration service() =>
      HermesTaskMigration(graphFactory: () => graph);

  // ═════════════ 1. scan 分級 ═════════════

  group('scan 分級', () {
    test('prompt 型 enabled → mirror（預設勾）；script 型 → displayOnly；disabled → deactivate', () async {
      final items = await service().scan();
      expect(items.length, 4);
      final byId = {for (final i in items) i.jobId: i};

      final farm = byId['aaaa1111bbbb']!;
      expect(farm.disposition, 'mirror');
      expect(farm.selected, isTrue, reason: '建議鏡像＝預設勾');
      expect(farm.promptType, isTrue);
      expect(farm.preflightOk, isTrue);

      final dog = byId['cccc2222dddd']!;
      expect(dog.disposition, 'displayOnly', reason: '腳本型＋看門狗名，App 無 script 執行器');
      expect(dog.selected, isFalse);
      expect(dog.warnings.any((w) => w.contains('Discord')), isTrue,
          reason: 'deliver=discord:* 推送通道缺口要標紅');

      final league = byId['eeee3333ffff']!;
      expect(league.disposition, 'deactivate');
      expect(league.selected, isFalse, reason: '停用殭屍預設不勾');

      final birthday = byId['ffff4444aaaa']!;
      expect(birthday.disposition, 'mirror');
      expect(birthday.translatedParams!['scheduleType'], 'once',
          reason: 'once 落地成絕對 date+time');
      expect(birthday.translatedParams!['date'], isNotEmpty);
      expect(birthday.warnings.any((w) => w.contains('通知')), isTrue,
          reason: 'deliver=origin → App 內通知語意要標黃');
    });

    test('jobs.json 讀不到 → 空清單（寧紅字不假成功）', () async {
      AppScheduleStore.storePathOverride = '${tmp.path}/no_such_jobs.json';
      AppScheduleStore.instance.resetForTest();
      ScheduleRegistry.jobsPathOverride = '${tmp.path}/no_such_jobs.json';
      final items = await service().scan();
      expect(items, isEmpty);
    });

    test('scan 全程唯讀——jobs.json 內容一字不動', () async {
      final path = ScheduleRegistry.jobsPath;
      final before = File(path).readAsStringSync();
      await service().scan();
      expect(File(path).readAsStringSync(), before);
    });
  });

  // ═════════════ 2. preflight（translateSchedule）═════════════

  group('preflight cron 語法', () {
    test('step+range 同欄（*/30 9-13）可譯——真檔實測語法', () {
      final p = HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '*/30 9-13 * * 1-5'});
      expect(p, isNotNull);
      expect(p!['scheduleType'], 'cron');
      expect(p['cronExpr'], '*/30 9-13 * * 1-5');
    });

    test('0 */6 型＋標準五欄可譯', () {
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '0 */6 * * *'}), isNotNull);
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '30 8 * * *'}), isNotNull);
    });

    test('星期日 7 歸零（7→0，range -7→-0）', () {
      final p = HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '0 14 * * 7'});
      expect(p!['cronExpr'], '0 14 * * 0');
      final q = HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '0 9 * * 1-7'});
      expect(q!['cronExpr'], '0 9 * * 1-0');
    });

    test('語法超出子集 → null（@daily 宏／6 欄／亂碼）', () {
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '@daily'}), isNull);
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': '0 0 * * * *'}), isNull, reason: '6 欄非 5-field');
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'cron', 'expr': 'abc * * * *'}), isNull);
    });

    test('interval → cron 轉譯（*/N；60→每小時；>59 紅字）', () {
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'interval', 'minutes': 2})!['cronExpr'], '*/2 * * * *');
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'interval', 'minutes': 60})!['cronExpr'], '0 * * * *');
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'interval', 'minutes': 90}), isNull);
    });

    test('once 落地絕對時間；壞 run_at 紅字', () {
      final p = HermesTaskMigration.translateSchedule(
          {'kind': 'once', 'run_at': '2027-02-05T09:00:00+08:00'});
      expect(p!['scheduleType'], 'once');
      expect(p['date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect(p['time'], matches(RegExp(r'^\d{2}:\d{2}$')));
      expect(HermesTaskMigration.translateSchedule(
          {'kind': 'once', 'run_at': 'not-a-date'}), isNull);
    });
  });

  // ═════════════ 3. applyMirror 三節點鏈＋冪等 ═════════════

  group('applyMirror', () {
    test('新建 schedule→llm→output 三節點鏈，鏡像三欄＋paused=true', () async {
      final items = await service().scan();
      final farm = items.firstWhere((i) => i.jobId == 'aaaa1111bbbb');
      await service().applyMirror(farm);

      final entries = await graph.getCanvasNodes(canvasId: null);
      final sched = entries
          .where((e) => e.props.nodeType == WorkflowNodeType.schedule)
          .single;
      expect(sched.props.params['mirrored'], isTrue);
      expect(sched.props.params['hermesJobId'], 'aaaa1111bbbb');
      expect(sched.props.params['executionEngine'], 'hermes');
      expect(sched.props.params['paused'], isTrue,
          reason: '方案B 鐵則：鏡像一律暫停（零雙跑）');

      final llm = entries
          .where((e) => e.props.nodeType == WorkflowNodeType.llm)
          .single;
      expect(llm.props.params['prompt'], '今天巡園後寫日記',
          reason: '原 prompt 全文進下游 llm 節點');

      expect(entries.where((e) => e.props.nodeType == WorkflowNodeType.output)
          .length, 1);

      // 連線：schedule→llm、llm→output（depends＋ports）
      final relsS = await graph.getRelations(sched.entity.id);
      expect(relsS.any((r) => r.targetId == llm.entity.id && r.type == RelationType.depends), isTrue);
      final relsL = await graph.getRelations(llm.entity.id);
      expect(relsL.any((r) => r.type == RelationType.depends), isTrue);

      // 專屬畫布冪等錨點
      final canvases = await CanvasStore.getAll();
      expect(
          canvases.any((c) => c.title == kTaskMirrorCanvasTitle), isTrue,
          reason: '專屬鏡像畫布按標題可尋');
    });

    test('冪等：第二次 apply 不新建——同 nodeId、總節點數不變', () async {
      final svc = service();
      final items = await svc.scan();
      final farm = items.firstWhere((i) => i.jobId == 'aaaa1111bbbb');

      await svc.applyMirror(farm);
      final after1 = await graph.getCanvasNodes(canvasId: null);
      final schedId1 = after1
          .firstWhere((e) => e.props.nodeType == WorkflowNodeType.schedule)
          .entity.id;

      // 改 prompt 重跑（模擬 Hermes 端 prompt 更新後再鏡像一次）
      final jobs = jsonDecode(File(ScheduleRegistry.jobsPath).readAsStringSync());
      (jobs['jobs'] as List)
          .firstWhere((j) => j['id'] == 'aaaa1111bbbb')['prompt'] = '新版日記指令';
      File(ScheduleRegistry.jobsPath).writeAsStringSync(jsonEncode(jobs));

      final items2 = await HermesTaskMigration(graphFactory: () => graph).scan();
      await HermesTaskMigration(graphFactory: () => graph)
          .applyMirror(items2.firstWhere((i) => i.jobId == 'aaaa1111bbbb'));

      final after2 = await graph.getCanvasNodes(canvasId: null);
      expect(after2.length, after1.length, reason: '冪等重跑不新建節點');
      final sched2 = after2
          .firstWhere((e) => e.props.nodeType == WorkflowNodeType.schedule);
      expect(sched2.entity.id, schedId1, reason: '同 nodeId（UPDATE 非新建）');
      final llm2 = after2
          .firstWhere((e) => e.props.nodeType == WorkflowNodeType.llm);
      expect(llm2.props.params['prompt'], '新版日記指令',
          reason: 'UPDATE 帶動 prompt');
    });

    test('apply 批次報告：逐項 status＋migration_report_v2.json 落盤（寧紅字）', () async {
      final reportPath = '${tmp.path}/migration_report_v2.json';
      final svc = HermesTaskMigration(
          graphFactory: () => graph, reportOverridePath: reportPath);
      final items = await svc.scan();
      final report = await svc.apply(items);

      expect(File(reportPath).existsSync(), isTrue,
          reason: '報告必落盤（第一環同款 schema）');
      final saved = jsonDecode(File(reportPath).readAsStringSync());
      expect(saved['schema'], 'bridge.task_migration.v2');
      expect(report.results, isNotEmpty);
      // 勾選者（鏡像建議項）全部 done，且每項帶 note（寧紅字——必有原因）
      for (final r in report.results) {
        expect(r.note, isNotEmpty);
        expect(r.status, anyOf('done', 'failed', 'skipped'));
      }
      expect(report.doneCount, greaterThan(0));
    });

    test('真下架進階：鏡像後原 job enabled/state 經合法通道翻轉＋可回準', () async {
      final svc = service();
      final items = await svc.scan();
      final farm = items.firstWhere((i) => i.jobId == 'aaaa1111bbbb');
      await svc.applyMirror(farm, takeOffline: true);

      final jobs = jsonDecode(File(ScheduleRegistry.jobsPath).readAsStringSync());
      final job = (jobs['jobs'] as List)
          .firstWhere((j) => j['id'] == 'aaaa1111bbbb');
      expect(job['enabled'], isFalse);
      expect(job['state'], 'paused');

      await svc.unmirrorJob('aaaa1111bbbb');
      final jobs2 = jsonDecode(File(ScheduleRegistry.jobsPath).readAsStringSync());
      final job2 = (jobs2['jobs'] as List)
          .firstWhere((j) => j['id'] == 'aaaa1111bbbb');
      expect(job2['enabled'], isTrue, reason: '一鍵回準（回得去鐵則）');
    });
  });

  // ═════════════ 4. syncMirrors 漂移自癒 ═════════════

  test('syncMirrors：Hermes 端下架 → 鏡像 paused 跟齊；重上架 → 跟齊', () async {
    final svc = service();
    final items = await svc.scan();
    await svc.applyMirror(items.firstWhere((i) => i.jobId == 'aaaa1111bbbb'));

    // 模擬 Hermes 端被 pause（hermes cron pause / taskToggle 同款寫法）
    await ScheduleRegistry.instance.setJobEnabled('aaaa1111bbbb', false);
    final changed = await HermesTaskMigration(graphFactory: () => graph).syncMirrors();
    expect(changed, greaterThan(0));
    var entries = await graph.getCanvasNodes(canvasId: null);
    var sched = entries.firstWhere((e) => e.props.nodeType == WorkflowNodeType.schedule);
    expect(sched.props.params['paused'], isTrue);
    expect(sched.props.params['hermesEnabled'], isFalse);

    await ScheduleRegistry.instance.setJobEnabled('aaaa1111bbbb', true);
    await HermesTaskMigration(graphFactory: () => graph).syncMirrors();
    entries = await graph.getCanvasNodes(canvasId: null);
    sched = entries.firstWhere((e) => e.props.nodeType == WorkflowNodeType.schedule);
    expect(sched.props.params['paused'], isFalse,
        reason: '漂移自癒：Hermes 重新上線，鏡像跟齊（執行權仍在 Hermes）');
  });

  test('syncMirrors：原 job 已被刪 → 鏡像保留不動（不靜默殲滅）', () async {
    final svc = service();
    final items = await svc.scan();
    await svc.applyMirror(items.firstWhere((i) => i.jobId == 'aaaa1111bbbb'));
    // 從 jobs.json 刪掉原 job
    final jobs = jsonDecode(File(ScheduleRegistry.jobsPath).readAsStringSync());
    (jobs['jobs'] as List)
        .removeWhere((j) => j['id'] == 'aaaa1111bbbb');
    File(ScheduleRegistry.jobsPath).writeAsStringSync(jsonEncode(jobs));

    await HermesTaskMigration(graphFactory: () => graph).syncMirrors();
    final entries = await graph.getCanvasNodes(canvasId: null);
    expect(entries.any((e) => e.props.nodeType == WorkflowNodeType.schedule),
        isTrue, reason: '鏡像卡不因原 job 消失而被靜默刪除');
  });
}
