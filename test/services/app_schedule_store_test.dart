// [J1 Hermes 獨立化 2026-11-27] AppScheduleStore 測試
// 真相源搬遷：bootstrap 冪等／setJobEnabled 寫 store＋鏡射／Hermes 刪掉照常
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/app_schedule_store.dart';

void main() {
  late Directory tmp;
  late File storeFile;
  late File hermesFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('j1_schedule');
    storeFile = File('${tmp.path}/schedule_store.json');
    hermesFile = File('${tmp.path}/hermes_jobs.json');
    AppScheduleStore.storePathOverride = storeFile.path;
    AppScheduleStore.hermesPathOverride = hermesFile.path;
    AppScheduleStore.instance.resetForTest();
  });

  tearDown(() {
    AppScheduleStore.storePathOverride = null;
    AppScheduleStore.hermesPathOverride = null;
    AppScheduleStore.instance.resetForTest();
    tmp.deleteSync(recursive: true);
  });

  Map<String, dynamic> hermesFixture() => {
        'jobs': [
          {
            'id': 'aaa111',
            'name': '每日測試任務',
            'enabled': true,
            'state': 'scheduled',
            'schedule': {'kind': 'cron', 'expr': '30 7 * * *'},
            'last_status': 'ok',
          },
          {
            'id': 'bbb222',
            'name': '已停用任務',
            'enabled': false,
            'state': 'paused',
            'schedule': {'kind': 'interval', 'minutes': 10, 'display': 'every 10m'},
          },
        ],
      };

  test('bootstrap：Hermes 存在＋store 不存在 → 整包搬入（含 provenance）', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    final copied = await AppScheduleStore.instance.ensureBootstrapped();
    expect(copied, isTrue);
    final data = jsonDecode(storeFile.readAsStringSync()) as Map;
    expect(data['jobs'].length, 2);
    expect(data['migrated_from'], hermesFile.path);
    expect(data['migrated_at'], isNotNull);
    // 內容原樣（schema 零翻譯）
    expect(data['jobs'][0]['name'], '每日測試任務');
  });

  test('bootstrap 冪等：store 已存在 → 不再搬', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    expect(await AppScheduleStore.instance.ensureBootstrapped(), isTrue);
    expect(await AppScheduleStore.instance.ensureBootstrapped(), isFalse);
  });

  test('Hermes 刪掉（兩邊都無檔）→ readJobs 空清單不炸（全新安裝正常態）', () async {
    final jobs = await AppScheduleStore.instance.readJobs();
    expect(jobs, isEmpty);
  });

  test('★獨立性驗收：bootstrap 後 Hermes 消失，讀取照常', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    await AppScheduleStore.instance.readJobs(); // 觸發 bootstrap
    hermesFile.deleteSync(); // 模擬刪掉 ~/.hermes
    final jobs = await AppScheduleStore.instance.readJobs();
    expect(jobs.length, 2);
    expect(jobs[0]['name'], '每日測試任務');
  });

  test('★獨立性驗收：Hermes 消失後 setJobEnabled 照常寫 store', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    await AppScheduleStore.instance.readJobs();
    hermesFile.deleteSync();
    final v = await AppScheduleStore.instance.setJobEnabled('aaa111', false);
    expect(v, isFalse);
    final data = jsonDecode(storeFile.readAsStringSync()) as Map;
    final job = data['jobs'].firstWhere((j) => j['id'] == 'aaa111');
    expect(job['enabled'], false);
    expect(job['state'], 'paused');
  });

  test('過渡期鏡射：Hermes 在 → setJobEnabled 同步回 Hermes', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    await AppScheduleStore.instance.readJobs();
    await AppScheduleStore.instance.setJobEnabled('bbb222', true);
    final h = jsonDecode(hermesFile.readAsStringSync()) as Map;
    final job = h['jobs'].firstWhere((j) => j['id'] == 'bbb222');
    expect(job['enabled'], true);
    expect(job['state'], 'scheduled');
  });

  test('id 不存在 → 誠實拋例外（寧紅字）', () async {
    hermesFile.writeAsStringSync(jsonEncode(hermesFixture()));
    await AppScheduleStore.instance.readJobs();
    expect(
      () => AppScheduleStore.instance.setJobEnabled('nope', true),
      throwsA(isA<AppScheduleStoreException>()),
    );
  });

  test('store 壞 JSON → 解析失敗誠實拋例外', () async {
    storeFile.writeAsStringSync('{broken');
    expect(
      () => AppScheduleStore.instance.readJobs(),
      throwsA(isA<AppScheduleStoreException>()),
    );
  });
}
