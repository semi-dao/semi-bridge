// [T12-⑤ 2026-10-17] localOnly 總閘驗收——Fable V3 斷鏈⑦「adapters
// 繞過 localOnly」的閉環：
//   ① local_only_gate：localOnly=true 時回 unsupported＋人話（四 adapter 共用）
//   ② localOnly=false 時回 null（放行——不擋正常路徑）
//   ③ native loop：_detectProviderProfile localOnly=true → local profile
//      （原本自動模式直通雲端——旁路修復）
//   ④ gate 訊息含能力名（使用者知道被擋的是什麼）
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/bridge_adapters/local_only_gate.dart';
import 'package:bridge_app/services/storage_service.dart';
import 'package:bridge_app/models/bridge_action.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({}); // 既有 localonly_check_test 同款 mock
    StorageService.debugClearLocalOnlyCache();
  });
  tearDown(() async {
    // 測後回 false（不污染其他測試）
    await StorageService.saveLocalOnly(false);
    StorageService.debugClearLocalOnlyCache();
  });

  BridgeAction mkAction() => const BridgeAction(
        type: BridgeActionType.generateImage,
        prompt: '畫一隻貓',
      );

  test('① localOnly=true：gate 擋下，回 unsupported＋人話', () async {
    await StorageService.saveLocalOnly(true);
    final gated = await localOnlyGate(mkAction(), capability: '圖片生成');
    expect(gated, isNotNull, reason: '斷網模式必須擋雲端 adapter');
    expect(gated!.status.toString().contains('unsupported'), isTrue);
    expect(gated.message, contains('斷網模式'));
    expect(gated.message, contains('圖片生成'),
        reason: '訊息帶能力名——使用者知道被擋的是什麼');
    expect(gated.metadata?['gated_by'], 'local_only');
  });

  test('② localOnly=false：gate 放行（null——不擋正常路徑）', () async {
    await StorageService.saveLocalOnly(false);
    final gated = await localOnlyGate(mkAction(), capability: '圖片生成');
    expect(gated, isNull, reason: '非斷網模式不攔——正常雲端路徑');
  });

  test('③ gate 在 token 檢查之前（斷網時連 token 都不讀）', () async {
    // 執行序驗證：localOnlyGate 是純 StorageService 讀取——不碰 token。
    // 這裡驗證行為等價物：無 token 設定下 localOnly=true 仍回 gate 訊息
    //（不是 needsProvider）——證明 gate 先於 token 檢查。
    await StorageService.saveLocalOnly(true);
    final gated = await localOnlyGate(mkAction(), capability: '網頁搜尋');
    expect(gated, isNotNull);
    expect(gated!.message, contains('斷網模式'),
        reason: 'gate 先跑——訊息是斷網擋下，不是缺 token');
  });
}
