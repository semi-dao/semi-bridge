// [2026-12-09 雜誌版面·刀1] magazine 切點求解器測試——確定性（同 seed 同
// 輸出）、白名單邊界（[0.38,0.52] 死守）、讓位邏輯（0 料房讓位給有料房）。
//
// 純函數測試零 widget 依賴：magazineSplits / magazineRoomPriority 都在
// wall_room_columns.dart 頂層（零 IO、零隨機源）。
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/wall_room_classifier.dart';
import 'package:bridge_app/services/now/wall_room_columns.dart';

void main() {
  group('magazineSplits 確定性', () {
    test('同 seed 同 demand → 恆同輸出（呼叫兩次逐項相等）', () {
      final demand = {
        'stream': 5, 'doors': 3, 'pendulums': 2, 'heartMind': 4,
        'fraile': 1, 'bridges': 6,
      };
      final a = magazineSplits(20261209, demand);
      final b = magazineSplits(20261209, demand);
      expect(a.length, 7);
      for (var i = 0; i < a.length; i++) {
        expect(a[i], b[i], reason: 'splits[$i] 同 seed 兩次呼叫不一致');
      }
    });

    test('不同 seed 可不同輸出但都在白名單（抖動生效且被夾住）', () {
      final demand = {
        'stream': 5, 'doors': 3, 'pendulums': 2, 'heartMind': 4,
        'fraile': 1, 'bridges': 6,
      };
      final a = magazineSplits(1, demand);
      final b = magazineSplits(999999, demand);
      // 白名單死守（每個 seed 都必須夾在界內）
      for (final s in [a, b]) {
        expect(s[0], inInclusiveRange(0.38, 0.52), reason: '左欄切點越白名單');
        expect(s[1], inInclusiveRange(0.48, 0.62), reason: '右欄切點越界');
        expect(s[0] + s[1], closeTo(1.0, 0.0001), reason: '左右切點和不為 1');
        expect(s[2], inInclusiveRange(0.50, 0.70), reason: '封面高比越白名單');
        expect(s[3] + s[4] + s[5], closeTo(1.0, 0.0001),
            reason: '右欄三段和不為 1');
        expect(s[6], inInclusiveRange(0.30, 0.55), reason: 'pair 文寬比越白名單');
      }
      // 抖動存在性：掃多個 seed，左切點至少出現兩個不同值（非單一恆值）
      final seen = <double>{};
      for (var s = 0; s < 50; s++) {
        seen.add(magazineSplits(s * 7919, demand)[0]);
      }
      expect(seen.length, greaterThan(1), reason: '50 個 seed 全同名單＝抖動未生效');
    });

    test('空 demand（全房 0 料）→ 基準切點仍合法（fail-open 不炸）', () {
      final s = magazineSplits(42, {});
      expect(s[0], inInclusiveRange(0.38, 0.52));
      expect(s[1], inInclusiveRange(0.48, 0.62));
      expect(s[2], inInclusiveRange(0.50, 0.70));
      expect(s[3] + s[4] + s[5], closeTo(1.0, 0.0001));
      expect(s[6], inInclusiveRange(0.30, 0.55));
    });

    test('負值 demand → clamp 防護不炸（髒輸入安全面）', () {
      final s = magazineSplits(7, {
        'stream': -5, 'doors': -100, 'unknown': 3,
      });
      expect(s[0], inInclusiveRange(0.38, 0.52));
      expect(s[3] + s[4] + s[5], closeTo(1.0, 0.0001));
    });
  });

  group('magazineSplits 需求敏感度（讓位方向）', () {
    test('左側房滿載（stream/doors）→ 切點不小於全右負載版', () {
      const seed = 20261209;
      final leftHeavy = magazineSplits(seed, {
        'stream': 20, 'doors': 20, 'pendulums': 0, 'heartMind': 0,
        'fraile': 0, 'bridges': 0,
      });
      final rightHeavy = magazineSplits(seed, {
        'stream': 0, 'doors': 0, 'pendulums': 10, 'heartMind': 10,
        'fraile': 0, 'bridges': 10,
      });
      // 左側需求大 → 左欄切點應 ≥ 右負載版（讓位方向正確）
      expect(leftHeavy[0], greaterThanOrEqualTo(rightHeavy[0]),
          reason: '左側滿載切點反而更小：讓位方向錯了');
    });
  });

  group('magazineRoomPriority 讓位邏輯', () {
    test('0 料房剔除、有料房依房序排列', () {
      final p = magazineRoomPriority({
        'stream': 3, 'doors': 0, 'pendulums': 1, 'heartMind': 0,
        'fraile': 2, 'bridges': 4,
      });
      expect(p, ['stream', 'pendulums', 'fraile', 'bridges']);
    });

    test('全 0 料 → 空表（組版端全骨架 fail-open）', () {
      expect(magazineRoomPriority({}), isEmpty);
      expect(magazineRoomPriority({
        'stream': 0, 'doors': 0, 'pendulums': 0,
        'heartMind': 0, 'fraile': 0, 'bridges': 0,
      }), isEmpty);
    });

    test('房序保序（kWallRoomColumns 順序不亂）', () {
      final p = magazineRoomPriority({
        'bridges': 1, 'fraile': 1, 'heartMind': 1,
        'pendulums': 1, 'doors': 1, 'stream': 1,
      });
      expect(p, kWallRoomColumns);
    });
  });
}
