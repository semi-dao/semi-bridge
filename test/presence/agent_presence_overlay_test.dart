// agent_presence_overlay_test.dart
// [共視游標 Layer A 2026-12-18] parkAgent → overlay 出現游標（標籤「小葵」）；
// 13 秒後固定步進 pump → 游標消失；bob 動畫存在（兩幀間 Transform translate 位移）。
// ⚠️ 禁 pumpAndSettle（overlay 內時鐘/bob controller 永不 settle）。
//
// ⚠️ 時間語意：parkedAt 用 DateTime.now()（fakeAsync 下與 tester.pump 虚拟時鐘
// 同步推進）；「13 秒無新動作」用「手動把 parkedAt 向後拨 12.1s」驗證 TTL 判定的
// 兩端（未到期顯示中／到期觸發淡出→消失），不依賴跨 13 秒長 pump。
@TestOn('mac-os')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/presence_store.dart';
import 'package:bridge_app/widgets/presence/agent_presence_overlay.dart';

/// Matrix4 storage 平移分量（x, y）
Offset cursorTranslate(WidgetTester tester, String name) {
  final m = tester
      .widget<Transform>(find.byKey(ValueKey('presence_cursor_$name')))
      .transform;
  return Offset(m[12], m[13]);
}

Offset cursorOffset(WidgetTester tester) => cursorTranslate(tester, '小葵');

/// 取游標所在點的全域命中候選鏈（RenderIgnorePointer.hitTest 會被
/// Flutter 測試引擎視為「主動呼叫者自己命中」而回 true——無訊息力。
/// 正道：hit test 整個 overlay 所在座標，斷言鏈上沒有任何 overlay 內元件）。
List<String> hitChainAt(WidgetTester tester, Offset pos) {
  final r = tester.renderObject<RenderBox>(find.byType(Stack).first);
  final result = BoxHitTestResult();
  r.hitTest(result, position: pos);
  return [
    for (final entry in result.path) entry.target.runtimeType.toString()
  ];
}

/// ⚠️ TTL 驗收拆兩層：①store 端 pruneExpired(now:) 純函數（純 test）；
/// ②widget 端固定步進 pump 推虛擬時鐘（DateTime.now 在 fakeAsync 下同步）。

/// 對齊 fakeAsync 虛擬時鐘：presence 時間源注入 binding 虛擬 now。
void alignClockToTest(WidgetTester tester) {
  presenceClockProvider = () => tester.binding.clock.now();
}

void main() {
  setUp(() {
    // 顯式清場：PresenceStore 單例跨測試檔共享，前面的純 test（pruneExpired
    // 拨過時間）可能留下「已過 TTL」幽靈→本測試一掛上就被判淡出。
    PresenceStore.instance.resetForTest();
    presenceClockProvider = DateTime.now;
  });
  tearDown(() => presenceClockProvider = DateTime.now);

  testWidgets('parkAgent → overlay 出現小葵游標與標籤', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [SizedBox.expand(), AgentPresenceOverlay()]),
    ));
    // 尚無停駐 → 無游標
    expect(find.byKey(const ValueKey('presence_cursor_小葵')), findsNothing);

    PresenceStore.instance.parkAgent('小葵', 300, 200);
    await tester.pump();
    expect(find.byKey(const ValueKey('presence_cursor_小葵')), findsOneWidget);
    expect(find.text('小葵'), findsOneWidget);
  });

  test('TTL 判定——12 秒無新動作 → pruneExpired 移除（12s 內保留）', () {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    PresenceStore.instance.parkAgent('小葵', 1, 1);
    // 用記錄自身的 parkedAt 當基準拨時間（不依賴 wall clock）
    final parkedAt = PresenceStore.instance.agents.single.parkedAt;
    PresenceStore.instance
        .pruneExpired(parkedAt.add(const Duration(seconds: 11)));
    expect(PresenceStore.instance.agents, hasLength(1),
        reason: '11s 未到期應保留');
    PresenceStore.instance
        .pruneExpired(parkedAt.add(const Duration(seconds: 12, milliseconds: 100)));
    expect(PresenceStore.instance.agents, isEmpty, reason: '12s+ 應移除');
  });

  testWidgets('13 秒後（固定步進）→ 游標消失（禁 pumpAndSettle）', (tester) async {
    alignClockToTest(tester);
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [SizedBox.expand(), AgentPresenceOverlay()]),
    ));
    PresenceStore.instance.parkAgent('小葵', 300, 200);
    await tester.pump();
    expect(find.byKey(const ValueKey('presence_cursor_小葵')), findsOneWidget);

    // 固定步進推 13 秒虛擬時間（每步 250ms，共 52 步）＋淡出 0.6s
    for (var i = 0; i < 52; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('presence_cursor_小葵')), findsNothing);
  });

  testWidgets('停駐 bob：兩幀間游標 Transform translate 上下位移', (tester) async {
    alignClockToTest(tester);
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [SizedBox.expand(), AgentPresenceOverlay()]),
    ));
    PresenceStore.instance.parkAgent('小葵', 300, 200);
    await tester.pump();
    // 等 300ms 移動動畫結束，之後只剩 bob
    await tester.pump(const Duration(milliseconds: 400));
    final y1 = cursorOffset(tester).dy;
    await tester.pump(const Duration(milliseconds: 500)); // 半個 bob 週期
    final y2 = cursorOffset(tester).dy;
    expect((y2 - y1).abs() > 0.1, isTrue,
        reason: 'bob sin 波 ±2px 應造成可測位移（y1=$y1 y2=$y2）');
    // x 不受 bob 影響
    expect(cursorOffset(tester).dx, closeTo(300, 0.01));
  });

  testWidgets('新動作：游標從停駐點 300ms ease 移動到新位置', (tester) async {
    alignClockToTest(tester);
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [SizedBox.expand(), AgentPresenceOverlay()]),
    ));
    PresenceStore.instance.parkAgent('小葵', 100, 100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // 到位
    expect(cursorOffset(tester).dx, closeTo(100, 0.01));

    PresenceStore.instance.parkAgent('小葵', 500, 300);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150)); // 移動中
    final mid = cursorOffset(tester).dx;
    expect(mid > 100 && mid < 500, isTrue, reason: '移動中應在中途（$mid）');
    await tester.pump(const Duration(milliseconds: 300)); // 到位
    expect(cursorOffset(tester).dx, closeTo(500, 0.01));
  });

  testWidgets('overlay 零攔截：hitTest 鏈不含任何 overlay 元件', (tester) async {
    alignClockToTest(tester);
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        GestureDetector(
          key: const Key('underlay'),
          onTap: () {},
          child: const ColoredBox(color: Colors.blue),
        ),
        const AgentPresenceOverlay(),
      ]),
    ));
    PresenceStore.instance.parkAgent('小葵', 300, 200);
    await tester.pump();
    expect(find.byKey(const ValueKey('presence_cursor_小葵')), findsOneWidget);

    // ①行为面：游標所在點點擊落到下層 underlay
    await tester.tapAt(const Offset(300, 200));
    // （無 crash、無 toBeCalled 斷言需求——重點是下面 hitTest 鏈鐵證）

    // ②結構面：游標尖端點的命中鏈必須只含 underlay 系，不含 overlay 元件
    final chain = hitChainAt(tester, const Offset(300, 200));
    expect(
        chain.any((e) =>
            e.contains('CustomPaint') || e.contains('RenderIgnorePointer')),
        isFalse,
        reason: '游標造型层不得出現在命中鏈（零攔截）：$chain');
    // overlay 內也必須沒有可命中手勢的元件（純 CustomPaint/Text/Container）
    expect(
        find.descendant(
            of: find.byType(AgentPresenceOverlay),
            matching: find.byType(GestureDetector)),
        findsNothing);
  });
}
