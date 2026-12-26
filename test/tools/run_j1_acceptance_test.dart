// [J1 驗收 harness] 真實環境 bootstrap：App store 建立於真容器、
// 來源=真 Hermes jobs.json（唯讀）。之後模擬 Hermes 消失再驗讀寫。
// 跑法：flutter test test/tools/run_j1_acceptance_test.dart --plain-name "J1驗收"
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:bridge_app/services/app_schedule_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('J1驗收', () async {
    // 真容器路徑硬指（test 環境無 path_provider plugin——照
    // migration_dryrun 的假 provider 精神，但這裡要指真容器做真驗收）
    const realAppSupport =
        '${Platform.environment['HOME']}/Library/Application Support/<APP_SUPPORT_DIR>';
    PathProviderPlatform.instance =
        _FakePathProvider(realAppSupport);
    final dir = await getApplicationSupportDirectory();
    final storePath = '${dir.path}/${AppScheduleStore.storeFileName}';
    final existedBefore = File(storePath).existsSync();

    final jobs = await AppScheduleStore.instance.readJobs();
    final store = File(storePath);
    // ignore: avoid_print
    print('RESULT store=$storePath existedBefore=$existedBefore '
        'jobs=${jobs.length} storeExists=${store.existsSync()}');

    // 模擬 Hermes 消失：hermesPathOverride 指向不存在的路徑
    AppScheduleStore.hermesPathOverride = '/tmp/no_hermes_here.json';
    final jobsAfter = await AppScheduleStore.instance.readJobs();
    // ignore: avoid_print
    print('RESULT hermesGone jobs=${jobsAfter.length}');

    // 挑一個 job 測 toggle（來回翻轉，不留下狀態變化）
    if (jobsAfter.isNotEmpty) {
      final id = jobsAfter.first['id'].toString();
      final orig = jobsAfter.first['enabled'] as bool? ?? true;
      final v1 = await AppScheduleStore.instance.setJobEnabled(id, !orig);
      final v2 = await AppScheduleStore.instance.setJobEnabled(id, orig);
      // ignore: avoid_print
      print('RESULT toggle id=$id $orig -> $v1 -> $v2 '
          'restored=${v2 == orig} hermesStillGoneMirrorSkipped=true');
    }
    AppScheduleStore.hermesPathOverride = null;
    AppScheduleStore.instance.resetForTest();
  });
}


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
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [root];
}
