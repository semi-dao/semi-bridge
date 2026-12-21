// system_auth_service_test.dart
// [A6 切片1 2026-12-10] 系統層認證服務測試——
// 測接縫語意（authenticateOverride 三態分流/lastAuthenticatedAt 記錄/
// validDuration=zero 的「每次都要現證」），不測真 LAContext（那是活體
// 自證的事——案卷 §六：裝機後親手觸發一次真系統框）。

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/system_auth_service.dart';

void main() {
  setUp(() {
    SystemAuthService.instance.resetForTest();
  });

  tearDown(() {
    SystemAuthService.instance.resetForTest();
  });

  group('SystemAuthService 接縫分流', () {
    test('authenticated：回 authenticated 且記錄時間', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.authenticated;
      final r = await SystemAuthService.instance.authenticate(
          reason: '測試通過路');
      expect(r, SystemAuthResult.authenticated);
      expect(SystemAuthService.instance.lastAuthenticatedAt, isNotNull,
          reason: '驗過要記時間（供 UI 顯示，不放行）');
    });

    test('failed：回 failed 且不記時間（使用者沒蓋章）', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.failed;
      final r = await SystemAuthService.instance.authenticate();
      expect(r, SystemAuthResult.failed);
      expect(SystemAuthService.instance.lastAuthenticatedAt, isNull);
    });

    test('cancelled：回 cancelled 且不記時間', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.cancelled;
      final r = await SystemAuthService.instance.authenticate();
      expect(r, SystemAuthResult.cancelled);
      expect(SystemAuthService.instance.lastAuthenticatedAt, isNull);
    });

    test('error：回 error 且不記時間（平台錯誤不假裝成功）', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.error;
      final r = await SystemAuthService.instance.authenticate();
      expect(r, SystemAuthResult.error);
      expect(SystemAuthService.instance.lastAuthenticatedAt, isNull,
          reason: '平台錯誤 ≠ 認證成功——寧誠實');
    });
  });

  group('validDuration 語意（每次敏感操作都現證）', () {
    test('validDuration = zero（不搞記憶閘）', () {
      expect(SystemAuthService.validDuration, Duration.zero,
          reason: '案卷 §五-2：系統框只證「是不是帳號主人」，不證「他現在願不願意」');
    });

    test('isStillValid 永遠 false——剛驗過也不豁免下一動', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.authenticated;
      await SystemAuthService.instance.authenticate();
      expect(SystemAuthService.instance.isStillValid(), isFalse,
          reason: 'validDuration=zero → 上一動驗過不代表這一動願意');
    });

    test('未認證過 isStillValid = false', () {
      expect(SystemAuthService.instance.isStillValid(), isFalse);
    });
  });

  group('resetForTest 接縫清潔', () {
    test('覆寫與時間都清空', () async {
      SystemAuthService.instance.authenticateOverride =
          () async => SystemAuthResult.authenticated;
      await SystemAuthService.instance.authenticate();
      SystemAuthService.instance.resetForTest();
      expect(SystemAuthService.instance.authenticateOverride, isNull);
      expect(SystemAuthService.instance.lastAuthenticatedAt, isNull);
    });
  });
}
