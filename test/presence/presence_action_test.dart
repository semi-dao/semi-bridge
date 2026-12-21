// presence_action_test.dart
// [共視游標 Layer B 2026-12-18] 讓位規則＋操作帳本＋動作視覺時序測試：
// 1. 讓位：使用者實體滑鼠事件後 <300ms → dispatch 延後（delayed=true）；
//    >300ms → 直行（delayed=false）。
// 2. 讓位上限：使用者持續操作（時鐘推進仍 <300ms 每輪）→ 最多重試 3 次，
//    超過照做（dispatched=true, delayed=true, yieldRetries=3）。
// 3. 帳本：每筆 dispatch 落 jsonl（{ts,owner,tool,x,y,ok,delayed}，IOSink append）。
// 4. beginAction/endAction 時序：dispatch 期間 activeAgents 含 owner、
//    完成後清空（狀態燈須真值）。
// 5. typeGhost：30 字上限截斷＋2s 後 pruneExpiredGhosts 回收。
//
// ⚠️ 時鐘注入：presenceClockProvider（禁 pumpAndSettle——照 Layer A 模式）。
// ⚠️ 讓位等待：yieldWaitOverride 注入即時完成 Future（不真等 300ms——
//    時序由注入時鐘控制，物理等待只會拖慢測試）。
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/presence_action.dart';
import 'package:bridge_app/services/presence_store.dart';

void main() {
  // 純 test（非 testWidgets）也要有 GestureBinding——registerUserPointerRoute
  // 與 pointerRouter.route 都需要活體 binding。
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PresenceStore.instance.resetForTest();
    PresenceAction.instance.resetForTest();
    presenceClockProvider = DateTime.now;
    PresenceAction.instance.yieldWaitOverride = null;
  });

  tearDown(() {
    PresenceAction.instance.yieldWaitOverride = null;
    PresenceAction.instance.resetForTest();
    presenceClockProvider = DateTime.now;
  });

  // ── 讓位規則 ──────────────────────────────────────────

  test('LBB-1 無使用者事件 → 直行不讓位（delayed=false）', () async {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    var now = t0;
    presenceClockProvider = () => now;
    PresenceAction.instance.clock = () => now;

    var emitted = false;
    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(100, 200),
      owner: '小葵',
      emit: () async => emitted = true,
    );

    expect(result.delayed, isFalse, reason: '無使用者事件不應讓位');
    expect(result.yieldRetries, 0);
    expect(result.dispatched, isTrue);
    expect(emitted, isTrue);
    // 停駐記錄已建
    expect(PresenceStore.instance.agents.single.name, '小葵');
    expect(PresenceStore.instance.agents.single.x, 100);
  });

  test('LBB-2 使用者事件 100ms 前 → 讓位延後（delayed=true）', () async {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    var now = t0;
    presenceClockProvider = () => now;
    PresenceAction.instance.clock = () => now;

    // 模擬使用者實體滑鼠事件（100ms 前）——直接觸發 route 回調
    PresenceAction.instance.registerUserPointerRoute();
    GestureBinding.instance.pointerRouter.route(
      PointerHoverEvent(
        pointer: 5, // 非合成 pid（5 < 991000）
        position: const Offset(50, 60),
        kind: PointerDeviceKind.mouse,
      ),
    );
    // ⚠️ route 記錄時刻＝clock()＝t0；把 now 推 100ms → 距今 100ms <300ms
    now = t0.add(const Duration(milliseconds: 100));

    var waited = 0;
    PresenceAction.instance.yieldWaitOverride = (d) async {
      waited++;
      expect(d, const Duration(milliseconds: 300));
      // 等待後使用者靜止：推時間超過讓位窗（100+300=400ms 前）
      now = now.add(const Duration(milliseconds: 400));
    };

    var emitted = false;
    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(100, 200),
      owner: '小葵',
      emit: () async => emitted = true,
    );

    expect(waited, 1, reason: '應讓位等待一次');
    expect(result.delayed, isTrue);
    expect(result.yieldRetries, 1);
    expect(result.dispatched, isTrue);
    expect(emitted, isTrue, reason: '讓位後照常派發');
  });

  test('LBB-3 使用者事件 400ms 前（>300ms）→ 直行不讓位', () async {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    var now = t0;
    presenceClockProvider = () => now;
    PresenceAction.instance.clock = () => now;

    PresenceAction.instance.registerUserPointerRoute();
    GestureBinding.instance.pointerRouter.route(
      PointerHoverEvent(
        pointer: 5,
        position: const Offset(50, 60),
        kind: PointerDeviceKind.mouse,
      ),
    );
    now = t0.add(const Duration(milliseconds: 400)); // >300ms

    var waited = 0;
    PresenceAction.instance.yieldWaitOverride = (d) async => waited++;

    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(1, 1),
      owner: '小葵',
      emit: () async {},
    );

    expect(waited, 0, reason: '>300ms 不應等待');
    expect(result.delayed, isFalse);
  });

  test('LBB-4 使用者持續操作 → 讓位上限 3 次，超過照做', () async {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    var now = t0;
    presenceClockProvider = () => now;
    PresenceAction.instance.clock = () => now;

    PresenceAction.instance.registerUserPointerRoute();
    GestureBinding.instance.pointerRouter.route(
      PointerHoverEvent(
        pointer: 5,
        position: const Offset(50, 60),
        kind: PointerDeviceKind.mouse,
      ),
    );
    // 使用者持續滑：每次等待後都再推進 100ms（仍 <300ms 窗內）＋再記一次事件
    var waited = 0;
    PresenceAction.instance.yieldWaitOverride = (d) async {
      waited++;
      // 使用者繼續動——時鐘推 100ms（<300ms）＋新 hover 事件刷新記錄
      now = now.add(const Duration(milliseconds: 100));
      GestureBinding.instance.pointerRouter.route(
        PointerHoverEvent(
          pointer: 5,
          position: Offset(50 + waited.toDouble(), 60),
          kind: PointerDeviceKind.mouse,
        ),
      );
    };

    var emitted = false;
    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(100, 200),
      owner: '小葵',
      emit: () async => emitted = true,
    );

    expect(waited, 3, reason: '讓位重試上限＝3 次');
    expect(result.yieldRetries, 3);
    expect(result.delayed, isTrue);
    expect(result.dispatched, isTrue, reason: '上限後照做（案卷風險對策）');
    expect(emitted, isTrue);
  });

  // ── beginAction/endAction 時序（狀態燈須真值） ──────────

  test('LBB-5 dispatch 期間 activeAgents 亮、完成即滅', () async {
    presenceClockProvider = DateTime.now;
    PresenceAction.instance.clock = DateTime.now;
    var duringDispatch = false;

    await PresenceAction.instance.dispatchAgentPointer(
      const Offset(80, 90),
      owner: '小葵',
      emit: () async {
        duringDispatch = PresenceStore.instance.isActing('小葵');
      },
    );

    expect(duringDispatch, isTrue, reason: 'emit 執行中＝操作中（狀態點亮）');
    expect(PresenceStore.instance.isActing('小葵'), isFalse,
        reason: 'dispatch 完成＝操作結束（點滅）');
  });

  test('LBB-6 emit 拋錯 → endAction 照收（點必滅）＋帳本記 ok:false', () async {
    presenceClockProvider = DateTime.now;
    PresenceAction.instance.clock = DateTime.now;

    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(80, 90),
      owner: '小葵',
      emit: () async => throw StateError('派發炸了'),
    );

    expect(result.dispatched, isFalse);
    expect(PresenceStore.instance.isActing('小葵'), isFalse);
    // 帳本也會有一筆 ok:false（下面 LBB-7 讀檔驗）
  });

  // ── 操作帳本（jsonl append） ──────────────────────────

  test('LBB-7 帳本 append——兩筆 dispatch 兩行 jsonl，欄位對帳', () async {
    presenceClockProvider = DateTime.now;
    PresenceAction.instance.clock = DateTime.now;
    // 每個測試獨立暫存目錄（不污染真實 appSupport，也不殘留給下個測試）
    final dir =
        Directory.systemTemp.createTempSync('presence_ledger_test_');
    PresenceAction.instance.debugLedgerDirectory = dir;
    addTearDown(() {
      PresenceAction.instance.debugLedgerDirectory = null;
      dir.deleteSync(recursive: true);
    });

    await PresenceAction.instance.dispatchAgentPointer(
      const Offset(120, 240),
      owner: '小葵',
      tool: 'app_tap',
      emit: () async {},
    );
    await PresenceAction.instance.dispatchAgentPointer(
      const Offset(10, 20),
      owner: '小葵',
      tool: 'app_tap',
      emit: () async => throw StateError('炸'),
    );

    final entries = await PresenceAction.instance.debugReadLedger();
    expect(entries, hasLength(2), reason: '兩筆 dispatch＝兩行 jsonl');

    final e1 = entries[0];
    expect(e1['owner'], '小葵');
    expect(e1['tool'], 'app_tap');
    expect(e1['x'], 120);
    expect(e1['y'], 240);
    expect(e1['ok'], isTrue);
    expect(e1['delayed'], isFalse);
    expect(e1['ts'], isA<String>());

    final e2 = entries[1];
    expect(e2['ok'], isFalse, reason: 'emit 拋錯 → 帳本記 ok:false');
    expect(e2.containsKey('error'), isTrue);
  });

  test('LBB-8 帳本寫入失敗不擋主流程（fail-open）', () async {
    presenceClockProvider = DateTime.now;
    PresenceAction.instance.clock = DateTime.now;
    // 注入一個必失敗路徑：目錄路徑指向一個「檔案」位置（createSync 必炸）
    final tmp = Directory.systemTemp.createTempSync('presence_failopen_');
    final notADir = File('${tmp.path}/iam_a_file');
    notADir.writeAsStringSync('block');
    PresenceAction.instance.debugLedgerDirectory = Directory(notADir.path);
    addTearDown(() {
      PresenceAction.instance.debugLedgerDirectory = null;
      tmp.deleteSync(recursive: true);
    });

    var emitted = false;
    final result = await PresenceAction.instance.dispatchAgentPointer(
      const Offset(1, 1),
      owner: '小葵',
      emit: () async => emitted = true,
    );

    expect(emitted, isTrue, reason: '主流程照走');
    expect(result.dispatched, isTrue);
    expect(PresenceStore.instance.isActing('小葵'), isFalse);
  });

  // ── typeGhost（打字幽靈） ─────────────────────────────

  test('LBB-9 typeGhost——30 字上限截斷＋2s 後回收', () {
    final t0 = DateTime(2026, 12, 18, 12, 0, 0);
    var now = t0;
    presenceClockProvider = () => now;

    PresenceStore.instance.parkAgent('小葵', 100, 100);
    PresenceStore.instance.typeGhost('小葵', 'a' * 45);
    expect(PresenceStore.instance.typeGhosts.single.ghost.text.length, 30,
        reason: '45 字截斷為 30 字');

    // 2 秒內還在
    now = t0.add(const Duration(milliseconds: 1900));
    PresenceStore.instance.pruneExpiredGhosts();
    expect(PresenceStore.instance.typeGhosts, isNotEmpty);

    // 2 秒後回收
    now = t0.add(const Duration(milliseconds: 2100));
    PresenceStore.instance.pruneExpiredGhosts();
    expect(PresenceStore.instance.typeGhosts, isEmpty);
  });

  test('LBB-10 typeGhost——空字/空白不記', () {
    PresenceStore.instance.parkAgent('小葵', 100, 100);
    PresenceStore.instance.typeGhost('小葵', '   ');
    expect(PresenceStore.instance.typeGhosts, isEmpty);
  });
}
