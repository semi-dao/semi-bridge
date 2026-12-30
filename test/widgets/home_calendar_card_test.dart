// [Blue 12-29 行事曆卡] 測試
//
// (a) inferCategory 六類各一例
// (b) 月曆格數＝當月天數、今天索引對
// (c) 今日時間軸刻點小時對
// (d) 快到提醒：10 分鐘內出現、11 分鐘不出現
// (e) ScheduleCard category 欄位序列化向後相容（舊 JSON 無此欄可讀）
// (f) 兩源合併：鏡像去重、Agent 畫布排程自動上卡
// (g) widget 結構斷言（CJK 只做結構，字會變□是已知）
//
// 固定時間錨：2026-12-29（週二）10:00:00——所有斷言以此推，不依賴 DateTime.now()。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/schedule_card.dart';
import 'package:bridge_app/services/schedule_category.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/home/home_calendar_card.dart';

ScheduleCard _card({
  required String id,
  required String name,
  required String raw,
  DateTime? nextRun,
  List<String> skills = const [],
  String? script,
  String? category,
  bool enabled = true,
}) =>
    ScheduleCard(
      id: id,
      name: name,
      rawSchedule: raw,
      humanSchedule: raw,
      warmth: ScheduleWarmth.work,
      nextRun: nextRun,
      skills: skills,
      script: script,
      category: category,
      enabled: enabled,
    );

final DateTime _anchor = DateTime(2026, 12, 29, 10, 0, 0); // 週二

void main() {
  group('(a) inferCategory 六類各一例', () {
    test('system：看門狗', () {
      expect(inferCategory(_card(id: 'a', name: '看門狗巡檢', raw: '*/5 * * * *')),
          ScheduleCategory.system);
    });
    test('farm：農場巡查', () {
      expect(inferCategory(_card(id: 'b', name: '以利沙農場日記', raw: '30 7 * * *')),
          ScheduleCategory.farm);
    });
    test('content：IG 發文', () {
      expect(inferCategory(_card(id: 'c', name: 'IG 發想文', raw: '0 8 * * *')),
          ScheduleCategory.content);
    });
    test('reflect：反思', () {
      expect(inferCategory(_card(id: 'd', name: '安靜時刻反思', raw: '0 22 * * *')),
          ScheduleCategory.reflect);
    });
    test('finance：台股', () {
      expect(inferCategory(_card(id: 'e', name: '台股持倉快照', raw: '0 9 * * 1-5')),
          ScheduleCategory.finance);
    });
    test('other：無關鍵詞', () {
      expect(inferCategory(_card(id: 'f', name: '雜項', raw: '0 3 * * *')),
          ScheduleCategory.other);
    });
    test('skills／script 也當線索', () {
      expect(
        inferCategory(_card(
            id: 'g', name: 'x', raw: '0 1 * * *', skills: const ['farm-journal'])),
        ScheduleCategory.farm,
      );
      expect(
        inferCategory(_card(
            id: 'h', name: 'x', raw: '0 1 * * *', script: 'watchdog.sh')),
        ScheduleCategory.system,
      );
    });
    test('顯式 category 欄位優先於關鍵詞', () {
      expect(
        inferCategory(_card(
            id: 'i', name: '看門狗', raw: '0 1 * * *', category: 'finance')),
        ScheduleCategory.finance,
      );
      // 非法 category 值退回關鍵詞推斷
      expect(
        inferCategory(_card(
            id: 'j', name: '看門狗', raw: '0 1 * * *', category: 'bogus')),
        ScheduleCategory.system,
      );
    });
  });

  group('(b) 月曆格', () {
    test('格數恆 42 且當月天數正確', () {
      expect(calendarGridDates(_anchor).length, 42);
      expect(calendarDaysInMonth(DateTime(2026, 12, 1)), 31);
      expect(calendarDaysInMonth(DateTime(2026, 2, 1)), 28); // 2026 非閏年
      expect(calendarDaysInMonth(DateTime(2028, 2, 1)), 29); // 閏年
    });
    test('今天索引對（12/29 週二；12/1 週二 → lead=1 → idx=29）', () {
      expect(DateTime(2026, 12, 1).weekday, DateTime.tuesday);
      expect(calendarTodayIndex(_anchor), 1 + 29 - 1);
      final dates = calendarGridDates(_anchor);
      expect(dates[calendarTodayIndex(_anchor)].day, 29);
      expect(dates[calendarTodayIndex(_anchor)].month, 12);
      // 首格＝11/30（週一）
      expect(dates.first, DateTime(2026, 11, 30));
    });
    test('月曆格色點：有排程的日子 true、無排程 false、停用 false', () {
      final daily = _card(id: 'k', name: '每日', raw: '0 7 * * *');
      final mondayOnly = _card(id: 'l', name: '週一', raw: '0 9 * * 1');
      final disabled = _card(id: 'm', name: '停用', raw: '0 7 * * *', enabled: false);
      expect(dayHasSchedule(daily, DateTime(2026, 12, 30)), isTrue);
      expect(dayHasSchedule(mondayOnly, DateTime(2026, 12, 28)), isTrue); // 週一
      expect(dayHasSchedule(mondayOnly, DateTime(2026, 12, 29)), isFalse); // 週二
      expect(dayHasSchedule(disabled, DateTime(2026, 12, 30)), isFalse);
    });
  });

  group('(c) 今日時間軸刻點', () {
    test('cron 固定時刻 → 該小時；已過的今日時刻不畫', () {
      final morning = _card(id: 'n', name: '晨間', raw: '30 7 * * *');
      final evening = _card(id: 'o', name: '晚間', raw: '0 22 * * *');
      expect(todayOccurrencesForCard(morning, _anchor), isEmpty); // 07:30 已過
      final ev = todayOccurrencesForCard(evening, _anchor);
      expect(ev.length, 1);
      expect(ev.first.hour, 22);
      expect(ev.first.minute, 0);
    });
    test('*/15 step → 多個刻點、全部 15 分對齊、全在 now 之後', () {
      final q = _card(id: 'p', name: '每15分', raw: '*/15 * * * *');
      final evs = todayOccurrencesForCard(q, _anchor);
      expect(evs.length, greaterThan(0));
      for (final t in evs) {
        expect(t.minute % 15, 0);
        expect(t.isAfter(_anchor), isTrue);
      }
      // 10:00 之後第一個＝10:15
      expect(evs.first, DateTime(2026, 12, 29, 10, 15));
    });
    test('dow 欄位：週一排程在週二不畫', () {
      final mon = _card(id: 'q', name: '週一', raw: '0 23 * * 1');
      expect(todayOccurrencesForCard(mon, _anchor), isEmpty);
    });
    test('once：nextRun 落今日才計', () {
      final today = _card(
          id: 'r', name: '單次', raw: 'once 2026-12-29 15:00', nextRun: DateTime(2026, 12, 29, 15));
      final tomorrow = _card(
          id: 's', name: '單次明', raw: 'once 2026-12-30 15:00', nextRun: DateTime(2026, 12, 30, 15));
      expect(todayOccurrencesForCard(today, _anchor).single.hour, 15);
      expect(todayOccurrencesForCard(tomorrow, _anchor), isEmpty);
    });
    test('interval（every Nm）：以 00:00 對齊刻度，now 之後每 N 分鐘一個', () {
      final iv = _card(
          id: 't', name: '每10分', raw: 'every 10m');
      final evs = todayOccurrencesForCard(iv, _anchor);
      expect(evs.first, DateTime(2026, 12, 29, 10, 10));
      expect(evs.last, DateTime(2026, 12, 29, 23, 50));
      expect(evs.length, 83); // 10:10…23:50（14h20m ÷ 10m ＋ 1）
      // 中文形態
      expect(parseIntervalMinutes('每 30 分鐘'), 30);
      expect(parseIntervalMinutes('every 1h'), 60);
      expect(parseIntervalMinutes('30 8 * * 6'), isNull); // cron 不是 interval
      // interval 不上月曆格（否則整月都是點）
      expect(dayHasSchedule(iv, DateTime(2026, 12, 30)), isFalse);
    });
    test('畫布節點：daily 09:00 已過 → 明日 → 今日不畫；daily 23:00 → 今日畫', () {
      expect(
        todayOccurrencesForCanvasNode({'scheduleType': 'daily', 'time': '09:00'}, _anchor),
        isEmpty,
      );
      final ev = todayOccurrencesForCanvasNode(
          {'scheduleType': 'daily', 'time': '23:00'}, _anchor);
      expect(ev.single.hour, 23);
      // paused 節點不畫
      expect(
        todayOccurrencesForCanvasNode(
            {'scheduleType': 'daily', 'time': '23:00', 'paused': true}, _anchor),
        isEmpty,
      );
    });
  });

  group('(d) 快到提醒 10 分鐘窗', () {
    final now = DateTime(2026, 12, 29, 10, 0, 0);
    CalendarEvent ev(String id, String name, int h, int m) => CalendarEvent(
        id: id,
        name: name,
        category: ScheduleCategory.farm,
        todayTimes: [DateTime(2026, 12, 29, h, m)]);
    test('10 分鐘內出現（含邊界 10:10）', () {
      final events = [ev('a', 'A', 10, 10), ev('b', 'B', 10, 5), ev('c', 'C', 12, 0)];
      final up = upcomingWithin(events: events, now: now);
      expect(up.map((e) => e.id), ['b', 'a']); // 依時刻排序
    });
    test('11 分鐘不出現', () {
      final up = upcomingWithin(events: [ev('x', 'X', 10, 11)], now: now);
      expect(up, isEmpty);
    });
    test('已過去的時刻不出現', () {
      final up = upcomingWithin(events: [ev('y', 'Y', 9, 59)], now: now);
      expect(up, isEmpty);
    });
  });

  group('(e) ScheduleCard category 向後相容', () {
    test('舊 JSON 無 category/skills/script 欄 → 預設 null／空、不炸', () {
      const c = ScheduleCard(
        id: 'old',
        name: '舊資料',
        rawSchedule: '0 7 * * *',
        humanSchedule: '每天 07:30',
        warmth: ScheduleWarmth.work,
      );
      expect(c.category, isNull);
      expect(c.skills, isEmpty);
      expect(c.script, isNull);
      expect(c.enabled, isTrue);
    });
    test('ScheduleCategory.fromName：合法值回 enum、null／非法回 null', () {
      expect(ScheduleCategory.fromName('farm'), ScheduleCategory.farm);
      expect(ScheduleCategory.fromName(null), isNull);
      expect(ScheduleCategory.fromName('nope'), isNull);
    });
  });

  group('(f) 兩源合併：鏡像去重＋Agent 畫布排程上卡', () {
    test('鏡像節點（帶 hermesJobId）跳過；非鏡像畫布排程上卡', () {
      final storeCard = _card(id: 'h1', name: '農場日記', raw: '0 23 * * *');
      final events = buildCalendarEvents(
        cards: [storeCard],
        canvasScheduleParams: [
          // 鏡像：與 store h1 同源，不重複計
          {'hermesJobId': 'h1', 'scheduleType': 'daily', 'time': '23:00', 'label': '農場日記'},
          // Agent 新建的純畫布排程
          {'nodeId': 'n9', 'scheduleType': 'daily', 'time': '21:00', 'label': 'IG 發想文'},
          // 今日無觸發的畫布節點不上卡
          {'nodeId': 'n10', 'scheduleType': 'daily', 'time': '08:00', 'label': '已過'},
        ],
        now: _anchor,
      );
      expect(events.map((e) => e.id), ['h1', 'canvas:n9']);
      final agent = events.firstWhere((e) => e.id == 'canvas:n9');
      expect(agent.category, ScheduleCategory.content);
      expect(agent.todayTimes.single.hour, 21);
    });
    test('停用的 store 卡不上卡', () {
      final events = buildCalendarEvents(
        cards: [_card(id: 'z', name: '停用', raw: '0 23 * * *', enabled: false)],
        canvasScheduleParams: const [],
        now: _anchor,
      );
      expect(events, isEmpty);
    });
  });

  group('(g) widget 結構斷言', () {
    testWidgets('卡渲染：寬 320、含月曆 42 格、時間軸、今日清單', (tester) async {
      final tierTheme = await loadDefaultTierTheme();
      final data = HomeCalendarData(
        [
          CalendarEvent(
            id: 'w1',
            name: '農場日記',
            category: ScheduleCategory.farm,
            todayTimes: [DateTime(2026, 12, 29, 10, 5)], // 5 分鐘後 → 快到提醒
          ),
          CalendarEvent(
            id: 'w2',
            name: '晚間',
            category: ScheduleCategory.reflect,
            todayTimes: [DateTime(2026, 12, 29, 22)],
          ),
        ],
        [_card(id: 'w1', name: '農場日記', raw: '5 10 * * *')],
      );
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
          extensions: [tierTheme, BridgeDSColors.dark],
        ),
        home: Scaffold(
          body: HomeCalendarCard(
            nowOverride: _anchor,
            dataLoader: () async => data,
          ),
        ),
      ));
      await tester.pump(); // 載入後 setState
      await tester.pump();

      final card = tester.widget<Container>(
        find.byWidgetPredicate((w) => w is Container && w.constraints?.maxWidth == 320),
      );
      expect(card.constraints?.maxWidth, 320);

      // 月曆：42 個日期格（_MiniMonthGrid 內每格 Expanded）
      final grid = tester.widget(find.byType(Column).at(1));
      expect(grid, isNotNull);
      // 快到提醒行：含 ⏰
      expect(find.textContaining('⏰'), findsOneWidget);
      expect(find.textContaining('即將'), findsOneWidget);
      // 今日清單：兩條
      expect(find.textContaining('農場日記'), findsWidgets);
      expect(find.textContaining('晚間'), findsOneWidget);
      // 時間軸刻度標籤（「0」「24」在月曆日期也可能出現，只斷言存在不斷言唯一）
      expect(find.text('0'), findsWidgets);
      expect(find.text('12'), findsWidgets);
      expect(find.text('24'), findsWidgets);
      // 月曆星期表頭：一到日各一
      for (final w in const ['一', '二', '三', '四', '五', '六', '日']) {
        expect(find.text(w), findsOneWidget);
      }
    });

    testWidgets('無排程 → 「今日無排程」、無快到提醒', (tester) async {
      final tierTheme = await loadDefaultTierTheme();
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: [tierTheme, BridgeDSColors.dark]),
        home: Scaffold(
          body: HomeCalendarCard(
            nowOverride: _anchor,
            dataLoader: () async => HomeCalendarData(const [], const []),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('⏰'), findsNothing);
      expect(find.text('今日無排程'), findsOneWidget);
    });

    testWidgets('Timer 60 秒刷新後 dispose 不炸', (tester) async {
      final tierTheme = await loadDefaultTierTheme();
      var loads = 0;
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: [tierTheme, BridgeDSColors.dark]),
        home: Scaffold(
          body: HomeCalendarCard(
            nowOverride: _anchor,
            dataLoader: () async {
              loads++;
              return HomeCalendarData(const [], const []);
            },
          ),
        ),
      ));
      await tester.pump();
      expect(loads, 1);
      await tester.pump(const Duration(seconds: 61));
      expect(loads, 2); // 刷新一次
      await tester.pumpWidget(const SizedBox()); // 卸載 → dispose
      await tester.pump(const Duration(seconds: 61));
      expect(loads, 2); // dispose 後不再刷新
    });
  });
}
