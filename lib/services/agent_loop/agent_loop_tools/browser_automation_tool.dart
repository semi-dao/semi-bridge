/// 瀏覽器自動化工具（S19 整合）
///
/// 讓 LLM 自主操控桌面端 Chrome 瀏覽器。
/// 底層呼叫 BrowserAutomationService（S19b）。
/// 三個基本操作：導航、截圖、點擊。
/// 完整的多步驟操作透過 AgentLoop 多輪完成。

import 'dart:async';

import '../agent_tool.dart';

// [T2-4 補刀 2026-12-01] 三件組原本只丟 taskId 就回「推播送達」——但
// startTask 是完整 callback 簽名，工具少傳三個必要參數（dynamic 呼叫
// 編譯不擋）→ 執行期 NoSuchMethodError → 失敗訊息給 agent，它還以為
// 是自己格式送錯（00:25 病例）。改為 Completer 同步等結果：工具回傳
// 就是任務真結果，agent 不用再等不存在的推播。
class _TaskOutcome {
  final bool success;
  final Map<String, dynamic> result;
  final String? error;
  const _TaskOutcome(this.success, this.result, this.error);
}

Future<AgentToolResult> _runBrowserTask({
  required dynamic service,
  required String taskType,
  required Map<String, dynamic> payload,
  required String successPrefix,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final completer = Completer<_TaskOutcome>();
  late final Timer timer;
  timer = Timer(timeout, () {
    if (!completer.isCompleted) {
      completer.complete(_TaskOutcome(
          false, {}, '瀏覽器任務逾時（${timeout.inSeconds}s）——Chrome 可能沒起來或頁面卡住。'));
    }
  });
  try {
    service.startTask(
      taskType: taskType,
      payload: payload,
      onProgress: (double progress, String message) {},
      onComplete: (bool success, Map<String, dynamic> result, String? error) {
        if (!completer.isCompleted) {
          completer.complete(_TaskOutcome(success, result, error));
        }
      },
      onAwaitingConfirmation: (String reason, Map<String, dynamic> context) {
        if (!completer.isCompleted) {
          completer.complete(_TaskOutcome(false, context, '需要使用者確認：$reason'));
        }
      },
    );
  } catch (e) {
    timer.cancel();
    return AgentToolResult.failure('瀏覽器任務啟動失敗：$e');
  }
  final outcome = await completer.future;
  timer.cancel();
  if (!outcome.success) {
    return AgentToolResult.failure('瀏覽器任務失敗：${outcome.error ?? '未知錯誤'}');
  }
  final detail =
      outcome.result.isEmpty ? '' : ' 結果：${outcome.result}';
  return AgentToolResult.success('$successPrefix$detail');
}

class BrowserNavigateTool extends AgentTool {
  final dynamic _browserService;

  BrowserNavigateTool(this._browserService);

  @override
  String get name => 'browser_navigate';

  @override
  String get description =>
      '在桌面端開啟瀏覽器並導航到指定網址。用於瀏覽網頁、填表、下載等需要真實瀏覽器的操作。'
      '操作結果會回報頁面標題和 URL。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'url',
          description: '要導航的網址',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final url = args['url']?.toString() ?? '';
    if (url.isEmpty) {
      return AgentToolResult.failure('url 參數為空');
    }

    return _runBrowserTask(
      service: _browserService,
      taskType: 'browser.navigate',
      payload: {'url': url},
      successPrefix: '瀏覽器已導航到 $url。',
    );
  }
}

class BrowserScreenshotTool extends AgentTool {
  final dynamic _browserService;

  BrowserScreenshotTool(this._browserService);

  @override
  String get name => 'browser_screenshot';

  @override
  String get description =>
      '截取指定網址頁面的截圖（並回傳頁面文字）。用於查看頁面內容、確認操作結果。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          // [T2-4 補刀6 2026-12-01] url 必帶——沒帶＝截 about:blank 空白圖
          // （00:52 病例：工具說明無 url 參數→agent 照說明呼叫 args={}→
          // 服務端擋「截圖需要指定 url」＝說明與執行前後打架）。
          name: 'url',
          description: '要截圖的網址（必帶，就是你想看到的頁面）',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final url = args['url']?.toString() ?? '';
    if (url.isEmpty) {
      return AgentToolResult.failure(
          'url 參數為空——截圖必須指定目標網址（與 browser_navigate 的 url 參數同格式）');
    }
    return _runBrowserTask(
      service: _browserService,
      taskType: 'browser.screenshot',
      payload: {'url': url},
      successPrefix: '截圖完成。',
    );
  }
}

class BrowserClickTool extends AgentTool {
  final dynamic _browserService;

  BrowserClickTool(this._browserService);

  @override
  String get name => 'browser_click';

  @override
  String get description =>
      '點擊瀏覽器頁面上的元素。用於按按鈕、選連結等互動操作。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'selector',
          description: 'CSS 選擇器（如 "#submit-btn", "a.login-link"）',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final selector = args['selector']?.toString() ?? '';
    if (selector.isEmpty) {
      return AgentToolResult.failure('selector 參數為空');
    }

    return _runBrowserTask(
      service: _browserService,
      taskType: 'browser.runSteps',
      payload: {
        'steps': [
          {'action': 'click', 'selector': selector}
        ]
      },
      successPrefix: '已點擊元素 "$selector"。',
    );
  }
}
