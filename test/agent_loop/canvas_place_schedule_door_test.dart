import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// [刀Sched-1 2026-12-27] canvas_place 工具描述必須含「排程任務正門」——
/// 模型不知道 schedule 節點時會繞 22 次工具呼叫後被取消（全方位考卷病例）。
/// 鎖的鍵名＝schedule_engine.shouldFire 真正讀的 params 鍵（真相源）。
void main() {
  final src = File('lib/services/agent_loop/agent_loop_tools/'
          'canvas_place_tool.dart')
      .readAsStringSync();
  test('描述含排程正門', () {
    expect(src.contains('【排程任務】'), isTrue);
  });
  test('描述含 scheduleType 四型與範例', () {
    expect(src.contains('"scheduleType":"once|daily|weekly|cron"'), isTrue);
    expect(src.contains('"scheduleType":"once"'), isTrue);
    expect(src.contains('"cronExpr"'), isTrue);
  });
  test('描述要求配目標節點並 connect', () {
    expect(src.contains('canvas_connect schedule→該節點'), isTrue);
  });
}
