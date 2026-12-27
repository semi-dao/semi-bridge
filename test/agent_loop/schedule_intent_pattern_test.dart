import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/tool_seek_tool.dart';

/// [刀Sched-3 2026-12-27] 排程意圖詞——「排／提醒／定時／幾點」命中＝排程任務輪。
/// 病例：「幫我排明天9點提醒」lite 配備沒帶 canvas_place→模型「手上沒工具」拒答。
void main() {
  group('[刀Sched-3] scheduleIntentPattern', () {
    test('排程/提醒/定時命中', () {
      for (final s in [
        '幫我排在明天早上 9 點提醒我「測試排程」',
        '排一個每天早上 8 點的自動任務',
        '每週一早上幫我整理週報',
        '幫我在這個 App 排一個排程任務',
        '設定一個 cron 每天 9 點跑',
        '晚上 11 點提醒我睡覺',
      ]) {
        expect(CompassToolSeekTool.scheduleIntentPattern.hasMatch(s), isTrue,
            reason: s);
      }
    });
    test('非排程句不誤判', () {
      for (final s in [
        '用一句話解釋 RAG',
        '128 乘 37 等於多少',
        '幫我算一下幾點了',
        '列出三個竹構溫室風險',
        '今天宜蘭的天氣如何',
      ]) {
        expect(CompassToolSeekTool.scheduleIntentPattern.hasMatch(s), isFalse,
            reason: s);
      }
    });
  });
}
