// system_auth_chokepoints_test.dart
// [A6 切片3 2026-12-10] 五咽喉點「未認證→不執行」回歸鎖。
// 咽喉②（付款確認卡 requireAuth 標記）用 message_bubble 的公開判定
// 驗證；咽喉⑤（SemiDAO 服務層）走 authGateOverride 接縫實測；
// 咽喉①③④（UI 插閘）用原始碼結構鎖——閘必須在破壞性呼叫之前。
//
// 接縫：SystemAuthService.authenticateOverride、
// SemidaoService.authGateOverride。不碰真 LAContext。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:bridge_app/models/bridge_action.dart';
import 'package:bridge_app/services/system_auth_service.dart';
import 'package:bridge_app/services/semidao/semidao_models.dart';
import 'package:bridge_app/services/semidao/semidao_service.dart';
import 'package:bridge_app/screens/chat/widgets/message_bubble.dart';

/// 比照 semidao_service_test.dart 慣例——mock path_provider。
class _MockPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String _appDocPath;

  _MockPathProvider(this._appDocPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => _appDocPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SystemAuthService.instance.resetForTest();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('a6_chokepoint_test_');
    PathProviderPlatform.instance = _MockPathProvider(tempDir.path);
  });

  tearDown(() async {
    SystemAuthService.instance.resetForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('[A6 咽喉②] 付費動作確認卡 requireAuth 標記（message_bubble）', () {
    test('generateImage/Animation/Music/Video → requireAuth=true', () {
      for (final t in [
        BridgeActionType.generateImage,
        BridgeActionType.generateAnimation,
        BridgeActionType.generateMusic,
        BridgeActionType.generateVideo,
      ]) {
        expect(MessageBubble.isPaidActionForTest(t), isTrue,
            reason: '$t 是付費型動作，確認卡必帶系統認證');
      }
    });

    test('browse/vision/document/desktopFiles/unknown → 零回歸 requireAuth=false',
        () {
      for (final t in [
        BridgeActionType.browse,
        BridgeActionType.vision,
        BridgeActionType.document,
        BridgeActionType.desktopFiles,
        BridgeActionType.unknown,
      ]) {
        expect(MessageBubble.isPaidActionForTest(t), isFalse,
            reason: '$t 非付費型——不動既有行為（零回歸）');
      }
    });
  });

  group('[A6 咽喉⑤] SemiDAO registerAsset 服務層簽名閘', () {
    test('未認證 → 不簽章不落盤（StateError 誠實上拋）', () async {
      final service = SemidaoService();
      // 未認證閘：回 false（模擬 Touch ID 失敗）
      service.authGateOverride = (reason) async => false;

      final allBefore = await service.getAllAssets();

      await expectLater(
        () async => service.registerAsset(
          name: '不該存在的資產',
          kind: SemidaoAssetKind.workflow,
          content: '{"nodes":[]}',
        ),
        throwsA(isA<StateError>()),
        reason: '服務層咽喉——未認證以例外誠實上拋，不吞錯',
      );

      final allAfter = await service.getAllAssets();
      expect(allAfter.length, allBefore.length,
          reason: '未認證＝零落盤（不簽、不 pin、不存）');
    });

    test('認證通過 → 走既有註冊流程（零回歸）', () async {
      final service = SemidaoService();
      service.authGateOverride = (reason) async => true;

      final result = await service.registerAsset(
        name: 'A6 回歸鎖資產',
        kind: SemidaoAssetKind.workflow,
        content: '{"nodes":[],"edges":[]}',
      );

      expect(result.asset.isSigned, isTrue, reason: '認證過＝正常簽章');
      expect(result.asset.name, 'A6 回歸鎖資產');
      expect(result.asset.id, isNotEmpty);
    });

    test('閘被問到的 reason 含資產名（使用者看得到自己在簽什麼）', () async {
      final service = SemidaoService();
      String? askedReason;
      service.authGateOverride = (reason) async {
        askedReason = reason;
        return false; // 擋下即可——只驗 reason 內容
      };
      await expectLater(
        () async => service.registerAsset(
          name: '鹿角蕨知識包',
          kind: SemidaoAssetKind.knowledgePack,
          content: '{}',
        ),
        throwsA(isA<StateError>()),
      );
      expect(askedReason, contains('鹿角蕨知識包'),
          reason: '系統框文案要讓使用者看懂在簽什麼');
    });
  });

  group('[A6 咽喉①③④] UI 層插閘形式（原始碼結構鎖）', () {
    // UI 咽喉（金鑝庫/vault/除痕）的互動測試需完整 pump 該螢幕依賴樹
    //（vault_screen 4500 行＋多平台通道），成本遠超回歸鎖目的。
    // 結構鎖：閘必須在破壞性呼叫之前。
    test('咽喉① brain_api_config_card：兩方法入口皆掛系統認證閘', () async {
      final src =
          await File('lib/widgets/settings/brain_api_config_card.dart')
              .readAsString();
      expect(src, contains('_gateSystemAuth('));
      final saveIdx = src.indexOf('Future<void> _saveApiConfig()');
      final finishIdx = src.indexOf('Future<void> _finishConfig()');
      expect(saveIdx, greaterThan(0));
      expect(finishIdx, greaterThan(0));
      final saveBody = src.substring(saveIdx, saveIdx + 300);
      final finishBody = src.substring(finishIdx, finishIdx + 300);
      final saveGate = saveBody.indexOf('_gateSystemAuth');
      final finishGate = finishBody.indexOf('_gateSystemAuth');
      expect(saveGate, greaterThan(-1), reason: '_saveApiConfig 入口有閘');
      expect(finishGate, greaterThan(-1), reason: '_finishConfig 入口有閘');
      // 閘之前不得出現任何 StorageService 寫入（閘行之前零寫入＝未認證不落盤）
      expect(saveBody.substring(0, saveGate).contains('StorageService.save'),
          isFalse,
          reason: '閘在最前——未認證連 token 都不寫');
      expect(
          finishBody.substring(0, finishGate).contains('StorageService.save'),
          isFalse,
          reason: '閘在最前——未認證連 provider/URL 都不寫');
    });

    test('咽喉③ vault_screen：sealDraft 前掛系統認證閘', () async {
      final src = await File('lib/screens/vault_screen.dart').readAsString();
      final gateIdx = src.indexOf(
          "await SystemAuthService.instance.authenticate(\n        reason: '打包素材包");
      expect(gateIdx, greaterThan(-1), reason: 'vault 打包存檔有系統認證閘');
      final sealIdx = src.indexOf('pool.sealDraft(');
      expect(sealIdx, greaterThan(gateIdx),
          reason: '閘在 sealDraft 之前——未認證素材包不落盤');
    });

    test('咽喉④ data_path_overview_card：purge 前掛系統認證閘', () async {
      final src =
          await File('lib/widgets/settings/data_path_overview_card.dart')
              .readAsString();
      final gateIdx = src.indexOf(
          "await SystemAuthService.instance.authenticate(\n          reason: '一鍵除痕");
      expect(gateIdx, greaterThan(-1), reason: '手動除痕有系統認證閘');
      final purgeIdx = src.indexOf('TraceScrubber.instance.purge(');
      expect(purgeIdx, greaterThan(gateIdx),
          reason: '閘在 purge 之前——未認證一個檔都不刪');
    });
  });
}
