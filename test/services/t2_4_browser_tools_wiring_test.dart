// T2-4 瀏覽器代操開光回歸鎖（Blue 令 2026-11-30）
// 病例：browser 三件組（navigate/screenshot/click）在 registry 只在
// browserAutomationService != null 時註冊，但 chat_controller 的
// withDefaults 從未傳入＝agent loop 工具面零瀏覽器工具。它誠實回報
// 「沒有可開網頁的工具」（觀測正確，接線缺口在引擎側）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chat_controller：browserAutomationService 接線到 registry', () {
    final src =
        File('lib/controllers/chat_controller.dart').readAsStringSync();
    expect(src.contains('browserAutomationService;'), isTrue,
        reason: 'controller 必須有可注入欄位');
    expect(
        src.contains('browserAutomationService: browserAutomationService,'), isTrue,
        reason: 'withDefaults 必須傳入（工具註冊條件 service != null）');
  });

  test('導航回傳頁面文字＋截圖必帶 url（about:blank 病例）', () {
    final svc = File(
            'lib/services/browser_automation/browser_automation_service.dart')
        .readAsStringSync();
    expect(svc.contains('document.body.innerText.substring(0, 1500)'), isTrue,
        reason: 'navigate/screenshot 都要回頁面可讀文字（否則開了頁面讀不到內容）');
    expect(svc.contains('截圖需要指定 url'), isTrue,
        reason: 'about:blank 截圖必須擋下（空白截圖無意義）');
    final tool = File(
            'lib/services/agent_loop/agent_loop_tools/browser_automation_tool.dart')
        .readAsStringSync();
    expect(tool.contains('截圖必須指定目標網址'), isTrue,
        reason: 'browser_screenshot 的 url 參數必帶');
  });

  test('screenshot tool 必須有 url 參數（說明與執行對齊）', () {
    final tool = File(
            'lib/services/agent_loop/agent_loop_tools/browser_automation_tool.dart')
        .readAsStringSync();
    // 取 BrowserScreenshotTool 區塊
    final start = tool.indexOf('class BrowserScreenshotTool');
    final end = tool.indexOf('class BrowserClickTool');
    final block = tool.substring(start, end);
    expect(block.contains("name: 'url'"), isTrue,
        reason: 'paramSpecs 必須列 url（否則 LLM 照說明呼叫 args={}→服務端拒絕）');
    expect(block.contains('截圖必須指定目標網址'), isTrue,
        reason: '執行端也要 url 驗證');
  });

  test('三件組工具：Completer 完整 callback 接線（taskId 幽靈病例）', () {
    final src = File(
            'lib/services/agent_loop/agent_loop_tools/browser_automation_tool.dart')
        .readAsStringSync();
    expect(src.contains('onComplete: (bool success'), isTrue,
        reason: '工具必須傳完整 callback（原本 dynamic 呼叫少傳三參數＝執行期 NoSuchMethodError）');
    expect(src.contains('_runBrowserTask'), isTrue,
        reason: '三件組都要走 Completer 等真結果（不回「推播送達」幽靈訊息）');
    expect(src.contains('逾時'), isTrue, reason: '要有逾時保護（Chrome 沒起來不能掛死）');
  });

  test('靜態持有人兜底：新 controller 也拿得到瀏覽器服務', () {
    final reg = File(
            'lib/services/agent_loop/agent_tool_registry.dart')
        .readAsStringSync();
    expect(reg.contains('AgentToolRegistryShared.browserAutomationService'), isTrue,
        reason: 'registry 組裝時必須兜底取靜態持有人（每則新對話各自建 controller）');
    final screen = File('lib/screens/bridge_desktop_screen.dart').readAsStringSync();
    expect(screen.contains('AgentToolRegistryShared.browserAutomationService = browserService'), isTrue,
        reason: 'gateway 建立服務時必須靜態登記');
  });

  test('晚到接線：setter 作廢 registry 快取（否則永遠「工具不存在」）', () {
    final src =
        File('lib/controllers/chat_controller.dart').readAsStringSync();
    expect(src.contains('browserAutomationServiceLate'), isTrue,
        reason: '需要 late-set 注入口（startup 後期才拿到 service）');
    expect(src.contains('_agentLoopInited = false'), isTrue,
        reason: 'setter 必須作廢 _agentLoopInited（ensure 早退會沿用舊 loop）');
  });

  test('bridge_desktop_screen：瀏覽器服務餵給主對話 controller', () {
    final src = File('lib/screens/bridge_desktop_screen.dart').readAsStringSync();
    expect(
        src.contains(
            '_persistentChatController.browserAutomationServiceLate = browserService;'),
        isTrue,
        reason: 'persistent controller 必須接上瀏覽器服務（late-set 版）');
    expect(
        src.contains(
            'browserAutomationServiceLate = browserService;'),
        isTrue,
        reason: 'active controller 也要接（兩條生命週期）');
  });
}
