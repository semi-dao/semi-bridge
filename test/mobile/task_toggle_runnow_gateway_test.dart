// [SPEC §9.5 按鈕③地基 2026-11-24] taskToggle / taskRunNow / taskList(enabled+artifacts)
// gateway 三方一致回歸鎖（照 project_door_companion_list_gateway_test.dart 模式）
//
// 三方：
//   1. protocol 序列化：兩 enum 的 name 必須是 'taskToggle'/'taskRunNow'；
//      同步委派走「gateway 處理」退件分支（防呆：漏接 gateway 路由時行為可見）。
//   2. desktop handler：
//      - taskToggle：真改暫存 jobs.json 的 enabled＋state（原子寫），
//        id 不存在誠實 ok:false。⚠️ jobs.json 是真系統檔——測試用
//        ScheduleRegistry.jobsPathOverride 注入暫存複本（照 life_tree_store
//        dbPathOverride 模式），絕不碰真檔。
//      - taskRunNow：HermesCronService.executableOverride 注入假 hermes 腳本
//        （exit 0=通、exit 1=敗、檔不存在=通道不存在），三路徑全測。
//      - taskList：disabled 任務不消失（帶 enabled:false）＋artifacts 欄在。
//   3. mobile client 白名單：真 client 打真 gateway——⚠️ 11-14 教訓：
//      _onMessage 回應白名單漏掛 = completer 永不完成 = 10s timeout = null。
//      本測試 5s 封頂：漏掛必紅。
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/desktop_bridge_gateway_protocol.dart';
import 'package:bridge_app/services/desktop_bridge_local_gateway.dart';
import 'package:bridge_app/services/desktop_bridge_pairing_contract.dart';
import 'package:bridge_app/services/desktop_companion_shell_config.dart';
import 'package:bridge_app/services/desktop_shell_environment_report.dart';
import 'package:bridge_app/services/hermes_cron_service.dart';
import 'package:bridge_app/services/mobile_bridge_client.dart';
import 'package:bridge_app/services/app_schedule_store.dart';
import 'package:bridge_app/services/schedule_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DesktopBridgePairingContract _contract() {
  return const DesktopBridgePairingContractService().buildContract(
    config: DesktopCompanionShellConfig(),
    environmentReport: DesktopShellEnvironmentReportService().fromSignals(
      flutterAvailable: true,
      fullXcodeAvailable: true,
      swiftParsePassed: true,
      macosBuildPassed: true,
    ),
    nativeShellConnected: true,
    localGatewayReady: true,
    generatedAt: DateTime.utc(2026, 11, 24, 10),
  );
}

Map<String, dynamic> _runtimePayload() {
  return {
    'schema': 'bridge.companion.runtime.v1',
    'runtime': {'activeCompanionName': '星槌', 'statusText': '自由待機'},
  };
}

/// 暫存 jobs.json：雨個 job（enabled 一真一假），欄位對齊真 Hermes 格式
/// （dict 外殼 {jobs:[...]}＋id/name/enabled/state/schedule）。
String _seedJobsJson(Directory dir) {
  final path = '${dir.path}/jobs.json';
  File(path).writeAsStringSync(jsonEncode({
    'jobs': [
      {
        'id': 'job_on_001',
        'name': '測試任務上線',
        'enabled': true,
        'state': 'scheduled',
        'schedule': {'kind': 'cron', 'expr': '30 8 * * *'},
      },
      {
        'id': 'job_off_002',
        'name': '測試任務下架',
        'enabled': false,
        'state': 'paused',
        'schedule': {'kind': 'cron', 'expr': '0 7 * * *'},
      },
    ]
  }));
  return path;
}

/// 假 hermes 腳本：argv 記進 log 檔，exit code 由腳本內容決定。
String _fakeHeresScript(Directory dir, {required int exitCode, String? log}) {
  final path = '${dir.path}/fake_hermes.sh';
  File(path).writeAsStringSync('''#!/bin/sh
${log != null ? 'echo "\$@" >> "$log"' : ''}
exit $exitCode
''');
  Process.runSync('chmod', ['+x', path]);
  return path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppScheduleStore.storePathOverride = null;
    AppScheduleStore.hermesPathOverride = null;
    AppScheduleStore.instance.resetForTest();
    ScheduleRegistry.jobsPathOverride = null;
    HermesCronService.executableOverride = null;
  });

  test('1. protocol 序列化：兩 enum name=type 欄位，且同步委派走退件分支', () {
    for (final entry in {
      DesktopBridgeGatewayMessageType.taskToggle: 'taskToggle',
      DesktopBridgeGatewayMessageType.taskRunNow: 'taskRunNow',
    }.entries) {
      final req = DesktopBridgeGatewayRequest(
        id: 'tr-1',
        type: entry.key,
        payload: const {'id': 'x'},
      );
      expect(req.toJson()['type'], entry.value);
      final back = DesktopBridgeGatewayRequest.fromJson(req.toJson());
      expect(back.type, entry.key);
      // 同步 protocol 委派：歸 gateway 直接處理，走到 protocol 應退
      // 「handled by the gateway」類錯誤（防呆可見，非靜默支援）。
      final resp = const DesktopBridgeGatewayProtocol().handleRequest(
        request: req,
        pairingContract: _contract(),
        runtimePayload: _runtimePayload(),
      );
      expect(resp.ok, isFalse);
      expect(resp.error, contains('gateway'));
    }
  });

  test('2. taskToggle 端到端：真改暫存 jobs.json＋enabled 新值帶出；無 id 誠實紅',
      () async {
    SharedPreferences.setMockInitialValues({});
    final dir =
        await Directory.systemTemp.createTemp('task_toggle_gateway_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final jobsPath = _seedJobsJson(dir);
    // ⚠️ 真系統檔防線：注入暫存路徑，gateway/registry 全程不碰 ~/.hermes。
    // [J1] 新真相源：store=jobsPath 同檔（Hermes 格式同構），無 Hermes 來源。
    AppScheduleStore.storePathOverride = jobsPath;
    AppScheduleStore.hermesPathOverride = '${dir.path}/no_hermes.json';
    AppScheduleStore.instance.resetForTest();
    ScheduleRegistry.jobsPathOverride = jobsPath;

    final contract = _contract();
    final gateway = DesktopBridgeLocalGateway();
    final handle = await gateway.start(
      pairingContract: contract,
      runtimePayloadProvider: _runtimePayload,
      config: const DesktopBridgeLocalGatewayConfig(host: '127.0.0.1', port: 0),
    );
    addTearDown(handle.close);

    MobileBridgeClient.instance.disconnect();
    final client = MobileBridgeClient.instance;
    expect(
        await client.connect(
          host: handle.endpoint.host,
          port: handle.port,
          pairingCode: contract.pairingCode,
        ),
        isTrue);

    // —— 下架（enabled:true→false）
    // 5s 封頂（< 內部 10s 逾時）：白名單漏掛 taskToggle → 本 expect 必先紅。
    final off = await client
        .sendTaskToggle('job_on_001', false)
        .timeout(const Duration(seconds: 5));
    expect(off, isNotNull,
        reason: '回應白名單漏掛 taskToggle 會 timeout→null');
    expect(off!['ok'], isTrue);
    expect((off['payload'] as Map)['enabled'], isFalse);
    // 落盤驗證：真寫進 jobs.json（enabled＋state 雙欄，hermes pause 語義）
    final saved = jsonDecode(File(jobsPath).readAsStringSync())
        as Map<String, dynamic>;
    final jobOn = (saved['jobs'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((j) => j['id'] == 'job_on_001');
    expect(jobOn['enabled'], isFalse);
    expect(jobOn['state'], 'paused');
    // 原子寫不殘留 temp 檔
    expect(Directory(dir.path)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.tmp-toggle')), isEmpty);

    // —— 上架回滾（enabled:false→true）
    final on = await client.sendTaskToggle('job_on_001', true);
    expect(on!['ok'], isTrue);
    expect((on['payload'] as Map)['enabled'], isTrue);

    // —— taskList：disabled 任務不消失（規格地雷：L47 跳過邏輯已改）
    //    ＋artifacts 欄必在（無向量庫連結=空列表，fail-open 不 error）。
    final list = await client.sendTaskList().timeout(const Duration(seconds: 5));
    expect(list!['ok'], isTrue);
    final tasks = (list['payload'] as Map)['tasks'] as List;
    final byId = {
      for (final t in tasks) (t as Map)['id'] as String: t
    };
    expect(byId.containsKey('job_on_001'), isTrue);
    expect(byId.containsKey('job_off_002'), isTrue,
        reason: 'disabled job 必須留在面板（下架態），不是消失');
    expect(byId['job_off_002']!['enabled'], isFalse);
    expect(byId['job_on_001']!['enabled'], isTrue);
    expect(byId['job_on_001']!['artifacts'], isA<List>(),
        reason: 'artifacts 欄必帶（UI 隊產出檔案區資料源）');

    // —— id 不存在：誠實 ok:false，不假成功
    final miss = await client.sendTaskToggle('no_such_job', true);
    expect(miss!['ok'], isFalse);

    client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('3. taskRunNow 三路径：觸發通(exit0)→started:true／敗(exit1)與無通道→誠實紅',
      () async {
    SharedPreferences.setMockInitialValues({});
    final dir =
        await Directory.systemTemp.createTemp('task_runnow_gateway_test');
    addTearDown(() => dir.deleteSync(recursive: true));

    final contract = _contract();
    final gateway = DesktopBridgeLocalGateway();
    final handle = await gateway.start(
      pairingContract: contract,
      runtimePayloadProvider: _runtimePayload,
      config: const DesktopBridgeLocalGatewayConfig(host: '127.0.0.1', port: 0),
    );
    addTearDown(handle.close);

    MobileBridgeClient.instance.disconnect();
    final client = MobileBridgeClient.instance;
    expect(
        await client.connect(
          host: handle.endpoint.host,
          port: handle.port,
          pairingCode: contract.pairingCode,
        ),
        isTrue);

    // 路徑 A：假 hermes exit 0 → ok:true + started:true，參數帶對指令
    final log = '${dir.path}/calls.log';
    HermesCronService.executableOverride =
        _fakeHeresScript(dir, exitCode: 0, log: log);
    final ok = await client
        .sendTaskRunNow('job_x_123')
        .timeout(const Duration(seconds: 5));
    expect(ok, isNotNull,
        reason: '回應白名單漏掛 taskRunNow 會 timeout→null');
    expect(ok!['ok'], isTrue);
    expect((ok['payload'] as Map)['started'], isTrue);
    expect(File(log).readAsStringSync(), contains('cron run job_x_123'));

    // 路徑 B：假 hermes exit 1 → 誠實 ok:false
    HermesCronService.executableOverride = _fakeHeresScript(dir, exitCode: 1);
    final bad = await client.sendTaskRunNow('job_x_123');
    expect(bad!['ok'], isFalse);

    // 路徑 C：觸發通道不存在（override 指向不存在檔案）→ 誠實 ok:false
    HermesCronService.executableOverride = '${dir.path}/no_such_binary';
    final gone = await client.sendTaskRunNow('job_x_123');
    expect(gone!['ok'], isFalse);

    // 缺 id 參數 → 誠實 ok:false
    HermesCronService.executableOverride = _fakeHeresScript(dir, exitCode: 0);
    final noId = await client.sendTaskRunNow('');
    expect(noId!['ok'], isFalse);

    client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 45)));
}
