// Ticket: T1-骨牌hash
// SPEC: §7 團隊版首頁輪播：22 格骨牌
// 期望行為：給定日期與格號 k（0-21），回傳該格類型（asset/moment/hero/degraded）與時間窗起訖。
// 驗收式：同輸入兩次呼叫等值；k=11 恒為 hero；空池時回 degraded；跨日格（k=21）時間窗跨越 00:00。

import 'package:flutter_test/flutter_test.dart';

enum TileType {
  asset,
  moment,
  hero,
  degraded,
}

class TileResolution {
  final TileType type;
  final DateTime start;
  final DateTime end;

  const TileResolution({
    required this.type,
    required this.start,
    required this.end,
  });
}

// TODO: Replace this stub with the real SPEC §7 implementation.
// Required API behavior:
// - Pure and deterministic.
// - Input: date, k in [0, 21], assetPool, momentPool.
// - Output: TileResolution(type, start, end).
// - sha256(YYYYMMDD || k) % 2 decides asset/moment for normal slots.
// - k=11 is always hero.
// - If either pool is empty, normal slot returns degraded.
// - k=21 time window crosses midnight.
class TileResolver {
  TileResolution resolve({
    required DateTime date,
    required int k,
    required List<Object> assetPool,
    required List<Object> momentPool,
  }) {
    throw UnimplementedError(
      'TODO: implement SPEC §7 tile resolver: '
      'sha256(YYYYMMDD || k) % 2, 22 slots, k=11 hero, '
      'empty pool degraded, k=21 midnight crossing.',
    );
  }
}

bool _crossesMidnight(DateTime start, DateTime end) {
  if (start.isAtSameMomentAs(end)) {
    return false;
  }

  if (end.isAfter(start)) {
    return start.year != end.year ||
        start.month != end.month ||
        start.day != end.day;
  }

  return true;
}

void main() {
  final resolver = TileResolver();
  final date = DateTime.utc(2026, 2, 14);
  final assetPool = <Object>['asset-a'];
  final momentPool = <Object>['moment-a'];

  test('same input returns equal tile resolution', () {
    final first = resolver.resolve(
      date: date,
      k: 3,
      assetPool: assetPool,
      momentPool: momentPool,
    );
    final second = resolver.resolve(
      date: date,
      k: 3,
      assetPool: assetPool,
      momentPool: momentPool,
    );

    expect(first.type, second.type);
    expect(first.start.isAtSameMomentAs(second.start), isTrue);
    expect(first.end.isAtSameMomentAs(second.end), isTrue);
  });

  test('k=11 is always hero', () {
    final resolution = resolver.resolve(
      date: date,
      k: 11,
      assetPool: assetPool,
      momentPool: momentPool,
    );

    expect(resolution.type, TileType.hero);
  });

  test('empty pool returns degraded', () {
    final emptyAsset = resolver.resolve(
      date: date,
      k: 0,
      assetPool: const <Object>[],
      momentPool: momentPool,
    );
    final emptyMoment = resolver.resolve(
      date: date,
      k: 0,
      assetPool: assetPool,
      momentPool: const <Object>[],
    );

    expect(emptyAsset.type, TileType.degraded);
    expect(emptyMoment.type, TileType.degraded);
  });

  test('k=21 time window crosses midnight', () {
    final resolution = resolver.resolve(
      date: date,
      k: 21,
      assetPool: assetPool,
      momentPool: momentPool,
    );

    expect(_crossesMidnight(resolution.start, resolution.end), isTrue);
  });
}