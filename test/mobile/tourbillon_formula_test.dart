// [2026-11-22 陀飛輪+夢磚] 陀飛輪角度公式 golden 鎖
//
// 鎖定 skill tourbillon-dial-craft 的中心光點數學：
//   brightness = 0.15 + 0.85·cos(Δθ/2)²（Δθ=|θm−θh| 折疊 0..180）
//   正午全局最亮（k=11 相遇）；21 次/日峰值。
import 'package:bridge_app/widgets/mobile/tourbillon_painter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('正午 12:00：Δθ=0 → 亮度 1.0（全局最亮）', () {
    final noon = DateTime(2026, 11, 22, 12, 0, 0);
    final h = tourbillonHourAngleDegrees(noon);
    final m = tourbillonMinuteAngleDegrees(noon);
    expect(h, 0.0); // 12點=0°
    expect(m, 0.0);
    expect(tourbillonDeltaTheta(h, m), closeTo(0.0, 1e-9));
    expect(tourbillonGlowBrightness(h, m), closeTo(1.0, 1e-9));
  });

  test('6:00：Δθ=180 → 亮度 0.15（底）', () {
    final six = DateTime(2026, 11, 22, 6, 0, 0);
    final h = tourbillonHourAngleDegrees(six);
    final m = tourbillonMinuteAngleDegrees(six);
    expect(h, 180.0); // 0.5°/min × 360min
    expect(m, 0.0);
    expect(tourbillonDeltaTheta(h, m), closeTo(180.0, 1e-9));
    expect(tourbillonGlowBrightness(h, m), closeTo(0.15, 1e-9));
  });

  test('15:16：接近相遇（理論相遇 15:16:21.8）→ 亮度 > 0.99', () {
    final t = DateTime(2026, 11, 22, 15, 16, 0);
    final h = tourbillonHourAngleDegrees(t);
    final m = tourbillonMinuteAngleDegrees(t);
    // θh=458°→折疊前 0.5°/min×916min；θm=96°；Δθ=|96-458|%360→折疊
    expect(tourbillonDeltaTheta(h, m), lessThan(3.0));
    expect(tourbillonGlowBrightness(h, m), greaterThan(0.99));
  });

  test('角度公式基本盤：θh=0.5°/min、θm=6°/min、12點=0°', () {
    expect(tourbillonHourAngleDegrees(DateTime(2026, 1, 1, 3, 0)), 90.0);
    expect(tourbillonHourAngleDegrees(DateTime(2026, 1, 1, 1, 30)), 45.0);
    expect(tourbillonMinuteAngleDegrees(DateTime(2026, 1, 1, 0, 15)), 90.0);
    expect(tourbillonMinuteAngleDegrees(DateTime(2026, 1, 1, 9, 0)), 0.0);
    // 折疊邊界：Δθ=270 → 折疊 90
    expect(tourbillonDeltaTheta(0, 270), closeTo(90.0, 1e-9));
    // 亮度界：任何角度 ∈ [0.15, 1.0]
    for (var d = 0; d <= 360; d += 7) {
      final b = tourbillonGlowBrightness(0, d.toDouble());
      expect(b, inInclusiveRange(0.15, 1.0));
    }
  });
}
