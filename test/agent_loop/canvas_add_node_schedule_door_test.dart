import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/mcp_canvas_tools.dart';

/// [刀Sched-4b 2026-12-28] 參數鍵必對齊 ScheduleEngine.shouldFire 真相源——
/// 病例：工具寫 scheduleTime/scheduleDate，engine 讀 time/date → 節點永不 fire。
/// [刀Sched-4c 2026-12-28] 描述誠實守衛——schedule_jobs.json 是引擎真排程表
/// （ScheduleSyncService 從節點 params 同步過去），不是「daemon 的別碰」。
void main() {
  final tool = CanvasAddNodeTool(_FakeExec());
  test('schedule 參數鍵對齊引擎（time/date/weekday）', () {
    final names = tool.paramSpecs.map((p) => p.name).toList();
    expect(names, containsAll(['scheduleType', 'scheduleTime', 'scheduleDate', 'scheduleDayOfWeek']));
    expect(tool.description, contains('time/date/weekday'));
  });
  test('排程描述不得說 jobs 檔是 daemon 的', () {
    expect(tool.description, isNot(contains('daemon 的')));
    expect(tool.description, contains('ScheduleSyncService'));
  });
}

class _FakeExec implements McpCanvasExecutor {
  @override
  Future<String> addNode(String type, double x, double y) async => 'n1';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
