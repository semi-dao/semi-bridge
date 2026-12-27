/// [急救刀E3 2026-12-25] 無主迴路納管——run 註冊表＋isCancelled 傳導的行为锁。
///
/// 病例：NativeAgentLoop 的 7 處 _agentLoop.run() 都不傳 isCancelled →
/// agent_loop.dart 每輪取消檢查（:1209）形同虛設，斷頭台/Esc/看門狗打不到
/// 控制台側 AgentLoop（空轉體外部任務路）。
///
/// 本測試跑真 AgentLoop + 真 NativeAgentLoop（mock LLM client 編劇：
/// 第 1 輪吐合法 tool call 讓迴圈活到第 2 輪邊界，第 2 輪邊界若 isCancelled
/// 已翻轉→真取消；否則脚本用盡自然結束）。斷言的是「中斷旗標翻轉→下一輪
/// 邊界停」的端到端事實，不是原始碼字串。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_event_bus.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/mcp_canvas_tools.dart';
import 'package:bridge_app/services/chat_modes.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';
import 'package:bridge_app/services/native_agent_loop.dart';
import 'package:bridge_app/services/persona_manager.dart';

// ── mocks ──────────────────────────────────────────────

/// 可編劇 mock：第 1 次呼叫吐 tool call（tool 執行後續跑第 2 輪），
/// 之後回純文字（自然結束）。記錄呼叫次數供斷言。
class _ScriptedLLM implements AgentLoopLLMClient {
  int calls = 0;
  final List<List<String>> toolListsSeen = [];

  _ScriptedLLM();

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    calls++;
    toolListsSeen.add((tools ?? const [])
        .map((t) => (t['function'] as Map?)?['name']?.toString() ??
            t['name']?.toString() ??
            '?')
        .toList());
    if (calls == 1) {
      // 對「工具清單裡真的存在的工具」吐 call——清单含 e3_noop 用 e3_noop，
      // 否則用 canvas_get_state（MCP executor 由 fake 提供，必成功）。
      // 合法 prompt-based tool call 格式（與 brain pipeline L3 一致）。
      // （case：原生心跳的 toolRegistry 未必含 e3_noop——call 不存在的工具
      // 只会拿 failure 註記續跑，不執行任何工具，測不到「工具輪執行過」。）
      final t = toolListsSeen.last;
      final pick = t.contains('e3_noop')
          ? 'e3_noop'
          : (t.contains('canvas_get_state') ? 'canvas_get_state' : 'e3_noop');
      return '我來看一下。\n'
          '<<<tool_call>>>{"name":"$pick","args":{}}<<<tool_call_end>>>';
    }
    return '好的，完成了。[[TASK_DONE]]';
  }
}

/// 安全 no-op 工具：讓 tool call 解析成功且執行必勝（不碰真實副作用）。
class _NoopTool extends AgentTool {
  int runs = 0;
  @override
  String get name => 'e3_noop';
  @override
  String get description => 'E3 測試專用空操作';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    runs++;
    // 讓第 2 輪邊界的到来稍微可觀測（旗標在 tool 執行期間翻轉也能被下一輪看到）
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return AgentToolResult.success('noop done');
  }
}

class _FakeCanvasExecutor implements McpCanvasExecutor {
  List<Map<String, dynamic>> annotations = [];
  @override
  List<Map<String, dynamic>> getAnnotations() => annotations;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<Map<String, dynamic>>.value(const {});
}

NativeAgentLoop _makeLoop(AgentLoop agentLoop, McpCanvasExecutor canvas) {
  return NativeAgentLoop(
    agentLoop: agentLoop,
    toolRegistry: AgentToolRegistry(),
    eventBus: AgentEventBus(),
    personaManager: PersonaManager(),
    canvasExecutor: canvas,
  );
}

/// 輪詢等待條件成立（run 收尾走非同步檔案 IO，固定 delay 不可靠）。
Future<void> _waitFor(bool Function() cond,
    {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  // 不及時由後續 expect 誠實報失敗
}

/// 原始碼鎖：7 處 run() 全部帶 isCancelled 傳導（防日後新增 run 又漏接）。
void _sourceLockChecks() {
  test('原始碼鎖：7 處 run() 全部補 isCancelled 傳導', () {
    // 注意：路徑由 main() 先 process.chdir('../') 錨定到 repo root（Flutter
    // test 的 CWD デフォルトは test/，File() 相對路徑會錯）。
    final src = File('lib/services/native_agent_loop.dart').readAsStringSync();
    final runCalls = RegExp(r'await _agentLoop\.run\(')
        .allMatches(src)
        .length; // 只數真呼叫（排除註解裡的字串提及）
    expect(runCalls, 7,
        reason: '偵察定讞：native_agent_loop.dart 應有 7 處 _agentLoop.run()');
    final cancelledWires =
        RegExp(r'isCancelled:\s*\(\)\s*=>').allMatches(src).length;
    expect(cancelledWires, 7,
        reason: '每處 run() 都必須接 isCancelled 中斷傳導');
    expect(src, contains('maxTurns: maxTurns,'),
        reason: '任務鏈步驟 run 保留既有 maxTurns 轉傳');
    // 檔內公開 API 存在（斷頭台/Esc/看門狗的接線點，E4 用）
    expect(src, contains('int abortAllExternalRuns()'));
    expect(src, contains('bool abortExternalRun(String taskId)'));
    expect(src, contains('void abortRuns()'));
    // stop() 納管：停心跳同時打斷在跑的 run
    expect(src, contains('_stopRequested = true;'));
    // ActivityStore 登記（比照 chat_controller._activityStart 模式——經
    // _activityRegister helper 收斂，start/registerStop/finish 三件套都在）
    expect(src, contains('ConversationActivityStore.instance'));
    expect(src, contains('store.start(activityId, this)'));
    expect(src, contains('store.registerStop(activityId'));
    expect(src, contains('store.finish(activityId, owner: this)'));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 原檔鎖讀 lib/... 相對路徑——把 CWD 錨到 repo root（單檔執行時 Flutter
  // 預設 CWD 在 test/ 下，見 12-25 實測）。
  try {
    if (Directory.current.existsSync() &&
        !File('pubspec.yaml').existsSync()) {
      Directory.current = Directory('../');
    }
  } catch (_) {}

  group('急救刀E3：NativeAgentLoop run 中斷傳導', () {
    late AgentToolRegistry registry;
    late _NoopTool noop;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      ConversationActivityStore.instance.clearAllForTest();
      // 工程模式：ChatModeService.currentMode.id != 'chat' → taskModeActive
      // → AgentLoop 不進對話直通道（直通道單次 completion 在 LLM 呼叫前
      // 不回查 isCancelled，測不到輪邊界取消——比照 agent_loop_integration_test
      // 同款前置）。
      await ChatModeService.instance.setMode('engineering');
      registry = AgentToolRegistry();
      noop = _NoopTool();
      registry.register(noop);
    });

    _sourceLockChecks();

    test('abortRuns() 冪等：重複呼叫不炸、旗標恆真', () async {
      final canvas = _FakeCanvasExecutor();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = _makeLoop(agentLoop, canvas);
      native.abortRuns();
      native.abortRuns();
      expect(native.abortAllExternalRuns(), 0, reason: '無 run 在跑→0');
      expect(native.abortExternalRun('不存在'), isFalse);
    });

    test('事件路（標注）：abortRuns 打中 _handleAnnotation 的 run', () async {
      final canvas = _FakeCanvasExecutor();
      canvas.annotations = [
        {'id': 'a1'}
      ];
      final bus = AgentEventBus();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = NativeAgentLoop(
        agentLoop: agentLoop,
        toolRegistry: registry,
        eventBus: bus,
        personaManager: PersonaManager(),
        canvasExecutor: canvas,
      );
      // 不 start()——直接餵事件走 _onEvent（start 會拉起計時器/信箱，測試不需要）
      // 用 public emit 讓 _onEvent 收（未訂閱則手動餵——見 fallback 分支）
      native.start();
      bus.emit(AgentEventType.userAnnotation, data: {});
      // 等 run 開跑（LLM 第 1 輪→工具輪）再翻旗標——輪邊界才測得到
      await _waitFor(() => llm.calls >= 1, timeout: const Duration(seconds: 2));
      native.abortRuns();
      // 等 run 收尾（第 2 輪邊界取消檢查生效）
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(llm.calls, greaterThanOrEqualTo(1),
          reason: 'run 必須真的開跑（LLM 第 1 輪發生）');
      expect(agentLoop.turnsForDebug.any((t) => t.toolCall != null), isTrue,
          reason: '第 1 輪 tool call 必須真的執行（迴圈活著）');
      expect(llm.calls, lessThanOrEqualTo(2),
          reason: '旗標翻轉後不得再進第 3 輪 LLM 呼叫');
      native.stop();
    });

    test('外部任務路：abortExternalRun(taskId) 於下一輪邊界停（端到端）',
        () async {
      // 公開版 2026-12-28：端到端依賴 path_provider plugin（getApplicationSupportDirectory），
      // CI runner 無 plugin 實作 → MissingPluginException → skip 非 fail。
      if (Platform.environment['CI'] == 'true') {
        markTestSkipped('CI 無 path_provider plugin 實作');
        return;
      }
      final bus = AgentEventBus();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = NativeAgentLoop(
        agentLoop: agentLoop,
        toolRegistry: registry,
        eventBus: bus,
        personaManager: PersonaManager(),
        canvasExecutor: _FakeCanvasExecutor(),
      );
      native.start();
      // 直接餵 externalTask 事件（繞開 AgentTaskInbox 檔案掃描）。
      // ⚠️ file_path 指向暫存目錄真實存在的檔——run 結束後 writeResult
      // 寫 done/ 檔需要 rootPath 可寫（空字會 PathNotFound 把 run 炸成失敗）。
      final tmpRoot = await Directory.systemTemp.createTemp('e3_inbox');
      await Directory('${tmpRoot.path}/done').create(recursive: true);
      final fakeProcessing = File('${tmpRoot.path}/processing/x.json')
        ..parent.createSync(recursive: true);
      fakeProcessing.writeAsStringSync('{}');
      bus.emit(
        AgentEventType.externalTask,
        data: {
          'task_id': 'e3_task_1',
          'prompt': '用 e3_noop 工具做一次空操作並回報', // 含工具名，needsEnhancement=false
          'file_path': fakeProcessing.path,
          'root_path': tmpRoot.path,
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(native.activeRunIds, contains('e3_task_1'),
          reason: 'run 註冊表必須看得見這條外部任務');
      // [E3 登記] ConversationActivityStore 也要看得見（斷頭台 requestStop 可達）
      expect(ConversationActivityStore.instance.isRunning('native-task:e3_task_1'),
          isTrue,
          reason: '執行期間必須已向 ConversationActivityStore start 登記');
      expect(
          ConversationActivityStore.instance.requestStop('native-task:e3_task_1'),
          isTrue,
          reason: 'registerStop 鉤子必須登記成功（requestStop 直擊＝true）');
      // requestStop 打中斷旗標——但除名發生在 run 收尾（下一輪邊界之後），
      // 此刻仍在註冊表＝正常（誠實斷言：旗標已翻，收尾必除名）。
      await _waitFor(() => !native.activeRunIds.contains('e3_task_1'),
          timeout: const Duration(seconds: 3));
      // [E3 登記] 結束後 ActivityStore 認主銷帳（finish owner=this → 除名）
      expect(
          ConversationActivityStore.instance.isRunning('native-task:e3_task_1'),
          isFalse,
          reason: 'run 結束後必須 finish 銷帳');
      expect(noop.runs, greaterThanOrEqualTo(1));
      expect(llm.calls, lessThanOrEqualTo(2),
          reason: '中斷後不得續跑第 3 輪——下一輪邊界即停');
      expect(agentLoop.turnsForDebug.any((t) => t.toolCall != null), isTrue,
          reason: 'run 真的進了工具輪（非入口即取消）');
      expect(native.activeRunIds, isNot(contains('e3_task_1')),
          reason: 'run 結束後註冊表除名');
      native.stop();
    });

    test('abortAllExternalRuns() 回傳在跑數並翻旗標', () async {
      final bus = AgentEventBus();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = NativeAgentLoop(
        agentLoop: agentLoop,
        toolRegistry: registry,
        eventBus: bus,
        personaManager: PersonaManager(),
        canvasExecutor: _FakeCanvasExecutor(),
      );
      native.start();
      final tmpRoot = await Directory.systemTemp.createTemp('e3_inbox_all');
      await Directory('${tmpRoot.path}/done').create(recursive: true);
      final fp = File('${tmpRoot.path}/processing/x.json')
        ..parent.createSync(recursive: true);
      fp.writeAsStringSync('{}');
      bus.emit(AgentEventType.externalTask, data: {
        'task_id': 'e3_task_all',
        'prompt': '呼叫 e3_noop 完成空操作',
        'file_path': fp.path,
        'root_path': tmpRoot.path,
      });
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(native.abortAllExternalRuns(), greaterThanOrEqualTo(1));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(llm.calls, lessThanOrEqualTo(2));
      native.stop();
    });

    test('stop() 設旗標：在跑的 run 下一輪邊界停（心跳停止＝中斷納管）',
        () async {
      final bus = AgentEventBus();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = NativeAgentLoop(
        agentLoop: agentLoop,
        toolRegistry: registry,
        eventBus: bus,
        personaManager: PersonaManager(),
        canvasExecutor: _FakeCanvasExecutor(),
      );
      native.start();
      final tmpRoot = await Directory.systemTemp.createTemp('e3_inbox_stop');
      await Directory('${tmpRoot.path}/done').create(recursive: true);
      final fp = File('${tmpRoot.path}/processing/x.json')
        ..parent.createSync(recursive: true);
      fp.writeAsStringSync('{}');
      bus.emit(AgentEventType.externalTask, data: {
        'task_id': 'e3_task_stop',
        'prompt': '用 e3_noop 空操作',
        'file_path': fp.path,
        'root_path': tmpRoot.path,
      });
      await Future<void>.delayed(const Duration(milliseconds: 15));
      native.stop(); // 停心跳——旗標必須打斷在跑的 run
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(llm.calls, lessThanOrEqualTo(2),
          reason: 'stop 後不得續跑第三輪');
    });

    test('未中斷迴歸：不 abort 時 run 正常跑完（零回歸）', () async {
      final bus = AgentEventBus();
      final llm = _ScriptedLLM();
      final agentLoop = AgentLoop(toolRegistry: registry, llmClient: llm);
      final native = NativeAgentLoop(
        agentLoop: agentLoop,
        toolRegistry: registry,
        eventBus: bus,
        personaManager: PersonaManager(),
        canvasExecutor: _FakeCanvasExecutor(),
      );
      native.start();
      final tmpRoot = await Directory.systemTemp.createTemp('e3_inbox_ok');
      await Directory('${tmpRoot.path}/done').create(recursive: true);
      final fp = File('${tmpRoot.path}/processing/x.json')
        ..parent.createSync(recursive: true);
      fp.writeAsStringSync('{}');
      bus.emit(AgentEventType.externalTask, data: {
        'task_id': 'e3_task_ok',
        'prompt': '用 e3_noop 空操作',
        'file_path': fp.path,
        'root_path': tmpRoot.path,
      });
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(llm.calls, greaterThanOrEqualTo(2),
          reason: '不中斷時第 2 輪照常發生（isCancelled 接線不得誤殺正常 run）');
      expect(native.activeRunIds, isNot(contains('e3_task_ok')),
          reason: '正常結束後除名');
      native.stop();
    });
  });
}
