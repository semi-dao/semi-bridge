// live_app_probe_hook_test.dart
// [訓練中即時探路掛鉤 2026-11-26 Blue 令] 觸發器四案例 + 防呆測試

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/routines/live_app_probe_hook.dart';

void main() {
  final hook = LiveAppProbeHook.instance;

  setUp(() {
    hook.reset();
    hook.prober = null;
    hook.ttl = const Duration(minutes: 30);
  });

  group('訓練中即時探路——四案例', () {
    test('新 App 開啟（錄製中）→ 觸發探路', () async {
      final probed = <String>[];
      hook.prober = (app) async => probed.add(app);
      hook.onRecordingStart();
      await hook.onAppSeen('Xcode');
      expect(probed, ['Xcode']);
      expect(hook.probeLog.last.status, 'ok');
    });

    test('同 App 二次開啟 → 跳過（地圖未過期）', () async {
      final probed = <String>[];
      hook.prober = (app) async => probed.add(app);
      hook.onRecordingStart();
      await hook.onAppSeen('Xcode');
      await hook.onAppSeen('Xcode');
      expect(probed, ['Xcode']); // 只探一次
      expect(hook.probeLog.last.status, 'skip_fresh');
    });

    test('地圖過期（TTL 後）→ 可重探', () async {
      final probed = <String>[];
      hook.prober = (app) async => probed.add(app);
      hook.onRecordingStart();
      await hook.onAppSeen('Xcode');
      // TTL 設零模擬地圖過期 → 第二次應重探
      hook.ttl = Duration.zero;
      await hook.onAppSeen('Xcode');
      expect(probed.length, 2);
    });

    test('黑名單 App → 不探', () async {
      final probed = <String>[];
      hook.prober = (app) async => probed.add(app);
      hook.onRecordingStart();
      for (final app in ['Finder', 'Dock', 'bridge_app', 'Spotlight']) {
        await hook.onAppSeen(app);
      }
      expect(probed, isEmpty);
      expect(hook.probeLog.every((r) => r.status == 'skip_blacklist'), isTrue);
    });

    test('訓練結束 → 偵測停止（收膛後不探）', () async {
      final probed = <String>[];
      hook.prober = (app) async => probed.add(app);
      hook.onRecordingStart();
      expect(hook.armed, isTrue);
      hook.onRecordingStop();
      expect(hook.armed, isFalse);
      await hook.onAppSeen('Blender');
      expect(probed, isEmpty);
      expect(hook.probeLog.last.status, 'skip_disarmed');
    });
  });

  group('防呆', () {
    test('探路擲例外 → 靜默記錄 fail，不冒泡', () async {
      hook.prober = (app) async => throw Exception('AX timeout');
      hook.onRecordingStart();
      await hook.onAppSeen('SketchUp'); // 不應 throw
      expect(hook.probeLog.last.status, 'fail');
      expect(hook.probeLog.last.error, contains('AX timeout'));
    });

    test('探路失敗也記時間 → TTL 內不重試（防重試風暴）', () async {
      var calls = 0;
      hook.prober = (app) async {
        calls++;
        throw Exception('boom');
      };
      hook.onRecordingStart();
      await hook.onAppSeen('Blender');
      await hook.onAppSeen('Blender');
      expect(calls, 1);
      expect(hook.probeLog.map((r) => r.status), ['fail', 'skip_fresh']);
    });

    test('原隊模組未接線（prober=null）→ pending_module 記錄且登記防呆', () async {
      hook.onRecordingStart();
      await hook.onAppSeen('Figma');
      await hook.onAppSeen('Figma');
      expect(hook.probeLog.map((r) => r.status),
          ['pending_module', 'skip_fresh']);
      expect(hook.probedApps, contains('figma'));
    });

    test('黑名單比對大小寫不敏感', () async {
      hook.prober = (app) async {};
      hook.onRecordingStart();
      await hook.onAppSeen('FINDER');
      await hook.onAppSeen('Bridge_App');
      expect(hook.probeLog.every((r) => r.status == 'skip_blacklist'), isTrue);
    });

    test('空字體 App 名 → 直接忽略不記', () async {
      hook.onRecordingStart();
      await hook.onAppSeen('  ');
      expect(hook.probeLog, isEmpty);
    });
  });
}
