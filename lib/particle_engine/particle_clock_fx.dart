import 'dart:math';
import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'clock_fx.dart';
import 'particle.dart';
import 'utils/rnd.dart';

final easingDelayDuration = Duration(seconds: 10);

/// Probabilities of Hour, Minute, Noise. [2026-11-23] 全 noise——底層自帶的
/// 時/分針粒子與 ？/！粒子針疊影（Blue 抓包），關掉只留噴泉背景。
final particleDistributions = [0, 0, 100];

/// Number of "arms" to emit noise particles from center.
final int noiseAngles = 2000;

/// Threshold for particles to go rouge. Lower = more particles.
final rougeDistributionLmt = 85;

/// Threshold for particles to go jelly. Lower = more particles.
final jellyDistributionLmt = 97;

class ParticleClockFx extends ClockFx {
  // [活體感] 累積經過秒數（微擾動的正弦時鐘，delta 累加、不受系統時間跳動影響）
  double _elapsed = 0;
  // [11-24 Blue 令·延伸] 時刻來臨的範圍擴張乘數（tick 算好供 _activateParticle 用）
  double _rangeBoost = 1.0;

  // [骨牌牆移植擴充] numParticles 透傳（小畫布減量用；預設同原作 5000）
  ParticleClockFx({required Size size, required DateTime? time, int numParticles = 5000})
      : super(
          size: size,
          time: time,
          numParticles: numParticles,
        );

  @override
  void tick(Duration duration) {
    var secFrac = DateTime.now().millisecond / 1000;
    _elapsed += duration.inMicroseconds / 1e6; // [活體感]
    final tNow = _elapsed;

    // [11-24 Blue 令] 湧出泡泡要「明顯 1 秒一頓」：連續感有三個殘留源——
    // ① vecSpeed 的 max(.2,…) 速度地板；② 微擾動 wobble；③ rouge/jelly 漂移。
    // 全部閘進「步進窗」：每秒前 0.28s（easeOutCubic 前衝）＝唯一移動時段，
    // 其餘 0.72s vecSpeed=0 且 wobble/漂移跳過＝粒子真的停住。
    final stepWin = secFrac < 0.28;
    var stepFrac = stepWin ? Curves.easeOutCubic.transform(secFrac / 0.28) : 0.0;
    var vecSpeed = duration.compareTo(easingDelayDuration) > 0 ? stepFrac : 1;

    var vecSpeedInv = Curves.easeInSine.transform(secFrac);

    // Used to avoid emitting all particles at once.
    // [11-23 Blue 令] 每幀重生 10 顆×60fps=600/s 淹沒 1s 節奏——降到 1（湧出以 burst 為主）
    // [2026-11-24 調2 Blue 令] 時刻來臨（兩針重疊）＝湧出量線性加倍取代發亮：
    // maxSpawnPerTick 乘 (1+overlap)（overlap∈[0,1]，兩針角距離線性），
    // 完全重疊時每幀重生 2 顆＝預設兩倍。主聲道在 burst 端（widget 側同乘數）。
    // [2026-12-06 Blue 令] semimaker 時刻峰值 3 倍：tick 重生通道同步 1+2·overlap
    // （與 widget 側 burst 乘數同曲線），否則峰值被低流量通道拖後腿。
    // [2026-12-07 Blue 令] 峰值 3x→5x：1+4·overlap（與 widget 側同曲線）。
    var maxSpawnPerTick = 1 + (4 * overlapFactor(DateTime.now())).round();
    // [11-24 Blue 令·延伸] 時刻來臨＝泡泡範圍同步擴張：life 乘 (1+overlap·0.25)
    // （hour/minute/noise 粒子從半徑 life 比例走，life=1→飛到畫布邊、0.7→0.7R）。
    // 完全重疊時 life+25% ≈ 泡泡最遠觸 0.9R 級（刻度圈內圈=0.75R 前後，視
    // 粒子類型初始 life 而定），離開漸退回預設。spawn 乘數（量）＋life 乘數
    // （範圍）雙軌同步 overlap 曲線。
    final rangeMul = 1.0 + overlapFactor(DateTime.now()) * 0.25;
    _rangeBoost = rangeMul;

    particles.asMap().forEach((i, p) {
      // [活體感④] 記錄尾流基準（移動前位置）
      p!.prevX = p.x;
      p.prevY = p.y;

      // [活體感②] 有機速度微擾動：沿垂直於飛行方向加微幅正弦橫擺（每顆
      // 獨立相位 twPhase、頻率 ~0.5Hz）——噴泉軌跡像水流而非直線槍彈。
      if (p.type == ParticleType.noise && p.distFrac > 0.05 && stepWin) {
        final wobble = 0.35 * sin(tNow * 3.1 + p.twPhase + p.dist * 0.02);
        p.x += -p.vy * wobble; // 垂直分量 (−vy, vx)，幅度小不動節奏
        p.y += p.vx * wobble;
      }

      // Movement
      p.x -= p.vx * vecSpeed;
      p.y -= p.vy * vecSpeed;

      p.dist = _getDistanceFromCenter(p);
      p.distFrac = p.dist / (sizeMin / 2);

      p.lifeLeft = p.life - p.distFrac;

      // Gradually reduce the speed of Noise particles.
      if (p.type == ParticleType.noise) {
        p.vx -= p.lifeLeft * p.vx * .001;
        p.vy -= p.lifeLeft * p.vy * .001;
      }

      // Gradually reduce the size of all particles.
      if (p.lifeLeft < .3) {
        p.size -= p.size * .0015;
      }

      // Make some of the particles go rouge. [11-24] 漂移也閘進步進窗——停住時不漂。
      if (stepWin && p.distribution > rougeDistributionLmt &&
          p.distribution < jellyDistributionLmt) {
        var r = Rnd.getDouble(.2, 2.5) * vecSpeedInv * p.distFrac;
        p.x -= p.vx * r + (p.distFrac * Rnd.getDouble(-.4, .4));
        p.y -= p.vy * r + (p.distFrac * Rnd.getDouble(-.4, .4));
      }

      // Make some of the particles ease back, for a jelly effect. [11-24] 同閘。
      if (stepWin && p.distribution >= jellyDistributionLmt) {
        var r = Rnd.getDouble(.1, .9) * vecSpeedInv * (1 - p.lifeLeft);
        p.x += p.vx * r;
        p.y += p.vy * r;
      }

      // Reset particles once they are invisible or at the edge.
      if (p.lifeLeft <= 0 || p.size <= .5) {
        resetParticle(i);
        if (maxSpawnPerTick > 0) {
          _activateParticle(p);
          maxSpawnPerTick--;
        }
      }
    });

    super.tick(duration);
  }

  void _activateParticle(Particle p) {
    p.x = Rnd.getDouble(spawnArea.left, spawnArea.right);
    p.y = Rnd.getDouble(spawnArea.top, spawnArea.bottom);
    p.isFilled = Rnd.getBool();
    // [11-23 Blue] 手機泡泡尺寸修正：絕對 px → 按 680 基準比例縮放
    p.size = Rnd.getDouble(3, 8) * (sizeMin / 680);
    p.isFlowing = false;
    p.distFrac = 0;
    p.twPhase = Rnd.ratio * 6.2832; // [活體感] 微擾動獨立相位

    p.distribution = Rnd.getInt(1, particleDistributions[2]);

    if (p.distribution < particleDistributions[0]) {
      p.type = ParticleType.hour;
    } else if (p.distribution < particleDistributions[1]) {
      p.type = ParticleType.minute;
    } else {
      p.type = ParticleType.noise;
    }

    double? angle;

    switch (p.type) {
      case ParticleType.hour:
        angle = _getHourRadians();
        p.life = Rnd.getDouble(.5, .55) * _rangeBoost;
        p.size = sizeMin * .010;
        p.isFlowing = Rnd.ratio > .85;
        p.color = palette!.components![palette!.components!.length - 1];
        break;

      case ParticleType.minute:
        angle = _getMinuteRadians();
        p.life = Rnd.getDouble(.68, .73) * _rangeBoost;
        p.size = sizeMin * .008;
        p.isFlowing = Rnd.ratio > .6;
        p.color = palette!.components![palette!.components!.length - 1];
        break;

      case ParticleType.noise:
        // [11-23 實測定案] 螢幕缺口角=φ（粒子飛行角）。v45 用 φ=π-θ → 缺口呈現 π-θ 鏡像。
        // 正確：φ=θ。
        var am = _getMinuteRadians();
        var ah = _getHourRadians();
        var d = pi / 18;
        final dh = 14.0 * pi / 180.0; // [11-23 Blue] 時針（？鉤弧寬）避讓窗加寬
        do {
          angle = Rnd.ratio * pi * 2;
        } while (_isBetween(angle!, am - d, am + d) ||
            _isBetween(angle, ah - dh, ah + dh));

        p.life = Rnd.getDouble(0.75, .8) * _rangeBoost;
        p.size = sizeMin *
            (Rnd.ratio > .8
                ? Rnd.getDouble(.0015, .003)
                : Rnd.getDouble(.002, .006));
        break;
    }

    // Particle movement vector.
    p.vx = sin(-angle);
    p.vy = cos(-angle);

    // Particle movement angle.
    p.a = atan2(p.vy, p.vx) + pi;

    // Add some speed randomeness.
    double v = p.type == ParticleType.noise
        ? Rnd.getDouble(.5, 1)
        : Rnd.getDouble(.3, .4);

    p.vx *= v;
    p.vy *= v;
  }

  /// 湧出脈衝（semi-bridge 改造）：一次復活 n 顆粒子從中心發射。
  void burst(int n) {
    var spawned = 0;
    for (var i = 0; i < particles.length && spawned < n; i++) {
      final p = particles[i];
      if (p != null && (p.lifeLeft <= 0 || p.size <= .5)) {
        _activateParticle(p);
        spawned++;
      }
    }
  }

  /// [2026-11-24 調2 Blue 令] 兩針重疊百分比 overlap∈[0,1]：角距離 0°=1（完全
  /// 重疊=時刻降臨）、線性遞減、36° 外=0（預設量）。36° 窗＝相對角速 5.5°/分
  /// ≈ 事件前後各 ~6.5 分鐘漸進，窗緣 multiplier≈1.1＝「接近時開始 +10%」。
  /// 與 tourbillonGlowBrightness 的會合數學同源（角度公式一致）。
  double overlapFactor(DateTime t) {
    final ah = (t.hour * pi / 6) + (t.minute * pi / (6 * 60)) +
        (t.second * pi / (360 * 60));
    final am = (t.minute * (2 * pi) / 60) + (t.second * pi / (30 * 60));
    var d = (ah - am).abs() % (2 * pi);
    if (d > pi) d = 2 * pi - d; // 夾角取短弧 [0,π]
    return (1.0 - d / (36.0 * pi / 180.0)).clamp(0.0, 1.0);
  }

  /// Gets the radians of the hour hand.
  double _getHourRadians() =>
      (time!.hour * pi / 6) +
      (time!.minute * pi / (6 * 60)) +
      (time!.second * pi / (360 * 60));

  /// Gets the radians of the minute hand.
  double _getMinuteRadians() =>
      (time!.minute * (2 * pi) / 60) + (time!.second * pi / (30 * 60));

  /// Checks if a value is between two other values.
  bool _isBetween(double value, double min, double max) {
    return value >= min && value <= max;
  }

  /// Calculates the distance from center using pythagoras rate.
  double _getDistanceFromCenter(Particle p) {
    var a = pow(center.dx - p.x, 2);
    var b = pow(center.dy - p.y, 2);
    return sqrt(a + b);
  }
}
