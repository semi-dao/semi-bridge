// [Blue 12-29 令·此刻牆版面手術] 六房欄位（roomColumns）三刀回歸鎖：
//   刀一：03 鐘擺欄整欄＝行事曆（Expanded 填滿；零料骨架分支也走行事曆）
//   刀二：夢境欄卡＋反思（安靜時刻）卡歸 05 心腦欄頭；門欄頭不再掛夢境卡
//   刀三：鐘擺走馬條除名（鐘擺欄已是行事曆，不重複）
//   配套：心腦欄頭高度預算閘——矮牆收卡不爆 RenderFlex
//   附：HomeCalendarCard fill 版純 widget 鎖（注入 dataLoader 免碰活體 store）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/schedule_card.dart';
import 'package:bridge_app/services/now/now_wall_rules.dart';
import 'package:bridge_app/services/schedule_category.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';
import 'package:bridge_app/widgets/home/home_calendar_card.dart';

ScheduleCard _card(String id, String name, int hour, int minute) => ScheduleCard(
      id: id,
      name: name,
      rawSchedule: '$minute $hour * * *',
      humanSchedule: '$hour:$minute * * *',
      warmth: ScheduleWarmth.work,
      enabled: true,
    );

Future<Widget> themed(Widget child) async {
  final tierTheme = await loadDefaultTierTheme();
  return MaterialApp(
    theme: ThemeData(
      extensions: [tierTheme, BridgeDSColors.dark],
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final texts = List.generate(12, (i) => <String, dynamic>{
        'path': '/tmp/rc_note_$i.md',
        'ts': now - i * 3600000,
      });
  final images = List.generate(6, (i) => <String, dynamic>{
        'path': '/tmp/rc_img_$i.jpg',
        'ts': now - i * 86400000,
      });
  final dreamCards = List.generate(
      2,
      (i) => <String, String>{
            'conclusion': '夢境欄回歸測試第${i + 1}場夢',
            'decision': 'maintain',
            'createdAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String(),
          });
  final reflCards = [
    <String, String>{
      'conclusion': '安靜時刻回歸測試：今天有沒有把快當成對。',
      'decision': '',
      'createdAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String(),
    },
  ];
  final pends = [
    <String, String>{
      'label': '急迫感',
      'text': '一直在趕下一件事',
      'createdAtMs': (now - 86400000).toString(),
    },
  ];

  setUp(() {
    NowWallRules.instance.applyJson(
        {...NowWallRules.defaults, 'layoutMode': 'roomColumns'},
        notify: false);
  });

  /// 牆測試視窗（預設 800×600 會把 SizedBox(1600) 夾成 800——鐘擺欄
  /// 12% 配比縮到 ≈90px 不是實機情境；統一 1600×900 量真值）。
  void setWallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<Widget> wall({
    Size size = const Size(1600, 900),
    List<Map<String, String>> ds = const [],
    List<Map<String, String>> rs = const [],
    List<Map<String, String>> ps = const [],
    Widget Function()? calendar,
    List<Map<String, dynamic>> files = const [],
  }) {
    return themed(SizedBox(
      width: size.width,
      height: size.height,
      child: DesktopDominoWall(
        files: [...texts, ...images, ...files],
        imageCache: const {},
        textCache: const {},
        seedKey: 'rc|0',
        dreams: ds,
        reflections: rs,
        pendulums: ps,
        calendarBuilder: calendar,
      ),
    ));
  }

  /// 文字所在欄的左緣 x（同名多處時取第一個＝欄頭先於骨架磚渲染）。
  double leftOf(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text).first).dx;

  group('刀一：03 鐘擺欄整欄換行事曆', () {
    testWidgets('calendarBuilder 注入的 widget 出現在鐘擺欄頭正下方（同欄）', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await wall(calendar: () => const Text('假行事曆本體')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: '零佈局例外');
      expect(find.text('假行事曆本體'), findsOneWidget, reason: '行事曆已掛進鐘擺欄');
      final headRect = tester.getRect(find.text('鐘擺').first);
      final calRect = tester.getRect(find.text('假行事曆本體'));
      // 欄頭＝icon(15)+gap(5)+文字 → 行事曆貼欄左緣，比欄頭文字左 ~20
      expect(calRect.left, lessThanOrEqualTo(headRect.left + 1),
          reason: '行事曆與鐘擺欄頭同欄（貼欄左緣）');
      expect(headRect.left - calRect.left, lessThan(40),
          reason: '行事曆與欄頭同欄（差距僅 icon 寬）');
      expect(calRect.top, greaterThan(headRect.top), reason: '行事曆在欄頭下方');
      // 鐘擺欄頭下方不應再有磚體文字（整欄都是行事曆）
      expect(find.text('一直在趕下一件事'), findsNothing);
    });

    testWidgets('零料骨架分支——空池時鐘擺欄仍走行事曆（不靠 feed）', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await themed(SizedBox(
        width: 1600,
        height: 900,
        child: DesktopDominoWall(
          files: const [],
          imageCache: const {},
          textCache: const {},
          seedKey: 'rc|0',
          calendarBuilder: () => const Text('空池假行事曆'),
        ),
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: '空池零佈局例外');
      expect(find.text('空池假行事曆'), findsOneWidget,
          reason: '行事曆不靠 feed，空池仍出現');
    });

    testWidgets('預設 builder＝HomeCalendarCard(fill:true)——撐滿欄寬與欄體高', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await wall());
      await tester.pump(const Duration(milliseconds: 100));
      final cal = tester.widget<HomeCalendarCard>(find.byType(HomeCalendarCard));
      expect(cal.fill, isTrue, reason: '牆欄版行事曆必為 fill 版');
      final calRect = tester.getRect(find.byType(HomeCalendarCard));
      final headRect = tester.getRect(find.text('鐘擺').first);
      expect(calRect.width, greaterThan(headRect.width * 2),
          reason: '行事曆撐滿欄寬（非內容寬）');
      expect(calRect.height, greaterThan(300), reason: 'Expanded 吃滿欄體高度');
      expect(tester.takeException(), isNull);
    });
  });

  group('刀二：夢境欄卡＋反思卡歸 05 心腦欄頭', () {
    testWidgets('兩卡在心腦欄、各恰一張；門欄無夢境卡', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await wall(ds: dreamCards, rs: reflCards));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: '零佈局例外');
      expect(find.text('夢境欄'), findsOneWidget, reason: '夢境卡在牆上恰一張');
      expect(find.text('安靜時刻'), findsOneWidget, reason: '反思卡在牆上恰一張');
      expect(find.textContaining('夢境欄回歸測試'), findsOneWidget);
      expect(find.textContaining('安靜時刻回歸測試'), findsOneWidget);

      final mindX = leftOf(tester, '心腦');
      final doorX = leftOf(tester, '門');
      for (final t in const ['夢境欄', '安靜時刻']) {
        final x = leftOf(tester, t);
        // 夢境/反思卡落在心腦欄（相對判定：離心腦欄頭遠比離門欄頭近）
        expect((x - mindX).abs(), lessThan((x - doorX).abs()),
            reason: '$t 卡離心腦欄頭比離門欄頭近（已歸心腦）');
      }
      expect(tester.getTopLeft(find.text('夢境欄')).dy,
          greaterThan(tester.getTopLeft(find.text('心腦').first).dy),
          reason: '夢境卡在心腦欄頭下方');
    });

    testWidgets('矮牆高度預算閘——牆高不足時心腦欄頭收後加卡、零 overflow', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await wall(
        size: const Size(1600, 400),
        ds: dreamCards,
        rs: reflCards,
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: '矮牆零 overflow');
      expect(find.text('夢境欄'), findsOneWidget, reason: '先進的夢境卡保留');
      expect(find.text('安靜時刻'), findsNothing, reason: '矮牆收後加的反思卡');
    });
  });

  group('刀三：鐘擺走馬條除名', () {
    testWidgets('pendulums 傳入也不在鐘擺欄頭畫走馬條', (tester) async {
      setWallViewport(tester);
      await tester.pumpWidget(await wall(
          ps: pends, calendar: () => const Text('假行事曆本體')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('假行事曆本體'), findsOneWidget);
      expect(find.text('急迫感'), findsNothing,
          reason: '鐘擺欄頭走馬條已除名（行事曆不重複提醒）');
    });
  });

  testWidgets('三刀全開：素材齊傳——夢境恰一、反思恰一、零鐘擺條、行事曆在位', (tester) async {
    setWallViewport(tester);
    await tester.pumpWidget(await wall(
      ds: dreamCards,
      rs: reflCards,
      ps: pends,
      calendar: () => const Text('假行事曆本體'),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('夢境欄'), findsOneWidget);
    expect(find.text('安靜時刻'), findsOneWidget);
    expect(find.text('急迫感'), findsNothing);
    expect(find.text('假行事曆本體'), findsOneWidget);
  });

  group('HomeCalendarCard fill 版', () {
    testWidgets('fill 版：寬高吃滿父層、排程列 6 條＋N', (tester) async {
      // 測試視窗預設 800×600 會把 700 高的父層夾成 600——放大視窗量真值
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final base = DateTime(2026, 12, 29, 8, 0);
      final cards = [for (var i = 0; i < 8; i++) _card('c$i', '排程任務$i', 9 + i, i)];
      final events = [
        for (var i = 0; i < 8; i++)
          CalendarEvent(
            id: 'c$i',
            name: '排程任務$i',
            category: ScheduleCategory.other,
            todayTimes: [DateTime(2026, 12, 29, 9 + i, i)],
          ),
      ];
      await tester.pumpWidget(await themed(SizedBox(
        width: 220,
        height: 700,
        child: HomeCalendarCard(
          fill: true,
          nowOverride: base,
          dataLoader: () async => HomeCalendarData(events, cards),
        ),
      )));
      await tester.pump(); // 載入後 setState
      await tester.pump();
      expect(tester.takeException(), isNull);
      final cal = tester.getRect(find.byType(HomeCalendarCard));
      expect(cal.width, closeTo(220, 1), reason: 'fill 版寬吃滿父層 220');
      expect(cal.height, closeTo(700, 1), reason: 'fill 版高吃滿父層 700');
      expect(find.textContaining('排程任務'), findsNWidgets(6),
          reason: 'fill 版排程列 6 條');
      expect(find.text('＋2'), findsOneWidget);
    });

    testWidgets('側欄版（fill=false）：行為不變——寬 320、排程 2 條＋N、高不吃滿', (tester) async {
      final base = DateTime(2026, 12, 29, 8, 0);
      final cards = [for (var i = 0; i < 4; i++) _card('s$i', '側欄排程$i', 9 + i, i)];
      final events = [
        for (var i = 0; i < 4; i++)
          CalendarEvent(
            id: 's$i',
            name: '側欄排程$i',
            category: ScheduleCategory.other,
            todayTimes: [DateTime(2026, 12, 29, 9 + i, i)],
          ),
      ];
      await tester.pumpWidget(await themed(SizedBox(
        width: 400,
        height: 700,
        child: Align(
          alignment: Alignment.topLeft,
          child: HomeCalendarCard(
            nowOverride: base,
            dataLoader: () async => HomeCalendarData(events, cards),
          ),
        ),
      )));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      final cal = tester.getRect(find.byType(HomeCalendarCard));
      expect(cal.width, closeTo(320, 1), reason: '側欄版寬 320 不變');
      expect(cal.height, lessThan(700), reason: '側欄版高＝內容高，不吃滿');
      expect(find.textContaining('側欄排程'), findsNWidgets(2));
      expect(find.text('＋2'), findsOneWidget);
    });
  });
}
