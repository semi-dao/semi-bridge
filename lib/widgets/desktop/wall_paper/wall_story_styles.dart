// 此刻牆（報紙化）· 故事槽共用樣式（工單D 基建）
// 來源：《此刻牆重製-結構還原-Claude-20261209.md》§B0 token 表＋
// kimi.html 原稿 .section-label / .image-caption / .story-title /
// .story-body / .meta 段落（§A2 各卡內部版面）。
//
// 工單D 三卡（mind/soul/bridge）共用這五種「故事槽」文字樣式；
// 色值/字級/字距一律從 WallPaperTheme 取，禁自創（施工規格 §0）。
import 'package:flutter/widgets.dart';

import 'wall_paper_theme.dart';

/// section-label 通式（B0）：14px / 500 / lh 1.3 / ls .13em / paper-soft，
/// 前綴數字 <b>（mr 8px）——04 sage、05 ember。
class WallSectionLabel extends StatelessWidget {
  const WallSectionLabel.sage(
      {super.key, required this.number, required this.text})
      : warm = false;

  const WallSectionLabel.ember(
      {super.key, required this.number, required this.text})
      : warm = true;

  /// 前綴數字（例 '04'）。
  final String number;

  /// 詞面（例 '心腦／對話與記憶'）。
  final String text;

  /// true＝ember（05 節）；false＝sage（04 節）。
  final bool warm;

  /// 數字色（B0：03、05＝ember；01、02、04、06＝sage）。
  Color get numberColor =>
      warm ? WallPaperTheme.ember : WallPaperTheme.sage;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(
          text: number,
          style: TextStyle(
            color: numberColor,
            fontWeight: FontWeight.w500,
            fontSize: WallPaperTheme.base,
            height: 1.3,
            letterSpacing: WallPaperTheme.labelLetterSpacing,
          ),
        ),
        // <b> mr 8px → WidgetSpan 填 8px 間距
        const WidgetSpan(child: SizedBox(width: 8)),
        TextSpan(
          text: text,
          style: TextStyle(
            color: WallPaperTheme.paperSoft,
            fontWeight: FontWeight.w500,
            fontSize: WallPaperTheme.base,
            height: 1.3,
            letterSpacing: WallPaperTheme.labelLetterSpacing,
          ),
        ),
      ]),
    );
  }
}

/// image-caption（A2 意圖版：右上角、右對齊、離邊 16）：
/// 14px / lh 1.35 / ls .05em / paper@.74。
class WallImageCaption extends StatelessWidget {
  const WallImageCaption({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.right,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
        fontSize: WallPaperTheme.base,
        height: 1.35,
        letterSpacing: WallPaperTheme.captionLetterSpacing,
        color: WallPaperTheme.paper.withValues(alpha: 0.74),
      ),
    );
  }
}

/// story-title（B0：mind/bridge 23、soul 25）：
/// serif / 500 / lh 1.25 / ls .035em / paper。
class WallStoryTitle extends StatelessWidget {
  const WallStoryTitle({super.key, required this.text, required this.fontSize, this.maxLines = 2});

  final String text;
  final double fontSize;

  /// D2 行數上限：mind/soul 2 行；bridge 1 行。
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.25,
        letterSpacing: WallPaperTheme.storyTitleLetterSpacing(fontSize),
        leadingDistribution: TextLeadingDistribution.even,
        color: WallPaperTheme.paper,
      ),
    );
  }
}

/// story-body（kimi.html .story-body：14px（卡內版本）/ lh 1.5 /
/// ls .025em / paper-soft）。
class WallStoryBody extends StatelessWidget {
  const WallStoryBody({
    super.key,
    required this.lines,
    this.lineHeight = 1.5,
    this.fontSize,
    this.color,
    this.maxLines = 2,
  });

  /// 行資料（已由資料層截到上限；渲染端 join 換行）。
  final List<String> lines;

  /// D2 行數上限（渲染端最後防線）。
  final int maxLines;

  final double lineHeight;
  final double? fontSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final joined = lines.join('\n');
    return Text(
      joined,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
        fontSize: fontSize ?? WallPaperTheme.base,
        height: lineHeight,
        letterSpacing: WallPaperTheme.bodyLetterSpacing(
            fontSize ?? WallPaperTheme.base),
        leadingDistribution: TextLeadingDistribution.even,
        color: color ?? WallPaperTheme.paperSoft,
      ),
    );
  }
}

/// meta（B0：14 / lh 1.4 / ls .06em / muted；soul 卡 sage）。
class WallMeta extends StatelessWidget {
  const WallMeta({super.key, required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
        fontSize: WallPaperTheme.base,
        height: 1.4,
        letterSpacing: WallPaperTheme.metaLetterSpacing,
        color: color ?? WallPaperTheme.muted,
      ),
    );
  }
}
