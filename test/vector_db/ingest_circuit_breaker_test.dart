// ingest_circuit_breaker_test.dart
// [小葵 2026-10-31 熔斷器] 刀三測試——索引熔斷器兩道閘
//
// 鐵則：絕不碰真庫——測試 DB 走 BrainDatabase.setCustomDbDirectory(tmp)
// ＋initialize()（既有 fallback 設計：自訂路徑 DB 存在且 size>0 才用，
// 所以先建 0-byte 檔再 initialize 會在 tmp 開新庫）。
// 覆蓋：
// - 熔斷器狀態機（trip/open/reset）
// - 限額預設值（DB 未初始化 → fail-safe 用預設）
// - 事件流（白話繁中）
// 閘 A 的 fullScan 整合層（種 12k 檔案真掃描）與閘 B 的 DB pending 整合
// 留給 Blue 實機驗收（計劃卡「模擬暴衝」項）——那才是終極回歸測試。
//
// [小葵 2026-12-10 星系治理二期 刀三/毒根] 新增回歸鎖：
// - 半開冷卻：熔斷 30 分鐘到期 → isRootOpen=false（半開放行試探）
// - 半開失敗 3 次鎖死（isRootLocked；自動退熔停用）
// - markScanSuccess 半開成功 → 銷熔斷
// - 毒根 degraded：EINTR 3 輪降級、isRootDegraded 30 分鐘、成功復原
// - 毒根不連坐：其他根 isRootDegraded=false
// - resetCircuits 真入口：清毒根+熔斷（UI 按鈕/MCP 同效）
// - hasOpenState UI 掛牌契約

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/ingest_circuit_breaker.dart';

void main() {
  test('熔斷器單例基本狀態機', () {
    final cb = IngestCircuitBreaker.instance;
    cb.resetForTest();

    expect(cb.isRootOpen('/tmp/fake-root'), isFalse);
    expect(cb.embedCircuitOpen, isFalse);

    cb.tripScan('/tmp/fake-root', 12347);
    expect(cb.isRootOpen('/tmp/fake-root'), isTrue);
    expect(cb.openRoots, contains('/tmp/fake-root'));

    cb.tripEmbed(6000);
    expect(cb.embedCircuitOpen, isTrue);

    cb.resetCircuits();
    expect(cb.isRootOpen('/tmp/fake-root'), isFalse);
    expect(cb.embedCircuitOpen, isFalse);
  });

  test('限額預設值', () {
    final cb = IngestCircuitBreaker.instance;
    cb.resetForTest();
    cb.loadLimits();
    expect(cb.limits.scanMaxRecords, 10000);
    expect(cb.limits.embedMaxPending, 5000);
  });

  test('事件流有出貨（白話繁中）', () async {
    final cb = IngestCircuitBreaker.instance;
    cb.resetForTest();
    final events = <String>[];
    final sub = cb.events.listen(events.add);
    cb.tripEmbed(6000);
    await Future<void>.delayed(Duration.zero);
    expect(events, isNotEmpty);
    expect(events.first, contains('熔斷'));
    expect(events.first, contains('6000'));
    await sub.cancel();
  });

  group('[刀三] 半開冷卻退熔', () {
    test('熔斷 30 分鐘到期 → isRootOpen=false（半開放行試探一輪）', () {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      var fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
      cb.testClock = () => fakeNow;

      cb.tripScan('/data/root', 12000);
      expect(cb.isRootOpen('/data/root'), isTrue, reason: '剛熔斷：窗口內');

      // 撥快 29 分鐘——還沒到期
      fakeNow = fakeNow.add(const Duration(minutes: 29));
      expect(cb.isRootOpen('/data/root'), isTrue, reason: '29 分鐘：未到期');

      // 撥快到 31 分鐘——到期轉半開
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      expect(cb.isRootOpen('/data/root'), isFalse,
          reason: '31 分鐘：冷卻到期，半開放行試探一輪（活的系統自動退熔）');

      cb.testClock = DateTime.now;
      cb.resetForTest();
    });

    test('半開試探成功（markScanSuccess）→ 銷熔斷＋發復原事件', () async {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      cb.testClock = DateTime.now;
      final events = <String>[];
      final sub = cb.events.listen(events.add);

      cb.tripScan('/data/root', 12000);
      expect(cb.isRootOpen('/data/root'), isTrue);

      cb.markScanSuccess('/data/root');
      expect(cb.isRootOpen('/data/root'), isFalse, reason: '半開試探成功銷熔');
      expect(cb.openRoots, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(events.any((e) => e.contains('半開重試成功')), isTrue,
          reason: '復原事件要發（白話繁中）');
      await sub.cancel();
      cb.resetForTest();
    });

    test('半開連續失敗 3 次 → 鎖死待人工（isRootLocked）', () {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      var fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
      cb.testClock = () => fakeNow;

      // 第 1 熔
      cb.tripScan('/data/root', 12000);
      // 半開失敗 1（31 分鐘後再熔）
      fakeNow = fakeNow.add(const Duration(minutes: 31));
      cb.tripScan('/data/root', 12000);
      // 半開失敗 2
      fakeNow = fakeNow.add(const Duration(minutes: 31));
      cb.tripScan('/data/root', 12000);
      // 半開失敗 3 → 鎖死
      fakeNow = fakeNow.add(const Duration(minutes: 31));
      cb.tripScan('/data/root', 12000);

      expect(cb.isRootLocked('/data/root'), isTrue, reason: '3 次半開失敗鎖死');
      // 鎖死後：冷卻到期也不再自動半開（isRootOpen 維持 true）
      fakeNow = fakeNow.add(const Duration(hours: 2));
      expect(cb.isRootOpen('/data/root'), isTrue,
          reason: '鎖死的根：2 小時後也不再自動退熔（待人工 resetCircuits）');

      // 人工復位 → 解鎖
      cb.resetCircuits();
      expect(cb.isRootLocked('/data/root'), isFalse);
      expect(cb.isRootOpen('/data/root'), isFalse);

      cb.testClock = DateTime.now;
      cb.resetForTest();
    });
  });

  group('[毒根] EINTR 隔離不連坐', () {
    test('3 輪 IO 異常 → degraded；其他根不受影響', () {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      cb.testClock = DateTime.now;

      cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isFalse,
          reason: '2 輪未達門檻（單次 EINTR 不降級）');

      cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isTrue,
          reason: '連續 3 輪 → 毒根降級');

      // 不連坐：其他根完全不受影響
      expect(cb.isRootDegraded('/data/農場資料庫'), isFalse,
          reason: '毒根不連坐——其他根照常巡邏');
      expect(cb.isRootOpen('/data/農場資料庫'), isFalse);

      cb.resetForTest();
    });

    test('degraded 30 分鐘到期自動重試一輪（活的系統）', () {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      var fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
      cb.testClock = () => fakeNow;

      for (var i = 0; i < 3; i++) {
        cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      }
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isTrue);

      // 撥快 31 分鐘 → 冷卻到期，放行一輪
      fakeNow = fakeNow.add(const Duration(minutes: 31));
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isFalse,
          reason: '30 分鐘到期：毒根自動重試一輪');

      cb.testClock = DateTime.now;
      cb.resetForTest();
    });

    test('毒根掃描成功 → 復原＋清計數', () async {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      cb.testClock = DateTime.now;
      final events = <String>[];
      final sub = cb.events.listen(events.add);

      for (var i = 0; i < 3; i++) {
        cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      }
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isTrue);

      cb.noteRootScanSuccess('/users/<HOME_OWNER>/Downloads');
      expect(cb.isRootDegraded('/users/<HOME_OWNER>/Downloads'), isFalse,
          reason: '成功即復原');
      expect(cb.degradedRoots, isEmpty, reason: '計數清空');

      cb.noteRootScanSuccess('/users/<HOME_OWNER>/Downloads'); // 冪等：再呼不炸
      await sub.cancel();
      cb.resetForTest();
    });
  });

  group('[刀三] resetCircuits 真入口', () {
    test('清毒根＋熔斷（UI 按鈕/MCP 同效——hasOpenState UI 契約）', () {
      final cb = IngestCircuitBreaker.instance;
      cb.resetForTest();
      cb.testClock = DateTime.now;

      expect(cb.hasOpenState, isFalse, reason: '乾淨狀態無掛牌');

      cb.tripScan('/data/root', 12000);
      for (var i = 0; i < 3; i++) {
        cb.noteRootIoError('/users/<HOME_OWNER>/Downloads', 'EINTR');
      }
      expect(cb.hasOpenState, isTrue, reason: '熔斷或毒根任一 → UI 掛牌');

      cb.resetCircuits();
      expect(cb.hasOpenState, isFalse, reason: '重試入口：全清');
      expect(cb.openRoots, isEmpty);
      expect(cb.degradedRoots, isEmpty);

      cb.resetForTest();
    });
  });
}
