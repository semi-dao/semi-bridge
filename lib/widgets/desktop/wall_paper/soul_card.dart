// 此刻牆（報紙化）· soul 靈魂卡（工單D）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B6＋kimi.html
// .soul / .soul-photo / .soul-photo::after / .soul-copy 段落。
//
// 版面（A2）：結構同 mind——內距 15 16、caption 右上（意圖版）、
// 文字塊 left/right 16、bottom 14。
// 背景 CSS 疊序（下→上）：底 165° 四色標 → 水紋 174° 重複線 →
// 月亮真圓（實心 4% ＋ 外暈 12%）→ scrim 垂直三色標。
// 偽元素（scrim 之上）：地平線 top 48% 全寬 1px rgba(222,224,201,.28)＋
// 兩條倒影線 y+13、y+32（alpha .08）。
// 文字（B6）：標題 serif 25/lh1.25 2行；內文 14/1.5 mt8；
// meta＝sage（「晨讀筆記・「{經文}」」）。
//
// 真圖優先：soul 夢境附圖（[imagePath] 參數——SoulSlot 契約的
// imagePath 欄位接線層統一塞）→ 保留 scrim、移除程序化月海。
// 經文 null → 程序化夜景仍要像盲選圖（D1）。
//
// 鐵則：壓圖卡＝圖+scrim+文字同一 Stack、bottom 錨定；token 只從
// WallPaperTheme＋本檔程序化色標常數取。
import 'package:flutter/widgets.dart';

import 'mind_card.dart'
    show
        cssGradientDirection,
        paintCssLinearGradient,
        resolveWallImage;
import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart';

/// soul 靈魂卡：月夜與潮水（§B6）。
class SoulCard extends StatelessWidget {
  const SoulCard({super.key, this.data, this.imagePath, this.onTap});

  /// soul 槽資料（null → D1 降級）。
  final SoulSlot? data;

  /// 夢境附圖（SoulSlot.imagePath 由接線層傳入此參數）。
  /// 有值 → 真圖＋scrim；null → 程序化月海（仍要像盲選圖）。
  final String? imagePath;

  final VoidCallback? onTap;

  // ---- B6 程序化色標（kimi.html .soul-photo 提取；常數化供測試鎖）----

  /// scrim 垂直三色標：rgba(5,13,19,.08) → .32@42% → .94@88%
  static const List<double> scrimStops = [0.0, 0.42, 0.88];
  static const Color scrimColor1 = Color(0x14050D13); // rgba(5,13,19,.08)
  static const Color scrimColor2 = Color(0x52050D13); // rgba(5,13,19,.32)
  static const Color scrimColor3 = Color(0xF0050D13); // rgba(5,13,19,.94)

  /// 月亮：中心 (77%, 20%)；實心 r≈4%（1920 參考約 20px）、
  /// 外暈至 12% 衰減 .12、漸隱至 20%（kimi.html 圓形 radial 三段）
  static const Offset moonCenter = Offset(0.77, 0.20);
  /// rgba(236,220,179,.78)
  static const Color moonCore = Color(0xC7ECDCB3);
  static const Color moonHaloColor = Color(0x1FECDCB3); // alpha .12
  static const double moonCoreStop = 0.04;
  static const double moonHaloStop = 0.12;
  static const double moonFadeStop = 0.20;

  /// 水紋：174°、2px rgba(157,188,181,.11)、週期 35px（近水平）
  static const double rippleAngle = 174;
  static const double ripplePeriod = 35;
  static const double rippleWidth = 2;
  static const Color rippleLineColor = Color(0x1C9DBCB5);

  /// 底 165° 四色標：#465f67 → #29434e(38%) → #17333e(56%) → #0b222d
  static const List<double> baseStops = [0.0, 0.38, 0.56, 1.0];
  static const Color baseColor1 = Color(0xFF465F67);
  static const Color baseColor2 = Color(0xFF29434E);
  static const Color baseColor3 = Color(0xFF17333E);
  static const Color baseColor4 = Color(0xFF0B222D);

  /// 地平線：top 48%、全寬 1px rgba(222,224,201,.28)
  static const double horizonY = 0.48;
  static const Color horizonColor = Color(0x47DEE0C9);
  /// 倒影兩線：y+13、y+32（同 1px、alpha .08）
  static const List<double> reflectionOffsets = [13, 32];
  static const Color reflectionColor = Color(0x14DEE0C9);

  // ---- 版面常數（A2/B6）----
  static const double padTop = 15;
  static const double padH = 16;
  static const double copyBottom = 14;
  /// 標題 serif 25（B0 soul title）
  static const double titleFont = WallPaperTheme.soulTitle;
  static const double bodyTopGap = 8;
  static const double metaTopGap = 7;

  @override
  Widget build(BuildContext context) {
    final slot = data;
    final img = imagePath ?? slot?.imagePath;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
            return const SizedBox.shrink();
          }
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: img != null
                    ? _RealImageWithScrim(path: img, w: w, h: h)
                    : _SoulProcedural(w: w, h: h),
              ),
              // label 左上（05＝ember 數字）
              Positioned(
                left: padH,
                top: padTop,
                child: const WallSectionLabel.ember(
                    number: '05', text: '靈魂／內在流水'),
              ),
              if (slot?.caption != null)
                Positioned(
                  top: 16,
                  right: padH,
                  width: w * 0.55,
                  child: WallImageCaption(text: slot!.caption!),
                ),
              Positioned(
                left: padH,
                right: padH,
                bottom: copyBottom,
                child: _SoulCopy(slot: slot),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 真圖＋scrim（B0：保留 scrim、移除程序化月海）。
class _RealImageWithScrim extends StatelessWidget {
  const _RealImageWithScrim({required this.path, required this.w, required this.h});

  final String path;
  final double w;
  final double h;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image(
          image: resolveWallImage(path),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _SoulProcedural(w: w, h: h),
        ),
        const _Scrim(),
      ],
    );
  }
}

/// soul scrim（垂直三色標）。
class _Scrim extends StatelessWidget {
  const _Scrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: SoulCard.scrimStops,
          colors: [
            SoulCard.scrimColor1,
            SoulCard.scrimColor2,
            SoulCard.scrimColor3,
          ],
        ),
      ),
    );
  }
}

/// 程序化月海（kimi.html .soul-photo 一比一）。
class _SoulProcedural extends StatelessWidget {
  const _SoulProcedural({required this.w, required this.h});

  final double w;
  final double h;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(w, h),
      painter: SoulPhotoPainter(w: w, h: h),
    );
  }
}

/// .soul-photo 一比一移植（疊序，下→上）：
/// 1. 底 165° 四色標  2. 水紋 174° 重複線  3. 月亮真圓（核心＋外暈）
/// 4. scrim 垂直三色標  5. 偽元素：地平線＋兩倒影線（scrim 之上）
class SoulPhotoPainter extends CustomPainter {
  SoulPhotoPainter({required this.w, required this.h});

  final double w;
  final double h;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & Size(w, h);

    // 1. 底：165° 四色標
    paintCssLinearGradient(
      canvas,
      rect,
      angleDeg: 165,
      stops: SoulCard.baseStops,
      colors: const [
        SoulCard.baseColor1,
        SoulCard.baseColor2,
        SoulCard.baseColor3,
        SoulCard.baseColor4,
      ],
    );

    // 2. 水紋：174° 2px 線、週期 35px（E1：repeating 紋手動迴圈）
    _paintRipples(canvas, rect);

    // 3. 月亮：真圓——實心 4% ＋外暈 12%、漸隱 20%（遠角基準）
    final center = Offset(w * SoulCard.moonCenter.dx, h * SoulCard.moonCenter.dy);
    final farCorner = Offset(
      center.dx < rect.center.dx ? rect.right : rect.left,
      center.dy < rect.center.dy ? rect.bottom : rect.top,
    );
    final far = (center - farCorner).distance;
    final r = far * SoulCard.moonFadeStop;
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          stops: const [
            0.0,
            SoulCard.moonCoreStop / SoulCard.moonFadeStop,
            SoulCard.moonHaloStop / SoulCard.moonFadeStop,
            1.0,
          ],
          colors: [
            SoulCard.moonCore,
            SoulCard.moonCore,
            SoulCard.moonHaloColor,
            SoulCard.moonHaloColor.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );

    // 4. scrim
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: SoulCard.scrimStops,
          colors: [
            SoulCard.scrimColor1,
            SoulCard.scrimColor2,
            SoulCard.scrimColor3,
          ],
        ).createShader(rect),
    );

    // 5. 偽元素：地平線＋倒影兩線（scrim 之上）
    final horizonY = h * SoulCard.horizonY;
    canvas.drawLine(
      Offset(0, horizonY),
      Offset(w, horizonY),
      Paint()
        ..strokeWidth = 1
        ..color = SoulCard.horizonColor,
    );
    for (final dy in SoulCard.reflectionOffsets) {
      canvas.drawLine(
        Offset(0, horizonY + dy),
        Offset(w, horizonY + dy),
        Paint()
          ..strokeWidth = 1
          ..color = SoulCard.reflectionColor,
      );
    }
  }

  /// 水紋（repeating-linear-gradient 174° 週期 35px）：
  /// 以旋轉畫布後畫水平平行線（E1：手動迴圈替代 repeating）。
  void _paintRipples(Canvas canvas, Rect rect) {
    final saveCount = canvas.getSaveCount();
    canvas.save();
    canvas.translate(rect.center.dx, rect.center.dy);
    // CSS 174°：線本身垂直於 174° 方向＝84° 幾乎水平、右上抬 6°
    canvas.rotate((90 - SoulCard.rippleAngle + 180) * 3.141592653589793 / 180);
    final d = cssGradientDirection(SoulCard.rippleAngle);
    final lineLen = rect.width * d.dx.abs() + rect.height * d.dy.abs();
    final halfW = lineLen / 2 + SoulCard.ripplePeriod;
    final halfH = lineLen / 2 + SoulCard.ripplePeriod;
    final paint = Paint()
      ..strokeWidth = SoulCard.rippleWidth
      ..color = SoulCard.rippleLineColor;
    final start = -(halfH + SoulCard.ripplePeriod);
    for (var y = start; y < halfH; y += SoulCard.ripplePeriod) {
      // kimi.html 色標：transparent 0 17、線 18–20、transparent 21–35
      // → 週期 35px 內線佔 2px、起點在 18px 處
      canvas.drawLine(
        Offset(-halfW, y + 18),
        Offset(halfW, y + 18),
        paint,
      );
    }
    canvas.restoreToCount(saveCount);
  }

  @override
  bool shouldRepaint(SoulPhotoPainter old) => old.w != w || old.h != h;
}

/// 底部文字塊（B6）：標題 serif25 2行＋內文＋meta＝sage（經文）。
class _SoulCopy extends StatelessWidget {
  const _SoulCopy({required this.slot});

  final SoulSlot? slot;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    // D1：無內容 → 保留 label 與程序化背景，底部一行 muted「安靜。」
    if (s == null ||
        (s.title == null && s.bodyLines == null && s.morningReadingMeta == null)) {
      return const WallMeta(text: '安靜。');
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.title != null)
          WallStoryTitle(
              text: s.title!, fontSize: SoulCard.titleFont, maxLines: 2),
        if (s.bodyLines != null && s.bodyLines!.isNotEmpty) ...[
          const SizedBox(height: SoulCard.bodyTopGap),
          WallStoryBody(lines: s.bodyLines!),
        ],
        if (s.morningReadingMeta != null) ...[
          const SizedBox(height: SoulCard.metaTopGap),
          // B6：soul meta＝sage（同日晨讀經文）
          WallMeta(text: s.morningReadingMeta!, color: WallPaperTheme.sage),
        ],
      ],
    );
  }
}
