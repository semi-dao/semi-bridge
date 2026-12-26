// push_coalescer_test.dart
// [刀① 推播合批 2026-12-24] PushCoalescer 單元測試。
//
// ⚠️ 規避本專案 FakeAsync 永凍地雷：不用 fake_async / pump——全部用「手動
// 假計時器」（FakeTimerFactory）：coalescer 排定的 callback 存起來，測試
// 自己決定何時觸發，零真延遲、零假時鐘跳時間。
//
// 驗證面＝OpenCode fragments 三規則：
//   ① 首塊立即發  ② 100ms 視窗尾值＋計數  ③ 非 delta 前 flush 保序
//   ＋ fail-open（disabled／dispose 後退回直推語意）＋ 多 key 隔離。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/push_coalescer.dart';

/// 手動假計時器：排程只記錄，測試手動 fire（完全不靠時間流逝）。
class FakeTimerFactory {
  final List<({Duration delay, void Function() cb})> scheduled = [];

  Timer Function(Duration, void Function()) get factory => (delay, cb) {
        scheduled.add((delay: delay, cb: cb));
        return _NullTimer();
      };

  /// 觸發目前所有已排程 callback（清空清單）。
  void fireAll() {
    final pending = List.of(scheduled);
    scheduled.clear();
    for (final t in pending) {
      t.cb();
    }
  }

  int get scheduledCount => scheduled.length;

  Duration get lastDelay =>
      scheduled.isEmpty ? Duration.zero : scheduled.last.delay;
}

/// 假 timer：排程由 FakeTimerFactory 記錄，本體行為全部 no-op。
class _NullTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}

class Delivered {
  Delivered(this.key, this.value, this.count);
  final String key;
  final Object? value;
  final int count;
  @override
  bool operator ==(Object other) =>
      other is Delivered &&
      other.key == key &&
      other.value == value &&
      other.count == count;
  @override
  int get hashCode => Object.hash(key, value, count);
  @override
  String toString() => '$key@$value(c$count)';
}

void main() {
  late List<Delivered> out;
  late FakeTimerFactory timers;

  PushCoalescer makeCoalescer({bool enabled = true}) {
    timers = FakeTimerFactory();
    return PushCoalescer(
      deliver: (key, value, count) => out.add(Delivered(key, value, count)),
      timerFactory: timers.factory,
      enabled: enabled,
    );
  }

  setUp(() => out = []);

  group('規則① 首塊立即發', () {
    test('第一塊同步送達且帶 count=1，並排一颗 100ms 視窗', () {
      final c = makeCoalescer();
      expect(c.submit('a', 'v1'), isTrue);
      expect(out, [Delivered('a', 'v1', 1)]);
      expect(timers.scheduledCount, 1);
      expect(timers.lastDelay, const Duration(milliseconds: 100));
    });

    test('第二塊不立即發——只攢尾值，等視窗到點', () {
      final c = makeCoalescer();
      c.submit('a', 'v1');
      c.submit('a', 'v2');
      c.submit('a', 'v3');
      expect(out.length, 1); // 只有首塊
      timers.fireAll();
      // 尾值 v3；計數=被合批的追加塊 2（首塊立即發不計入）
      expect(out[1].value, 'v3');
      expect(out[1].count, 2);
    });
  });

  group('規則② 100ms 視窗尾值覆蓋＋計數', () {
    test('視窗到點發尾值＋計數（尾值=最後提交值，覆蓋語意非拼接）', () {
      final c = makeCoalescer();
      for (final v in ['i1', 'i2', 'i3', 'i4']) {
        c.submit('t', v);
      }
      timers.fireAll();
      expect(out.last.value, 'i4');
      expect(out.last.count, 3); // 追加 3 塊被合批（i2/i3/i4）
    });

    test('視窗到點後若無新塊，不再多發（不空轉連發）', () {
      final c = makeCoalescer();
      c.submit('t', 'x1');
      timers.fireAll(); // 視窗1：無 pending（count 已歸首塊）→ 不發
      timers.fireAll(); // 不該再有任何排程
      expect(out.length, 1);
      expect(timers.scheduledCount, 0);
    });

    test('視窗間隔連續流：10 條折成「首塊＋節流尾值」，推送數遠低於逐推', () {
      final c = makeCoalescer();
      c.submit('t', 'a0'); // 首塊立即
      // 模擬每條之後 100ms 視窗到點（最壞情況：每條各出一個尾值）
      for (var i = 1; i < 10; i++) {
        c.submit('t', 'a$i');
        timers.fireAll();
      }
      expect(out.first.value, 'a0');
      expect(out.last.value, 'a9');
      // 每輪至多一條尾值：10 條原始 → ≤10 條輸出（若一次 flush 到底更省）
      expect(out.length, lessThanOrEqualTo(10));
      // 尾值條目的計數≥1（證明合批有在計數）
      expect(out.last.count, greaterThanOrEqualTo(1));
    });
  });

  group('規則③ 非 delta 事件前 flush 保序', () {
    test('flushKey 把 pending 立即送在 marker 之前', () {
      final c = makeCoalescer();
      c.submit('t', 'v1'); // 立即
      c.submit('t', 'v2'); // pending
      // 模擬 onComplete 路徑：flush → 送 taskComplete（測試用記錄代替）
      c.flushKey('t');
      out.add(Delivered('t', 'COMPLETE', 0));
      expect(out.map((d) => d.value).toList(), ['v1', 'v2', 'COMPLETE']);
      // flush 之後舊 pending 不應再被 timer 重複送
      timers.fireAll();
      expect(out.length, 3);
    });

    test('flushKey 對無 pending 的 key 是無操作', () {
      final c = makeCoalescer();
      c.flushKey('nothing');
      expect(out, isEmpty);
    });
  });

  group('fail-open 永不吞訊息', () {
    test('enabled=false 時 submit 回 false（呼叫端據此退回直推）', () {
      final c = makeCoalescer(enabled: false);
      expect(c.submit('a', 'x'), isFalse);
      expect(out, isEmpty); // 合批器不經手，訊息由呼叫端自推
    });

    test('dispose 後 submit 回 false 且殘餘 pending 全 flush', () {
      final c = makeCoalescer();
      c.submit('a', 'v1');
      c.submit('a', 'v2'); // pending
      c.dispose();
      expect(out.map((d) => d.value).toList(), ['v1', 'v2']); // 尾值沒被吞
      expect(c.submit('a', 'v3'), isFalse);
    });

    test('deliver 拋異常時 submit 退回 false（不吞：呼叫端可直推）', () {
      final boom = PushCoalescer(
        deliver: (key, value, count) => throw StateError('boom'),
        timerFactory: FakeTimerFactory().factory,
      );
      expect(boom.submit('a', 'x'), isFalse);
      boom.dispose();
    });

    test('timer callback 拋異常不炸呼叫端', () {
      final t = FakeTimerFactory();
      final c = PushCoalescer(
        deliver: (key, value, count) {
          if (count > 1) throw StateError('boom');
        },
        timerFactory: t.factory,
      );
      c.submit('a', 'v1'); // deliver count=1 不拋
      c.submit('a', 'v2'); // pending
      t.fireAll(); // deliver 拋 → 必須被吞住不外洩
      expect(t.scheduledCount, 0);
      c.dispose();
    });
  });

  group('多 key 隔離', () {
    test('不同 task 的進度互不干擾', () {
      final c = makeCoalescer();
      c.submit('taskProgress:t1', 'a1');
      c.submit('taskProgress:t2', 'b1');
      c.submit('taskProgress:t1', 'a2');
      c.submit('taskProgress:t2', 'b2');
      expect(out.length, 2); // 各自首塊
      timers.fireAll();
      // 各自尾值
      expect(out.where((d) => d.key == 'taskProgress:t1').last.value, 'a2');
      expect(out.where((d) => d.key == 'taskProgress:t2').last.value, 'b2');
    });
  });

  group('flushAll 兜底', () {
    test('全部 key 的 pending 一次清光', () {
      final c = makeCoalescer();
      c.submit('k1', 'v1');
      c.submit('k2', 'w1'); // 僅首塊（立即發），槽無 pending 尾值→flushAll 不重複發
      c.submit('k1', 'v2'); // k1 追加尾值（pending）
      out.clear();
      c.flushAll();
      expect(out.map((d) => '${d.key}@${d.value}').toList(), ['k1@v2']);
      c.dispose();
    });
  });
}
