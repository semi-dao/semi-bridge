import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// [封頂刀 V1/H1 接線鎖 2026-12-28] 純邏輯有單元測試，這裡鎖「真的接進 loop」。
/// 病例史：刀Sched-1 改了一個已拔的 stub 工具描述——改對地方比改對內容更重要。
void main() {
  final src = File('lib/services/agent_loop/agent_loop.dart').readAsLinesSync();
  final text = src.join('\n');

  test('import completion_guard', () {
    expect(text, contains("import 'completion_guard.dart'"));
  });

  test('刀V1 注入點：TASK_DONE 收工前 needsVerifyBeforeDone + verifyNudge', () {
    expect(text, contains('needsVerifyBeforeDone(guardTurns())'));
    expect(text, contains("'content': verifyNudge()"));
    // 上限 1 次
    expect(text, contains('verifyBeforeDoneNudges < 1'));
  });

  test('刀H1 注入點：有 tool call 時 explorationStreak >= 6 + stuckNudge', () {
    expect(text, contains('explorationStreak(guardTurns()) >= 6'));
    expect(text, contains("'content': stuckNudge(streak)"));
    expect(text, contains('!stuckReported'));
  });

  test('guardTurns 把 run_terminal 的 command 傳給分類器', () {
    final i = src.indexWhere((l) => l.contains('List<GuardTurn> guardTurns()'));
    expect(i, greaterThan(0));
    final body = src.skip(i).take(8).join('\n');
    expect(body, contains("args['command']"));
  });

  test('V1 不攔 chat mode', () {
    final i = src.indexWhere((l) => l.contains('刀V1 完成前先驗 nudge'));
    final block = src.skip(i - 22).take(23).join('\n');
    expect(block, contains('!isChatMode'));
  });
}
