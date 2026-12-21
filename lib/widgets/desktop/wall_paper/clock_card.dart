// 此刻牆（報紙化）· 03 鐘擺卡（工單C）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B3（clock-sky CSS 一比一移植）
// ＋ 施工規格 §2 工單C clock 節。
//
// 背景 clock-sky（opacity .82、滿版）：
//   1. 橫向左暗遮罩 90°：rgba(6,16,22) alpha 0%→.92、65%→.45、100%→.15（保護左側文字）
//   2. 夕陽暈：中心 (85%, 17%)、rgba(229,166,110,.65)、22% 衰減
//   3. 底：155° #35545b(0) → #8d7967(48%) → 硬切 #233e43(49%) → #0d242d(100%)
//      （48→49% 硬色標＝斜向天空/海分界，非漸變）
//
// 文字（全 overlay，無卡紙）：label 貼左上／time serif40 沉底（margin-top:auto）
//   ＋右 zone 14px paper-soft baseline 對齊／deadline（上 7 下 9）／ruler 高 28。
// ★ 勿重複陀飛輪：牆上已有陀飛輪錶面——本卡只做時間「顯示」（serif40 大字＋
//   ruler now-mark），不做錶盤/指針類視覺（Blue 令 & SPEC 注記）。
//
// now-mark 公式（B3 語意）：pos = clamp((now − 6h) / 18h, 0, 1)。
// 06 前貼左（0）、24 後貼右（1）；06/12/18/24 標籤 space-between 恰對 0/33/67/100%。
//
// 降級（D1）：deadline 整列隱藏，time 與 ruler 仍在。
// 鐵則：色值/字級全取 WallPaperTheme，LayoutBuilder＋% 定位，禁自創。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart';

// ---------------------------------------------------------------------------
// 純函數（測試鎖）
// ---------------------------------------------------------------------------

/// ruler now-mark 位置（0–1）：B3 公式 pos = clamp((now − 6h) / 18h, 0, 1)。
/// 06 前貼左、24 後貼右；18:40 → 0.7037…（≈70.4%，與原稿 72% 同段）。
double clockNowMarkPos(DateTime now) {
  final minutes = now.hour * 60 + now.minute;
  final pos = (minutes - 6 * 60) / (18 * 60);
  return pos.clamp(0.0, 1.0);
}

/// ruler 刻度位置表：06→0.0、12→1/3、18→2/3、24→1.0（space-between 語意）。
const List<({String label, double pos})> kClockRulerTicks = [
  (label: '06', pos: 0.0),
  (label: '12', pos: 1 / 3),
  (label: '18', pos: 2 / 3),
  (label: '24', pos: 1.0),
];

/// time 顯示字串：HH:mm（24 小時制，兩位補零）。
String clockTimeText(DateTime now) =>
    '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

/// 時段詞（C1：清晨/上午/午後/傍晚/晚間/深夜＋「・窗光」）。
/// 05–08 清晨、08–12 上午、12–17 午後、17–19 傍晚、19–23 晚間、其餘深夜。
String clockZoneWord(DateTime now) {
  final h = now.hour;
  String word;
  if (h >= 5 && h < 8) {
    word = '清晨';
  } else if (h >= 8 && h < 12) {
    word = '上午';
  } else if (h >= 12 && h < 17) {
    word = '午後';
  } else if (h >= 17 && h < 19) {
    word = '傍晚';
  } else if (h >= 19 && h < 23) {
    word = '晚間';
  } else {
    word = '深夜';
  }
  return '$word・窗光';
}

/// 倒數文案：「倒數 {NN} 天」兩位補零；當日（0）＝「倒數 今天」；負數＝今天（防呆）。
String? clockCountdownText(int? days) {
  if (days == null) return null;
  if (days <= 0) return '倒數 今天';
  return '倒數 ${days.toString().padLeft(2, '0')} 天';
}

/// deadline 組合：倒數（ember/500）＋尾端「□ {time} {label}」前有全形空白。
/// D2：單行；倒數事項名先截（textScale 由 Text widget 的 ellipsis 處理）。
List<InlineSpan> clockDeadlineSpans({
  required String? countdownText,
  required String? countdownLabel,
  required String? timedTodoTime,
  required String? timedTodoLabel,
}) {
  final spans = <InlineSpan>[];
  if (countdownText != null) {
    spans.add(TextSpan(
      text: countdownLabel != null && countdownLabel.trim().isNotEmpty
          ? '$countdownLabel・$countdownText'
          : countdownText,
      style: TextStyle(
        color: WallPaperTheme.ember,
        fontWeight: FontWeight.w500,
      ),
    ));
  }
  if (timedTodoTime != null && timedTodoLabel != null) {
    final box = '□ $timedTodoTime $timedTodoLabel';
    spans.add(TextSpan(
      text: spans.isEmpty ? box : '　$box',
      style: const TextStyle(color: WallPaperTheme.paper),
    ));
  }
  return spans;
}

/// 155° 線性漸層的 begin/end 對齊（CSS 角度→Flutter）：
/// CSS 155°（0° 指北、順時針）≈ 向下偏左 25°；sinθ/cosθ 換算 gradient 線方向。
({Alignment begin, Alignment end}) clockSkyGradientAlignments(Size size) {
  // CSS 155°：終點方向 = (sin155°, -cos155°) = (0.4226, 0.9063)
  // Flutter Alignment y 軸向下為正 → (0.4226, 0.9063)
  const dx = 0.4226, dy = 0.9063;
  // 梯度線長 |W·sinθ| + |H·cosθ|（結構還原 §E1 公式）正規化到 Alignment 空間
  final lineLen = size.width * dx.abs() + size.height * dy.abs();
  if (lineLen == 0) return (begin: Alignment.topCenter, end: Alignment.bottomCenter);
  final unit = Offset(dx, dy);
  final half = Offset(
    unit.dx * (size.width / 2) / lineLen * 2,
    unit.dy * (size.height / 2) / lineLen * 2,
  );
  return (
    begin: Alignment(-half.dx, -half.dy),
    end: Alignment(half.dx, half.dy),
  );
}

// ---------------------------------------------------------------------------
// 鐘擺卡 widget
// ---------------------------------------------------------------------------

/// 03 鐘擺／提醒與時間。
///
/// [slot] null → time/ruler 仍渲染（即時派生），deadline 整列隱藏（D1）。
/// [nowOverride] 測試注入固定時間；default＝DateTime.now()（每秒 Timer 更新分針，
/// 顯示層仍每分鐘變動——D3：時間/now-mark/時段詞每分鐘滾動）。
class ClockCard extends StatefulWidget {
  const ClockCard({super.key, this.slot, this.nowOverride});

  final ClockSlot? slot;

  /// 測試/外部注入時間（null → 即時）。非 null 時不打 Timer（測試穩定）。
  final DateTime? nowOverride;

  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  Timer? _timer;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = widget.nowOverride ?? DateTime.now();
    if (widget.nowOverride == null) {
      // 每秒 tick：分鐘跨界時 setState 觸發重繪（D3）
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        final latest = DateTime.now();
        if (latest.minute != _now.minute ||
            latest.hour != _now.hour ||
            latest.day != _now.day) {
          setState(() => _now = latest);
        }
      });
    }
  }

  @override
  void didUpdateWidget(ClockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nowOverride != oldWidget.nowOverride) {
      _timer?.cancel();
      _now = widget.nowOverride ?? DateTime.now();
      if (widget.nowOverride == null) {
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          final latest = DateTime.now();
          if (latest.minute != _now.minute) setState(() => _now = latest);
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.slot;
    final now = widget.nowOverride ?? _now;
    final countdown = s == null ? null : clockCountdownText(s.countdownDays);
    final deadlineSpans = s == null
        ? const <InlineSpan>[]
        : clockDeadlineSpans(
            countdownText: countdown,
            countdownLabel: s.countdownLabel,
            timedTodoTime: s.timedTodoTime,
            timedTodoLabel: s.timedTodoLabel,
          );

    return Stack(
      children: [
        // 背景：clock-sky（opacity .82）
        Positioned.fill(
          child: Opacity(
            opacity: 0.82,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                return CustomPaint(
                  size: size,
                  painter: _ClockSkyPainter(size: size),
                );
              },
            ),
          ),
        ),
        // 前景：內距 14 16 12，垂直 flex（label 貼頂、time-row margin-top:auto 沉底）
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const WallSectionLabel.ember(number: '03', text: '鐘擺／提醒與時間'),
                // label 與 time 之間空檔（A2：約 38px；flex 自動撐）
                const Spacer(),
                _TimeRow(now: now),
                if (deadlineSpans.isNotEmpty) ...[
                  const SizedBox(height: 7), // deadline 上 7
                  Text.rich(
                    TextSpan(children: deadlineSpans),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                      fontSize: WallPaperTheme.base,
                      height: 1.35,
                      letterSpacing: WallPaperTheme.bodyLetterSpacing(
                          WallPaperTheme.base),
                      color: WallPaperTheme.paper,
                    ),
                  ),
                ],
                const SizedBox(height: 9), // deadline 下 9
                _Ruler(now: now),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// time-row：左 time serif40/400/lh1/ls.04em＋右 zone 14px paper-soft（baseline 對齊）。
class _TimeRow extends StatelessWidget {
  const _TimeRow({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          clockTimeText(now),
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
            fontSize: WallPaperTheme.time,
            fontWeight: FontWeight.w400,
            height: 1.0,
            letterSpacing: WallPaperTheme.emToPx(0.04, WallPaperTheme.time),
            leadingDistribution: TextLeadingDistribution.even,
            color: WallPaperTheme.paper,
          ),
        ),
        const Spacer(),
        Text(
          clockZoneWord(now),
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            color: WallPaperTheme.paperSoft,
          ),
        ),
      ],
    );
  }
}

/// ruler：高 28、上線 1px paper@.4、刻度每 10% 一條高 8px paper@.48、
/// 標籤 space-between 06/12/18/24 muted 14（刻度下 9px）、
/// now-mark 2×16 ember＋8px ember 圓點（top −5）。
class _Ruler extends StatelessWidget {
  const _Ruler({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final pos = clockNowMarkPos(now);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (!w.isFinite || w <= 0) return const SizedBox.shrink();
        return SizedBox(
          height: 28,
          width: w,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: w,
                height: 8,
                child: CustomPaint(
                  painter: _RulerTicksPainter(width: w),
                ),
              ),
              // now-mark：2×16 ember 線＋8px 圓點（中心對線頂、top −5）
              Positioned(
                left: (w * pos - 1).clamp(0.0, w - 2),
                top: -5,
                child: SizedBox(
                  width: 16,
                  height: 21, // 圓點中心對線頂：點在線上方
                  child: CustomPaint(painter: _NowMarkPainter()),
                ),
              ),
              // 標籤：space-between（Row 的 4 段均分）
              Positioned(
                left: 0,
                top: 17, // 刻度(8) + 標籤下距 9
                width: w,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final t in kClockRulerTicks)
                      Text(
                        t.label,
                        style: TextStyle(
                          fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                          fontSize: WallPaperTheme.base,
                          height: 1.0,
                          color: WallPaperTheme.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 刻度：上線 1px paper@.4＋每 10% 一條 1px 高 8px paper@.48（兩端也畫）。
class _RulerTicksPainter extends CustomPainter {
  _RulerTicksPainter({required this.width});

  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final topLine = Paint()
      ..strokeWidth = 1
      ..color = WallPaperTheme.paper.withValues(alpha: 0.4);
    canvas.drawLine(const Offset(0, 0.5), Offset(width, 0.5), topLine);

    final tick = Paint()
      ..strokeWidth = 1
      ..color = WallPaperTheme.paper.withValues(alpha: 0.48);
    for (var i = 0; i <= 10; i++) {
      final x = (width * i / 10).clamp(0.0, width - 1);
      canvas.drawLine(Offset(x, 0.5), Offset(x, 8), tick);
    }
  }

  @override
  bool shouldRepaint(_RulerTicksPainter old) => old.width != width;
}

/// now-mark：2×16 ember 線＋8px ember 圓點（圓點中心＝線頂）。
class _NowMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..strokeWidth = 2
      ..color = WallPaperTheme.ember;
    canvas.drawLine(const Offset(7, 5), const Offset(7, 21), line);
    final dot = Paint()..color = WallPaperTheme.ember;
    canvas.drawCircle(const Offset(7, 5), 4, dot);
  }

  @override
  bool shouldRepaint(_NowMarkPainter old) => false;
}

// ---------------------------------------------------------------------------
// clock-sky 背景畫家（B3 三層：左暗遮罩→夕陽暈→155° 底含 48/49% 硬切）
// ---------------------------------------------------------------------------

class _ClockSkyPainter extends CustomPainter {
  _ClockSkyPainter({required this.size});

  final Size size;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // 3. 底：155° #35545b(0) → #8d7967(48%) → 硬切 #233e43(49%) → #0d242d(100%)
    //    硬切＝48% 與 49% 兩個極近色標（斜向天空/海分界）
    final aligns = clockSkyGradientAlignments(size);
    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: aligns.begin,
        end: aligns.end,
        stops: const [0.0, 0.48, 0.49, 1.0],
        colors: const [
          Color(0xFF35545B),
          Color(0xFF8D7967),
          Color(0xFF233E43),
          Color(0xFF0D242D),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // 2. 夕陽暈：中心 (85%, 17%)、rgba(229,166,110,.65)、22% 衰減（遠角基準）
    final diag = math.sqrt(w * w + h * h);
    final glowR = diag * 0.22;
    final glowCenter = Offset(w * 0.85, h * 0.17);
    final glowPaint = Paint()
      ..shader = sunsetGlowShader(size: size, center: glowCenter, radius: glowR);
    canvas.drawRect(Offset.zero & size, glowPaint);

    // 1. 左暗遮罩 90°（向右）：rgba(6,16,22) alpha .92 → .45(65%) → .15(100%)
    final maskPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        stops: const [0.0, 0.65, 1.0],
        colors: [
          const Color(0xFF061016).withValues(alpha: 0.92),
          const Color(0xFF061016).withValues(alpha: 0.45),
          const Color(0xFF061016).withValues(alpha: 0.15),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, maskPaint);
  }

  @override
  bool shouldRepaint(_ClockSkyPainter old) => old.size != size;
}

/// 夕陽暈 shader（B3）：rgba(229,166,110,.65) → 透明，中心/半徑自訂。
/// CSS radial 22%＝「到最遠角距離」的 22%；以遠角近似：半徑＝0.22×對角線。
/// RadialGradient radius 以「短邊一半」為基準，故換算 clamp。
Shader sunsetGlowShader({
  required Size size,
  required Offset center,
  required double radius,
}) {
  final cx = (center.dx / size.width) * 2 - 1;
  final cy = (center.dy / size.height) * 2 - 1;
  return RadialGradient(
    center: Alignment(cx, cy),
    radius: (radius / (math.min(size.width, size.height) / 2)).clamp(0.05, 2.0),
    colors: [
      const Color(0xFFE5A66E).withValues(alpha: 0.65),
      const Color(0xFFE5A66E).withValues(alpha: 0.0),
    ],
  ).createShader(Offset.zero & size);
}
