// 此刻牆・hero 水流（工單B）——程序化晨光農場場景
// 真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B1（kimi.html .farm-photo CSS 一比一）
// ＋ /tmp/wall-pk/kimi.html L255–334（原稿 CSS）。
//
// CSS 疊序（上層→下層），本 painter 嚴格照做：
//   1. scrim（垂直 5 色標壓字保讀）→ 2. 太陽 → 3. 山帶A → 4. 山帶B
//   → 5. 田壟紋 → 6. 底色（垂直 5 色標）
// 偽元素（稻稈線、竹籬）畫在 scrim「之上」——CSS ::before/::after z-index 同層
// 但 background 在 farm-photo 本體、偽元素在其上，故疊序＝先背景後偽元素。
// 真圖接入時：程序化景物全滅、scrim 保留（B0 共通設計論點）。
//
// CSS 漸層角度→Flutter 線向換算：
//   CSS linear-gradient(θ)：0°＝向上、順時針量。
//   線向單位向量（Flutter y 向下）＝(sinθ, −cosθ)。
//   線長 = |W·sinθ| + |H·cosθ|（結構還原 E 節公式），色標沿線長分布。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// hero 水流程序化晨光場景 painter。
///
/// [showProceduralScenery]＝false 時只畫 scrim（真圖接入路徑：
/// B0 共通設計論點——接真圖保留 scrim、移除太陽/山帶/田壟/稻稈/竹籬，
/// 否則程序化景物會與真圖重複）。
class HeroScenePainter extends CustomPainter {
  const HeroScenePainter({this.showProceduralScenery = true});

  /// 是否繪製程序化景物（太陽/山帶/田壟/稻稈線/竹籬）。
  /// 真圖接入時傳 false（只留 scrim 壓字）。
  final bool showProceduralScenery;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.clipRect(rect);
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;

    if (showProceduralScenery) {
      // ---- 6. 底色（CSS 180deg＝垂直 top→bottom）----
      paintLinearGradient(
        canvas,
        rect,
        stops: const [0.0, 0.34, 0.47, 0.66, 1.0],
        colors: const [
          Color(0xFF718E8A),
          Color(0xFFC0AA86),
          Color(0xFF607666),
          Color(0xFF214B3E),
          Color(0xFF102C25),
        ],
        cssAngle: 180,
      );

      // ---- 5. 田壟紋（103°，2px rgba(220,192,126,.11)，週期 29px）----
      paintRepeatingStripe(
        canvas,
        rect,
        cssAngle: 103,
        color: const Color(0x1CDC0C7E), // rgba(220,192,126,.11)
        colorStart: 0,
        colorWidth: 2,
        period: 29,
      );

      // ---- 4. 山帶 B（194° 硬邊 47.3%–62%，rgba(24,62,51,.94)）----
      // CSS 疊序：山帶B 在山帶A 之上（後寫=先疊在上層）。
      paintLinearGradient(
        canvas,
        rect,
        stops: const [0.473, 0.62],
        colors: const [
          Color(0x00183E33),
          Color(0xF0183E33), // rgba(24,62,51,.94)
        ],
        cssAngle: 194,
        hardEdgeEnd: true,
      );

      // ---- 3. 山帶 A（165° 硬邊 43.3%–53%，rgba(42,78,65,.78)）----
      paintLinearGradient(
        canvas,
        rect,
        stops: const [0.433, 0.53],
        colors: const [
          Color(0x002A4E41),
          Color(0xC72A4E41), // rgba(42,78,65,.78)
        ],
        cssAngle: 165,
        hardEdgeEnd: true,
      );

      // ---- 2. 太陽（中心 73%,18%，遠角基準）----
      _paintSun(canvas, w, h);

      // ---- 1. scrim（最上層背景）----
      _paintScrim(canvas, rect);

      // ---- 偽元素（scrim 之上）：稻稈線、竹籬 ----
      _paintStrawLines(canvas, w, h);
      _paintBambooFence(canvas, w, h);
    } else {
      // 真圖路徑：程序化景物全滅，scrim 保留（壓字可讀性）
      _paintScrim(canvas, rect);
    }
  }

  // -------------------------------------------------------------------
  // 2. 太陽：中心 (73%,18%)，半徑以「中心到最遠角」為 100%（CSS farthest-corner）
  // 核心 0–2.2% rgba(255,222,163,.98)；暈 2.5–7% rgba(242,188,125,.32)；
  // 15% 漸隱。
  // -------------------------------------------------------------------
  void _paintSun(Canvas canvas, double w, double h) {
    final center = Offset(w * 0.73, h * 0.18);
    var far = 0.0;
    for (final c in [
      Offset.zero,
      Offset(w, 0),
      Offset(0, h),
      Offset(w, h),
    ]) {
      far = math.max(far, (c - center).distance);
    }
    if (far <= 0) return;
    final shader = ui.Gradient.radial(
      center,
      far,
      const [
        Color(0xF9FFDEA3), // .98
        Color(0xF9FFDEA3),
        Color(0x52F2BC7D), // .32
        Color(0x52F2BC7D),
        Color(0x00F2BC7D),
        Color(0x00F2BC7D),
      ],
      const [0.0, 0.022, 0.025, 0.07, 0.15, 1.0],
    );
    canvas.drawRect(Offset.zero & Size(w, h), Paint()..shader = shader);
  }

  // -------------------------------------------------------------------
  // 1. scrim：垂直 rgba(4,12,16)：0%→.08、30%→.02、52%→.22、82%→.91、100%→#071015
  // -------------------------------------------------------------------
  void _paintScrim(Canvas canvas, Rect rect) {
    paintLinearGradient(
      canvas,
      rect,
      stops: const [0.0, 0.30, 0.52, 0.82, 1.0],
      colors: const [
        Color(0x14040C10), // rgba(4,12,16,.08)
        Color(0x05040C10), // .02
        Color(0x38040C10), // .22
        Color(0xE8040C10), // .91
        Color(0xFF071015), // 100% #071015
      ],
      cssAngle: 180,
    );
  }

  // -------------------------------------------------------------------
  // 偽元素：稻稈線（::before）
  // left/right −8%、bottom 25%、高 29%（y 46%–75%）、opacity .7
  // 169° repeating：transparent 0–18、色 19–21、transparent 22–36
  // 頂邊斜裁：左 34% → 右 0%（右高）
  // -------------------------------------------------------------------
  void _paintStrawLines(Canvas canvas, double w, double h) {
    final rect = Rect.fromLTWH(
      -w * 0.08,
      h * 0.46,
      w * 1.16,
      h * 0.29,
    );
    if (rect.width <= 0 || rect.height <= 0) return;
    canvas.save();
    canvas.clipPath(_topSlantedClip(rect, leftDrop: 0.34));
    paintRepeatingStripe(
      canvas,
      rect,
      cssAngle: 169,
      color: const Color(0x3DD3BE7F), // rgba(211,190,127,.24) × .7 opacity
      colorStart: 19,
      colorWidth: 2,
      period: 36,
    );
    canvas.restore();
  }

  // -------------------------------------------------------------------
  // 偽元素：竹籬（::after）
  // left 8%、top 39%、寬 36%、高 22%、opacity .65
  // 垂直暗條 3px rgba(13,37,30,.78) 週期 34＋中線 1px rgba(9,30,25,.7)
  // 頂邊斜裁：左 28% → 右 0%
  // -------------------------------------------------------------------
  void _paintBambooFence(Canvas canvas, double w, double h) {
    final rect = Rect.fromLTWH(w * 0.08, h * 0.39, w * 0.36, h * 0.22);
    if (rect.width <= 0 || rect.height <= 0) return;
    canvas.save();
    canvas.clipPath(_topSlantedClip(rect, leftDrop: 0.28));
    // 垂直暗條（CSS 90deg repeating：色 0–3px、透 3–34px）
    paintRepeatingStripe(
      canvas,
      rect,
      cssAngle: 90,
      color: const Color(0xC70D251E), // rgba(13,37,30,.78) × .65
      colorStart: 0,
      colorWidth: 3,
      period: 34,
    );
    // 中線（90deg 49%–51%：1px rgba(9,30,25,.7)）
    paintRepeatingStripe(
      canvas,
      rect,
      cssAngle: 90,
      color: const Color(0xB3091E19), // rgba(9,30,25,.7) × .65
      colorStart: 34 * 0.49,
      colorWidth: 1,
      period: 34,
    );
    canvas.restore();
  }

  /// 頂邊斜裁 clip-path polygon(0 {leftDrop}, 100% 0, 100% 100%, 0 100%)
  ///（左側下掉＝右高）。
  Path _topSlantedClip(Rect rect, {required double leftDrop}) {
    return Path()
      ..moveTo(rect.left, rect.top + rect.height * leftDrop)
      ..lineTo(rect.right, rect.top)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..close();
  }

  // -------------------------------------------------------------------
  // 靜態通用：CSS linear-gradient 線向換算
  // -------------------------------------------------------------------

  /// CSS 線向單位向量（θ 順時針自「向上」量；Flutter y 向下）。
  static Offset cssGradientDir(int cssAngle) {
    final t = cssAngle * math.pi / 180;
    return Offset(math.sin(t), -math.cos(t));
  }

  /// CSS linear-gradient 線長：|W·sinθ| + |H·cosθ|（E 節公式）。
  static double cssGradientLineLen(int cssAngle, double w, double h) {
    final t = cssAngle * math.pi / 180;
    return w * math.sin(t).abs() + h * math.cos(t).abs();
  }

  /// 畫一條 CSS 語意的 linear-gradient 覆蓋 [rect]。
  ///
  /// - CSS 線向＝[cssAngle]（0°=向上、順時針）。
  /// - 色標 [stops]/[colors] 沿漸層線長分布；漸層線通過 rect 中心、
  ///   長度＝|W·sinθ|+|H·cosθ|（端點恰好覆蓋矩形對角投影）。
  /// - [hardEdgeEnd]＝true 時補上「end 之後全透明到 100%」段
  ///   （CSS `transparent s% e%` 的第二個色標語意：色帶在 e% 硬切）。
  static void paintLinearGradient(
    Canvas canvas,
    Rect rect, {
    required List<double> stops,
    required List<Color> colors,
    required int cssAngle,
    bool hardEdgeEnd = false,
  }) {
    if (rect.isEmpty) return;
    final dir = cssGradientDir(cssAngle);
    final len = cssGradientLineLen(cssAngle, rect.width, rect.height);
    final center = rect.center;
    final begin = center - dir * (len / 2);
    final end = center + dir * (len / 2);

    var ss = stops;
    var cc = colors;
    if (hardEdgeEnd) {
      // CSS `transparent 0 43.3%, color 43.3% 53%, transparent 53.3%`
      // → 補 53.3%→100% 全透明段（尾端硬邊）
      ss = [...stops, 1.0];
      cc = [...colors, colors.last.withValues(alpha: 0)];
    }

    final shader = ui.Gradient.linear(begin, end, cc, ss);
    canvas.drawRect(rect, Paint()..shader = shader);
  }

  /// 畫 CSS repeating-linear-gradient 色帶（沿線向掃、每 [period] px 週期）。
  ///
  /// 色帶在週期內 [colorStart]–[colorStart]+[colorWidth] px（沿線向），
  /// 其餘透明。帶本身＝垂直於線向、厚 colorWidth 的長條。
  /// 覆蓋整個 [rect]（rect 需預先 clip 成斜裁形狀，呼叫端負責）。
  static void paintRepeatingStripe(
    Canvas canvas,
    Rect rect, {
    required int cssAngle,
    required Color color,
    required double colorStart,
    required double colorWidth,
    required double period,
  }) {
    if (rect.isEmpty || period <= 0 || colorWidth <= 0) return;
    final theta = cssAngle * math.pi / 180;
    // 線向（漸層方向）＝(sinθ, −cosθ)；帶延伸方向＝垂直於線向
    final dir = cssGradientDir(cssAngle);
    final bandDir = Offset(-dir.dy, dir.dx);
    final lineLen =
        rect.width * math.sin(theta).abs() + rect.height * math.cos(theta).abs();
    final center = rect.center;
    final half = lineLen / 2;
    final halfThick = colorWidth / 2;

    final paint = Paint()..color = color;
    final nStart = (-half / period).floor() - 1;
    final nEnd = (half / period).ceil() + 1;
    for (var n = nStart; n <= nEnd; n++) {
      final bandOffset = n * period + colorStart + halfThick;
      if (bandOffset < -half || bandOffset > half) continue;
      final bc = center + dir * bandOffset;
      final a = bc + bandDir * half + dir * halfThick;
      final b = bc - bandDir * half + dir * halfThick;
      final c = bc - bandDir * half - dir * halfThick;
      final d = bc + bandDir * half - dir * halfThick;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy)
        ..lineTo(c.dx, c.dy)
        ..lineTo(d.dx, d.dy)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant HeroScenePainter old) =>
      old.showProceduralScenery != showProceduralScenery;
}
