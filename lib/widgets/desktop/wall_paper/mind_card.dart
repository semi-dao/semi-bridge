// 此刻牆（報紙化）· mind 心腦卡（工單D）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B5＋kimi.html
// .mind / .mind-photo / .mind-photo::before / .mind-copy 段落。
//
// 版面（A2）：內距 15 16；底圖 inset 0；label 左上 in-flow；
// caption 右上（意圖版——B5【bug】定案：右上角、與 label 同列、離邊 16）；
// 文字塊 left/right 16、bottom 14 絕對定位。
// 背景 CSS 疊序（下→上）：底 145° 四色標 → 暗斜條 115° 硬邊（窗框陰影）→
// 冷光橢圓 (80%,28%) → 暖光橢圓 (22%,33%) → scrim 垂直三色標。
// 偽元素（scrim 之上）：窗框矩形 left12% top22% w29% h30%，
// 邊 1px rgba(230,213,176,.35)（內縮 0.5px 對齊裝置像素＝內縮 1px 亮邊）、
// 內填 135° rgba(228,190,130,.17)→透明、偏移 (+130,+18) 暗矩形 rgba(7,19,25,.26)。
// 文字（B5）：標題 serif 23/500/1.25＋「」sage 自動包裹（資料不含引號）；
// 內文 14/1.5 mt8；meta 14 muted mt7。
//
// 真圖優先（B0 共通論點）：有圖 → 保留 scrim、移除程序化景物與窗框。
// MindSlot 契約（工單A）無 imagePath 欄位 → 真圖由 [imagePath] 參數傳入
// （接線層統一塞；不改現有 data 檔）。
//
// 鐵則：壓圖卡＝圖+scrim+文字同一 Stack、bottom 錨定（施工規格 §0）；
// 只用 WallPaperTheme token＋本檔程序化色標常數，禁自創。
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart';

/// mind 心腦卡：深夜對談的窗景（§B5）。
class MindCard extends StatelessWidget {
  const MindCard({super.key, this.data, this.imagePath, this.onTap});

  /// mind 槽資料（null → D1 降級：保留 label 與程序化背景，
  /// 底部一行 muted「安靜。」）。
  final MindSlot? data;

  /// 真圖路徑（檔案路徑或 http URL）。有值 → 真圖＋scrim（程序化景物移除）。
  /// MindSlot 契約無此欄位，由接線層傳。
  final String? imagePath;

  final VoidCallback? onTap;

  // ---- B5 程序化色標（kimi.html .mind-photo 提取；常數化供測試鎖）----

  /// scrim 垂直三色標：rgba(6,14,19,.08) → .88@74% → #071117
  static const List<double> scrimStops = [0.0, 0.74, 1.0];
  static const Color scrimColor1 = Color(0x14060E13); // rgba(6,14,19,.08)
  static const Color scrimColor2 = Color(0xE0060E13); // rgba(6,14,19,.88)
  static const Color scrimColor3 = Color(0xFF071117); // #071117

  /// 暖光橢圓：中心 (22%, 33%)、rgba(197,168,119,.45)、26% 衰減（遠角基準）
  static const Offset warmLightCenter = Offset(0.22, 0.33);
  static const Color warmLightColor = Color(0x73C5A877);
  static const double warmLightFalloff = 0.26;
  /// 暖光橢圓長寬比（B5「約 130×55px」→ 2.36:1）
  static const double warmLightAspect = 2.36;

  /// 冷光橢圓：中心 (80%, 28%)、rgba(88,128,126,.4)、32% 衰減
  static const Offset coolLightCenter = Offset(0.80, 0.28);
  static const Color coolLightColor = Color(0x6658807E);
  static const double coolLightFalloff = 0.32;
  /// 冷光橢圓長寬比（B5「約 166×73px」→ 2.27:1）
  static const double coolLightAspect = 2.27;

  /// 暗斜條：115°、47%→47.5%→51%→51.5% 硬邊、rgba(5,13,18,.8)
  static const double darkBandStart = 0.47;
  static const double darkBandStart2 = 0.475;
  static const double darkBandEnd = 0.51;
  static const double darkBandEnd2 = 0.515;
  static const Color darkBandColor = Color(0xCC050D12);

  /// 底 145° 四色標：#536765 → #293c43(42%) → #111f28(73%) → #0a151c
  static const List<double> baseStops = [0.0, 0.42, 0.73, 1.0];
  static const Color baseColor1 = Color(0xFF536765);
  static const Color baseColor2 = Color(0xFF293C43);
  static const Color baseColor3 = Color(0xFF111F28);
  static const Color baseColor4 = Color(0xFF0A151C);

  /// 窗框矩形：left 12% / top 22% / w 29% / h 30%
  static const Rect frameRect01 = Rect.fromLTWH(0.12, 0.22, 0.29, 0.30);
  /// 窗框邊 1px rgba(230,213,176,.35)
  static const Color frameBorderColor = Color(0x59E6D5B0);
  /// 窗框內填 135° rgba(228,190,130,.17) → 透明
  static const Color frameFillStart = Color(0x2BE4BE82);
  /// 偏移暗矩形 (+130,+18)px rgba(7,19,25,.26)（box-shadow spread −1）
  static const Offset frameShadowOffset = Offset(130, 18);
  static const Color frameShadowColor = Color(0x42071319);

  // ---- 版面常數（A2/B5）----
  /// 內距 15 16（A2 .mind padding）
  static const double padTop = 15;
  static const double padH = 16;
  /// 文字塊 left/right 16、bottom 14（.mind-copy）
  static const double copyBottom = 14;
  /// 標題 serif 23（B0 mind title）
  static const double titleFont = WallPaperTheme.mindBridgeTitle;
  /// 內文 mt 8、meta mt 7（B5）
  static const double bodyTopGap = 8;
  static const double metaTopGap = 7;

  @override
  Widget build(BuildContext context) {
    final slot = data;
    final img = imagePath;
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
          // 壓圖卡鐵則：圖+scrim+文字同一 Stack（C2），
          // 座標＝卡內盒（CSS padding box）——背景 inset 0 滿版。
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              // 背景層（真圖＋scrim ／ 程序化窗景）
              Positioned.fill(
                child: img != null
                    ? _RealImageWithScrim(path: img, w: w, h: h)
                    : _MindProcedural(w: w, h: h),
              ),
              // label 左上（in-flow 位置：padding 15 16）
              Positioned(
                left: padH,
                top: padTop,
                child: const WallSectionLabel.sage(
                    number: '04', text: '心腦／對話與記憶'),
              ),
              // caption 右上（意圖版：top 16 right 16、右對齊、寬度受限防壓 label）
              if (slot?.caption != null)
                Positioned(
                  top: 16,
                  right: padH,
                  width: w * 0.5,
                  child: WallImageCaption(text: slot!.caption!),
                ),
              // 底部文字塊：bottom 14 錨定、向上生長
              Positioned(
                left: padH,
                right: padH,
                bottom: copyBottom,
                child: _MindCopy(slot: slot),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 真圖＋scrim（B0：接真圖保留 scrim、移除程序化景物）。
/// 載入失敗 → 退程序化窗景（D1：圖一律退占位、scrim 保留、卡不縮）。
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
          errorBuilder: (_, _, _) => _MindProcedural(w: w, h: h),
        ),
        const _Scrim(),
      ],
    );
  }
}

/// mind scrim（垂直三色標）。
class _Scrim extends StatelessWidget {
  const _Scrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: MindCard.scrimStops,
          colors: [
            MindCard.scrimColor1,
            MindCard.scrimColor2,
            MindCard.scrimColor3,
          ],
        ),
      ),
    );
  }
}

/// 程序化窗景（kimi.html .mind-photo 一比一）。
class _MindProcedural extends StatelessWidget {
  const _MindProcedural({required this.w, required this.h});

  final double w;
  final double h;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(w, h),
      painter: MindPhotoPainter(w: w, h: h),
    );
  }
}

/// .mind-photo 一比一移植（CSS 多重背景疊序，下→上）：
/// 1. 底 145° 四色標  2. 暗斜條 115° 硬邊  3. 冷光橢圓  4. 暖光橢圓
/// 5. scrim 垂直三色標  6. 偽元素：窗框矩形（scrim 之上）
class MindPhotoPainter extends CustomPainter {
  MindPhotoPainter({required this.w, required this.h});

  final double w;
  final double h;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & Size(w, h);

    // 1. 底：145° 四色標
    paintCssLinearGradient(
      canvas,
      rect,
      angleDeg: 145,
      stops: MindCard.baseStops,
      colors: const [
        MindCard.baseColor1,
        MindCard.baseColor2,
        MindCard.baseColor3,
        MindCard.baseColor4,
      ],
    );

    // 2. 暗斜條：115° 47–51.5% 硬邊（窗框陰影感）
    paintCssLinearGradient(
      canvas,
      rect,
      angleDeg: 115,
      stops: const [
        MindCard.darkBandStart,
        MindCard.darkBandStart2,
        MindCard.darkBandEnd,
        MindCard.darkBandEnd2,
      ],
      colors: const [
        Color(0x00000000),
        MindCard.darkBandColor,
        MindCard.darkBandColor,
        Color(0x00000000),
      ],
    );

    // 3. 冷光橢圓 (80%, 28%)、32% 衰減、aspect 2.27
    paintCssEllipseGlow(
      canvas,
      rect,
      center: Offset(w * MindCard.coolLightCenter.dx,
          h * MindCard.coolLightCenter.dy),
      color: MindCard.coolLightColor,
      falloff: MindCard.coolLightFalloff,
      aspect: MindCard.coolLightAspect,
    );

    // 4. 暖光橢圓 (22%, 33%)、26% 衰減、aspect 2.36
    paintCssEllipseGlow(
      canvas,
      rect,
      center: Offset(w * MindCard.warmLightCenter.dx,
          h * MindCard.warmLightCenter.dy),
      color: MindCard.warmLightColor,
      falloff: MindCard.warmLightFalloff,
      aspect: MindCard.warmLightAspect,
    );

    // 5. scrim：垂直三色標
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: MindCard.scrimStops,
          colors: [
            MindCard.scrimColor1,
            MindCard.scrimColor2,
            MindCard.scrimColor3,
          ],
        ).createShader(rect),
    );

    // 6. 偽元素：窗框矩形（scrim 之上）
    final frame = Rect.fromLTWH(
      w * MindCard.frameRect01.left,
      h * MindCard.frameRect01.top,
      w * MindCard.frameRect01.width,
      h * MindCard.frameRect01.height,
    );
    // 6a. 偏移暗矩形（box-shadow 130px 18px 0 -1px rgba(7,19,25,.26)）
    final shadow = frame.shift(MindCard.frameShadowOffset).deflate(1);
    canvas.drawRect(shadow, Paint()..color = MindCard.frameShadowColor);
    // 6b. 內填 135° rgba(228,190,130,.17) → 透明
    paintCssLinearGradient(
      canvas,
      frame,
      angleDeg: 135,
      stops: const [0.0, 1.0],
      colors: [
        MindCard.frameFillStart,
        MindCard.frameFillStart.withValues(alpha: 0.0),
      ],
    );
    // 6c. 邊 1px rgba(230,213,176,.35)：內縮 0.5px 讓 1px 筆畫落在框內
    canvas.drawRect(
      frame.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = MindCard.frameBorderColor,
    );
  }

  @override
  bool shouldRepaint(MindPhotoPainter old) => old.w != w || old.h != h;
}

/// 底部文字塊（B5）：標題（「」sage 自動包裹）＋內文＋meta。
class _MindCopy extends StatelessWidget {
  const _MindCopy({required this.slot});

  final MindSlot? slot;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    // D1：mind 無內容 → 保留 label 與程序化背景，底部一行 muted「安靜。」
    if (s == null ||
        (s.question == null && s.answerLines == null && s.meta == null)) {
      return const WallMeta(text: '安靜。');
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.question != null)
          // 「」自動包裹（C1：資料不含引號，渲染端加；B5：引號 sage）。
          // 防呆：已含「」的資料先剝殼再加，避免雙重引號。
          Text.rich(
            TextSpan(children: [
              const TextSpan(
                  text: '「', style: TextStyle(color: WallPaperTheme.sage)),
              TextSpan(text: stripCjkQuotes(s.question!)),
              const TextSpan(
                  text: '」', style: TextStyle(color: WallPaperTheme.sage)),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
              fontSize: MindCard.titleFont,
              fontWeight: FontWeight.w500,
              height: 1.25,
              leadingDistribution: TextLeadingDistribution.even,
              color: WallPaperTheme.paper,
            ),
          ),
        if (s.answerLines != null && s.answerLines!.isNotEmpty) ...[
          const SizedBox(height: MindCard.bodyTopGap),
          WallStoryBody(lines: s.answerLines!),
        ],
        if (s.meta != null) ...[
          const SizedBox(height: MindCard.metaTopGap),
          WallMeta(text: s.meta!),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// CSS 漸層 → Flutter 共用工具（工單D 三卡共用；E1 誤差點集中在此）
// ---------------------------------------------------------------------------

/// CSS 角度（自北順時針）→ 漸層方向單位向量。
/// CSS linear-gradient(θ) 的方向向量 = (sinθ, −cosθ)。
Offset cssGradientDirection(double angleDeg) {
  final rad = angleDeg * math.pi / 180.0;
  return Offset(math.sin(rad), -math.cos(rad));
}

/// 語錄「」防呆（C1）：資料已含成對「」時先剝殼，渲染端再統一包裹。
String stripCjkQuotes(String text) {
  final t = text.trim();
  if (t.length >= 2 && t.startsWith('「') && t.endsWith('」')) {
    return t.substring(1, t.length - 1);
  }
  return t;
}

/// CSS 漸層線長（E1 公式：|W·sinθ| + |H·cosθ|）。
double cssGradientLineLength(Rect rect, double angleDeg) {
  final d = cssGradientDirection(angleDeg);
  return rect.width * d.dx.abs() + rect.height * d.dy.abs();
}

/// 以 CSS 語意畫線性漸層：線過矩形中心、長 |W·sin|+|H·cos|、方向 θ。
/// （Flutter LinearGradient 的 begin/end 是 Alignment 語意，對任意角度
/// 會失真——改用 Gradient.linear 的絕對像素端點，E1 誤差點根治。）
void paintCssLinearGradient(
  Canvas canvas,
  Rect rect, {
  required double angleDeg,
  required List<double> stops,
  required List<Color> colors,
}) {
  final d = cssGradientDirection(angleDeg);
  final lineLen = cssGradientLineLength(rect, angleDeg);
  final c = rect.center;
  final p0 = c - d * (lineLen / 2);
  final p1 = c + d * (lineLen / 2);
  final paint = Paint()
    ..shader = ui.Gradient.linear(p0, p1, colors, stops);
  canvas.drawRect(rect, paint);
}

/// CSS radial-gradient(ellipse at X% Y%, color, transparent N%) 的
/// Flutter 等價：衰減半徑＝中心到最遠角 × N%（E1：橢圓以 scale 矩陣）。
void paintCssEllipseGlow(
  Canvas canvas,
  Rect rect, {
  required Offset center,
  required Color color,
  required double falloff,
  required double aspect,
}) {
  final farCorner = Offset(
    center.dx < rect.center.dx ? rect.right : rect.left,
    center.dy < rect.center.dy ? rect.bottom : rect.top,
  );
  final far = (center - farCorner).distance;
  final r = far * falloff;
  final saveCount = canvas.getSaveCount();
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.scale(aspect, 1.0); // 長軸水平 ×aspect（B5 參考 px 類橫橢圓）
  final paint = Paint()
    ..shader = RadialGradient(
      radius: r,
      colors: [color, color.withValues(alpha: 0.0)],
    ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
  canvas.drawCircle(Offset.zero, r, paint);
  canvas.restoreToCount(saveCount);
}

/// 圖源解析：http(s) → NetworkImage；其他 → FileImage（桌面本檔案）。
ImageProvider resolveWallImage(String path) {
  if (path.startsWith('http://') || path.startsWith('https://')) {
    return NetworkImage(path);
  }
  return FileImage(File(path));
}
