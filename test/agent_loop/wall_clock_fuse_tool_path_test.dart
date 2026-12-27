/// [補刀 K1 2026-12-26] 牆鐘保險絲→工具執行迴路——消除「保險絲遲到 7 分鐘」
///
/// 病例（已定讞）：E2 牆鐘（單 run 15 分）只守 turn 迴圈「輪開頭」。
/// 20:11:37 開跑、20:26 最後一筆 LLM call 後卡進長工具（進工具前
/// elapsed=14:23 未超閘放行）、工具跑 7 分鐘撐爆預算、下一輪邊界檢查時
/// 已 20:33:53——保險絲遲到 7 分鐘。
///
/// K1 兩個檢查點：
///   ①工具執行「前」查 run 預算——超閘不開工具，帶已完成進度人話收場
///   ②工具執行「期間」以剩餘預算為 timeout 上限——到期不拋棄工作、
///     不餵回模型，直接同一款人話收場（meta 同 E2：stopReason=wall_clock_fuse）
///
/// 本測用 `AgentLoop.wallClockBudgetOverrideForTest` 讓秒級預算真跑（不靠
/// source-level 鎖）：mock 工具「慢工具」sleep 超過剩餘預算 → 迴路必須在
/// 預算到期那一刻收場，而不是等工具跑完。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/repeat_prompt_guard.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 回應由 replyFor 決定的 mock client；記錄呼叫次數。
class _ScriptedClient implements AgentLoopLLMClient {
  final String Function(int callIndex) replyFor;
  int calls = 0;
  _ScriptedClient(this.replyFor);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    final i = calls++;
    return replyFor(i);
  }
}

/// 執行會吃掉 [delay] 牆鐘的工具；[executions] 記錄被執行幾次。
class _SlowTool extends AgentTool {
  final Duration delay;
  int executions = 0;
  _SlowTool(this.delay);

  @override
  final String name = 'slow_tool';
  @override
  String get description => '慢工具（牆鐘保險絲測試用）';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    executions++;
    await Future<void>.delayed(delay);
    return AgentToolResult.success('slow_tool-done');
  }
}

/// 每輪都要求呼叫工具的 LLM 腳本（永不收工）——逼迴路進工具執行路徑。
const _call = '<<<tool_call>>>{"name":"slow_tool","args":{}}<<<tool_call_end>>>';
String _loopForever(int i) => '我再跑一次工具。$_call';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AgentLoop.wallClockBudgetOverrideForTest = null; // 每測後清，不污染他測
  });

  group('K1 純邏輯：WallClockFuse.remaining / WallClockFuseToolStop', () {
    test('remaining：未超閘＝差額；恰好等於＝0；已超閘＝0（不出負數）', () {
      const budget = Duration(minutes: 15);
      expect(WallClockFuse.remaining(const Duration(minutes: 5), budget),
          const Duration(minutes: 10));
      expect(WallClockFuse.remaining(const Duration(minutes: 15), budget),
          Duration.zero);
      expect(
          WallClockFuse.remaining(
              const Duration(minutes: 15, seconds: 1), budget),
          Duration.zero,
          reason: '已超閘→0→.timeout(0) 立即到期（不會丟負數給 timeout）');
    });

    test('beforeToolReply：人話＋分鐘數＋已完成工作保留位＋不硬貼空區塊', () {
      final s = WallClockFuseToolStop.beforeToolReply(const Duration(minutes: 15),
          doneStepsLine: 'grep: ✓');
      expect(s, contains('15'));
      expect(s, contains('這一步我不做了'), reason: '語意＝工具前攔截，不是工具中');
      expect(s, contains('【已完成的工作】'));
      expect(s, contains('grep: ✓'));
      expect(
          WallClockFuseToolStop.beforeToolReply(const Duration(minutes: 15)),
          isNot(contains('已完成的工作')),
          reason: '零工具進度時不硬貼空區塊（比照 E2）');
    });

    test('midToolReply：點名工具＋已花時間＋沒跑完不入已完成清單', () {
      final s = WallClockFuseToolStop.midToolReply(
          const Duration(minutes: 15),
          doneStepsLine: 'read_file: ✓',
          toolName: 'delegate_task',
          toolElapsed: const Duration(minutes: 7, seconds: 30));
      expect(s, contains('15'));
      expect(s, contains('做到一半'), reason: '語意＝工具中到期');
      expect(s, contains('「delegate_task」'), reason: '使用者知道卡在哪個工具');
      expect(s, contains('7 分 30 秒'), reason: '該工具吃掉的牆鐘人話呈現');
      expect(s, contains('【已完成的工作】\nread_file: ✓'));
      expect(s, contains('沒跑完'), reason: '誠實：未完成不入已完成清單');
      expect(s, contains('以上進展都還在'), reason: '與 E2 同款結尾');
    });

    test('midToolReply 無 toolName 時不貼「沒跑完」括號段', () {
      final s = WallClockFuseToolStop.midToolReply(const Duration(minutes: 15));
      expect(s, contains('這一步'));
      expect(s, isNot(contains('沒跑完')));
    });
  });

  group('K1 迴路：牆鐘在工具執行期間也咬（真跑，非 source 鎖）', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      // 非 chat 模式→不走直通道，進主迴圈
      await ChatModeService.instance.setMode('engineering');
    });
    tearDown(() async {
      await ChatModeService.instance.setMode('chat');
    });

    test(
        '病例重演：工具執行到一半超 run 預算→立即停、帶進度人話收場、不等工具跑完',
        () async {
      // run 預算 300ms；慢工具要跑 60 秒（模擬 20:26 那顆 7 分鐘工具）。
      // 舊行為（E2 只守輪開頭）：迴圈會 await 工具到 60 秒跑完，下輪才咬
      // ＝「遲到 7 分鐘」。新行為（K1 檢查點②）：剩餘預算到期那一刻收場。
      const budget = Duration(milliseconds: 300);
      AgentLoop.wallClockBudgetOverrideForTest = budget;
      final slow = _SlowTool(const Duration(seconds: 60));
      final llm = _ScriptedClient(_loopForever);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(slow),
        llmClient: llm,
      );

      final sw = Stopwatch()..start();
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我持續跑慢工具',
        maxTurns: 20,
      );
      sw.stop();

      expect(sw.elapsed, lessThan(const Duration(seconds: 10)),
          reason: '必須在預算到期附近收場，不是等慢工具跑完（60s）');
      expect(slow.executions, 1, reason: '慢工具被啟動了一次（病例形態）');
      expect(result.stopReason, 'wall_clock_fuse',
          reason: 'meta 標記與 E2 同——UI 可知是牆鐘閘收的');
      expect(result.cancelled, isFalse, reason: '超閘收場不是取消——語意分開');
      expect(result.hitTurnLimit, isFalse, reason: '不是燒到輪數上限');
      expect(result.reply, contains('做到一半'), reason: '一句人話：工具中到期');
      expect(result.reply, contains('slow_tool'), reason: '點名卡在哪個工具');
      expect(result.reply, contains('沒跑完'), reason: '未完成工具誠實標註');
      expect(result.reply, contains('以上進展都還在'));
      expect(llm.calls, 1,
          reason: '收場後不再送 LLM（餵回＝下一輪又吃預算，K1 明確不走這條）');
      expect(result.turns.where((t) => t.toolCall != null).length, 0,
          reason: '中途到期的工具不計入 turns（沒跑完不算已完成）');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('檢查點①：進工具前已超預算→該工具不執行（executions=0）', () async {
      // 預算 1ms——LLM 回來時 elapsed 早已超過 1ms，輪開頭 E2 就會先咬。
      // 要測「輪開頭放行、進工具前超」的窄窗，得讓 LLM 回應在輪開頭檢查
      // 「之後」才把時間吃掉。用 0ms LLM + 極短預算逼近：E2 檢查點在 LLM
      // call 前，LLM call 本身（async 排程）吃掉的時間足夠讓進工具前超閘。
      AgentLoop.wallClockBudgetOverrideForTest = Duration.zero;
      final slow = _SlowTool(const Duration(milliseconds: 50));
      final llm = _ScriptedClient((i) => '跑工具。$_call');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(slow),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '跑一下工具',
        maxTurns: 5,
      );
      // 預算 0：輪開頭 E2 第一次就咬（elapsed>0）——此路徑 E2 守住、
      // 檢查點①是第二道防線。斷言：無論哪道咬，工具絕不執行、標記正確。
      expect(slow.executions, 0, reason: '預算已超——工具連啟動都不該啟動');
      expect(result.stopReason, 'wall_clock_fuse');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('進工具前超閘→工具不執行（E2 與檢查點①互為後備，斷不變量不斷哪道咬）',
        () async {
      // 讓 LLM 第一次回應前 sleep 一段（模擬「最後一筆 LLM call」吃時間），
      // 預算落在「輪開頭未超、LLM 回來後超」區間 → 只有檢查點①能攔。
      // ⚠ 時序註記：E2（輪開頭）與檢查點①（進工具前）互為後備——兩者之間
      // 還有一大段同步前置（K1 gatekeeper／M0 注入／因果帳本），機器負載
      // 高時前置本身就可能吃掉整個預算，那就換 E2 先咬。兩道閘都保證
      // 「工具絕不執行＋stopReason=wall_clock_fuse」，差別只在文案一句。
      // 本測斷言時序無關的不變量（兩道共有保證）；文案只斷「是牆鐘收場」
      // 不鎖具體哪一句——鎖死句子＝把測試變成機器負載偵測器（flaky）。
      // [公開版 2026-12-28] 時序常數拉開 10 倍距離（budget 100ms vs LLM 3s）——
      // 原 400ms/800ms 在慢 runner（GitHub macOS）上會被調度抖動翻轉順序＝flaky。
      // 意圖不變：LLM 首回前牆鐘必咬；工具絕不啟動。
      const budget = Duration(milliseconds: 100);
      AgentLoop.wallClockBudgetOverrideForTest = budget;
      final slow = _SlowTool(const Duration(milliseconds: 50));
      final llm = _ScriptedClient((i) => '跑工具。$_call');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(slow),
        llmClient: _SlowFirstReplyClient(llm, const Duration(seconds: 3)),
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '跑一下工具',
        maxTurns: 5,
      );
      expect(slow.executions, 0,
          reason: '進工具前已超閘→工具連啟動都不該啟動（E2 或檢查點①任一攔下）');
      expect(result.stopReason, 'wall_clock_fuse');
      expect(result.cancelled, isFalse);
      // 兩道閘的收場文案都是人話牆鐘句；絕不能是工具中到期那句（工具沒啟動）
      expect(result.reply, contains('超過'), reason: '人話牆鐘收場（分鐘數來自閘值）');
      expect(result.reply, isNot(contains('做到一半')),
          reason: '工具沒啟動——不可以說成「做到一半」');
      expect(result.reply, contains('以上進展都還在'));
      expect(llm.calls, 1, reason: '收場後不再送 LLM');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('零誤傷：工具在預算內跑完→照舊成功，stopReason 不貼牆鐘標', () async {
      const budget = Duration(seconds: 30); // 遠大於工具耗時
      AgentLoop.wallClockBudgetOverrideForTest = budget;
      final fast = _SlowTool(const Duration(milliseconds: 20));
      final llm = _ScriptedClient(
          (i) => i == 0 ? '跑一次工具。$_call' : '完成了，一切正常。[[TASK_DONE]]');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(fast),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '跑一下工具就好',
        maxTurns: 5,
      );
      expect(fast.executions, 1);
      expect(result.reply, contains('一切正常'));
      expect(result.stopReason, isNull, reason: '預算內正常收尾不貼牆鐘標');
      expect(result.turns.where((t) => t.toolCall != null).length, 1,
          reason: '跑完的工具正常計入 turns');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('歸因分離：工具自己拋的 TimeoutException（牆鐘未超）≠牆鐘收場', () async {
      // 工具內部 .timeout 300ms 先到期，但 run 預算 30s 未超——必須照舊
      // 當一般 failure 餵回模型，不得誤判成牆鐘。
      const budget = Duration(seconds: 30);
      AgentLoop.wallClockBudgetOverrideForTest = budget;
      final selfTimeoutTool = _SelfTimeoutTool();
      final llm = _ScriptedClient((i) =>
          i == 0 ? '跑一次會自己超時的工具。$_callSelf' : '收到失敗結果，改用文字回覆。[[TASK_DONE]]');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(selfTimeoutTool),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '跑一下工具',
        maxTurns: 5,
      );
      expect(selfTimeoutTool.executions, 1);
      expect(result.stopReason, isNull, reason: '工具自身 timeout 不是牆鐘——不貼標');
      expect(result.reply, contains('文字回覆'), reason: 'failure 餵回模型，模型正常收尾');
      // 收工輪（[[TASK_DONE]]）無 toolCall；工具失敗記在帶 toolCall 的那輪
      final toolTurns = result.turns.where((t) => t.toolCall != null).toList();
      expect(toolTurns, hasLength(1));
      expect(toolTurns.last.toolResult?.success, isFalse,
          reason: '工具自身 timeout 照舊記為 failure（既有語意不動）');
      expect(toolTurns.last.toolResult?.content, contains('TimeoutException'),
          reason: 'failure 內容保留工具自己的 timeout 訊息（餵回模型可讀）');
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('K1 源碼契約（防回歸）', () {
    test('tool.execute 不再有裸 await——兩處呼叫點都走 runToolWithinBudget', () {
      final src = _readAgentLoopSource();
      // 裸 await tool.execute 只允許出現在 runToolWithinBudget 內（唯一真身）
      final bareCalls = RegExp(r'await tool\.execute\(').allMatches(src).length;
      expect(bareCalls, 1, reason: '只剩 runToolWithinBudget 內那一處真身');
      expect(src.contains('runToolWithinBudget(tool)'), isTrue,
          reason: '兩個呼叫點（確認後／免確認）都走剩餘預算包裝');
      expect('runToolWithinBudget(tool)'.allMatches(src).length, 2);
    });

    test('檢查點①在 tool_start 之前——超閘不會先廣播「正在執行」再收場', () {
      final src = _readAgentLoopSource();
      final cp1 = src.indexOf('[補刀 K1 2026-12-26 牆鐘保險絲→工具執行迴路] 檢查點①');
      expect(cp1, greaterThan(0));
      final toolStart = src.indexOf(
          "onStage?.call('tool_start', toolName: toolCall.name",
          cp1);
      expect(toolStart, greaterThan(cp1), reason: '檢查點①必須先於 tool_start 廣播');
    });

    test('兩個 K1 收場 return 都帶 wall_clock_fuse＋已完成工作＋非取消', () {
      final src = _readAgentLoopSource();
      final cp1 = src.indexOf('[補刀 K1 2026-12-26 牆鐘保險絲→工具執行迴路] 檢查點①');
      final cp1Block = src.substring(cp1, cp1 + 2200);
      expect(cp1Block.contains('WallClockFuseToolStop.beforeToolReply'), isTrue);
      expect(cp1Block.contains("stopReason: 'wall_clock_fuse'"), isTrue);
      expect(cp1Block.contains('_doneStepsForHonestExit(turns)'), isTrue,
          reason: '收場必帶已完成工作（進度不丟失）');
      expect(cp1Block.contains('cancelled: false'), isTrue);

      final cp2 = src.indexOf('AgentLoopResult? wallClockToolFuseExit');
      expect(cp2, greaterThan(0));
      final cp2Block = src.substring(cp2, cp2 + 1600);
      expect(cp2Block.contains('WallClockFuseToolStop.midToolReply'), isTrue);
      expect(cp2Block.contains("stopReason: 'wall_clock_fuse'"), isTrue);
      expect(cp2Block.contains('_doneStepsForHonestExit(turns)'), isTrue);
      expect(cp2Block.contains('cancelled: false'), isTrue);
    });

    test('E2 輪開頭保險絲仍在（K1 是加掛不是取代）', () {
      final src = _readAgentLoopSource();
      final loopStart =
          src.indexOf('for (int turn = 0; turn < effectiveMax; turn++)');
      final window = src.substring(loopStart, loopStart + 3000);
      expect(
          window.contains(
              'WallClockFuse.exceeded(stopwatch.elapsed, wallClockBudget)'),
          isTrue,
          reason: 'E2 輪開頭檢查點不變——K1 補的是輪內兩個點');
    });
  });
}

const _callSelf =
    '<<<tool_call>>>{"name":"self_timeout_tool","args":{}}<<<tool_call_end>>>';

/// 工具內部自己 .timeout（單工具視角）——與 run 預算不同層，K1 不得誤判。
class _SelfTimeoutTool extends AgentTool {
  int executions = 0;
  @override
  final String name = 'self_timeout_tool';
  @override
  String get description => '自己會超時的工具（歸因分離測試用）';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    executions++;
    return Future<AgentToolResult>.delayed(
            const Duration(seconds: 5),
            () => AgentToolResult.success('never'))
        .timeout(const Duration(milliseconds: 100));
  }
}

/// 第一次回應前先 sleep（模擬「最後一筆 LLM call」吃牆鐘），之後轉發。
class _SlowFirstReplyClient implements AgentLoopLLMClient {
  final _ScriptedClient inner;
  final Duration firstDelay;
  int _calls = 0;
  _SlowFirstReplyClient(this.inner, this.firstDelay);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    if (_calls++ == 0) await Future<void>.delayed(firstDelay);
    return inner.complete(messages, tools: tools);
  }
}

String _readAgentLoopSource() {
  const candidates = [
    'lib/services/agent_loop/agent_loop.dart',
    '../lib/services/agent_loop/agent_loop.dart',
    '../../lib/services/agent_loop/agent_loop.dart',
  ];
  for (final p in candidates) {
    final f = File(p);
    if (f.existsSync()) return f.readAsStringSync();
  }
  throw StateError('找不到 agent_loop.dart（cwd=${Directory.current.path}）');
}
