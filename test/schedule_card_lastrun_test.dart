import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/app_schedule_store.dart';
import 'package:bridge_app/services/schedule_registry.dart';
import 'package:bridge_app/models/conversation.dart';

void main() {
  // [J1 2026-11-27] 真相源已搬 App store——fixture 同 registry test：
  // store 指暫存檔、Hermes 來源指真 jobs.json（bootstrap 搬入），不寫真檔。
  setUpAll(() {
    final tmp = Directory.systemTemp.createTempSync('j1_lastrun');
    AppScheduleStore.storePathOverride = '${tmp.path}/store.json';
    AppScheduleStore.hermesPathOverride =
        '${Platform.environment['HOME']}/.hermes/cron/jobs.json';
    AppScheduleStore.instance.resetForTest();
    addTearDown(() {
      AppScheduleStore.storePathOverride = null;
      AppScheduleStore.hermesPathOverride = null;
      AppScheduleStore.instance.resetForTest();
      tmp.deleteSync(recursive: true);
    });
  });

  test('ScheduleRegistry 讀真 jobs.json：前次成敗有值', () async {
    // 公開版 2026-12-28：依賴開發機真環境（CI runner 無此物）→ skip 非 fail。
    if (!File('${Platform.environment['HOME']}/.hermes/cron/jobs.json').existsSync()) {
      markTestSkipped('開發機 ~/.hermes/cron/jobs.json 不存在（CI 環境）');
      return;
    }
    final cards = await ScheduleRegistry.instance.loadAll(forceReload: true);
    expect(cards, isNotEmpty);
    // 至少能區分：有成功卡也有失敗卡（真實資料有 402 錯誤）
    final ok = cards.where((c) => c.lastRunOk);
    final bad = cards.where((c) => !c.lastRunOk);
    expect(ok, isNotEmpty);
    // print('ok=${ok.length} bad=${bad.length}');
    for (final c in bad.take(3)) {
      expect(c.lastRunError, isNotNull);
    }
  });

  test('ScheduleCard → TaskCardData → Conversation 出生自綁', () async {
    // 公開版 2026-12-28：依賴開發機真環境（CI runner 無此物）→ skip 非 fail。
    if (!File('${Platform.environment['HOME']}/.hermes/cron/jobs.json').existsSync()) {
      markTestSkipped('開發機 ~/.hermes/cron/jobs.json 不存在（CI 環境）');
      return;
    }
    final cards = await ScheduleRegistry.instance.loadAll();
    final card = cards.first;
    final task = card.toTaskCardData();
    final conv = Conversation.createTaskBound(task);
    expect(conv.isTaskBound, isTrue);
    expect(conv.boundTaskName, card.name);
    expect(conv.taskBinding!['lastRunOk'], card.lastRunOk);
  });
}
