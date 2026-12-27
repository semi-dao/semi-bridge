// H4：排程卡——cron 中文化＋溫度分類＋下次觸發估算
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/app_schedule_store.dart';
import 'package:bridge_app/services/schedule_registry.dart';
import 'package:bridge_app/models/schedule_card.dart';

void main() {
  test('cron → 中文（每天/每週X/指定日）', () {
    expect(ScheduleRegistry.humanizeCron('30 7 * * *', 'x'), '每天 07:30');
    expect(ScheduleRegistry.humanizeCron('30 8 * * 6', 'x'), '每週六 08:30');
    expect(ScheduleRegistry.humanizeCron('0 6 * * 0', 'x'), '每週日 06:00');
    expect(ScheduleRegistry.humanizeCron('0 18 7 8 *', 'x'), '每月指定日 18:00');
  });

  test('interval/once 原樣/轉換', () {
    expect(ScheduleRegistry.humanizeCron('每 30 minutes', 'x'), '每 30 minutes');
    expect(ScheduleRegistry.humanizeCron('once 2027-02-05T08:00:00', 'x'),
        contains('一次性'));
  });

  test('下次觸發：每天 cron 一定算出未來時間', () {
    final n = ScheduleRegistry.estimateNext('30 7 * * *');
    expect(n, isNotNull);
    expect(n!.isAfter(DateTime.now()), isTrue);
    expect('${n.hour}:${n.minute}', '7:30');
  });

  test('真實 jobs.json 載入：28 張卡、生活卡有溫度文案', () async {
    // 公開版 2026-12-28：依賴開發機真環境（CI runner 無此物）→ skip 非 fail。
    final realJobs = File('${Platform.environment['HOME']}/.hermes/cron/jobs.json');
    if (!realJobs.existsSync()) {
      markTestSkipped('開發機 ~/.hermes/cron/jobs.json 不存在（CI 環境）');
      return;
    }
    // [J1 2026-11-27] 真相源已搬 App store——fixture：store 指暫存檔、
    // Hermes 來源指真 jobs.json（bootstrap 會搬入），絕不寫真檔。
    final tmp = Directory.systemTemp.createTempSync('j1_reg');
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
    final cards = await ScheduleRegistry.instance.loadAll(forceReload: true);
    expect(cards.length, greaterThanOrEqualTo(28));
    final life = cards.where((c) => c.warmth == ScheduleWarmth.life);
    expect(life, isNotEmpty);
    // 關鍵生活卡都在
    final names = cards.map((c) => c.name).join('|');
    expect(names, contains('小葵每日安靜時刻'));
    expect(names, contains('樂樂的六個月之約'));
    expect(names, contains('小葵生日約定'));
    // 生活卡排最前
    expect(cards.first.warmth, ScheduleWarmth.life);
  });
}
