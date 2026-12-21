// [教學框記憶刀② 2026-11-27 第八輪閉環驗收] 畫布歡迎教學框持久化記憶
// 病例：「畫布工作區」教學對話框用 static session 級記憶，重啟 App 又彈
// （小葵開光代操實證：得手動點空白畫布才關）。本測試鎖住持久化 contract：
// 第一次顯示後記 flag →「第二次進畫布頁」（＝新 widget/重啟後讀回）不再顯示。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/vault/template_tutorial_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TemplateTutorialService.resetWelcomeGuideCacheForTest();
  });

  test('首次進畫布＝未看過，顯示後記 flag', () async {
    SharedPreferences.setMockInitialValues({});
    final svc = TemplateTutorialService.instance;
    expect(await svc.loadWelcomeGuideFlag(), isFalse,
        reason: '全新一台＝沒看過，第一次要彈');
    await svc.markWelcomeGuideSeen();
    expect(svc.welcomeGuideSeen, isTrue);
  });

  test('第二次進畫布頁（模擬重啟）＝讀回 flag，不再自動彈', () async {
    // 第一輪：看過並記帳
    SharedPreferences.setMockInitialValues({});
    await TemplateTutorialService.instance.loadWelcomeGuideFlag();
    await TemplateTutorialService.instance.markWelcomeGuideSeen();

    // 模擬重啟 App：清記憶體快取，prefs  persists（mock store 不變）
    TemplateTutorialService.resetWelcomeGuideCacheForTest();
    expect(TemplateTutorialService.instance.welcomeGuideSeen, isFalse,
        reason: '記憶體快取已清＝驗證讀回走的是 prefs 而非記憶體');
    expect(await TemplateTutorialService.instance.loadWelcomeGuideFlag(),
        isTrue,
        reason: 'prefs 讀回已看過——第二次進畫布頁 initState 據此不彈');
  });

  test('markWelcomeGuideSeen 冪等——重複呼叫不炸', () async {
    SharedPreferences.setMockInitialValues({});
    await TemplateTutorialService.instance.markWelcomeGuideSeen();
    await TemplateTutorialService.instance.markWelcomeGuideSeen();
    expect(TemplateTutorialService.instance.welcomeGuideSeen, isTrue);
  });

  test('手動入口不受 flag 約束（flag 已立仍可重看）', () async {
    // contract：service 端不擋手動重看——markSeen 之後 startInteractiveTutorial
    // 走的是 workspace 端 _manualGuideRequested 強制重顯，與 flag 正交。
    // 此處鎖住「flag 存在時 loadWelcomeGuideFlag 仍如實回報 true」，
    // workspace 手動路徑由 _guideDismissed 直接翻 false（不查 flag）。
    SharedPreferences.setMockInitialValues(
        {'canvas_welcome_guide_seen': true});
    expect(await TemplateTutorialService.instance.loadWelcomeGuideFlag(),
        isTrue);
  });
}
