import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/bridge_motion.dart';

// ═══════════════════════════════════════════════════
// 🕰 陀飛輪錶面（[2026-11-22 陀飛輪+夢磚] A案：純 vector 程序化）
//
// 設計定案（skill: tourbillon-dial-craft，Blue 2026-11-22）：
//   ？＝時針（短·琥珀金 #C87A14 系）、！＝分針（長·亮藍 #1EC8FF 系）
//   ——符號文字 TextPainter 沿針方向繪製、跟針旋轉（12點=0°）。
//   ？和！下方的（.）＝同一個錶心（兩符號共用錶心軸點＋小黑點）。
//   中心光點：brightness = 0.15 + 0.85·cos(Δθ/2)²（Δθ=|θm−θh| 折疊 0..180，
//   數學天然 21 次/日峰值，正午全局最亮）。
//
// 分層 z 序（skill 定案）：
//   drawBase（guilloché 暗面盤）→ drawGearTrain（齒輪系）→
//   drawCage（60秒/圈框架：橋板拉絲＋擺輪＋游絲＋擒縱）→ drawJewels
//   （ruby 寶石軸承，光源固定）→ drawHands（？/！符號針＋針影）→
//   drawGlass（頂弧反光＋內陰影）。
//
// 動效：12fps 低頻 ticker（照 BridgeBreathLine / BridgePulseDot 先例——
//   Timer.periodic 83ms 寫 controller.value，無 60fps vsync）＋
//   RepaintBoundary 隔離重繪（只重繪錶面區域）。
//   Reduced Motion：停 ticker、定格真實角度（paint() 即興讀 DateTime.now()，
//   停表＝停在當下真實時間的正確指針位置，語意不靠 motion 承載）。
//   widget 離屏 dispose：ticker cancel ＋ controller dispose。
//
// 角度公式（公開純函數，golden 測試鎖定）：
//   θh = 0.5°/min × 總分鐘；θm = 6°/min × 分鐘；12點方向 = 0°（順時鐘）。
// ═══════════════════════════════════════════════════

/// 時針角度（度，12點=0°，順時鐘）：0.5°/min × 自 12:00 起總分鐘。
double tourbillonHourAngleDegrees(DateTime t) =>
    (t.hour % 12) * 30.0 + t.minute * 0.5 + t.second * (0.5 / 60.0);

/// 分針角度（度，12點=0°，順時鐘）：6°/min × 分鐘（含秒微進）。
double tourbillonMinuteAngleDegrees(DateTime t) =>
    t.minute * 6.0 + t.second * 0.1;

/// 兩針夾角折疊到 0..180 度。
double tourbillonDeltaTheta(double thetaH, double thetaM) {
  var d = (thetaM - thetaH).abs() % 360.0;
  if (d > 180.0) d = 360.0 - d;
  return d;
}

/// 中心光點亮度：0.15 + 0.85·cos(Δθ/2)²，Δθ 折疊 0..180 度。
/// 正午（Δθ=0）→ 1.0 全局最亮；6:00（Δθ=180）→ 0.15 底。
double tourbillonGlowBrightness(double thetaH, double thetaM) {
  final d = tourbillonDeltaTheta(thetaH, thetaM);
  final c = math.cos(d * 0.5 * math.pi / 180.0);
  return 0.15 + 0.85 * c * c;
}

/// 陀飛輪錶面元件——有界容器內畫一顆圓形錶面（直徑=父約束短邊）。
class TourbillonDial extends StatefulWidget {
  /// 時針（？符號）色——呼叫端走 BridgeDSColors accentYellow 系。
  final Color hourColor;

  /// 分針（！符號）色——呼叫端走 BridgeDSColors accentBlue 系。
  final Color minuteColor;

  const TourbillonDial({
    super.key,
    this.hourColor = const Color(0xFFC87A14),
    this.minuteColor = const Color(0xFF1EC8FF),
  });

  @override
  State<TourbillonDial> createState() => _TourbillonDialState();
}

class _TourbillonDialState extends State<TourbillonDial>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _ticker;
  bool _reducedMotion = false;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 83),
      lowerBound: 0,
      upperBound: 1,
    );
    _startTicker();
  }

  /// 12fps 低頻 ticker——只寫 controller.value 觸發重繪（照 BridgeBreathLine
  /// bridge_motion.dart L1018-1028 模式）；指針角度由 painter paint() 當下
  /// 讀 DateTime.now()，ticker 純驅動率。
  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 83), (_) {
      if (!mounted) return;
      _tick++;
      _controller.value = (_tick % 2) == 0 ? 0.0 : 1.0;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // [Reduced Motion] 停 ticker＝定格真實角度（paint 即興讀 now，位置恆對）。
    final was = _reducedMotion;
    _reducedMotion =
        BridgeMotion.resolve(context, const Duration(milliseconds: 1)) ==
            Duration.zero;
    if (_reducedMotion && !was) _ticker?.cancel();
    if (!_reducedMotion && was) _startTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel(); // widget 離屏：ticker 必 cancel（防幽靈重繪）
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = TourbillonDialPainter(
      hourColor: widget.hourColor,
      minuteColor: widget.minuteColor,
      // ticker 寫 controller.value → notify → CustomPainter.repaint 觸發重繪
      repaint: _reducedMotion ? null : _controller,
    );
    // CustomPaint 的 repaint 自動取自 painter.repaint（AnimationNotifier）；
    // reduced motion 下 ticker 已停，controller 永不 notify＝定格真實角度。
    return RepaintBoundary(
      child: CustomPaint(
        painter: painter,
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 陀飛輪錶面畫筆——分層規格見檔頭。paint() 即興讀 DateTime.now()，
/// 不依賴外部傳時刻（ticker 純驱动重繪率，角度永不漂移）。
class TourbillonDialPainter extends CustomPainter {
  final Color hourColor;
  final Color minuteColor;

  TourbillonDialPainter({
    required this.hourColor,
    required this.minuteColor,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now();
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy);
    final tSec =
        now.second + now.millisecond / 1000.0; // 框架/擒縱/擺輪的連續秒相位

    canvas.save();
    canvas.translate(cx, cy);
    _drawBase(canvas, r);
    _drawGearTrain(canvas, r, tSec);
    _drawCage(canvas, r, tSec);
    _drawJewels(canvas, r);
    _drawHands(canvas, r, now);
    _drawGlass(canvas, r);
    canvas.restore();
  }

  // ── 分層 ────────────────────────────────────────

  /// ① 暗面盤＋guilloché（epitrochoid 細紋，alpha ~10%，skill 公式）。
  void _drawBase(Canvas canvas, double r) {
    final face = Paint()
      ..shader = RadialGradient(
        colors: [const Color(0xFF23262B), const Color(0xFF101215)],
        stops: const [0.0, 1.0],
        radius: 1.0,
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    canvas.drawCircle(Offset.zero, r, face);

    // 圈框刻線（60 分刻＋12 時刻，冷灰）
    final tick = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 1;
    final tickH = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..strokeWidth = 1.6;
    for (var i = 0; i < 60; i++) {
      final a = i * math.pi / 30.0;
      final dir = Offset(math.sin(a), -math.cos(a));
      final major = i % 5 == 0;
      canvas.drawLine(
        dir * r * (major ? 0.90 : 0.94),
        dir * r * 0.98,
        major ? tickH : tick,
      );
    }

    // guilloché：epitrochoid x=(R+r)cos t − d·cos((R+r)t/r)，8 條相位錯開
    final g = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..color = Colors.white.withValues(alpha: 0.06);
    const R = 0.62, rr = 0.085, d = 0.9;
    for (var k = 0; k < 8; k++) {
      final phase = k * math.pi / 8.0;
      final path = Path();
      for (var i = 0; i <= 360; i++) {
        final t = i * math.pi / 180.0;
        final x = r *
            ((R + rr) * math.cos(t + phase) -
                d * rr * math.cos((R + rr) * (t + phase) / rr));
        final y = r *
            ((R + rr) * math.sin(t + phase) -
                d * rr * math.sin((R + rr) * (t + phase) / rr));
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      canvas.drawPath(path, g);
    }
  }

  /// 齒輪：圓盤＋輻條＋輪齒（rectangular teeth 裝飾級）。反向＝angle 取負。
  void _gear(Canvas canvas, Offset c, double gr, double angle,
      {int teeth = 18}) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    final disc = Paint()
      ..color = const Color(0xFF8E97A3).withValues(alpha: 0.34);
    canvas.drawCircle(Offset.zero, gr, disc);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFFAEB7C2).withValues(alpha: 0.6);
    canvas.drawCircle(Offset.zero, gr, rim);
    final tooth = Paint()
      ..color = const Color(0xFFC6CDD6).withValues(alpha: 0.55)
      ..strokeWidth = 1.4;
    for (var i = 0; i < teeth; i++) {
      final a = i * 2 * math.pi / teeth;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(dir * gr * 0.92, dir * gr * 1.06, tooth);
    }
    final spoke = Paint()
      ..color = const Color(0xFF6B7684).withValues(alpha: 0.7)
      ..strokeWidth = 1.6;
    for (var i = 0; i < 4; i++) {
      final a = i * math.pi / 2.0;
      canvas.drawLine(Offset.zero, Offset(math.cos(a), math.sin(a)) * gr * 0.9,
          spoke);
    }
    canvas.restore();
  }

  /// ② 齒輪系：兩顆偏位齒輪（被框架遮半）——轉速遞減反向（skill）。
  void _drawGearTrain(Canvas canvas, double r, double t) {
    // 光源固定：齒盤陰影方向恆定（右下偏移）
    _gear(
        canvas, Offset(-r * 0.42, -r * 0.34), r * 0.30, -2 * math.pi * t / 18.0,
        teeth: 20);
    _gear(canvas, Offset(r * 0.40, r * 0.30), r * 0.22, 2 * math.pi * t / 36.0,
        teeth: 15);
  }

  /// ③ 陀飛輪框架：60 秒/圈勻速旋轉——橋板拉絲＋擺輪慢擺＋游絲呼吸＋
  /// 擒縱輪步進（floor(t·8)/8 階梯角比勻速真實）。
  void _drawCage(Canvas canvas, double r, double t) {
    canvas.save();
    canvas.rotate(2 * math.pi * t / 60.0); // 60 秒/圈

    final cageR = r * 0.52;
    // 框架細圓環
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = const Color(0xFFAEB7C2).withValues(alpha: 0.85);
    canvas.drawCircle(Offset.zero, cageR, ring);
    final ringIn = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.25);
    canvas.drawCircle(Offset.zero, cageR * 0.96, ringIn);

    // 對稱橋板：sweepGradient 金屬拉絲（#9aa5b1→#e8edf2→#6b7684 三段）
    final bridge = Paint()
      ..shader = SweepGradient(
        colors: const [
          Color(0xFF9AA5B1),
          Color(0xFFE8EDF2),
          Color(0xFF6B7684),
          Color(0xFF9AA5B1),
        ],
        stops: const [0.0, 0.35, 0.75, 1.0],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: cageR));
    final shadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.35);
    // 橋板陰影（偏移深色造階梯深度）＋橋板本體（對稱雙臂）
    for (final offset in [Offset(0, -cageR * 0.06), Offset(0, cageR * 0.06)]) {
      final rect = Rect.fromPoints(
          offset - Offset(cageR * 0.9, cageR * 0.09),
          offset + Offset(cageR * 0.9, cageR * 0.09));
      final radius = Radius.circular(cageR * 0.09);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.shift(const Offset(2, 3)), radius),
        shadow,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, radius),
        bridge,
      );
    }

    // 擺輪：偏心圓環＋兩臂＋慣量螺絲，0.42·sin(4πt) rad 慢擺（skill）
    final balanceAngle = 0.42 * math.sin(4 * math.pi * t);
    canvas.save();
    canvas.translate(0, -cageR * 0.30); // 偏心
    canvas.rotate(balanceAngle);
    final bw = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = const Color(0xFFD7DCE2).withValues(alpha: 0.9);
    canvas.drawCircle(Offset.zero, cageR * 0.42, bw);
    final arm = Paint()
      ..strokeWidth = 2.4
      ..color = const Color(0xFFE8EDF2).withValues(alpha: 0.85);
    canvas.drawLine(Offset(-cageR * 0.42, 0), Offset(cageR * 0.42, 0), arm);
    for (final s in [-1.0, 1.0]) {
      final screw = Paint()
        ..shader = RadialGradient(
          colors: [const Color(0xFF5D7BBF), const Color(0xFF1B2A55)],
        ).createShader(Rect.fromCircle(
            center: Offset(s * cageR * 0.42, 0), radius: cageR * 0.07));
      canvas.drawCircle(Offset(s * cageR * 0.42, 0), cageR * 0.07, screw);
    }
    // 游絲：8 圈 Archimedean 螺線，半徑 1+0.06·sin(4πt) 隨擺輪呼吸（同相±5%）
    final hairspring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = const Color(0xFF8FB2D9).withValues(alpha: 0.65);
    const turns = 8.0;
    final mod = 1.0 + 0.06 * math.sin(4 * math.pi * t);
    final hs = Path();
    for (var i = 0; i <= 240; i++) {
      final a = i / 240 * turns * 2 * math.pi;
      final rad =
          cageR * 0.36 * (i / (turns * 240)) * mod * (1 + 0.05 * math.sin(a));
      final p = Offset(rad * math.cos(a), rad * math.sin(a));
      if (i == 0) {
        hs.moveTo(p.dx, p.dy);
      } else {
        hs.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(hs, hairspring);
    canvas.restore();

    // 擒縱輪：18 齒步進式（floor(t·8)/8·2π/N 階梯角）
    final escAngle = (t * 8).floorToDouble() / 8.0 * (2 * math.pi / 18.0);
    _gear(canvas, Offset(cageR * 0.38, cageR * 0.34), cageR * 0.20, escAngle,
        teeth: 18);

    // 擒縱叉（隨步進微擺的槓桿）
    final lever = Paint()
      ..strokeWidth = 2.0
      ..color = const Color(0xFFC6CDD6).withValues(alpha: 0.9);
    final leverSwing = ((t * 8) % 2 < 1 ? -0.12 : 0.12);
    canvas.save();
    canvas.rotate(leverSwing);
    canvas.drawLine(Offset(cageR * 0.08, cageR * 0.10),
        Offset(cageR * 0.30, cageR * 0.26), lever);
    canvas.restore();

    canvas.restore();
  }

  /// ④ 寶石軸承：ruby radialGradient（#c0392b→#6b0f1a）＋白高光。
  /// 光源固定（高光恆在左上）——只轉機械，真實感的一半（skill）。
  void _drawJewels(Canvas canvas, double r) {
    const jewelR = 2.6;
    for (final c in [
      Offset.zero, // 錶心
      Offset(-r * 0.42, -r * 0.34), // 齒輪 A
      Offset(r * 0.40, r * 0.30), // 齒輪 B
    ]) {
      final jr = jewelR * (1 + r / 400);
      final p = Paint()
        ..shader = RadialGradient(
          center: Alignment.topLeft,
          colors: [const Color(0xFFE05A50), const Color(0xFFC0392B), const Color(0xFF6B0F1A)],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: jr));
      canvas.drawCircle(c, jr, p);
      // 白高光（方向不動）
      canvas.drawCircle(
          c + Offset(-jr * 0.35, -jr * 0.35), jr * 0.28,
          Paint()..color = Colors.white.withValues(alpha: 0.75));
    }
    // 藍鋼螺絲（radialGradient #3b5ea8→#1b2a55＋一字槽）×4 固定方位
    for (final c in [
      Offset(-r * 0.72, -r * 0.16),
      Offset(r * 0.70, -r * 0.42),
      Offset(r * 0.62, r * 0.52),
      Offset(-r * 0.58, r * 0.60),
    ]) {
      final sr = 2.2 * (1 + r / 500);
      final sp = Paint()
        ..shader = RadialGradient(
          colors: [const Color(0xFF3B5EA8), const Color(0xFF1B2A55)],
        ).createShader(Rect.fromCircle(center: c, radius: sr));
      canvas.drawCircle(c, sr, sp);
      canvas.drawLine(c - Offset(sr * 0.8, 0), c + Offset(sr * 0.8, 0),
          Paint()
            ..color = Colors.black.withValues(alpha: 0.6)
            ..strokeWidth = 0.8);
    }
  }

  /// ⑤ 針＝手工 Path 符號（[2026-11-22 Blue 三病修正] 拋棄字型）：
  /// ？＝時針（鉤弧＋尾）、！＝分針（直桿）——兩者的（.）**畫在錶心絕對
  /// 座標 Offset.zero**，數學保證同心（字型版被 text metrics 綁架不可能精確）。
  /// 粗細統一 w、單一金屬色（SweepGradient 拋光鋼）、光源固定（漸層在
  /// 螢幕座標建立——旋轉的是 path 點不是 shader）、針影右下偏移（真實感）。
  void _drawHands(Canvas canvas, double r, DateTime now) {
    final thetaH = tourbillonHourAngleDegrees(now);
    final thetaM = tourbillonMinuteAngleDegrees(now);
    final w = math.max(2.5, r * 0.042); // 兩針統一粗細（印刷體符號感）

    // 金屬漸層（拋光鋼：暗→亮→中→暗一圈，模擬環境反射）——固定座標
    final metal = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: const [
          Color(0xFF3A4149), Color(0xFFF4F7FA), Color(0xFF9AA5B1),
          Color(0xFFE8EDF2), Color(0xFF3A4149),
        ],
        stops: const [0.0, 0.22, 0.5, 0.75, 1.0],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    final shadowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..color = Colors.black.withValues(alpha: 0.38);

    // ？時針（短 L=0.52r）、！分針（長 L=0.80r）
    final qPath = _questionGlyphPath(r * 0.52, thetaH, w);
    final ePath = _exclamGlyphPath(r * 0.80, thetaM, w);

    // 針影（光源固定→右下偏移）
    canvas.save();
    canvas.translate(w * 0.5, w * 0.7);
    canvas.drawPath(qPath, shadowPaint);
    canvas.drawPath(ePath, shadowPaint);
    canvas.restore();
    // 本體
    canvas.drawPath(qPath, metal);
    canvas.drawPath(ePath, metal);

    // 共用（.）：錶心金屬軸帽＋螺絲高光（光源固定左上）——兩針的點＝這一點
    final capR = math.max(4.0, r * 0.062);
    final cap = Paint()
      ..shader = RadialGradient(
        center: Alignment.topLeft,
        colors: const [Color(0xFFEFF3F6), Color(0xFF8E97A3), Color(0xFF23272C)],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: capR));
    canvas.drawCircle(Offset.zero, capR, cap);
    canvas.drawCircle(Offset.zero, capR, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.3));
    canvas.drawCircle(Offset(-capR * 0.3, -capR * 0.3), capR * 0.22,
        Paint()..color = Colors.white.withValues(alpha: 0.85));

    // 中心光點：亮度=相遇函數（正午全局最亮），radialGradient 暖金光暈
    final b = tourbillonGlowBrightness(thetaH, thetaM);
    final glowR = r * (0.14 + 0.16 * b);
    canvas.drawCircle(
      Offset.zero,
      glowR,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Color.lerp(const Color(0xFF3A2A10), const Color(0xFFFFE9B0), b)!,
            Color.lerp(const Color(0xFF241A08), const Color(0xFFE8B95A), b)!
                .withValues(alpha: 0.55 * b + 0.1),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
          radius: 1.0,
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: glowR)),
    );
  }

  /// 螢幕座標點旋轉（針角 θ，12點=0° 順時針）。
  Offset _rot(Offset p, double thetaDeg) {
    final a = thetaDeg * math.pi / 180.0;
    final c = math.cos(a), s = math.sin(a);
    return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }

  /// ！分針 path：直桿（0,−0.96L)→(0,−0.16L)）。點另由軸帽畫（同心保證）。
  Path _exclamGlyphPath(double L, double thetaDeg, double w) {
    final p = Path();
    final top = _rot(Offset(0, -0.95 * L), thetaDeg);
    final bottom = _rot(Offset(0, -0.24 * L), thetaDeg);
    p.moveTo(top.dx, top.dy);
    p.lineTo(bottom.dx, bottom.dy);
    return p;
  }

  Path _questionGlyphPath(double L, double thetaDeg, double w) {
    // ？印刷體造型：3/4 圓鉤（開口朝左下）＋尾收向錶心上方（留白→點=軸帽）
    final cy = -0.60 * L, cr = 0.27 * L;
    final p = Path();
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      // -60°（右下）→ -240°（經頂點→左側→左下）：開口朝左下
      final a = (-60.0 - 180.0 * i / steps) * math.pi / 180.0;
      final pt = _rot(Offset(cr * math.cos(a), cy + cr * math.sin(a)), thetaDeg);
      if (i == 0) {
        p.moveTo(pt.dx, pt.dy);
      } else {
        p.lineTo(pt.dx, pt.dy);
      }
    }
    // 尾：弧末端（左下）→曲線→(0,-0.22L)（軸帽上方留白）
    final aEnd = -240.0 * math.pi / 180.0;
    final endPt = _rot(Offset(cr * math.cos(aEnd), cy + cr * math.sin(aEnd)), thetaDeg);
    final ctrl = _rot(Offset(-0.05 * L, -0.30 * L), thetaDeg);
    final to = _rot(Offset(0, -0.22 * L), thetaDeg);
    p.moveTo(endPt.dx, endPt.dy);
    p.quadraticBezierTo(ctrl.dx, ctrl.dy, to.dx, to.dy);
    return p;
  }

  /// ⑥ 玻璃：頂弧 white→transparent 反光＋內陰影圈。
  void _drawGlass(Canvas canvas, double r) {
    final glass = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.center,
        colors: [Colors.white.withValues(alpha: 0.16), Colors.transparent],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    canvas.drawCircle(Offset.zero, r, glass);
    canvas.drawCircle(
      Offset.zero,
      r - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.30),
            Colors.black.withValues(alpha: 0.35),
          ],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
    );
  }

  @override
  bool shouldRepaint(covariant TourbillonDialPainter old) => false;
}
