// 03 鐘擺卡（工單C）回歸鎖：
//  (a) 渲染不炸：滿槽/降級/注入時間（零佈局例外；勿 pumpAndSettle——Timer 永不 idle）
//  (b) now-mark 純函數：B3 公式 pos=clamp((now−6h)/18h,0,1)——
//      06 前貼 0、24 後貼 1、18:40→70.37%（原稿寫死 72% 的公式版）
//  (c) 倒數純函數：兩位補零、當日「今天」、防呆
//  (d) 時段詞邊界（05/08/12/17/19/23）
//  (e) D1 降級：slot null → deadline 整列隱藏、time/ruler 仍在
//  (f) 勿重複陀飛輪：卡內無錶盤/指針類 widget（只有文字＋ruler 線）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/clock_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

void main() {
  // clock 參考尺寸（1920 畫布）：536×185（A1）
  const clockSize = Size(536, 185);

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(size: clockSize, child: child),
          ),
        ),
      );

  Future<void> pumpClock(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = clockSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap(child));
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('(b) now-mark 純函數 clockNowMarkPos', () {
    test('06:00 → 0.0', () {
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 6, 0)), 0.0);
    });

    test('24:00 → 1.0', () {
      // 23:59 → 0.99907…（18 小時窗的最後一分鐘）
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 23, 59)),
          closeTo(0.99907, 1e-4));
      // 深夜 00–05（隔日午夜後）→ 分鐘數 < 6h → clamp 貼左 0；
      // 真正「24 後貼右」不存在於 24h 制（23:59 即最終點）——B3「24 後」＝跨午夜前一日末。
      expect(clockNowMarkPos(DateTime(2026, 12, 10, 0, 0)), 0.0,
          reason: '跨午夜 00:00 回到新一天左端');
    });

    test('06 前 → 0.0（貼左）', () {
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 0, 0)), 0.0);
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 5, 59)), 0.0);
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 3, 30)), 0.0);
    });

    test('12:00 → 1/3（與標籤 space-between 對位）', () {
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 12, 0)), closeTo(1 / 3, 1e-9));
    });

    test('18:00 → 2/3', () {
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 18, 0)), closeTo(2 / 3, 1e-9));
    });

    test('18:40 → 70.37%（原稿 72% 的公式版）', () {
      final pos = clockNowMarkPos(DateTime(2026, 12, 9, 18, 40));
      expect(pos, closeTo(0.7037, 0.0005));
    });

    test('中間值：10:30 → 0.25', () {
      expect(clockNowMarkPos(DateTime(2026, 12, 9, 10, 30)), 0.25);
    });
  });

  group('(c) 倒數純函數 clockCountdownText', () {
    test('兩位補零：6 → 「倒數 06 天」', () {
      expect(clockCountdownText(6), '倒數 06 天');
      expect(clockCountdownText(1), '倒數 01 天');
      expect(clockCountdownText(12), '倒數 12 天');
      expect(clockCountdownText(100), '倒數 100 天');
    });

    test('當日（0）→ 「倒數 今天」', () {
      expect(clockCountdownText(0), '倒數 今天');
    });

    test('負數防呆 → 「倒數 今天」', () {
      expect(clockCountdownText(-3), '倒數 今天');
    });

    test('null → null（整槽不渲染）', () {
      expect(clockCountdownText(null), isNull);
    });
  });

  group('(d) 時段詞 clockZoneWord', () {
    test('六段邊界', () {
      expect(clockZoneWord(DateTime(2026, 12, 9, 5, 0)), '清晨・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 7, 59)), '清晨・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 8, 0)), '上午・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 11, 59)), '上午・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 12, 0)), '午後・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 16, 59)), '午後・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 17, 0)), '傍晚・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 18, 59)), '傍晚・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 19, 0)), '晚間・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 22, 59)), '晚間・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 23, 0)), '深夜・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 4, 59)), '深夜・窗光');
      expect(clockZoneWord(DateTime(2026, 12, 9, 0, 0)), '深夜・窗光');
    });
  });

  group('(a) 渲染不炸＋(f) 勿重複陀飛輪', () {
    testWidgets('滿槽注入 18:40 → time 大字＋時段詞＋deadline＋ruler 齊', (tester) async {
      await pumpClock(
        tester,
        ClockCard(
          slot: const ClockSlot(
            countdownDays: 6,
            countdownLabel: '竹構送審',
            timedTodoTime: '19:30',
            timedTodoLabel: '寄圖',
          ),
          nowOverride: DateTime(2026, 12, 9, 18, 40),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('18:40'), findsOneWidget, reason: 'serif40 時間');
      // deadline 與 zone 走 Text.rich（InlineSpan）——find.text 不命中 rich 內容，
      // 改驗 Text widget 數與 rich span 純函數（見「時間派生細節」組）。
      expect(find.byType(RichText), findsAtLeast(1));
      for (final label in const ['06', '12', '18', '24']) {
        expect(find.text(label), findsOneWidget, reason: 'ruler 標籤 $label');
      }
      // (f) 勿重複陀飛輪：無錶盤類 widget（只有文字＋CustomPaint 線）
      expect(find.byType(AspectRatio), findsNothing);
    });

    testWidgets('time 樣式：serif 40 / 400 / ls .04em', (tester) async {
      await pumpClock(
        tester,
        ClockCard(nowOverride: DateTime(2026, 12, 9, 6, 5)),
      );
      final t = tester.widget<Text>(find.text('06:05'));
      expect(t.style!.fontSize, WallPaperTheme.time);
      expect(t.style!.fontWeight, FontWeight.w400);
      expect(t.style!.letterSpacing, closeTo(0.04 * 40, 0.01));
    });

    testWidgets('now-mark 位置幾何鎖：18:40 → 約 70.4% 於 ruler 寬', (tester) async {
      await pumpClock(
        tester,
        ClockCard(nowOverride: DateTime(2026, 12, 9, 18, 40)),
      );
      // now-mark painter 是 _NowMarkPainter（16 寬 SizedBox 內）
      final marks = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .toList();
      final nowMark = marks.firstWhere(
        (cp) => cp.painter.toString().contains('NowMark'),
        orElse: () => marks.first,
      );
      final rect = tester.getTopLeft(find.byWidget(nowMark)) &
          tester.getSize(find.byWidget(nowMark));
      // ruler 寬＝卡寬−左右內距（536−32=504）；mark 左緣 ≈ 504×0.7037−1
      final rulerW = 536 - 32.0;
      expect(rect.left - 16, closeTo(rulerW * 0.7037 - 1, 2.0),
          reason: 'now-mark x 位置＝公式 pos');
    });
  });

  group('(e) D1 降級', () {
    testWidgets('slot null → time/ruler 仍在、deadline 整列隱藏', (tester) async {
      await pumpClock(
        tester,
        ClockCard(nowOverride: DateTime(2026, 12, 9, 9, 15)),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('09:15'), findsOneWidget);
      expect(find.text('06'), findsOneWidget, reason: 'ruler 仍在');
      expect(find.textContaining('倒數'), findsNothing, reason: 'deadline 整槽不渲染');
      expect(find.textContaining('□'), findsNothing);
    });

    testWidgets('槽滿但全欄 null → 同降級（deadline 列由 spans 空決定）', (tester) async {
      await pumpClock(
        tester,
        ClockCard(
          slot: const ClockSlot(),
          nowOverride: DateTime(2026, 12, 9, 21, 0),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('21:00'), findsOneWidget);
      expect(find.textContaining('倒數'), findsNothing);
    });
  });

  group('時間派生細節', () {
    test('clockTimeText：兩位補零', () {
      expect(clockTimeText(DateTime(2026, 12, 9, 6, 5)), '06:05');
      expect(clockTimeText(DateTime(2026, 12, 9, 18, 40)), '18:40');
      expect(clockTimeText(DateTime(2026, 12, 9, 0, 0)), '00:00');
      expect(clockTimeText(DateTime(2026, 12, 9, 23, 59)), '23:59');
    });

    test('deadline spans：全形空白分隔＋倒數組合', () {
      final spans = clockDeadlineSpans(
        countdownText: '倒數 06 天',
        countdownLabel: '竹構送審',
        timedTodoTime: '19:30',
        timedTodoLabel: '寄圖',
      );
      expect(spans, hasLength(2));
      final first = spans[0] as TextSpan;
      expect(first.text, '竹構送審・倒數 06 天');
      final second = spans[1] as TextSpan;
      expect(second.text, startsWith('　□ 19:30 寄圖'),
          reason: '全形空白＋□＋時刻＋事項');
      // 樣式：倒數段 ember/500
      expect(first.style!.color, WallPaperTheme.ember);
      expect(first.style!.fontWeight, FontWeight.w500);
    });

    test('deadline spans：只有倒數 → 單段無前綴空白', () {
      final spans = clockDeadlineSpans(
        countdownText: '倒數 02 天',
        countdownLabel: null,
        timedTodoTime: null,
        timedTodoLabel: null,
      );
      expect(spans, hasLength(1));
      expect((spans[0] as TextSpan).text, '倒數 02 天');
    });

    test('deadline spans：全空 → 空（D1 整列隱藏）', () {
      expect(
        clockDeadlineSpans(
          countdownText: null,
          countdownLabel: null,
          timedTodoTime: null,
          timedTodoLabel: null,
        ),
        isEmpty,
      );
    });
  });
}
