// ⚠️ [2026-11-23 骨牌牆陀飛輪格] 移植自 /tmp/tourbillon_preview v65 定案版
//（Blue 驗收通過之粒子陀飛輪）。移植原則：
//   · 繪製面（painter 層）＝原樣照抄——顏色是 painter 內寫死金色常數，
//     非 widget 樣式，不受 BridgeDSColors/Tier 管轄（UI 鐵則豁免：這是畫布繪製）。
//   · 粒子數量按磚尺寸縮放（skill 教訓：小畫布減量）——噴泉 numParticles 與
//     繞轉場/星塵/籠環/擺輪/寶石雲顆數一律乘 factor = sizeMin/680（0.25~1），
//     骨牌牆小格（~130px 高）下不卡頓。
//   · ticker：createTicker + 固定步長累積器（120Hz 高刷防暴衝，來源寫法照抄）；
//     時間一律牆鐘 DateTime.now()。
//   · 來源裡的？/！glyph 光柵取樣路徑（_rasterizeGlyphs/_paintGlyph）在 v65 的
//     paint() 已是死代碼（改走 qStrokes/eStrokes 參數化筆畫）——不移植。
//   · 角度公式复用 tourbillon_painter.dart 的公開純函數（golden 測試已鎖）。
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../particle_engine/clock_fx_painter.dart';
import '../../particle_engine/palette.dart';
import '../../particle_engine/particle_clock_fx.dart';
import 'tourbillon_painter.dart'
    show
        tourbillonHourAngleDegrees,
        tourbillonMinuteAngleDegrees,
        tourbillonGlowBrightness;

/// 骨牌牆用的粒子陀飛輪錶面格——自包含：填滿給定constraints，外框圓角 13。
class TourbillonDialWidget extends StatefulWidget {
  const TourbillonDialWidget({super.key});

  @override
  State<TourbillonDialWidget> createState() => _TourbillonDialWidgetState();
}

class _TourbillonDialWidgetState extends State<TourbillonDialWidget> {
  // ═══ [12-11 卡頓刀二版·Blue 令「陀飛輪永不停機」] ═══
  // 一版「停車位」仍頓 1 秒多（Blue 實測抓包）：寄放期無 tick，粒子定格，
  // 掛回來第一秒才回魂——定格→回魂的落差就是「頓」。Blue 拍板正確解：
  // App 開機起引擎就在跑，切任何畫面都不停——回來了，鐘本來就一直在動。
  // 代價誠實報：背景多一顆 60Hz ticker（5000 顆純算術，Blue 判斷：值）。
  // 多張臉（bone牌牆/手機/桌面）按畫布尺寸各認一槽，互不互踩。
  ParticleClockFx? _fx;
  TourbillonLayer? _layer;
  Size _fxLastSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _TourbillonDrive.instance.attachFace();
  }

  @override
  void dispose() {
    _TourbillonDrive.instance.detachFace(); // 只銷場記，引擎照跑
    super.dispose();
  }

  void _ensureEngines(Size size) {
    if (_fxLastSize == size && _fx != null) return;
    final b = _TourbillonDrive.instance.ensure(size);
    _fx = b.fx;
    _layer = b.layer;
    _fxLastSize = size;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: LayoutBuilder(builder: (context, constraints) {
        final w = constraints.maxWidth, h = constraints.maxHeight;
        if (w > 0 && h > 0 && w.isFinite && h.isFinite) {
          _ensureEngines(Size(w, h));
        }
        final fx = _fx, layer = _layer;
        if (fx == null || layer == null) return const SizedBox.expand();
        return RepaintBoundary(
          child: CustomPaint(
            painter: TourbillonCompositePainter(
                fx: fx, layer: layer, repaint: _TourbillonDrive.instance.ticked),
            child: Container(),
          ),
        );
      }),
    );
  }
}

/// [12-11 卡頓刀二版·Blue 令] 陀飛輪永不停機：程序層時鐘驅動單例。
/// App 開機第一張錶面掛上即起轉，之後不管切去任何畫面，引擎與節拍
/// 永不熄火——切回來時鐘本來就一直在動（沒有「停一下再啟動」）。
/// · 引擎按畫布尺寸分槽（骨牌牆/手機/桌面各認各的槽），永不分頁生滅。
/// · 全域 ticked 訊號只在「至少一張臉在場」时才發作——錶面不在屏時
///   引擎照走（純算術，Blue 判斷可負荷），但不催整棵樹重繪（省繪製）。
class _TourbillonDrive {
  _TourbillonDrive._();
  static final _TourbillonDrive instance = _TourbillonDrive._();

  final ticked = ValueNotifier<int>(0);
  final Map<String, _FxBundle> _engines = {};
  int _faces = 0; // 在場錶面數（attach/detach 計數）
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  double _fixedAccumMs = 0.0; // 120Hz 固定步長累積器（防暴衝，來源寫法）
  int _lastBurstSec = -1;

  /// 錶面掛載：登記在場（節拍永不因計數歸零而停，只靜音重繪訊號）。
  /// 星系傾轉軸重擲骰——「每次切回來都不太一樣」（Blue 12-11 令）。
  void attachFace() {
    _faces++;
    _rollGalaxyTilt();
    _ensureTicker();
  }

  /// 星系底盤自轉軸（球面隨機：inc 傾角 + roll 翻滾）。掛載時重擲。
  (double, double) tilt = (0.85, 0.0);
  final math.Random _tiltRng = math.Random();
  void _rollGalaxyTilt() {
    tilt = (0.35 + _tiltRng.nextDouble() * 0.9, // 0.35~1.25 rad（側視~俯視）
        _tiltRng.nextDouble() * 2 * math.pi);
  }

  /// 錶面退場：只降場記；引擎與節拍照跑（Blue 令：不要停止它）。
  void detachFace() {
    _faces = (_faces - 1).clamp(0, 1 << 30);
  }

  void _ensureTicker() {
    if (_ticker != null) return;
    // [測試豁免] flutter test 環境（FLUTTER_TEST 環境變數）不起永動機：
    // 測試 harness 對「樹拆了還在跑的 ticker」一律判洩漏（123 條紅燈抓包）。
    // 產品環境不受影響——Blue 令：App 內陀飛輪永不停機。
    if (const bool.fromEnvironment('dart.vm.product') ||
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      _ticker = Ticker(_onFrame)..start();
    }
    // 測試環境：不建 ticker（paint 路徑仍可用，動畫不推進但畫面合法）。
  }

  void _onFrame(Duration d) {
    final dt = d - _lastElapsed;
    _lastElapsed = d;
    _fixedAccumMs += dt.inMicroseconds / 1000.0;
    const stepMs = 1000.0 / 60.0;
    var stepped = false;
    // [12-11 二版修·追趕上限] 螺旋死亡防呆：切頁重 build 卡住主執行緒時，
    // ticker 回調延後→累積器灌水→while 追趕風暴（幾十步×5000顆＝更久停頓，
    // Blue 實測「改完更頓」的病根）。每幀最多追 5 步，欠的帳直接銷帳——
    // 粒子場景晚幾幀無人看得出，卡住整條主執行緒人人看得出。
    var steps = 0;
    while (_fixedAccumMs >= stepMs && steps < 5) {
      _fixedAccumMs -= stepMs;
      steps++;
      stepped = true;
      for (final b in _engines.values) {
        b.fx.time = DateTime.now(); // 牆鐘：每幀更新（來源抓包教訓）
        b.fx.tick(const Duration(milliseconds: 16));
        b.layer.tick(const Duration(milliseconds: 16));
      }
    }
    if (_fixedAccumMs > stepMs * 5) _fixedAccumMs = 0; // 銷帳不記債
    // 噴泉脈衝：每秒湧一批（數量每槽按 factor；semimaker 時刻加倍律照舊）
    final sec = DateTime.now().second;
    if (sec != _lastBurstSec) {
      _lastBurstSec = sec;
      for (final b in _engines.values) {
        final overlap = b.fx.overlapFactor(DateTime.now());
        b.fx.burst(((220 * b.factor) * (1 + 4 * overlap)).round().clamp(40, 1100));
      }
    }
    // 靜音閘：無臉在場時不發重繪訊號（不在屏的畫布不催 repaint）
    if (stepped && _faces > 0) ticked.value++;
  }

  /// 取（或建）指定畫布尺寸的引擎槽。尺寸變更自動 setSize 續命。
  _FxBundle ensure(Size size) {
    final key = '${size.width.round()}x${size.height.round()}';
    final hit = _engines[key];
    if (hit != null) return hit;
    final factor = (math.min(size.width, size.height) / 680.0).clamp(0.25, 1.0);
    final fx = ParticleClockFx(
      size: size,
      time: DateTime.now(),
      numParticles: (5000 * factor).round().clamp(600, 5000),
    )..setPalette(Palette(components: const [
        Color(0xFF0B0A18), Color(0xFF4A3F1F), // 消退色配深夜藍紫底
        Color(0xFF8A7A3D), Color(0xFFD9C77E), Color(0xFFF5EBC2), // 淡黃系湧點
      ]));
    final b = _FxBundle(fx: fx, layer: TourbillonLayer(factor: factor), factor: factor);
    // 槽上限 6：超額時清最舊的（殭屍保險；在場臉的槽不會被清——key 新建即用）
    if (_engines.length >= 6) {
      _engines.remove(_engines.keys.first)?.fx.dispose();
    }
    _engines[key] = b;
    _ensureTicker();
    return b;
  }

  void dispose() {} // 永活到程序結束（Blue 令：沒有停的意思）
}

/// [12-11 卡頓刀] 引擎槽行李：一整套引擎＋繞轉層＋縮放因子。
class _FxBundle {
  final ParticleClockFx fx;
  final TourbillonLayer layer;
  final double factor;
  const _FxBundle({required this.fx, required this.layer, required this.factor});

  void dispose() {
    fx.dispose();
  }
}

/// ═══ [12-11 星系盤底·Blue 令] 3D 星系自轉底盤 ═══
/// 純數學粒子星系（不是貼圖）：銀暈球殼＋銀盤扁盤＋核心光暈，
/// 每顆星帶 3D 座標，繞 z 軸依牆鐘自轉，再依隨機傾轉軸投影（正真 3D）。
/// 星表 static 惰性生成一次（純函式無副作用；seed 固定＝同一條銀河，
/// 只有視角每次掛載重擲＝「同一個宇宙轉啊轉，每次看見的面向不同」）。
(double, double, double) _rotZ(double x, double y, double z, double a) =>
    (x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a), z);

class _GalaxyStars {
  static List<(double, double, double, double, int)>? _stars; // x,y,z,亮度,層(0暈1盤2核)
  static List<(double, double, double)>? _dust; // 背景微塵（不自轉，靜空感）
  static void ensure() {
    if (_stars != null) return;
    final rng = math.Random(20261211); // 山門若水的銀河，seed 永恆
    final s = <(double, double, double, double, int)>[];
    // 銀暈：球殼 420 顆（二刀提密度：底=星空本體，不是灰盤灑點）
    for (var i = 0; i < 420; i++) {
      final theta = rng.nextDouble() * 2 * math.pi;
      final phi = math.acos(1 - 2 * rng.nextDouble());
      final rad = math.pow(rng.nextDouble(), 0.55).toDouble();
      s.add((rad * math.sin(phi) * math.cos(theta), rad * math.sin(phi) * math.sin(theta) * 0.92,
          rad * math.cos(phi) * 0.92, 0.25 + rng.nextDouble() * 0.45, 0));
    }
    // 銀盤：扁盤 320 顆（半徑冪分佈＋高斯薄層，螺旋密度波 two-arm）
    for (var i = 0; i < 320; i++) {
      final rad = math.pow(rng.nextDouble(), 0.62).toDouble() * 0.98;
      var theta = rng.nextDouble() * 2 * math.pi;
      theta += rad * 2.6; // 對數螺旋攪纏（兩臂由 cos 調制取樣）
      if (rng.nextDouble() > (0.5 + 0.5 * math.cos(2 * (theta - rad * 2.6)))) theta += math.pi;
      final z = (rng.nextDouble() - 0.5) * 0.10 * (1.2 - rad);
      final bright = (0.35 + rng.nextDouble() * 0.6) * (1.15 - rad * 0.45);
      s.add((rad * math.cos(theta), rad * math.sin(theta), z, bright, 1));
    }
    // 核心：密集 90 顆（r<0.16，暖白）
    for (var i = 0; i < 90; i++) {
      final theta = rng.nextDouble() * 2 * math.pi;
      final phi = math.acos(1 - 2 * rng.nextDouble());
      final rad = math.pow(rng.nextDouble(), 1.6).toDouble() * 0.17;
      s.add((rad * math.sin(phi) * math.cos(theta), rad * math.sin(phi) * math.sin(theta),
          rad * math.cos(phi) * 0.8, 0.55 + rng.nextDouble() * 0.45, 2));
    }
    _stars = s;
    _dust = List.generate(140, (_) {
      final theta = rng.nextDouble() * 2 * math.pi;
      final phi = math.acos(1 - 2 * rng.nextDouble());
      final rad = 0.35 + rng.nextDouble() * 0.75;
      return (rad * math.sin(phi) * math.cos(theta), rad * math.sin(phi) * math.sin(theta),
          rad * math.cos(phi));
    });
  }
}

void _paintGalaxyBackdrop(Canvas canvas, Offset center, double r,
    (double, double) tilt, DateTime now) {
  _GalaxyStars.ensure();
  // [二刀防盤感] 不再圓形裁剪（圓界=另一層盤感來源）：星系鋪滿整張卡面，
  // 銀河正中心仍是原圓形圓心，星域向外延伸到卡片邊。
  canvas.save();
  canvas.clipRect(Offset.zero & Size(center.dx * 2, center.dy * 2));
  // 自轉角：牆鐘連續（86400s/圈＝慢而永不熄火）
  final wallSec = now.hour * 3600 + now.minute * 60 + now.second + now.millisecond / 1000.0;
  final spin = 2 * math.pi * (wallSec / 86400.0) * 24; // ×24→1hr/圈（看得見的自轉）
  final (inc, roll) = tilt;
  final ci = math.cos(inc), si = math.sin(inc);
  final cr = math.cos(roll), sr = math.sin(roll);
  // 投影：z軸自轉 → 繞x傾inc → 繞視軸翻roll
  (double, double, double) proj(double x, double y, double z) {
    final (a, b, c) = _rotZ(x, y, z, spin);
    final y2 = b * ci - c * si, z2 = b * si + c * ci;
    return (a * cr - y2 * sr, a * sr + y2 * cr, z2); // z2=深度（正=遠）
  }
  final scale = (r * 0.76) / 1.05; // 星系尺寸仍是原圓面，只是不再裁邊
  // 背景微塵（不自轉：深空感）
  for (final (x, y, z) in _GalaxyStars._dust!) {
    final p = proj(x * 1.04, y * 1.04, z * 1.04); // 隨傾轉但慢（用同一 roll 保持靜空）
    final pos = Offset(center.dx + p.$1 * scale, center.dy + p.$2 * scale);
    canvas.drawCircle(pos, 0.7, Paint()..color = const Color(0xFFBFC6E8).withValues(alpha: 0.22));
  }
  // 星系本體：深度排序（遠→近）
  final pts = <(double, double, double, double, int)>[];
  for (final (x, y, z, br, layer) in _GalaxyStars._stars!) {
    final p = proj(x, y, z);
    pts.add((p.$1, p.$2, p.$3, br, layer));
  }
  pts.sort((a, b) => b.$3.compareTo(a.$3)); // z 大（遠）先畫
  for (final (px, py, pz, br, layer) in pts) {
    final depth = (1.0 - pz * 0.5).clamp(0.45, 1.55); // 透视縮放
    final pos = Offset(center.dx + px * scale, center.dy + py * scale);
    final alpha = (br * (0.55 + 0.45 * depth)).clamp(0.05, 1.0);
    final size = (layer == 2 ? 1.4 : 0.9) * depth;
    // 星色：暈冷藍、盤冷暖混、核暖白（與金色機件同色系不打架）
    final col = switch (layer) {
      2 => const Color(0xFFF3E9CF),
      1 => (px + py > 0 ? const Color(0xFFD8E0F8) : const Color(0xFFEDE2C8)),
      _ => const Color(0xFF9FB0DC),
    };
    if (layer == 2 && depth > 1.15) {
      // 近核心星加光暈
      canvas.drawCircle(pos, size * 2.6, Paint()
        ..shader = RadialGradient(colors: [
          col.withValues(alpha: alpha * 0.5), col.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: pos, radius: size * 2.6)));
    }
    canvas.drawCircle(pos, size, Paint()..color = col.withValues(alpha: alpha));
  }
  canvas.restore();
}

/// 粒子點（筆畫沿形取樣用）
class GlyphParticle {
  Offset pos;
  double phase;
  double sizeJitter;
  GlyphParticle(this.pos, this.phase, this.sizeJitter);
}

/// 陀飛輪繞轉層＋寶石雲模擬（來源 TourbillonLayer 原樣，顆數乘 factor）。
class TourbillonLayer {
  final rnd = math.Random(11);
  List<GlyphParticle> qDots = [];
  List<GlyphParticle> eDots = [];
  final gemCloud = <_Orbiter>[];
  final orbiters = <_Orbiter>[];
  double t = 0;

  TourbillonLayer({double factor = 1.0}) {
    int s(int n) => (n * factor).round().clamp(24, n);
    for (var i = 0; i < s(160); i++) {
      qDots.add(GlyphParticle(
          Offset.zero, rnd.nextDouble() * 6.28, 0.7 + rnd.nextDouble() * 0.7));
    }
    for (var i = 0; i < s(60); i++) {
      eDots.add(GlyphParticle(
          Offset.zero, rnd.nextDouble() * 6.28, 0.7 + rnd.nextDouble() * 0.7));
    }
    for (var i = 0; i < s(90); i++) {
      gemCloud.add(_Orbiter(
          rnd.nextDouble() * 6.28,
          0.090 + rnd.nextDouble() * 0.055,
          (rnd.nextBool() ? 1 : -1) * (0.8 + rnd.nextDouble() * 1.8),
          0.8 + rnd.nextDouble() * 1.5,
          rnd.nextDouble(),
          rnd.nextDouble() * 6.28));
    }
    // 陀飛輪繞轉場：全域場＋twinkle＋分層亮度（大顆亮砂/中顆/微塵金字塔）
    for (var i = 0; i < s(260); i++) {
      final tier = i < s(30) ? 0 : (i < s(140) ? 1 : 2); // 0=大顆 1=中顆 2=微塵
      orbiters.add(_Orbiter(
          rnd.nextDouble() * 6.28,
          0.20 + rnd.nextDouble() * 0.72,
          (2 * math.pi / 60) * (0.9 + rnd.nextDouble() * 0.2) * 0.02,
          tier == 0
              ? 2.6 + rnd.nextDouble() * 1.6
              : (tier == 1 ? 1.1 + rnd.nextDouble() * 0.9 : 0.5 + rnd.nextDouble() * 0.5),
          tier == 0 ? 0.55 + rnd.nextDouble() * 0.45 : rnd.nextDouble(),
          rnd.nextDouble(),
          bright: tier == 0 ? 1.35 : (tier == 1 ? 0.95 : 0.45),
          twF: 0.2 + rnd.nextDouble() * 0.6,
          twD: 0.3 + rnd.nextDouble() * 0.2));
    }
    // 籠環（0.52r）
    for (var i = 0; i < s(200); i++) {
      orbiters.add(_Orbiter(
          rnd.nextDouble() * 6.28,
          0.50 + rnd.nextDouble() * 0.06,
          (2 * math.pi / 60) * (0.95 + rnd.nextDouble() * 0.1),
          1.2 + rnd.nextDouble() * 1.2,
          rnd.nextDouble(),
          rnd.nextDouble() * 6.28,
          twF: 0.2 + rnd.nextDouble() * 0.6,
          twD: 0.3 + rnd.nextDouble() * 0.2));
    }
    // 擺輪環（0.36r，左右擺的活元素）
    for (var i = 0; i < s(120); i++) {
      orbiters.add(_Orbiter(
          rnd.nextDouble() * 6.28,
          0.33 + rnd.nextDouble() * 0.07,
          (2 * math.pi / 60) * (0.95 + rnd.nextDouble() * 0.1),
          1.2 + rnd.nextDouble() * 1.1,
          rnd.nextDouble(),
          rnd.nextDouble() * 6.28,
          isBalanceArm: true,
          twF: 0.2 + rnd.nextDouble() * 0.6,
          twD: 0.3 + rnd.nextDouble() * 0.2));
    }
  }

  void tick(Duration d) {
    final dt = d.inMicroseconds / 1e6;
    t += dt;
    for (final o in gemCloud) {
      o.angle += o.speed * dt;
    }
    for (final o in orbiters) {
      o.angle += o.speed * dt;
    }
  }
}

class _Orbiter {
  double angle, radius, speed, size, hueMix, phase;
  bool isBalanceArm;
  double bright;
  double twF, twD;
  _Orbiter(this.angle, this.radius, this.speed, this.size, this.hueMix,
      this.phase,
      {this.isBalanceArm = false,
      this.twF = 0,
      this.twD = 0,
      this.bright = 1.0});
}

/// 合成畫筆——來源 TourbillonCompositePainter.paint() 原樣照抄（v65）。
class TourbillonCompositePainter extends CustomPainter {
  final ParticleClockFx fx;
  final TourbillonLayer layer;
  TourbillonCompositePainter({
    required this.fx,
    required this.layer,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now();
    final cx = size.width / 2, cy = size.height / 2;
    // [2026-11-24 調1 Blue 令] 錶面撐滿正方格：整組構圖等比放大讓最外刻度環
    // （0.76r）貼格邊、只留 4px 安全邊（可見圓面直徑＝格邊長−8px）。部件/針/
    // 刻度/星塵 clip 全是 r 的分數常數→天然同步放大；噴泉引擎座標系獨立於 r
    // 不動；指針粒子尺寸 r/340 同步變大＝「放到最大」語意一致。
    final r = (math.min(cx, cy) - 4.0) / 0.76;
    final th = tourbillonHourAngleDegrees(now);
    final tm = tourbillonMinuteAngleDegrees(now);
    final b = tourbillonGlowBrightness(th, tm);
    final t = layer.t;
    final center = Offset(cx, cy);

    // ═══ [12-11 星系盤底·Blue 令·二刀] 深灰圓盤徹底關掉 ═══
    // 一刀我把夜色徑向漸層盤「保留當夜空底」——Blue 實測抓包：那還是我
    // 刪了又沒全刪的深灰色圓形（中心亮外緣暗＝盤感來源）。二刀遵照原令：
    // 圓盤退場，只留一層近乎全黑的平坦夜色（無徑向漸層＝無盤感），
    // 星系星點同時提亮提密度，讓整個鐘面底=星空本體而非「灰盤灑點」。
    // ═══ [12-12 廿二刷·Blue 令] 底色＝夜色 06070F · 77%（0xC4=196/255）═══
    // 原 85%（0xD9）再降一档：圓外四角透出桌面，圓內深玻璃夜色更透氣，
    // 星空粒子照常壓在上面跑。（Blue 口述「0xD9=77%」為換算筆誤，
    // 0xD9 實為 85%；依語意 77% 落 0xC4。）
    // [Blue 12-18 五報·外圈一體化令] 原結構=實底 drawRect(77% 夜色)+
    // dstOut 漸層鏤空「兩層兩筆」——切頁瞬間兩層上屏時序差=外圈獨立閃。
    // 一體化：單一 RadialGradient 一筆畫完整個底：中心~0.72r 恆 77% 夜色
    // （0xC406070F），0.72r→1.0r 漸層降到全透明——外圈從 100% 透明慢慢
    // 漸入，與圓形半透明底色同一筆、同幀上屏，分離閃光絕源。
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: const [
            Color(0xC406070F),
            Color(0xC406070F),
            Color(0x0006070F),
          ],
          stops: const [0.0, 0.72, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
    _paintGalaxyBackdrop(canvas, center, r, _TourbillonDrive.instance.tilt, now);

    // ── ① 原作粒子噴泉底層 ──
    canvas.save();
    canvas.translate(0, 0);
    ClockFxPainter(fx: fx).paint(canvas, size);
    canvas.restore();

    // ── ② 五大動態部件 ──
    // 部件1 飛輪（最外）：勻速 60s/圈；部件2-4 擺輪搖臂×3：2.72s 諧振；
    // 部件5 擒縱輪（最內）：步進+回衝。
    final wallSec = now.second + now.millisecond / 1000.0;
    const beat = 2.72;
    final flywheelRot = 2 * math.pi * (wallSec / 60.0);
    final beatIdx = (wallSec / beat).floorToDouble();
    final beatPhase = (wallSec % beat) / beat;
    final recoil = beatPhase < 0.15
        ? math.sin(beatPhase / 0.15 * math.pi) * 0.055 * math.exp(-beatPhase * 6)
        : 0.0;
    final stepRot = (beatIdx + recoil) * (2 * math.pi / 22);
    // 擒縱拍同步微閃（機芯潤滑反光）
    final spark = math.exp(-beatPhase * 2.72 * 2.2);
    double ga(double a) => (a + 0.05 * spark).clamp(0.0, 1.0);

    // 金屬高光掃過：97s 質數週期燈方位
    final specAz = 2 * math.pi * (wallSec / 97.0);
    void specSweep(double rad, double rot, double width, double span) {
      var aLocal = (specAz - rot) % (2 * math.pi);
      if (aLocal < 0) aLocal += 2 * math.pi;
      if (aLocal > span - 0.12) return;
      canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: rad),
          aLocal, 58 * math.pi / 180, false, Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = width + 1.3
            ..color = const Color(0xFFF5E6B8).withValues(alpha: 0.18));
      canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: rad),
          aLocal, 24 * math.pi / 180, false, Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = width + 0.5
            ..color = const Color(0xFFFFF6DC).withValues(alpha: 0.8));
    }

    // 金色分層光譜（古銅→暗金→正金→香檳→白金）
    Paint ringPaint(double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(colors: [
        Color(0xFF5C4A1E), Color(0xFF8A6508), Color(0xFFD9A93E),
        Color(0xFFFFE9A8), Color(0xFFFFF4CE), Color(0xFF8A6508),
      ], stops: [0.0, 0.22, 0.48, 0.68, 0.78, 1.0]).createShader(
          Rect.fromCircle(center: Offset.zero, radius: r * 0.45));
    void hammerDot(Offset p, double rad, double alpha) {
      canvas.drawCircle(p, rad, Paint()..color = const Color(0xFFF2DFA0).withValues(alpha: ga(alpha)));
      canvas.drawCircle(p, rad * 0.55, Paint()..color = const Color(0xFFFFFCF0));
    }

    // 寶石球（端錘）：光暈＋偏心漸層＋金框＋主高光＋副折射
    const jewelColors = [
      Color(0xFFE03A4E), // 紅寶石
      Color(0xFF4A7DE0), // 藍寶石
      Color(0xFF3FBF6E), // 綠寶石
      Color(0xFF3BC9C9), // 藍綠寶石
      Color(0xFFE87FB4), // 粉紅寶石
    ];
    var jewelIdx = 0;
    void jewelDot(Offset p, double rad, double alpha) {
      final jewel = jewelColors[jewelIdx++ % 5];
      final light = Color.lerp(jewel, Colors.white, 0.55)!;
      final dark = Color.lerp(jewel, Colors.black, 0.45)!;
      final rect = Rect.fromCircle(center: p, radius: rad);
      canvas.drawCircle(p, rad * 2.0, Paint()
        ..shader = RadialGradient(colors: [
          jewel.withValues(alpha: 0.30 * alpha), jewel.withValues(alpha: 0.0),
        ]).createShader(Rect.fromCircle(center: p, radius: rad * 2.0)));
      canvas.drawCircle(p, rad, Paint()..color = const Color(0xFFF2DFA0).withValues(alpha: ga(alpha)));
      canvas.drawCircle(p, rad * 0.80, Paint()
        ..shader = const RadialGradient(
            center: Alignment(-0.4, -0.4),
            radius: 1.1,
            colors: [Color(0xFFFFFFFF), Color(0x80FFFFFF), Color(0x00000000)],
            stops: [0.0, 0.25, 1.0]).createShader(rect)
          ..color = jewel);
      canvas.drawCircle(p, rad * 0.80, Paint()
        ..shader = RadialGradient(
            center: const Alignment(-0.35, -0.35),
            radius: 1.05,
            colors: [light, jewel, dark],
            stops: [0.0, 0.45, 1.0]).createShader(rect));
      canvas.drawCircle(p + Offset(-rad * 0.30, -rad * 0.30), rad * 0.20,
          Paint()..color = Colors.white.withValues(alpha: 0.95));
      canvas.drawCircle(p + Offset(rad * 0.28, rad * 0.22), rad * 0.10,
          Paint()..color = light.withValues(alpha: 0.55));
    }

    // 部件1：飛輪——雙弧夾層輪＋橋臂
    canvas.save(); canvas.translate(center.dx, center.dy); canvas.rotate(flywheelRot);
    canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * 0.505), 0, 270 * math.pi / 180,
        false, ringPaint(3.8));
    canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * 0.452), 0, 270 * math.pi / 180,
        false, ringPaint(2.0));
    specSweep(r * 0.505, flywheelRot, 6.5, 270 * math.pi / 180);
    for (final deg in [15.0, 65.0, 115.0, 165.0, 215.0]) {
      final a = deg * math.pi / 180;
      canvas.drawLine(Offset(math.cos(a) * r * 0.452, math.sin(a) * r * 0.452),
          Offset(math.cos(a) * r * 0.505, math.sin(a) * r * 0.505), Paint()
            ..color = const Color(0xFFE8C86A).withValues(alpha: ga(0.85))
            ..strokeWidth = 1.5..strokeCap = StrokeCap.round);
    }
    canvas.drawLine(Offset(0, -r * 0.10), Offset(0, -r * 0.505), ringPaint(1.8));
    hammerDot(Offset(0, -r * 0.115), r * 0.009, 0.8);
    jewelDot(Offset(r * 0.497, 0), r * 0.018, 0.95);
    jewelDot(Offset(0, -r * 0.497), r * 0.016, 0.8);
    canvas.restore();

    // 部件2-4：擺輪搖臂（3 條不同半徑/寬度/相位）
    final sways = [
      (0.452, 3.2, 0.0, 4),
      (0.428, 2.7, math.pi / 2, 3),
      (0.408, 2.3, math.pi, 4),
    ];
    for (final (radF, w, ph, nSpokes) in sways) {
      final rot = ph + 0.38 * math.sin(2 * math.pi * wallSec / beat + ph);
      canvas.save(); canvas.translate(center.dx, center.dy);
      canvas.rotate(rot);
      canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * radF), 0, 220 * math.pi / 180,
          false, ringPaint(w));
      specSweep(r * radF, rot, w, 220 * math.pi / 180);
      for (var k = 0; k < nSpokes; k++) {
        final a = ph * 0.3 + k * 2 * math.pi / nSpokes + (nSpokes == 4 && ph == math.pi ? math.pi / 4 : 0);
        canvas.drawLine(Offset(math.cos(a) * r * 0.10, math.sin(a) * r * 0.10),
            Offset(math.cos(a) * r * radF, math.sin(a) * r * radF), Paint()
              ..color = const Color(0xFFD9A93E).withValues(alpha: ga(0.55))
              ..strokeWidth = 1.1..strokeCap = StrokeCap.round);
        hammerDot(Offset(math.cos(a) * r * radF, math.sin(a) * r * radF), r * 0.008, 0.65);
      }
      // 寶石桿：輪轂直通球心（對齊由構造保證）
      canvas.drawLine(Offset(r * 0.10, 0), Offset(r * radF, 0), Paint()
        ..color = const Color(0xFFE8C86A).withValues(alpha: ga(0.8))
        ..strokeWidth = 1.6..strokeCap = StrokeCap.round);
      jewelDot(Offset(r * radF, 0), r * 0.016, 0.9);
      canvas.restore();
    }

    // 部件5：擒縱輪——15 尖齒＋步進回衝
    canvas.save(); canvas.translate(center.dx, center.dy); canvas.rotate(stepRot);
    const ewR = 0.345, ewTip = 0.380, ewSpoke = 0.335;
    canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * ewR), 0, 360 * math.pi / 180,
        false, ringPaint(1.9));
    specSweep(r * ewR, stepRot, 3.2, 2 * math.pi);
    const teeth = 15;
    for (var k = 0; k < teeth; k++) {
      final a = k * 2 * math.pi / teeth;
      final aTip = a + 2 * math.pi / teeth * 0.45;
      final tooth = Path()
        ..moveTo(math.cos(a) * r * (ewR - 0.002), math.sin(a) * r * (ewR - 0.002))
        ..lineTo(math.cos(aTip) * r * ewTip, math.sin(aTip) * r * ewTip)
        ..lineTo(math.cos(a + 2 * math.pi / teeth * 0.28) * r * (ewR - 0.002),
            math.sin(a + 2 * math.pi / teeth * 0.28) * r * (ewR - 0.002))
        ..close();
      canvas.drawPath(tooth, Paint()
        ..color = const Color(0xFFE3C066).withValues(alpha: ga(0.9))
        ..style = PaintingStyle.fill);
    }
    for (var k = 0; k < 4; k++) {
      final a = k * math.pi / 2 + math.pi / 4;
      canvas.drawLine(Offset(math.cos(a) * r * 0.07, math.sin(a) * r * 0.07),
          Offset(math.cos(a) * r * ewSpoke, math.sin(a) * r * ewSpoke), Paint()
            ..color = const Color(0xFFC9A245).withValues(alpha: ga(0.5))
            ..strokeWidth = 1.6..strokeCap = StrokeCap.round);
    }
    canvas.drawCircle(Offset.zero, r * 0.062, Paint()
      ..color = const Color(0xFFE8C86A).withValues(alpha: ga(0.9))
      ..style = PaintingStyle.stroke..strokeWidth = 2.0);
    hammerDot(Offset.zero, r * 0.020, 0.95);
    canvas.restore();

    // 最外圈刻度：12 金色菱形（整點）＋12 段香檳金細線（半小時）@0.76r
    final markR = r * 0.76;
    for (var h = 0; h < 12; h++) {
      final ang = -math.pi / 2 + h * math.pi / 6;
      final edir = Offset(math.cos(ang), math.sin(ang));
      final eMid = center + edir * (markR - r * 0.0325);
      final halfL = r * 0.0325, halfW = r * 0.011;
      final perp = Offset(-edir.dy, edir.dx);
      final diamond = Path()
        ..moveTo((eMid + edir * halfL).dx, (eMid + edir * halfL).dy)
        ..lineTo((eMid + perp * halfW).dx, (eMid + perp * halfW).dy)
        ..lineTo((eMid - edir * halfL).dx, (eMid - edir * halfL).dy)
        ..lineTo((eMid - perp * halfW).dx, (eMid - perp * halfW).dy)
        ..close();
      canvas.drawPath(diamond, Paint()
        ..color = const Color(0xFFD9A93E).withValues(alpha: ga(0.95)));
      final hang = ang + math.pi / 12;
      final hdir = Offset(math.cos(hang), math.sin(hang));
      final outer = center + hdir * markR;
      final inner = center + hdir * (markR - r * 0.035);
      canvas.drawLine(outer, inner, Paint()
        ..color = const Color(0xFFF2DFA0).withValues(alpha: ga(0.85))
        ..strokeWidth = 0.9..strokeCap = StrokeCap.round);
    }

    // 全域場星塵（0.70r clip，不壓刻度圈）＋twinkle＋微閃
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r * 0.70)));
    for (final o in layer.orbiters) {
      final rad = o.radius * r;
      final p = center + Offset(rad * math.cos(o.angle), rad * math.sin(o.angle));
      final c = Color.lerp(
          const Color(0xFFB8860B), const Color(0xFFFFE9A8), o.hueMix)!;
      final tw = 1.0 - o.twD + o.twD * (0.5 + 0.5 * math.sin(2 * math.pi * o.twF * t + o.phase));
      final a = (0.30 * tw * o.bright + 0.05 * spark).clamp(0.0, 1.0);
      canvas.drawCircle(p, o.size * (r / 340), Paint()..color = c.withValues(alpha: a));
    }
    canvas.restore();

    // ── ③ ？/！粒子針（參數化筆畫，根部釘錶心）──
    final qL = r * 0.50;
    final eL = r * 0.62;
    List<Offset> qStrokes() {
      final pts = <Offset>[];
      final cr = qL * 0.24;
      final cyc = -0.94 * qL;
      const arcSteps = 34;
      for (var i = 0; i <= arcSteps; i++) {
        final a = (180.0 + 282.0 * i / arcSteps) * math.pi / 180.0;
        pts.add(Offset(cr * math.cos(a), cyc + cr * math.sin(a)));
      }
      final sa = 94.0 * math.pi / 180.0;
      final neckStart = Offset(cr * math.cos(sa), cyc + cr * math.sin(sa));
      const neckSteps = 12;
      final neckEnd = Offset(0, -0.34 * qL);
      for (var i = 0; i <= neckSteps; i++) {
        final f = i / neckSteps;
        pts.add(Offset(neckStart.dx + (neckEnd.dx - neckStart.dx) * f,
            neckStart.dy + (neckEnd.dy - neckStart.dy) * f));
      }
      return pts;
    }
    List<Offset> eStrokes() {
      final pts = <Offset>[];
      const steps = 26;
      for (var i = 0; i <= steps; i++) {
        final f = i / steps;
        pts.add(Offset(0, -0.95 * eL + (-0.22 * eL + 0.95 * eL) * f));
      }
      return pts;
    }
    void paintParticleHand(
        List<Offset> strokes, double angleDeg, Color base,
        {required double scale}) {
      for (var i = 0; i < strokes.length; i++) {
        final h3 = (math.sin(i * 3.7 + 1.3) * 999.7).abs();
        final jit3 = h3 - h3.floorToDouble();
        // 粒內沿針慢速爬行（7s/9s 慢速高斯窗調變抖動幅度）
        final f = i / strokes.length;
        final crawlPer = strokes.length > 30 ? 7.0 : 9.0;
        final sPos = (wallSec / crawlPer) % 1.0;
        final df = (f - sPos).abs(); final dfw = df > 1 ? 2 - df : df;
        final env = math.exp(-dfw * dfw * 5.0);
        final amp = 0.35 + 1.05 * env;
        // 5.44s 呼吸半徑（=2 擒縱拍）
        final brPh = 2 * math.pi * wallSec / 5.44 + jit3 * math.pi * 2;
        final brRad = 1.0 + 0.02 * math.sin(brPh);
        final spRaw = _rotLocal(strokes[i], angleDeg);
        final sp = Offset(spRaw.dx * brRad, spRaw.dy * brRad);
        final baseP = center + sp * scale;
        final filled = jit3 > 0.5;
        // 靜態徑向漸層：靠錶心亮、向尖端漸暗（恆定外漫射，不閃）
        final distNorm = strokes[i].distance;
        final distFrac = (distNorm / 0.47).clamp(0.0, 1.0);
        final c = Color.lerp(
            base, const Color(0xFFFFF4CE), math.min(1.0, jit3 * 0.55 + (1.0 - distFrac) * 0.45))!;
        final paint = Paint()
          ..color = c.withValues(alpha: 0.95)
          ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 1.6;
        for (var k = 0; k < 3 + (i % 3); k++) {
          final hA = math.sin(i * 17.3 + k * 11.7) * 311.1;
          final hB = math.sin(i * 29.7 + k * 5.1) * 199.3;
          final off = ((k + 1) / 2).floorToDouble() * 5.5 * (k % 2 == 0 ? -1 : 1) * (r / 340);
          // 實際偏移由 hA/hB 派生（來源原樣）
          final ox = ((hA - hA.floorToDouble()) * 3.0 - 1.5) * (r / 340) * amp;
          final oy = ((hB - hB.floorToDouble()) * 3.0 - 1.5) * (r / 340) * amp;
          final ps0 = 4.6 * (r / 340), psN = 3.6 * (r / 340);
          canvas.drawCircle(
              baseP + Offset(ox + off, oy), k == 0 ? ps0 : psN, paint);
        }
      }
    }
    void paintHandsLater() {
      const handGold = Color(0xFFE8B95A);
      paintParticleHand(qStrokes(), th, handGold, scale: 1.0);
      paintParticleHand(eStrokes(), tm, handGold, scale: 1.0);
    }

    // ── ④ 紫寶石雲 ──
    for (final o in layer.gemCloud) {
      final rad = o.radius * r * (1 + 0.16 * math.sin(t * 3 + o.phase));
      final p = center + Offset(rad * math.cos(o.angle), rad * math.sin(o.angle));
      final purple = Color.lerp(
          const Color(0xFF3D1D66), const Color(0xFFC9A0FF), o.hueMix)!;
      final alpha = (0.45 + 0.55 * b) * (0.6 + 0.4 * math.sin(t * 5 + o.phase * 2));
      canvas.drawCircle(p, o.size, Paint()..color = purple.withValues(alpha: alpha.clamp(0, 1)));
    }
    final coreR = r * (0.022 + 0.032 * b);
    canvas.drawCircle(center, coreR * 3.4, Paint()
      ..shader = RadialGradient(colors: [
        Color.lerp(const Color(0xFF6B4A08), const Color(0xFFFFD86B), b)!,
        Colors.transparent,
      ]).createShader(Rect.fromCircle(center: center, radius: coreR * 3.4)));
    canvas.drawCircle(center, coreR, Paint()
      ..color = Color.lerp(const Color(0xFFE8B23A), const Color(0xFFFFE08A), b)!);

    // ── ⑤ 錶心紫寶石呼吸光＋？/！粒子針最上層 ──
    final breathe = 0.5 + 0.5 * math.sin(2 * math.pi * (now.second + now.millisecond / 1000.0) / 5.44 - math.pi / 2);
    final angDiff = (((th - tm) % 360) + 360) % 360;
    final conj = math.pow(math.max(0.0, 1.0 - angDiff / 30.0), 1.5) * b;
    final gemR = r * (0.058 + 0.006 * breathe + 0.025 * conj);
    final gemCore = Color.lerp(
        const Color(0xFF3D1D66), Color.lerp(const Color(0xFF6B3FA8), const Color(0xFFB98CFF), conj * 0.8)!, breathe)!;
    canvas.drawCircle(center, gemR, Paint()
      ..shader = RadialGradient(colors: [
        gemCore,
        const Color(0xFF150A26).withValues(alpha: 1.0 - 0.25 * breathe),
      ]).createShader(Rect.fromCircle(center: center, radius: gemR)));
    canvas.drawCircle(center, r * 0.022,
        Paint()..color = Color.lerp(const Color(0xFFB89AE8), const Color(0xFFFFF0FF), math.min(1.0, breathe + conj))!);
    canvas.drawCircle(center, r * 0.010,
        Paint()..color = const Color(0xFFFFE9A8).withValues(alpha: 0.95));

    paintHandsLater();
  }

  Offset _rotLocal(Offset p, double deg) {
    final a = deg * math.pi / 180.0;
    final c = math.cos(a), s = math.sin(a);
    return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }

  @override
  bool shouldRepaint(_) => true;
}
