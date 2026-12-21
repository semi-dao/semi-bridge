// system_routine_player_test.dart
// [訓練→開光真執行 2026-11-26] 回放器換腦三刀測試——Fake executor，零原生。
//
// 覆蓋：開場開 App 鏈、每步語意重定位（mock findElement）、驗證失敗即停、
// 白黑名單判定、T3 借焦點誠實標示、shadow dry-run 計畫比對。

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/routines/routine_app_policy.dart';
import 'package:bridge_app/services/routines/routine_channel_map.dart';
import 'package:bridge_app/services/routines/routine_executor.dart';
import 'package:bridge_app/services/routines/system_routine_player.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';

/// 可控假手——每個能力可程式化成敗與座標
class FakeExecutor implements RoutineExecutor {
  bool openOk = true;
  bool wasRunning = true;
  bool pressOk = true;
  ({double x, double y})? found; // findElement 回什麼（null=找不到）
  bool clickOk = true;
  bool typeOk = true;
  bool keyOk = true;
  List<int>? capture; // null=拍不到（不可驗證）；內容變化=通過
  bool gateOk = true;

  final List<String> calls = [];
  int clickCount = 0;
  int _captureTick = 0;

  FakeExecutor(
      {this.openOk = true,
      this.wasRunning = true,
      this.pressOk = true,
      this.found,
      this.clickOk = true,
      this.capture = const [1, 2, 3],
      this.gateOk = true});

  @override
  Future<({bool ok, bool wasRunning})> openApp(String app) async {
    calls.add('open:$app');
    return (ok: openOk, wasRunning: wasRunning);
  }

  @override
  Future<bool> pressElement(String app, String role, String title) async {
    calls.add('press:$app/$role/$title');
    return pressOk;
  }

  @override
  Future<({double x, double y})?> findElement(
      String app, String role, String title) async {
    calls.add('find:$app/$role/$title');
    return found;
  }

  @override
  Future<bool> clickAt(double x, double y) async {
    calls.add('click:(${x.round()},${y.round()})');
    clickCount++;
    return clickOk;
  }

  @override
  Future<bool> typeText(String text) async {
    calls.add('type:$text');
    return typeOk;
  }

  @override
  Future<bool> key(int keyCode) async {
    calls.add('key:$keyCode');
    return keyOk;
  }

  @override
  Future<List<int>?> captureApp(String app) async {
    calls.add('capture:$app');
    if (capture == null) return null;
    // 每次拍：若 wantChange 情境由外部改 capture 列表內容模擬
    final tick = _captureTick++;
    return capture!.length > tick
        ? [capture!.first + tick, ...capture!.skip(1)]
        : capture;
  }

  @override
  Future<bool> openGate(String taskId) async {
    calls.add('gate:arm');
    return gateOk;
  }

  @override
  Future<void> closeGate() async {
    calls.add('gate:disarm');
  }
}

/// 完全靜態假手——capture 永回同一內容（=畫面無變化情境）
class StaticSceneExecutor extends FakeExecutor {
  StaticSceneExecutor() : super(capture: const [7, 7, 7]);
  @override
  Future<List<int>?> captureApp(String app) async => const [7, 7, 7];
}

SystemRoutineEvent ev({
  int seq = 0,
  String action = 'click',
  String app = 'Pages',
  String window = '',
  String role = '',
  String title = '',
  double? x,
  double? y,
  int? keyCode,
  String? text,
  bool masked = false,
}) =>
    SystemRoutineEvent(
      seq: seq, t: 1000.0 + seq, action: action, app: app, window: window,
      role: role, title: title, x: x, y: y, keyCode: keyCode, text: text,
      masked: masked,
    );

void main() {
  final events = [
    ev(seq: 0, role: 'AXButton', title: '檔案', x: 100, y: 50),
    ev(seq: 1, action: 'key', text: 'hello'),
    ev(seq: 2, action: 'key', keyCode: 36, app: 'Pages'),
  ];

  group('刀1 開場開 App 鏈', () {
    test('已在場 App → open 被呼叫、招式繼續跑', () async {
      final fake = FakeExecutor(found: (x: 100, y: 50));
      final r = await SystemRoutinePlayer.instance
          .replay(events, exec: fake, stepDelay: Duration.zero);
      expect(fake.calls, contains('open:Pages'));
      // 開場鏈順序：圍欄武裝 → 開 App（錄的 app 名終於被用上）
      expect(fake.calls.indexOf('open:Pages'),
          lessThan(fake.calls.indexWhere((c) => c.startsWith('capture'))));
      expect(r.stoppedEarly, isFalse);
      expect(r.played, 3);
      expect(fake.calls, contains('gate:disarm')); // 圍欄有關
    });

    test('開 App 失敗 → 整場未動手，誠實停機', () async {
      final fake = FakeExecutor(openOk: false);
      final r = await SystemRoutinePlayer.instance
          .replay(events, exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isTrue);
      expect(r.stopReason, contains('失敗'));
      expect(r.played, 0);
      expect(fake.clickCount, 0); // 一步都沒動
      expect(fake.calls, contains('gate:disarm'));
    });

    test('gate arm 失敗 → 拒執行', () async {
      final fake = FakeExecutor(gateOk: false);
      final r = await SystemRoutinePlayer.instance
          .replay(events, exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isTrue);
      expect(r.played, 0);
      expect(fake.clickCount, 0);
    });
  });

  group('刀2 每步語意重定位（mock findElement）', () {
    test('AX press 落空 → findElement 現拍新座標（錄製座標靠邊）', () async {
      final fake = FakeExecutor(pressOk: false, found: (x: 999, y: 888));
      await SystemRoutinePlayer.instance
          .replay([ev(seq: 0, role: 'AXButton', title: '存檔', x: 10, y: 10)],
              exec: fake, stepDelay: Duration.zero);
      // 語意 find 先於 T3 錄製座標 (10,10) 被點
      final findIdx = fake.calls.indexWhere((c) => c.startsWith('find:'));
      final clickIdx = fake.calls.indexWhere((c) => c.startsWith('click:'));
      expect(findIdx, greaterThan(-1));
      expect(clickIdx, greaterThan(findIdx));
      expect(fake.calls[clickIdx], contains('999')); // 點的是新座標
      expect(fake.calls.any((c) => c == 'click:(10,10)'), isFalse);
    });

    test('語意全滅（無 found 無座標）→ 步失敗即停不硬走', () async {
      final fake = FakeExecutor(pressOk: false, found: null);
      final r = await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, role: 'AXButton', title: '存檔')], // 無 x,y
          exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isTrue);
      expect(r.trace.any((t) => t.contains('FAIL')), isTrue);
    });

    test('過期偵測：語意全滅但有座標 → T3 續走 + stale 標記進 trace', () async {
      final fake = FakeExecutor(pressOk: false, found: null);
      final r = await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, role: 'AXButton', title: '存檔', x: 5, y: 5)],
          exec: fake, stepDelay: Duration.zero);
      expect(r.t3Borrowed, greaterThan(0));
      expect(r.summary, contains('借了焦點'));
    });

    test('text 欄接 typeText（半截接線接完）', () async {
      final fake = FakeExecutor(found: (x: 1, y: 1));
      await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, action: 'key', text: '中文打字')],
          exec: fake, stepDelay: Duration.zero);
      expect(fake.calls, contains('type:中文打字'));
      expect(fake.calls.any((c) => c.startsWith('key:')), isFalse);
    });

    test('無 text 的控制鍵走 keycode', () async {
      final fake = FakeExecutor();
      await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, action: 'key', keyCode: 36)],
          exec: fake, stepDelay: Duration.zero);
      expect(fake.calls, contains('key:36'));
    });

    test('驗證失敗即停：畫面無變化 → 停機不硬走', () async {
      final fake = StaticSceneExecutor();
      final r = await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, role: 'AXButton', title: '按', x: 1, y: 1)],
          exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isTrue);
      expect(r.stopReason, contains('無變化'));
      // 只試了第一步就停，後續事件沒被動
    });

    test('拍不到畫面（capture null）＝不可驗證，不算失敗', () async {
      final fake = FakeExecutor(capture: null, found: (x: 1, y: 1));
      final r = await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, role: 'AXButton', title: '按', x: 1, y: 1)],
          exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isFalse);
      expect(r.played, 1);
    });
  });

  group('刀3 白黑名單', () {
    test('黑名單 App（終端機/密碼管理器）一票否決', () {
      expect(RoutineAppPolicy.isBlacklisted('Terminal'), isTrue);
      expect(RoutineAppPolicy.isBlacklisted('iTerm2'), isTrue);
      expect(RoutineAppPolicy.isBlacklisted('1Password'), isTrue);
      expect(RoutineAppPolicy.isBlacklisted('Pages'), isFalse);
      final v = RoutineAppPolicy.verdictFor(
          [ev(app: 'Pages'), ev(app: 'Terminal')]);
      expect(v.allowed, isFalse);
      expect(v.reason, contains('黑名單'));
    });

    test('白名單自動推導＝錄製碰過的 App', () {
      expect(
          RoutineAppPolicy.touchedApps(
              [ev(app: 'Safari'), ev(app: 'Pages'), ev(app: 'Safari')]),
          ['Pages', 'Safari']);
    });

    test('回放含黑名單 App → 整場拒執行（gate 都不開）', () async {
      final fake = FakeExecutor();
      final r = await SystemRoutinePlayer.instance
          .replay([ev(app: 'Terminal')], exec: fake, stepDelay: Duration.zero);
      expect(r.stoppedEarly, isTrue);
      expect(fake.calls, isEmpty); // 連圍欄都沒碰
    });

    test('masked 事件跳過（隱私鐵則回歸鎖）', () async {
      final fake = FakeExecutor(found: (x: 1, y: 1));
      final r = await SystemRoutinePlayer.instance.replay(
          [ev(seq: 0, masked: true, x: 1, y: 1)],
          exec: fake, stepDelay: Duration.zero);
      expect(r.skipped, greaterThan(0));
      expect(fake.clickCount, 0);
    });
  });

  group('通道地圖', () {
    test('buildFromEvents 骨架：role+title→T1、座標→T3 保底', () {
      final map = RoutineChannelMap.buildFromEvents([
        ev(role: 'AXButton', title: 'a', x: 1, y: 1),
        ev(role: '', title: '', x: 2, y: 2),
      ]);
      expect(map.entries.length, 2);
      final semantic =
          map.entries[ChannelEntry.keyFor('Pages', 'AXButton', 'a')]!;
      expect(semantic.availableTiers.contains(ChannelTier.t1), isTrue);
      final coordOnly = map.entries[ChannelEntry.keyFor('Pages', '', '')]!;
      expect(coordOnly.availableTiers, {ChannelTier.t3});
    });

    test('probe 探路：findElement 失效 → T1/T2 摘除', () async {
      final map =
          RoutineChannelMap.buildFromEvents([ev(role: 'AXButton', title: 'a')]);
      final fake = FakeExecutor(found: null);
      await map.probe(fake);
      final e = map.entries.values.first;
      expect(e.availableTiers.contains(ChannelTier.t1), isFalse);
      expect(map.scannedAt, isNotNull);
    });

    test('過期重探三次上限 → 誠實失敗', () {
      final map =
          RoutineChannelMap.buildFromEvents([ev(role: 'AXButton', title: 'a')]);
      final e = ev(role: 'AXButton', title: 'a');
      expect(map.markStaleAndMayReprobe(e), isTrue);
      expect(map.markStaleAndMayReprobe(e), isTrue);
      expect(map.markStaleAndMayReprobe(e), isFalse); // 第三次封頂
    });

    test('JSON round-trip（地圖跟招式一起存）', () {
      final map = RoutineChannelMap.buildFromEvents(
          [ev(role: 'AXButton', title: 'a', x: 1, y: 1)]);
      final back = RoutineChannelMap.fromJson(map.toJson());
      expect(back.entries.length, map.entries.length);
      expect(back.entries.values.first.stale, isFalse);
    });
  });

  group('shadow 對帳（dry-run 不動電腦）', () {
    test('舊招式（僅座標 click）→ 新舊路線差異報告非空', () {
      final report = SystemRoutinePlayer.instance
          .shadowCompare([ev(x: 10, y: 10), ev(action: 'key', text: 'hi')]);
      expect(report['verdict'], 'diverged');
      final diffs = report['diffs'] as List;
      // 開場開 App + type text 都是新行為漂移點
      expect(diffs.length, greaterThanOrEqualTo(2));
      expect(diffs.any((d) => (d['new'] as String).contains('open')), isTrue);
    });

    test('planReplay 產計畫不執行（零副作用）', () {
      final plan =
          SystemRoutinePlayer.instance.planReplay(events);
      expect(plan.first.kind, 'open');
      expect(plan.any((s) => s.kind == 'type'), isTrue);
      expect(plan.any((s) => s.kind == 'key'), isTrue);
    });
  });

  group('story 升級（打字事件）', () {
    test('有 text 的 key 事件＝打了字', () {
      expect(ev(action: 'key', app: 'Notes', text: '你好').story,
          '在 Notes 打了 你好');
    });
  });
}
