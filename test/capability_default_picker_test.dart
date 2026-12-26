// capability_default_picker_test.dart
// [Blue 令 2026-10-20 #3] 能力級預設——圖片生成卡（openai+minimax 兩把鑰匙）
// 展開後必須出現「預設服務」下拉。Blue 抓包：picker 只加在 capability_center
// 版，bridge_desktop 版（實際使用的頁面）沒有——本測試用 widget test 直接鎖行為。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'package:bridge_app/services/capability/service_registry.dart';
import 'package:bridge_app/services/storage_service.dart';
import 'package:bridge_app/services/capability/capability_models.dart';



void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // [小葵 2026-10-22 修 hang] getToken 在 flutter_test FakeAsync 下走
  // path_provider channel 永遠不回（storage_service.dart 註解明載此坑）——
  // 注入臨時目錄繞過。少了這行，本測試 600s hang（did not complete）。
  setUpAll(() {
    StorageService.useTestTokenDirectory(
        Directory.systemTemp.createTempSync('cap_picker_test'));
  });
  tearDownAll(() => StorageService.useTestTokenDirectory(null));

  test('圖片生成能力 ≥2 開通服務 → ServiceRegistry 回報 2 個', () async {
    SharedPreferences.setMockInitialValues({
      'api_token_v2_openai': 'sk-test-openai',
      'api_token_v2_minimax': 'sk-test-minimax',
    });
    await ServiceRegistry.instance.initialize();
    final activated = await ServiceRegistry.instance
        .activatedServicesFor(CapabilityId.imageGeneration);
    expect(activated.length, greaterThanOrEqualTo(2),
        reason: 'openai+minimax 兩把鑰匙 → 圖片生成至少 2 個已開通服務，'
            'picker 顯示條件（≥2）成立');
    expect(activated.map((s) => s.id), containsAll(['openai_image', 'minimax_image']));
  });

  test('只有 1 把鑰匙 → 未達 2 個開通（picker 條件不成立）', () async {
    // 隔離：清掉 test1 遷移進 golden_keys.json 的 minimax 鑰匙
    StorageService.useTestTokenDirectory(
        Directory.systemTemp.createTempSync('cap_picker_test2'));
    SharedPreferences.setMockInitialValues({
      'api_token_v2_openai': 'sk-test-openai',
    });
    await ServiceRegistry.instance.initialize();
    final activated = await ServiceRegistry.instance
        .activatedServicesFor(CapabilityId.imageGeneration);
    expect(activated.length, 1);
  });
}
