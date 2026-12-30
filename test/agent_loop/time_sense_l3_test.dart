import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/clock_tool.dart';

void main() {
  group('[時間感 L3] historyTimeLabel', () {
    test('今年：M/d HH:mm 不帶年', () {
      final r = AgentLoopPromptBuilder.historyTimeLabel(
        DateTime(2026, 12, 27, 21, 5),
        now: DateTime(2026, 12, 28, 23, 0),
      );
      expect(r, '12/27 21:05');
    });
    test('非今年：帶年份', () {
      final r = AgentLoopPromptBuilder.historyTimeLabel(
        DateTime(2025, 7, 1, 6, 0),
        now: DateTime(2026, 12, 28),
      );
      expect(r, '2025/07/01 06:00');
    });
  });

  group('[時間感 L3] dayPeriodLabel', () {
    test('白天黑夜分得清', () {
      String at(int h) => AgentLoopPromptBuilder.dayPeriodLabel(DateTime(2026, 12, 28, h));
      expect(at(0), '凌晨');
      expect(at(4), '凌晨');
      expect(at(5), '清晨');
      expect(at(9), '早上');
      expect(at(12), '中午');
      expect(at(15), '下午');
      expect(at(18), '傍晚');
      expect(at(21), '晚上');
      expect(at(23), '深夜');
    });
  });

  group('[時間感 L3] nowLabel', () {
    test('含年月日星期＋時段＋HH:mm', () {
      final r = AgentLoopPromptBuilder.nowLabel(DateTime(2026, 12, 28, 23, 45));
      expect(r, '2026 年 12 月 28 日（星期一）深夜 23:45');
    });
  });

  group('[時間感 L3] ClockTool', () {
    final fixed = DateTime(2026, 12, 28, 23, 45);
    final tool = ClockTool(nowProvider: () => fixed);

    test('now：含今天/明天/昨天', () async {
      final r = await tool.execute({});
      expect(r.success, isTrue);
      expect(r.content, contains('2026 年 12 月 28 日'));
      expect(r.content, contains('深夜'));
      expect(r.content, contains('明天＝2026-12-29'));
      expect(r.content, contains('昨天＝2026-12-27'));
    });

    test('days_since：07/01 到 12/28＝180 天（E3 病例，模型心算成 545）', () async {
      final r = await tool.execute({'mode': 'days_since', 'date': '2026-07-01'});
      expect(r.success, isTrue);
      expect(r.content, contains('180 天'));
    });

    test('days_until：跨年', () async {
      final r = await tool.execute({'mode': 'days_until', 'date': '2027-01-26'});
      expect(r.success, isTrue);
      expect(r.content, contains('29 天'));
    });

    test('時分不影響天數（23:59 vs 00:01 同一天）', () async {
      final r = await tool.execute({'mode': 'days_since', 'date': '2026-12-28 00:01'});
      expect(r.content, contains('0 天'));
    });

    test('今天＝0 天', () async {
      final r = await tool.execute({'mode': 'days_since', 'date': '2026-12-28'});
      expect(r.content, contains('0 天'));
      expect(r.content, contains('就是今天'));
    });

    test('非法日期誠實拒絕（2/30、13 月、亂碼）', () async {
      expect((await tool.execute({'mode': 'days_since', 'date': '2026-02-30'})).success, isFalse);
      expect((await tool.execute({'mode': 'days_until', 'date': '2026-13-01'})).success, isFalse);
      expect((await tool.execute({'mode': 'days_since', 'date': '上禮拜'})).success, isFalse);
      expect((await tool.execute({'mode': 'days_since'})).success, isFalse);
    });

    test('parseDate 吃三種格式', () {
      expect(ClockTool.parseDate('2027-01-26'), DateTime(2027, 1, 26));
      expect(ClockTool.parseDate('2027/01/26'), DateTime(2027, 1, 26));
      expect(ClockTool.parseDate('20270126'), DateTime(2027, 1, 26));
      expect(ClockTool.parseDate('2027-01-26 09:30'), DateTime(2027, 1, 26, 9, 30));
      expect(ClockTool.parseDate('2027/1/5'), DateTime(2027, 1, 5));
      expect(ClockTool.parseDate('2027-1-5'), DateTime(2027, 1, 5));
    });
  });
}
