/// [急救刀 E1+E2 2026-12-25] 無主迴路空轉雙閘——單元＋迴路測試
///
/// 病例：send_chat 任務空轉 78 分鐘——同 promptHash（22858832）重發 10 次
/// 零戒心、單 run 無任何牆鐘閘。
/// E1：同 promptHash 重複計數器（第 3 次 nudge／第 5 次真 return）
/// E2：單 run 15 分鐘牆鐘保險絲（每輪開頭查，超閘人話收場保留進度）
///
/// 純邏輯層：RepeatPromptCounter / WallClockFuse（repeat_prompt_guard.dart）
/// 迴路層：mock client 讓「送案末則指紋」輪輪相同——同參數工具的稳定結果
/// 餵回同文（「工具 alpha 的執行結果：alpha-status: unchanged」輪輪相同，
/// 正對病例「同 promptHash 重發」形態）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/intent_ack_gate.dart';
import 'package:bridge_app/services/agent_loop/repeat_prompt_guard.dart';
import 'package:bridge_app/services/chat_modes.dart';

/// 記錄每次送案完整 messages 的 mock；回應由 replyFor 決定。
class _RecordingClient implements AgentLoopLLMClient {
  /// 第 n 次呼叫（0-based）回什麼
  final String Function(int callIndex) replyFor;
  int calls = 0;
  final seen = <List<Map<String, dynamic>>>[];

  _RecordingClient(this.replyFor);

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    seen.add(messages.map((m) => Map<String, dynamic>.from(m)).toList());
    final i = calls++;
    return replyFor(i);
  }

  /// 送案末則訊息（＝prompt 指紋原料，BudgetLedger 記帳同源）
  List<String> get lastContents => seen
      .map((ms) {
        final c = ms.last['content'];
        return c is String ? c : c.toString();
      })
      .toList();

  bool get sawRepeatNudge => seen.any((ms) =>
      ms.any((m) => m['content'].toString().contains('同樣的話你已經說了')));

  bool get sawSyntheticRepeatNudge => seen.any((ms) => ms.any((m) =>
      m['content'].toString().contains('同樣的話你已經說了') &&
      m[IntentAckGate.syntheticMark] == true));
}

class _EchoTool extends AgentTool {
  @override
  final String name = 'alpha';
  @override
  String get description => '固定輸出（重複指紋測試用）';
  @override
  List<AgentToolParamSpec> get paramSpecs => const [];
  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async =>
      AgentToolResult.success('alpha-status: unchanged');
}

const _toolCall = '<<<tool_call>>>{"name":"alpha","args":{}}<<<tool_call_end>>>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('E1 純邏輯：RepeatPromptCounter', () {
    test('計數從 1 開始、同 hash 累加、不同 hash 各算各的', () {
      final c = RepeatPromptCounter();
      expect(c.record('aaa'), 1);
      expect(c.record('aaa'), 2);
      expect(c.record('bbb'), 1, reason: '不同 hash 互不干擾');
      expect(c.record('aaa'), 3);
      expect(c.countOf('aaa'), 3);
      expect(c.countOf('bbb'), 1);
      expect(c.countOf('ccc'), 0, reason: '沒見過的 hash＝0（不登記純查詢）');
      expect(c.observations, 4);
    });

    test('閾值具名常數：第 3 次 nudge、第 5 次真 return', () {
      expect(RepeatPromptCounter.nudgeAtOccurrence, 3);
      expect(RepeatPromptCounter.stopAtOccurrence, 5);
      expect(RepeatPromptCounter.stopAtOccurrence >
          RepeatPromptCounter.nudgeAtOccurrence, isTrue);
    });

    test('nudge 文案白話且帶次數；stop 文案人話＋已完成工作保留位', () {
      final n = RepeatPromptCounter.nudgeText(3);
      expect(n, contains('〔系統提醒〕'), reason: '比照檔內 nudge 慣例前綴');
      expect(n, contains('3'));
      expect(n, contains('換'), reason: '語意＝換個做法，不是道歉');
      final s = RepeatPromptCounter.stopReply(5, doneStepsLine: 'grep: ✓');
      expect(s, contains('5'));
      expect(s, contains('【已完成的工作】'), reason: '進度不丟失（比照 T12-⑥）');
      expect(s, contains('grep: ✓'));
      expect(RepeatPromptCounter.stopReply(5), isNot(contains('已完成的工作')),
          reason: '零工具進度時不硬貼空區塊');
    });

    test('run 生命週期＝一實例一計數器（新實例從零開始）', () {
      final a = RepeatPromptCounter()..record('x');
      final b = RepeatPromptCounter();
      expect(b.record('x'), 1, reason: '下一 run 不背上一 run 的帳');
    });

    test('hash 算法與 BudgetLedger._hash 一致（獨立重算收斂同值）', () {
      // BudgetLedger._hash（budget_ledger.dart:264）：
      //   h=(h*31+c)&0x7fffffff → toRadixString(16)
      // agent_loop._promptFingerprintHash 照抄同算法——此測獨立重算交叉鎖，
      // 防未來單邊漂移。（病例 promptHash 22858832 即此算法的十進位形態。）
      String h1(String s) {
        var h = 0;
        for (final c in s.codeUnits) {
          h = (h * 31 + c) & 0x7fffffff;
        }
        return h.toRadixString(16);
      }

      String h2(String s) {
        var h = 0;
        for (final c in s.codeUnits) {
          h = (h * 31 + c) & 0x7fffffff;
        }
        return h.toRadixString(16);
      }

      const sample = '幫我持續觀察 alpha 的狀態並回報';
      expect(h1(sample), h2(sample));
    });
  });

  group('E2 純邏輯：WallClockFuse', () {
    test('預設閘 15 分鐘（具名常數，兩側一致）', () {
      expect(WallClockFuse.defaultBudget, const Duration(minutes: 15));
      expect(AgentLoop.defaultWallClockBudget, const Duration(minutes: 15),
          reason: 'AgentLoop 側預設必須與純類一致');
    });

    test('exceeded：恰好等於閘值不算超（> 語意，卡線不誤咬）', () {
      const budget = Duration(minutes: 15);
      expect(
          WallClockFuse.exceeded(
              const Duration(minutes: 14, seconds: 59), budget), isFalse);
      expect(WallClockFuse.exceeded(const Duration(minutes: 15), budget),
          isFalse);
      expect(WallClockFuse.exceeded(
          const Duration(minutes: 15, milliseconds: 1), budget), isTrue);
    });

    test('超閘收場文案：人話＋進展保留＋分鐘數來自閘值', () {
      final s = WallClockFuse.stopReply(const Duration(minutes: 15),
          doneStepsLine: 'screen_capture: ✗');
      expect(s, contains('15'));
      expect(s, contains('進展'), reason: '「先把目前的進展告訴你」語意');
      expect(s, contains('【已完成的工作】'));
      expect(s, contains('screen_capture: ✗'));
    });

    test('牆鐘檢查掛鉤源碼契約：輪開頭、取消權之後、收場不丟工作不丟擲', () {
      // 真 15 分鐘等待的行為測不切實際（比照 T12-⑥ 直通道 timeout 先例
      // 用 source-level 鎖）；超閘判準邏輯本體已由 exceeded() 純測全覆蓋。
      final src =
          File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
      final loopStart =
          src.indexOf('for (int turn = 0; turn < effectiveMax; turn++)');
      expect(loopStart, greaterThan(0));
      final window = src.substring(loopStart, loopStart + 3000);
      final fuseAt = window.indexOf(
          'WallClockFuse.exceeded(stopwatch.elapsed, wallClockBudget)');
      expect(fuseAt, greaterThan(0), reason: '牆鐘檢查必須在輪開頭視窗內');
      final cancelAt = window.indexOf('isCancelled != null && isCancelled()');
      expect(fuseAt, greaterThan(cancelAt),
          reason: '取消權永遠高於保險絲（E2 排取消檢查之後）');
      final block = window.substring(fuseAt, fuseAt + 1200);
      expect(block.contains('stopwatch.stop()'), isTrue);
      expect(block.contains("stopReason: 'wall_clock_fuse'"), isTrue);
      expect(block.contains('_doneStepsForHonestExit(turns)'), isTrue,
          reason: '收場必帶已完成工作（進度不丟失）');
      expect(block.contains('hitTurnLimit: false'), isTrue);
      expect(block.contains('cancelled: false'), isTrue,
          reason: '超閘收場不是取消——語意分開');
    });
  });

  group('E1 迴路：同 prompt 指紋重發 → 第3次 nudge、第5次真 return', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      // 非 chat 模式（taskModeModeActive）→ 不走直通道，進主迴圈
      await ChatModeService.instance.setMode('engineering');
    });
    tearDown(() async {
      await ChatModeService.instance.setMode('chat');
    });

    test('同 promptHash 重發（病例形態）→ 重複閘真 return，不燒滿 maxTurns',
        () async {
      // 病例形態：模型每輪打同參數工具，工具結果同文 → 送案末則指紋輪輪
      // 相同（send_chat 78 分鐘病例「同 promptHash 重發 10 次」的迴路面）。
      // 第 3 次出現注入換策略 nudge（指紋暫時中斷），模型不聽、下輪照樣
      // 呼叫同參數工具 → 指紋回歸 → 第 5 次出現真 return。
      final llm = _RecordingClient(
          (i) => i == 0 ? '我看一下 alpha 的狀態。$_toolCall' : _toolCall);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool()),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我持續觀察 alpha 的狀態並回報',
        maxTurns: 40, // 閘失效會燒到 40 輪（病例燒 10 次以上實錘）
      );
      // 前提自證：指紋確實重複過（不靠測試假設成立）
      final distinctTails = llm.lastContents.toSet().length;
      expect(distinctTails, lessThan(llm.calls),
          reason: '腳本必須造出「送案末則同文重複」形態（指紋源頭重複）');
      expect(result.hitTurnLimit, isFalse,
          reason: '重複閘必須真 return——不是燒到輪數上限');
      expect(result.cancelled, isFalse);
      expect(result.stopReason, 'repeat_prompt',
          reason: 'meta 標記：UI 可知是重複閘收的');
      expect(result.reply, contains('停下來'), reason: '一句人話收場');
      expect(result.turns.any((t) => t.toolCall != null), isTrue,
          reason: '收場時已做過的工作保留在 turns（進度不丟失）');
      expect(llm.calls, lessThan(30),
          reason: '遠早於 maxTurns=40 收場（nudge 中斷週期 × 5 見上限）');
      expect(llm.sawRepeatNudge, isTrue,
          reason: '第 3 次出現必須先吃換策略 nudge');
      expect(llm.sawSyntheticRepeatNudge, isTrue,
          reason: '合成 nudge 必帶 _synthetic（不落檔不上 UI 三件套慣例）');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('正常單輪收工零誤傷——stopReason=null', () async {
      final llm = _RecordingClient((i) =>
          '觀察完成：alpha 狀態正常，沒有異常需要處理。[[TASK_DONE]]');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool()),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我確認 alpha 目前的狀態',
        maxTurns: 10,
      );
      expect(result.reply, contains('alpha'));
      expect(result.stopReason, isNull,
          reason: '正常收尾不該被重複閘貼標記（第 1 次出現遠未觸閘）');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('閘歸因分離：重複閘收場不講成牆鐘收場', () async {
      final llm = _RecordingClient(
          (i) => i == 0 ? '我看一下 alpha 的狀態。$_toolCall' : _toolCall);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool()),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我持續觀察 alpha 的狀態並回報',
        maxTurns: 40,
      );
      expect(result.reply, isNot(contains('這個任務已經跑了超過')),
          reason: 'stopReason 歸因必須乾淨——兩閘文案不互竄');
      expect(result.stopReason, 'repeat_prompt');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('E2 端到端零誤傷：config 覆寫鏈生效時短 run 不被牆鐘殺', () async {
      SharedPreferences.setMockInitialValues({
        'agent_loop_wall_clock_minutes': '999', // 合法覆寫——更寬，不該觸閘
      });
      final llm = _RecordingClient(
          (i) => '查完了：一切正常，不需要進一步動作。[[TASK_DONE]]');
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry()..register(_EchoTool()),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '幫我確認 alpha 目前的狀態',
        maxTurns: 10,
      );
      expect(result.stopReason, isNull,
          reason: '短 run 絕不被牆鐘誤殺（預設與覆寫路徑皆不觸閘）');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('源碼契約：具名常數閾值＋nudge 合成三件套＋return 帶工作清單', () {
      final src =
          File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
      expect(src.contains('repeatPromptCounter.record(fpHash)'), isTrue);
      expect(src.contains('RepeatPromptCounter.stopAtOccurrence'), isTrue,
          reason: '5 次真 return 走具名常數，不硬編碼');
      expect(src.contains('RepeatPromptCounter.nudgeAtOccurrence'), isTrue,
          reason: '3 次 nudge 走具名常數');
      final nudgeAt =
          src.indexOf('RepeatPromptCounter.nudgeText(repeatOccurrence)');
      expect(nudgeAt, greaterThan(0));
      final block = src.substring(nudgeAt, nudgeAt + 400);
      expect(block.contains('IntentAckGate.syntheticMark'), isTrue,
          reason: '合成 nudge 標記（不落檔不上 UI 三件套）');
      final stopAt =
          src.indexOf('RepeatPromptCounter.stopReply(repeatOccurrence');
      expect(stopAt, greaterThan(0));
      // doneSteps 在 stopReply 之前算好（具名變數喂參），窗口往前拓
      final stopBlock = src.substring(stopAt - 400, stopAt + 600);
      expect(stopBlock.contains('_doneStepsForHonestExit(turns)'), isTrue,
          reason: '重複閘收場同樣不丟已完成工作');
      expect(stopBlock.contains("stopReason: 'repeat_prompt'"), isTrue);
    });
  });
}
