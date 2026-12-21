// 此刻牆（報紙化）· bridge 橋卡（工單D）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B7＋kimi.html
// .bridge / .shelf / .cover / .cover:nth-child(1..3) / .cover::after /
// .cover span / .bridge-copy 段落。
//
// 版面（A2）：內距 12，兩欄 1.12fr:1fr、gap 18。
// 左 shelf：三欄 0.9 : 1.25 : 0.85、gap 8，縮圖＝橫向矩形（非直式書封）。
// 各縮圖：1px paper@.17 邊框、無圓角；底部 48% 疊暗漸層
// （transparent → rgba(4,12,16,.9)）；字貼 left 9 / right 7 / bottom 8、
// serif 14 / lh 1.3 / ls .06em / paper，2 行（書名＋狀態）。
// 占位畫法（B7）：
//   ① 145° #48685a → #172f2b，疊 30°/150° 兩條交叉淡線
//      rgba(210,220,190,.28/.2)
//   ② 145° #796c58 → #293e37(72%)，疊暖橢圓 (32%,28%)
//      rgba(219,175,127,.66) 24%＋綠橢圓 (72%,53%) rgba(111,142,118,.75) 30%
//   ③ 垂直 #637b7c → #233e48(58%) → #142d37，疊 165° 1px
//      rgba(215,222,208,.12) 紋、週期 14px
// 右 copy（實色卡紙）：垂直置中；label mb7、標題 serif 23 單行、
// 內文 mt7 14/1.45 2行、meta mt6 14 muted。
// D1：不足 3 本 → 保留三欄比例，缺的畫成只有 1px 邊框的空框。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'mind_card.dart'
    show cssGradientDirection, paintCssLinearGradient, resolveWallImage;
import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart';

/// bridge 橋卡：書籍與收藏的層架（§B7）。
class BridgeCard extends StatelessWidget {
  const BridgeCard({super.key, this.data, this.onTap});

  /// bridge 槽資料（null → D1 降級：空框層架＋安靜）。
  final BridgeSlot? data;

  final VoidCallback? onTap;

  // ---- B7 版面常數 ----
  /// 內距 12（A2 .bridge padding）
  static const EdgeInsets cardPadding = EdgeInsets.all(12);
  /// 兩欄 1.12fr : 1fr、gap 18
  static const double shelfFr = 1.12;
  static const double copyFr = 1.0;
  static const double columnGap = 18;
  /// shelf 五欄（12-12 十五刷：三本→五本）
  static const List<double> coverFractions = [0.9, 1.1, 1.25, 1.1, 0.9];
  static const double coverGap = 8;
  /// 標題 serif 23（B0 bridge title）
  static const double titleFont = WallPaperTheme.mindBridgeTitle;
  /// 右 copy 垂直 gap：label mb7、body mt7、meta mt6
  static const double labelBottomGap = 7;
  static const double bodyTopGap = 7;
  static const double metaTopGap = 6;

  // ---- 縮圖規格（B7 .cover）----
  /// 邊 1px rgba(238,233,220,.17)、無圓角
  static const Color coverBorderColor = Color(0x2BEEE9DC);
  /// 底部 48% 暗漸層：transparent → rgba(4,12,16,.9)
  static const double coverShadeHeight = 0.48;
  // [Blue 12-12 十刷令] 底部暗漸層改全透明 0%——本卡不自帶底色，
  // 深玻璃由 _CardSurface 透出（跟其他格同款）。
  static const Color coverShadeColor = Color(0x0006070F);
  /// 字：serif 14 / lh 1.3 / ls .06em / paper，left 9 / right 7 / bottom 8
  static const double coverTextLeft = 9;
  static const double coverTextRight = 7;
  static const double coverTextBottom = 8;
  static const double coverTextLetterSpacing = 0.06;
  /// [16 刷] 標籤行佔高（label base14×1.3≈18 ＋ 呼吸 8）——書排讓位不重疊。
  static const double labelRowH = 26;

  @override
  Widget build(BuildContext context) {
    final slot = data;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: cardPadding,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
              return const SizedBox.shrink();
            }
            // [Blue 12-12 十六刷令] 標籤在右上角（同款 WallSectionLabel
            // 字型/顏色）；書排在標籤下方，不重疊（top 讓位 labelRowH）。
            // 矮卡保護：標籤行最多吃掉一半高，書排永遠 ≥ 卡高/2。
            final shelfTop =
                h > labelRowH * 2 ? labelRowH : h / 2;
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: shelfTop,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _Shelf(covers: slot?.covers, h: h - shelfTop),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (slot?.title != null) ...[
                        Flexible(
                          child: Text(
                            slot!.title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamilyFallback:
                                  WallPaperTheme.serifFamilyFallback,
                              fontSize: WallPaperTheme.base,
                              height: 1.3,
                              color: WallPaperTheme.paperSoft,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      const WallSectionLabel.sage(
                          number: '06', text: '橋／書籍與收藏'),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 左層架：三欄 0.9 : 1.25 : 0.85、gap 8。
class _Shelf extends StatelessWidget {
  const _Shelf({required this.covers, required this.h});

  final List<BridgeCover>? covers;
  final double h;

  @override
  Widget build(BuildContext context) {
    final list = covers ?? const <BridgeCover>[];
    final fractions = BridgeCard.coverFractions;
    // 內寬＝扣 2×gap 8（三欄）
    final gaps = coverGapTotal(fractions.length);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final usable = w - gaps;
        final total = fractions.fold(0.0, (a, b) => a + b);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < fractions.length; i++) ...[
              if (i > 0) const SizedBox(width: BridgeCard.coverGap),
              SizedBox(
                width: usable * fractions[i] / total,
                height: h,
                // D1：不足 3 本 → 缺的畫成只有 1px 邊框的空框
                child: i < list.length
                    ? _Cover(index: i, cover: list[i])
                    : const _EmptyCover(),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 三欄 gap 總寬（純函數供測試鎖）。
double coverGapTotal(int coverCount) =>
    BridgeCard.coverGap * (coverCount - 1);

/// 單張縮圖：程序化占位畫法（B7）＋底部 48% 暗漸層＋serif 兩行字。
class _Cover extends StatelessWidget {
  const _Cover({required this.index, required this.cover});

  /// 0/1/2 → 三種占位畫法。
  final int index;

  final BridgeCover cover;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (w <= 0 || h <= 0) return const SizedBox.shrink();
        // [Blue 12-12 十三刷令] 圖片格四角倒圓角 8：整格 ClipRRect 裁
        // （裁所有 child 含漸層壓層；Stack 本身無 borderRadius 參數）。
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            // 占位底（真封面圖 → Image cover；無 → B7 畫法）
            Positioned.fill(
              child: cover.imagePath != null
                    ? Image(
                        image: resolveWallImage(cover.imagePath!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            CoverPlaceholderPainter.paint(index, w, h),
                      )
                    : CoverPlaceholderPainter.paint(index, w, h),
            ),
            // 底部 48% 暗漸層
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: h * BridgeCard.coverShadeHeight,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      BridgeCard.coverShadeColor,
                    ],
                  ),
                ),
              ),
            ),
            // 字：left 9 / right 7 / bottom 8，serif 14 lh 1.3 兩行
            Positioned(
              left: BridgeCard.coverTextLeft,
              right: BridgeCard.coverTextRight,
              bottom: BridgeCard.coverTextBottom,
              child: Text(
                // 書名＋狀態兩行（缺槽整槽不渲染，禁空殼）
                [
                  if (cover.title != null) cover.title!,
                  if (cover.status != null) cover.status!,
                ].join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
                  fontSize: WallPaperTheme.base,
                  height: 1.3,
                  letterSpacing: BridgeCard.coverTextLetterSpacing *
                      WallPaperTheme.base,
                  leadingDistribution: TextLeadingDistribution.even,
                  color: WallPaperTheme.paper,
                  ),
                  ),
                  ),
                  ],
                  ),
                  );
                  },
                  );
                  }
                  }

/// D1 空框：只有 1px paper@.17 邊框、無內容。
class _EmptyCover extends StatelessWidget {
  const _EmptyCover();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      // [Blue 12-12 十四刷] 空框補圓角 8（與真封面 ClipRRect(8) 同款）
      decoration: BoxDecoration(
        border: Border.all(width: 1, color: BridgeCard.coverBorderColor),
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }
}

/// B7 三種占位畫法（程序化繪畫：書本/幾何/色塊抽象）。
class CoverPlaceholderPainter {
  /// 依 [index] 選占位畫法，回傳對應 widget。
  static Widget paint(int index, double w, double h) {
    return CustomPaint(
      size: Size(w, h),
      painter: _CoverPlaceholderPainter(index: index, w: w, h: h),
    );
  }
}

class _CoverPlaceholderPainter extends CustomPainter {
  _CoverPlaceholderPainter({required this.index, required this.w, required this.h});

  final int index;
  final double w;
  final double h;

  // ---- ①（書本感）：145° #48685a → #172f2b，疊 30°/150° 交叉淡線 ----
  static const Color bookStart = Color(0xFF48685A);
  static const Color bookEnd = Color(0xFF172F2B);
  static const Color bookLine1 = Color(0x47D2DCBE); // rgba(210,220,190,.28)
  static const Color bookLine2 = Color(0x33D2DCBE); // rgba(210,220,190,.2)

  // ---- ②（幾何感）：145° #796c58 → #293e37(72%)，雙橢圓 ----
  static const Color geoStart = Color(0xFF796C58);
  static const Color geoEnd = Color(0xFF293E37);
  static const double geoEndStop = 0.72;
  static const Offset geoWarmCenter = Offset(0.32, 0.28);
  static const Color geoWarmColor = Color(0xA8DBAF7F); // rgba(219,175,127,.66)
  static const double geoWarmFalloff = 0.24;
  static const Offset geoGreenCenter = Offset(0.72, 0.53);
  static const Color geoGreenColor = Color(0xBF6F8E76); // rgba(111,142,118,.75)
  static const double geoGreenFalloff = 0.30;

  // ---- ③（色塊抽象）：垂直 #637b7c → #233e48(58%) → #142d37，165° 紋 ----
  static const Color abs1 = Color(0xFF637B7C);
  static const Color abs2 = Color(0xFF233E48);
  static const Color abs3 = Color(0xFF142D37);
  static const double absStop2 = 0.58;
  static const double absStripePeriod = 14; // 週期 14px
  static const double absStripeAngle = 165;
  static const Color absStripeColor = Color(0x1FD7DED0); // rgba(215,222,208,.12)

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & Size(w, h);
    switch (index) {
      case 0:
        _paintBook(canvas, rect);
        break;
      case 1:
        _paintGeo(canvas, rect);
        break;
      default:
        _paintAbstract(canvas, rect);
        break;
    }
  }

  /// ①書本感：底＋30°/150° 兩條交叉硬邊帶（中心 45–48% 的 1% 帶）。
  void _paintBook(Canvas canvas, Rect rect) {
    paintCssLinearGradient(
      canvas,
      rect,
      angleDeg: 145,
      stops: const [0.0, 1.0],
      colors: const [bookStart, bookEnd],
    );
    // 30° 線：46–47% 帶（rgba(210,220,190,.28)）
    _stripeBand(canvas, rect, 30, bookLine1);
    // 150° 線：45–46% 帶（rgba(210,220,190,.2)）
    _stripeBand(canvas, rect, 150, bookLine2);
  }

  void _stripeBand(Canvas canvas, Rect rect, double angleDeg, Color color) {
    final d = cssGradientDirection(angleDeg);
    // 帶中心 46.5%、寬 1%（沿漸層線）
    final lineLen = rect.width * d.dx.abs() + rect.height * d.dy.abs();
    final c = rect.center;
    final p0 = c - d * (lineLen / 2);
    final p1 = c + d * (lineLen / 2);
    final paint = Paint()
      ..shader = ui.Gradient.linear(p0, p1, [
        color.withValues(alpha: 0.0),
        color,
        color,
        color.withValues(alpha: 0.0),
      ], const [0.45, 0.46, 0.47, 0.48]);
    canvas.drawRect(rect, paint);
  }

  /// ②幾何感：145° 底＋暖/綠雙橢圓。
  void _paintGeo(Canvas canvas, Rect rect) {
    paintCssLinearGradient(
      canvas,
      rect,
      angleDeg: 145,
      stops: const [0.0, geoEndStop, 1.0],
      colors: const [geoStart, geoEnd, geoEnd],
    );
    _ellipse(canvas, rect, geoWarmCenter, geoWarmColor, geoWarmFalloff);
    _ellipse(canvas, rect, geoGreenCenter, geoGreenColor, geoGreenFalloff);
  }

  void _ellipse(Canvas canvas, Rect rect, Offset center01, Color color,
      double falloff) {
    final center = Offset(w * center01.dx, h * center01.dy);
    final farCorner = Offset(
      center.dx < rect.center.dx ? rect.right : rect.left,
      center.dy < rect.center.dy ? rect.bottom : rect.top,
    );
    final r = (center - farCorner).distance * falloff;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1.6, 1.0); // 橢圓（橫長）
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0.0)],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
    );
    canvas.restore();
  }

  /// ③色塊抽象：垂直三色標＋165° 1px 紋（週期 14px）。
  void _paintAbstract(Canvas canvas, Rect rect) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, absStop2, 1.0],
          colors: [abs1, abs2, abs3],
        ).createShader(rect),
    );
    // 165° 斜紋：repeating 14px 週期、1px 線（E1：手動迴圈）
    final saveCount = canvas.getSaveCount();
    canvas.save();
    canvas.translate(rect.center.dx, rect.center.dy);
    // 165° 方向向量 = (sin165, -cos165) = (0.259, 0.966)
    // 紋線垂直於 165° → 旋轉 75°（線呈近垂直斜線）——照 CSS 語意：
    // repeating-linear-gradient(165°) 的「線」垂直於漸層方向
    final rad = (absStripeAngle - 90) * math.pi / 180.0;
    canvas.rotate(-rad);
    final lineLen = (rect.width + rect.height) * 1.5;
    final half = lineLen / 2;
    final paint = Paint()
      ..strokeWidth = 1
      ..color = absStripeColor;
    for (var y = -half; y < half; y += absStripePeriod) {
      canvas.drawLine(Offset(-half, y), Offset(half, y), paint);
    }
    canvas.restoreToCount(saveCount);
  }

  @override
  bool shouldRepaint(_CoverPlaceholderPainter old) =>
      old.index != index || old.w != w || old.h != h;
}

/// 右側 copy（實色卡紙，垂直置中）：
