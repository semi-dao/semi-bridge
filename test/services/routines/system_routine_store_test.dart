// system_routine_store_test.dart
// [A4 修訂版 2026-12-09 刀1] 重錄即覆蓋回歸鎖——
// Blue 拍板①「同一個招式錄了第二次後，就應該要學會」：
// 同 name 重錄＝最新示範就是地面真相，沿用舊 id 覆蓋，不該兩套並存。
//
// SharedPreferences mock 注入；store 是單例+快取——每測前重置 mock +
// 用新 key 隔離（_cache 會隨 save 清空，但保險起見各測試不共用資料）。

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';
import 'package:bridge_app/services/routines/system_routine_store.dart';

SystemRoutineEvent ev({
  int seq = 0,
  String action = 'click',
  String app = 'Pages',
  String role = 'AXButton',
  String title = '儲存',
  double? x,
  double? y,
  String? text,
}) =>
    SystemRoutineEvent(
      seq: seq,
      t: 1000.0 + seq,
      action: action,
      app: app,
      role: role,
      title: title,
      x: x,
      y: y,
      text: text,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SystemRoutineStore.instance.resetForTest();
  });

  group('A4 刀1：重錄即覆蓋（Blue 原則：錄第二次就該會）', () {
    test('同 name 存兩次 → list 只剩一條且 events=第二次', () async {
      final store = SystemRoutineStore.instance;
      final first = await store.fromRecorderOverwriting(
          '開啟筆記', [ev(seq: 0, x: 10, y: 10)]);
      await store.save(first);
      final second = await store.fromRecorderOverwriting(
          '開啟筆記', [ev(seq: 0, x: 20, y: 20), ev(seq: 1, action: 'key', text: 'hi')]);
      await store.save(second);

      final all = await store.list();
      expect(all.length, 1, reason: '同名重錄＝覆蓋，不是併存');
      expect(all.first.name, '開啟筆記');
      expect(all.first.events.length, 2, reason: 'events 是第二次的示範');
      expect(all.first.events.first.x, 20.0);
      expect(all.first.stepCount, 2);
    });

    test('不同 name 照常併存（覆蓋語意不誤傷）', () async {
      final store = SystemRoutineStore.instance;
      await store.save(await store.fromRecorderOverwriting(
          '開啟筆記', [ev(seq: 0, x: 10, y: 10)]));
      await store.save(await store.fromRecorderOverwriting(
          '另開 Safari', [ev(seq: 0, app: 'Safari', x: 1, y: 1)]));

      final all = await store.list();
      expect(all.length, 2, reason: '不同名＝不同招式，併存');
      expect(all.map((r) => r.name).toSet(), {'開啟筆記', '另開 Safari'});
    });

    test('同名重錄沿用舊 id（外部引用不斷鏈）', () async {
      final store = SystemRoutineStore.instance;
      final first = await store.fromRecorderOverwriting(
          '開啟筆記', [ev(seq: 0, x: 10, y: 10)]);
      await store.save(first);
      final second = await store.fromRecorderOverwriting(
          '開啟筆記', [ev(seq: 0, x: 99, y: 99)]);
      await store.save(second);

      expect(second.id, first.id, reason: '重錄沿用舊 id——探路回寫/程序性記憶引用穩定');
      final all = await store.list();
      expect(all.single.id, first.id);
      expect(all.single.events.first.x, 99.0, reason: '內容已是新示範');
    });

    test('同名不存在 → 新 id（與舊 fromRecorder 行為一致）', () async {
      final store = SystemRoutineStore.instance;
      final r = await store.fromRecorderOverwriting(
          '全新招式', [ev(seq: 0, x: 1, y: 1)]);
      expect(r.id, isNotEmpty);
      expect(r.id.startsWith('sr_'), isTrue, reason: '新招式照舊制 id');
      await store.save(r);
      expect((await store.list()).length, 1);
    });
  });
}
