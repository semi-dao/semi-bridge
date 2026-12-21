// 此刻牆（報紙化）· 02 門卡（工單C）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B2（blueprint CSS 一比一移植）
// ＋ 施工規格 §2 工單C door 節。
//
// ★ Blue 令 12-09：門卡風格＝「真實工程產出自帶視覺」非制式藍格子。
//   drawingImagePath 有圖（竹構造圖/3D 預覽/施工紀錄）→ 圖當底（Cover 填滿）
//   ＋底部 55% 暗漸層壓字＋右下 task-stamp；全無才退程序化 blueprint。
//   程序化「藍圖風」只是 last-resort 墊底美學，不是預設。
//
// 結構（A2）：垂直 flex、內距 15 16 14：
//   label → blueprint 區（flex:1、min 96、上下 margin 11/12）→ door-copy
//   （標題 serif24 單行＋內文 14 兩行）。
// 降級（D1）：無計畫 → blueprint 只留網格，隱藏 stamp/beam/尺寸/plan，
//   標題退 muted「尚無進行中的計畫」。
//
// 鐵則：色值/字級全取 WallPaperTheme，LayoutBuilder＋% 定位，禁自創。
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart';

// ---------------------------------------------------------------------------
// 純函數（測試鎖）：task-stamp 文案與 beam 幾何
// ---------------------------------------------------------------------------

/// task-stamp 文案：「任務產圖 {n}／{m}」（D2：單行；任一缺 → null＝整槽不渲染）。
String? doorTaskStampText(int? index, int? total) {
  if (index == null || total == null || index < 1 || total < 1 || index > total) {
    return null;
  }
  return '任務產圖 $index／$total';
}

/// door 標題：行動句優先，無則計畫名，兩者皆無 → null（D1 降級句另渲染）。
String? doorHeadline(String? actionSentence, String? planName) {
  final action = actionSentence?.trim();
  if (action != null && action.isNotEmpty) return action;
  final name = planName?.trim();
  if (name != null && name.isNotEmpty) return name;
  return null;
}

/// door 內文：今日待辦前 2 條 → 最多兩行（超過 2 條截斷，D2）。
List<String> doorTodoLines(List<String>? todoTop2) {
  if (todoTop2 == null) return const [];
  final trimmed = todoTop2.map((s) => s.trim()).where((s) => s.isNotEmpty);
  return trimmed.take(2).toList();
}

/// beam 交點的 x/y 比例位置（plan 中心）：X 型兩根 ±27° beam 交於 plan 中心。
const double kDoorBeamCrossCenterDx = 0.5;
const double kDoorBeamCrossCenterDy = 0.5;

/// 每根 beam 端點（plan 內座標系 0–1）：
/// 長度＝plan 對角線 × 1.08（beam 超出 plan 上下緣被 blueprint 裁切，刻意），
/// 旋轉 +27°／−27°（CSS rotate 正負）。
List<Offset> doorBeamEndpoints({
  required Rect planRect,
  required double angleSign, // +1.0 → +27°；−1.0 → −27°
}) {
  final cx = planRect.center.dx;
  final cy = planRect.center.dy;
  final diag = math.sqrt(
      planRect.width * planRect.width + planRect.height * planRect.height);
  final halfLen = diag * 0.54;
  final theta = angleSign * 27.0 * math.pi / 180.0;
  final dx = math.cos(theta) * halfLen;
  final dy = math.sin(theta) * halfLen;
  return [Offset(cx - dx, cy - dy), Offset(cx + dx, cy + dy)];
}

// ---------------------------------------------------------------------------
// 門卡 widget
// ---------------------------------------------------------------------------

/// 02 門／計畫與行動。
///
/// [slot] null → D1 降級（網格 blueprint＋muted「尚無進行中的計畫」）。
/// [now] 僅預留（倒數顯示在 clock 卡，不在門卡）。
class DoorCard extends StatelessWidget {
  const DoorCard({super.key, this.slot});

  final DoorSlot? slot;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    final headline = s == null ? null : doorHeadline(s.actionSentence, s.planName);
    final todos = s == null ? const <String>[] : doorTodoLines(s.todoTop2);
    final degraded = headline == null;
    // [12-12] vault 圖：drawingImagePath 缺席時的山門照片底圖。
    final imagePath = s?.drawingImagePath ?? s?.vaultImagePath;
    // [12-12] vault 敘述存在 → todos 讓位（圖＋敘述是主角）。
    final narrative = (s?.vaultNarrative ?? '').trim();
    final showTodos = narrative.isEmpty ? todos : const <String>[];

    return Padding(
      // A2：door 內距 15 16 14（上 右/左 下）
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WallSectionLabel.sage(number: '02', text: '門／計畫與行動'),
          const SizedBox(height: 11), // blueprint 上 margin 11
          Expanded(
            child: _BlueprintArea(
              imagePath: imagePath,
              planName: s?.planName,
              hasPlan: !degraded,
              stampText: doorTaskStampText(s?.drawingIndex, s?.drawingTotal),
            ),
          ),
          const SizedBox(height: 12), // blueprint 下 margin 12
          _DoorCopy(
            headline: degraded ? '尚無進行中的計畫' : headline,
            todoLines: showTodos,
            narrative: narrative.isEmpty ? null : narrative,
            degraded: degraded,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// blueprint 區：真圖優先 → 程序化墊底
// ---------------------------------------------------------------------------

class _BlueprintArea extends StatelessWidget {
  const _BlueprintArea({
    required this.imagePath,
    required this.planName,
    required this.hasPlan,
    required this.stampText,
  });

  final String? imagePath;
  final String? planName;
  final bool hasPlan;
  final String? stampText;

  @override
  Widget build(BuildContext context) {
    final path = imagePath;
    final fileExists = path != null && path.isNotEmpty && File(path).existsSync();
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h < 96) {
          // min-height 96 防呆（A2：blueprint min 96）
          return const SizedBox.shrink();
        }
        // [Blue 12-12 十三刷令] 圖片格四角倒圓角 8：整格 ClipRRect 裁。
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
          clipBehavior: Clip.hardEdge, // beam 超出裁切（B2 刻意）
          children: [
            // 底層：真圖優先；不存在/失敗 → 程序化 blueprint 墊底
            if (fileExists)
              Positioned.fill(
                // [Blue 12-12 十二刷令] 圖片格四角倒圓角 8
                // [十三刷補刀] 見下：統一由卡內容頂層 ClipRRect 裁，此處還原
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  errorBuilder: (_, _, _) => _ProceduralBlueprint(
                    hasPlan: hasPlan,
                    stampText: stampText,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: _ProceduralBlueprint(hasPlan: hasPlan, stampText: stampText),
              ),
            // 真圖時：底部 55% 暗漸層壓字（scrim 保留，程序化景物移除——B0 共通論點）
            if (fileExists)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.45, 1.0],
                        colors: [
                          // [Blue 12-12 九刷令] scrim 青調 071015→夜色 06070F
                          // （七格底色統一，壓字功能不變）
                          const Color(0x0006070F),
                          const Color(0xDD06070F).withValues(alpha: 0.87),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // drawing-title（真圖/程序化共通）：top 10 / left 12
            if (planName != null && planName!.trim().isNotEmpty)
              Positioned(
                left: 12,
                top: 10,
                child: Text(
                  planName!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                    fontSize: WallPaperTheme.base,
                    height: 1.3,
                    letterSpacing: WallPaperTheme.emToPx(0.09, WallPaperTheme.base),
                    color: WallPaperTheme.paperSoft.withValues(alpha: 0.8),
                  ),
                ),
              ),
            // task-stamp（右下，ember 框；null → 整槽不渲染，D1）
            if (stampText != null)
              Positioned(
                right: 10,
                bottom: 9,
                child: _TaskStamp(text: stampText!),
              ),
          ],
          ),
        );
      },
    );
  }
}

/// task-stamp：1px ember@.55 框、padding 5 7、ember 文字 lh 1.25（B2）。
class _TaskStamp extends StatelessWidget {
  const _TaskStamp({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(
          width: 1,
          color: WallPaperTheme.ember.withValues(alpha: 0.55),
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
          fontSize: WallPaperTheme.base,
          height: 1.25,
          letterSpacing: WallPaperTheme.bodyLetterSpacing(WallPaperTheme.base),
          color: WallPaperTheme.ember,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 程序化 blueprint（last-resort 墊底，B2 全參數）
// ---------------------------------------------------------------------------

/// B2 程序化 blueprint：底 #10262d＋主格 42px sage@.075＋次格 10px sage@.035
/// ＋右上暗青光＋plan 矩形＋十字準線（鼠尾草色非橙）＋虛線橢圓＋beam 橙 X
/// ＋尺寸標註＋指北針。
class _ProceduralBlueprint extends StatelessWidget {
  const _ProceduralBlueprint({required this.hasPlan, required this.stampText});

  final bool hasPlan;
  final String? stampText;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
          return const SizedBox.shrink();
        }
        return CustomPaint(
          size: Size(w, h),
          painter: _DoorBlueprintPainter(hasPlan: hasPlan),
        );
      },
    );
  }
}

class _DoorBlueprintPainter extends CustomPainter {
  _DoorBlueprintPainter({required this.hasPlan});

  final bool hasPlan;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // [Blue 12-12 十刷令] 底色改全透明 0%（0x0006070F）——本卡不自帶底色，
    // 讓 _CardSurface 的 surfaceGlassDeep 深玻璃直接透出（跟其他格同款）；
    // hover 90% 加深由卡面統一負責。sage 網格線保留。
    final bgPaint = Paint()..color = const Color(0x0006070F);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // 網格：主格 42px sage@.075；次格 10px sage@.035（CSS background-size）
    final majorPaint = Paint()..color = WallPaperTheme.sage.withValues(alpha: 0.075);
    final minorPaint = Paint()..color = WallPaperTheme.sage.withValues(alpha: 0.035);
    for (var x = 0.0; x < w; x += 10) {
      final isMajor = _isMajor(x);
      final p = isMajor ? majorPaint : minorPaint;
      canvas.drawLine(Offset(x, 0), Offset(x, h), p..strokeWidth = 1);
    }
    for (var y = 0.0; y < h; y += 10) {
      final isMajor = _isMajor(y);
      final p = isMajor ? majorPaint : minorPaint;
      canvas.drawLine(Offset(0, y), Offset(w, y), p..strokeWidth = 1);
    }

    // 右上暗青光 (72%, 25%)：rgba(118,166,157,.18)、42% 衰減
    _paintRadialGlow(
      canvas,
      size,
      center: Offset(w * 0.72, h * 0.25),
      falloff: 0.42,
      color: const Color(0x2E76A69D), // rgba(118,166,157,.18)
    );

    // 外框 1px sage@.25
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = WallPaperTheme.sage.withValues(alpha: 0.25);
    canvas.drawRect(Offset.zero & size, borderPaint);

    if (!hasPlan) return; // D1：無計畫 → 只留網格（隱藏 plan/beam/尺寸/N）

    // plan 矩形：left 15% top 28% 寬 56% 高 51%（對 blueprint 內尺寸）
    final planRect = Rect.fromLTWH(w * 0.15, h * 0.28, w * 0.56, h * 0.51);
    final planPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xBFB7D5C5); // rgba(183,213,197,.75)
    canvas.drawRect(planRect, planPaint);

    // 十字準線：鼠尾草色 rgba(183,213,197,.65)——「淡鼠尾草色，不是橙色」（B2 原文）
    final crossPaint = Paint()
      ..strokeWidth = 1
      ..color = const Color(0xA6B7D5C5); // rgba(183,213,197,.65)
    // 垂直線：left 50%、top −16%、高 132%
    canvas.drawLine(
      Offset(planRect.left + planRect.width * kDoorBeamCrossCenterDx, planRect.top - planRect.height * 0.16),
      Offset(planRect.left + planRect.width * kDoorBeamCrossCenterDx, planRect.top + planRect.height * 1.16),
      crossPaint,
    );
    // 水平線：left −16%、寬 132%
    canvas.drawLine(
      Offset(planRect.left - planRect.width * 0.16, planRect.top + planRect.height * kDoorBeamCrossCenterDy),
      Offset(planRect.right + planRect.width * 0.16, planRect.top + planRect.height * kDoorBeamCrossCenterDy),
      crossPaint,
    );

    // plan-inner：inset 20% 17% 的虛線橢圓 rgba(183,213,197,.55)
    final innerRect = Rect.fromCenter(
      center: planRect.center,
      width: planRect.width * (1 - 0.17 * 2),
      height: planRect.height * (1 - 0.20 * 2),
    );
    _paintDashedOval(canvas, innerRect, const Color(0x8CB7D5C5));

    // 兩根 beam：ember@.75、高 2px、旋轉 +27°/−27° 交叉成 X
    final beamPaint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.butt
      ..color = WallPaperTheme.ember.withValues(alpha: 0.75);
    for (final sign in const [1.0, -1.0]) {
      final pts = doorBeamEndpoints(planRect: planRect, angleSign: sign);
      canvas.drawLine(pts[0], pts[1], beamPaint);
    }

    // 尺寸標註（純文字，無尺寸線）：6400（bottom 7 left 30%）/ 3200（right 8 top 42% 直排）
    // CSS：.door-num 繼承 body sans 14——補 fontFamilyFallback（widget-test 預設 Ahem 防呆）
    final tp = TextPainter(
      text: TextSpan(
        text: '6400',
        style: TextStyle(
          color: WallPaperTheme.sage,
          fontSize: WallPaperTheme.base,
          fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(w * 0.30, h - 7 - tp.height));

    final tpV = TextPainter(
      text: TextSpan(
        text: '3200',
        style: TextStyle(
          color: WallPaperTheme.sage,
          fontSize: WallPaperTheme.base,
          fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    // 直排（vertical-rl）：top 42%、right 8（每字豎排近似）
    final charH = tpV.height;
    var vy = h * 0.42;
    for (final ch in '3200'.split('')) {
      final cp = TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
            color: WallPaperTheme.sage,
            fontSize: WallPaperTheme.base,
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      cp.paint(canvas, Offset(w - 8 - cp.width, vy));
      vy += charH;
    }

    // 指北針：top 38 right 15：N（serif 14 paper-soft）＋下接 1×22 直線
    final np = TextPainter(
      text: TextSpan(
        text: 'N',
        style: TextStyle(
          color: WallPaperTheme.paperSoft,
          fontSize: WallPaperTheme.base,
          fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    np.paint(canvas, Offset(w - 15 - np.width, 38));
    canvas.drawLine(
      Offset(w - 15 - 0.5, 38 + np.height),
      Offset(w - 15 - 0.5, 38 + np.height + 22),
      Paint()
        ..strokeWidth = 1
        ..color = WallPaperTheme.paperSoft.withValues(alpha: 0.7),
    );
  }

  bool _isMajor(double v) => (v % 42) < 10 || (v % 42) > 32;

  @override
  bool shouldRepaint(_DoorBlueprintPainter old) => old.hasPlan != hasPlan;
}

// ---------------------------------------------------------------------------
// 共用繪製 helper（網格/虛線橢圓/光暈——極低 alpha 細線）
// ---------------------------------------------------------------------------

void _paintDashedOval(Canvas canvas, Rect rect, Color color) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = color;
  const dash = 5.0, gap = 4.0;
  // 橢圓週長近似（Ramanujan）取 dash 週期數
  final a = rect.width / 2, b = rect.height / 2;
  final per = math.pi * (3 * (a + b) - math.sqrt((3 * a + b) * (a + 3 * b)));
  final segments = (per / (dash + gap)).ceil();
  for (var i = 0; i < segments; i++) {
    final t0 = i / segments;
    final t1 = (i + 0.55) / segments; // dash 佔週期約 55%
    final c = rect.center;
    final p0 = Offset(
      c.dx + a * math.cos(t0 * 2 * math.pi),
      c.dy + b * math.sin(t0 * 2 * math.pi),
    );
    final p1 = Offset(
      c.dx + a * math.cos(t1 * 2 * math.pi),
      c.dy + b * math.sin(t1 * 2 * math.pi),
    );
    canvas.drawLine(p0, p1, paint);
  }
}

void _paintRadialGlow(Canvas canvas, Size size,
    {required Offset center, required double falloff, required Color color}) {
  // 對角基準（CSS farthest-corner）：半徑＝falloff × 對角線
  final diag = math.sqrt(size.width * size.width + size.height * size.height);
  final radius = diag * falloff;
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = RadialGradient(
        center: Alignment(
          (center.dx / size.width) * 2 - 1,
          (center.dy / size.height) * 2 - 1,
        ),
        radius: math.max(
            (radius * 2 / math.min(size.width, size.height)).clamp(0.01, 2.0),
            0.05),
        colors: [color, color.withValues(alpha: 0.0)],
      ).createShader(Offset.zero & size),
  );
}

/// door-copy：標題 serif24 單行＋內文 14 兩行（mt 7）。
/// [12-12] narrative 存在 → 內文改敘述（2-3 行 ellipsis，todos 讓位）。
class _DoorCopy extends StatelessWidget {
  const _DoorCopy({
    required this.headline,
    required this.todoLines,
    required this.degraded,
    this.narrative,
  });

  final String? headline;
  final List<String> todoLines;
  final bool degraded;

  /// 山門照片判讀敘述（字級比照 body 14，最多 3 行 ellipsis）。
  final String? narrative;

  @override
  Widget build(BuildContext context) {
    final title = headline ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
            fontSize: WallPaperTheme.doorTitle,
            fontWeight: FontWeight.w500,
            height: 1.28,
            letterSpacing: WallPaperTheme.storyTitleLetterSpacing(WallPaperTheme.doorTitle),
            leadingDistribution: TextLeadingDistribution.even,
            color: degraded ? WallPaperTheme.muted : WallPaperTheme.paper,
          ),
        ),
        if (narrative != null && narrative!.trim().isNotEmpty) ...[
          const SizedBox(height: 7),
          Text(
            narrative!.trim(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              height: 1.5,
              letterSpacing: WallPaperTheme.bodyLetterSpacing(WallPaperTheme.base),
              color: WallPaperTheme.paperSoft,
            ),
          ),
        ] else if (todoLines.isNotEmpty) ...[
          const SizedBox(height: 7),
          ...todoLines.map(
            (line) => Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                fontSize: WallPaperTheme.base,
                height: 1.5,
                letterSpacing: WallPaperTheme.bodyLetterSpacing(WallPaperTheme.base),
                color: WallPaperTheme.paperSoft,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
