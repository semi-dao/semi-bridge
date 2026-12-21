// 此刻牆・hero 水流卡（工單B）
// 真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B1、§C1（hero 槽位）
// ＋ /tmp/wall-pk/kimi.html L1332–1369（hero article 原稿）。
//
// 鐵則（施工規格 §0，違者退件）：
//   壓圖卡＝「圖＋scrim＋文字」同一個 Stack、同一尺寸基準，
//   文字 bottom 錨定（bottom 25）向上生長——上一版「圖歸圖、文歸文」死因。
//
// 版面（B1 / A2）：
//   • 背景層：程序化晨光場景（HeroScenePainter）或真圖（image.file cover）
//     ＋ scrim（兩路徑都保留——程序化 painter 內含 scrim；真圖 painter 只畫 scrim）
//   • 頂列：top 24、左右 26——左 label「01 水流／生活流水帳」、右 caption（右對齊 2 行）
//   • ig-note：top 84、right 26、寬 230（左線 1px paper@.45、襯底橫向漸隱）
//   • 文字塊：left/right 28、bottom 25 向上長——kicker / title serif56 / body 3 行
//     / footer（左 meta「日記 N・寫於地點」、右頁碼「P. 01—NN」）
//
// D1 降級：槽 null → 程序化晨光場景＋佔位文案，畫面仍像盲選圖。
// D2 膨脹：標題 2 行（逗號手動斷行）、body 3 行、其餘槽不渲染（無空殼）。
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'hero_painter.dart';
import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';

// ---------------------------------------------------------------------------
// 純函數（測試鎖）
// ---------------------------------------------------------------------------

/// hero 標題手動逗號斷行（C1：日記標題在逗號處手動斷行，≤2 行）。
///
/// 規則（D2：不得出現第 3 行）：
///   1. 若字串已含 `\n`——尊重既有斷行，仍截到 2 行。
///   2. 否則在第一個「，」「,」或「。」處斷成兩行（斷點符號自帶行尾）。
///   3. 無標點 → 原字串單行。
///   4. 每行超過 [maxCharsPerLine] 字 → 尾端截斷加省略號「…」（寧截勿爆）。
List<String> heroTitleBreak(String? title, {int maxCharsPerLine = 12}) {
  if (title == null || title.isEmpty) return const [];
  final normalized = title.replaceAll('\r', '');
  List<String> lines;
  if (normalized.contains('\n')) {
    lines = normalized.split('\n').where((l) => l.isNotEmpty).toList();
  } else {
    // 在第一個句讀處斷（，、,、。），斷點留在行尾
    final idx = normalized.indexOf(RegExp(r'[,，。]'));
    lines = idx > 0 && idx < normalized.length - 1
        ? [
            normalized.substring(0, idx + 1),
            normalized.substring(idx + 1).trimLeft(),
          ]
        : [normalized];
  }
  // ≤2 行
  if (lines.length > 2) lines = lines.sublist(0, 2);
  // 每行截斷（寧截勿爆——painter 地雷 3：CJK 佔滿行寬）
  return lines
      .map((l) => l.characters.length > maxCharsPerLine
          ? '${l.characters.take(maxCharsPerLine).toString()}…'
          : l)
      .toList();
}

/// hero body 前 3 句（C1：當日日記前 3 個句子，每句一行）。
///
/// 空白行略過；句尾無標點的短行照收（資料端已切好句）；>3 筆截到 3。
List<String> heroBodyLines(List<String>? sentences) {
  if (sentences == null) return const [];
  final lines = sentences.where((s) => s.trim().isNotEmpty).map((s) => s.trim()).toList();
  return lines.length > 3 ? lines.sublist(0, 3) : lines;
}

/// hero footer 左 meta：C1「日記 {今日字數}・寫於{地點}」（字數千分位）。
/// 兩槽全 null → 回 null（D1：整槽不渲染）。
String? heroFooterMeta(int? wordCount, String? place) {
  if (wordCount == null && place == null) return null;
  final wc = switch (wordCount) {
    null => null,
    final n => n.toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ','),
  };
  if (wc == null) return '寫於$place';
  if (place == null) return '日記 $wc';
  return '日記 $wc・寫於$place';
}

/// hero footer 右頁碼：C1「P. 01—{N}」（N 段落/附圖數二位補零）。
/// pageCount null → null（D1：整槽隱藏）。
String? heroPageLabel(int? pageCount) {
  if (pageCount == null) return null;
  return 'P. 01—${pageCount.toString().padLeft(2, '0')}';
}

/// hero caption 兩行包裝（C1：第一行地點時間、第二行時段詞・曝光）。
/// 兩槽全 null → null（D1：整槽不渲染）。
List<String>? heroCaptionLines(String? line1, String? line2) {
  if (line1 == null && line2 == null) return null;
  return [
    if (line1 != null && line1.isNotEmpty) line1,
    if (line2 != null && line2.isNotEmpty) line2,
  ];
}

// ---------------------------------------------------------------------------
// 卡 widget
// ---------------------------------------------------------------------------

/// hero 水流卡（封面強圖卡）。
///
/// [slot]＝資料槽（null → D1 佔位文案＋程序化晨光場景）。
/// [date]＝kicker 日期派生用（null → today）。
///
/// 用法（指揮官接線）：`NewspaperWall(hero: HeroCard(slot: data.hero, date: date))`
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, this.slot, this.date, this.onTap});

  /// hero 資料槽（null → D1 降級）。
  final HeroSlot? slot;

  /// kicker 派生日期（「農場日記・{月}{初/中/下旬}」）。
  final DateTime? date;

  /// 點擊（開 reader；外殼 GestureDetector 已有，這裡僅預留）。
  final VoidCallback? onTap;

  // ---- B1 版面常數（結構還原 A2/B1，px 為 CSS 原值）----
  static const double _topInset = 24; // hero-top top
  static const double _sideInset = 26; // hero-top 左右
  static const double _copySideInset = 28; // hero-copy left/right
  static const double _copyBottomInset = 25; // hero-copy bottom
  static const double _igNoteTop = 84; // ig-note top
  static const double _igNoteWidth = 230; // ig-note width
  static const double _igNotePaddingV = 13; // ig-note padding 13 0 13 17
  static const double _igNotePaddingH = 17;
  static const double _kickerToTitle = 12; // kicker margin-bottom
  static const double _titleToBody = 18; // story-body margin-top
  static const double _bodyToFooter = 19; // hero-footer margin-top
  static const double _footerTopPadding = 13; // hero-footer padding-top

  @override
  Widget build(BuildContext context) {
    final s = slot;
    final d = date ?? DateTime.now();
    // D1 佔位語意：只有「整槽 null」才用盲選圖佔位文案；
    // 槽存在但個別欄位 null → 該槽不渲染（D1：禁空殼）。
    final isSlotNull = s == null;
    // 資料（D1：整槽 null → 佔位文案，畫面仍像盲選圖）
    final kicker = (s?.kicker != null && s!.kicker!.isNotEmpty)
        ? s.kicker!
        : '農場日記・${_kickerMonth(d)}';
    final titleLines = heroTitleBreak(s?.title);
    final effectiveTitleLines = titleLines.isEmpty
        ? (isSlotNull ? const ['風從竹籬外，', '翻過今天。'] : const <String>[])
        : titleLines;
    final bodyLines = heroBodyLines(s?.bodyLines);
    final effectiveBodyLines = bodyLines.isEmpty
        ? (isSlotNull
            ? const [
                '清晨把昨天綁好的竹架再檢查一遍。',
                '泥土還濕，苦瓜藤已經找到新的方向。',
                '早餐前，什麼也不必趕著完成。',
              ]
            : const <String>[])
        : bodyLines;
    final captionLines = heroCaptionLines(s?.captionLine1, s?.captionLine2) ??
        (isSlotNull ? const ['農場，07:12', '晨光・曝光 1/60'] : const <String>[]);
    final footerMeta = isSlotNull
        ? heroFooterMeta(2184, '苗栗以南')
        : heroFooterMeta(s.diaryWordCount, s.place);
    final pageLabel =
        isSlotNull ? heroPageLabel(7) : heroPageLabel(s.pageCount);
    final igDraft = (s?.igDraftFirstLine != null &&
            s!.igDraftFirstLine!.isNotEmpty)
        ? s.igDraftFirstLine
        : null;

    // 真圖路徑（C1 優先序：今日農場日記附圖 → 最新 IG 底圖 → 程序化農場圖）
    final imagePath = (s?.imagePath != null && s!.imagePath!.isNotEmpty)
        ? s.imagePath
        : null;
    final hasRealImage = imagePath != null && File(imagePath).existsSync();

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        if (!size.width.isFinite || !size.height.isFinite ||
            size.width <= 0 || size.height <= 0) {
          return const SizedBox.shrink();
        }

        return Stack(
          // 鐵則：圖＋scrim＋文字同一 Stack（同一尺寸基準）
          children: [
            // ---- 背景層：程序化晨光場景 or 真圖＋scrim ----
            Positioned.fill(
              child: hasRealImage
                  ? Stack(
                      children: [
                        Positioned.fill(
                          child: Image.file(
                            File(imagePath),
                            fit: BoxFit.cover,
                            // 載入失敗/中 → 程序化場景 fallback（不留白）
                            errorBuilder: (_, _, _) =>
                                const CustomPaint(painter: HeroScenePainter()),
                          ),
                        ),
                        // scrim（B0：真圖保留 scrim、移除程序化景物）
                        const Positioned.fill(
                          child: CustomPaint(
                            painter: HeroScenePainter(
                              showProceduralScenery: false,
                            ),
                          ),
                        ),
                      ],
                    )
                  : const CustomPaint(painter: HeroScenePainter()),
            ),

            // ---- 頂列：label（左）＋caption（右，右對齊）----
            Positioned(
              top: _topInset,
              left: _sideInset,
              right: _sideInset,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _HeroLabel(),
                  const Spacer(),
                  _HeroCaption(lines: captionLines),
                ],
              ),
            ),

            // ---- ig-note（卡中卡：左線框）----
            if (igDraft != null)
              Positioned(
                top: _igNoteTop,
                right: _sideInset,
                width: _igNoteWidth,
                child: _IgNote(text: igDraft),
              ),

            // ---- 文字塊（bottom 錨定向上長）----
            Positioned(
              left: _copySideInset,
              right: _copySideInset,
              bottom: _copyBottomInset,
              child: _HeroCopy(
                kicker: kicker,
                titleLines: effectiveTitleLines,
                bodyLines: effectiveBodyLines,
                footerMeta: footerMeta,
                pageLabel: pageLabel,
                maxWidth: size.width,
              ),
            ),
          ],
        );
      },
    );
  }

  /// kicker 月份下旬詞（C1：「農場日記・{月}{初/中/下}」；1–10 初、11–20 中、21+ 下）。
  static String _kickerMonth(DateTime d) {
    final month = d.month;
    final tens = d.day <= 10 ? '初' : (d.day <= 20 ? '中' : '下');
    final monthChars = [
      '一', '二', '三', '四', '五', '六', '七', '八', '九', '十', '十一', '十二'
    ];
    return '${monthChars[month - 1]}月$tens';
  }
}

// ---------------------------------------------------------------------------
// 子元件
// ---------------------------------------------------------------------------

/// 頂列左 label：section-label 通式「01 水流／生活流水帳」（sage 前綴數字）。
class _HeroLabel extends StatelessWidget {
  const _HeroLabel();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Text(
            '01',
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              fontWeight: FontWeight.w500,
              height: 1.3,
              letterSpacing: WallPaperTheme.labelLetterSpacing,
              color: WallPaperTheme.sage,
            ),
          ),
        ),
        Text(
          '水流／生活流水帳',
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            fontWeight: FontWeight.w500,
            height: 1.3,
            letterSpacing: WallPaperTheme.labelLetterSpacing,
            color: WallPaperTheme.paperSoft,
          ),
        ),
      ],
    );
  }
}

/// 頂列右 caption：14px paper@.74、lh 1.35、ls .05em、右對齊兩行。
class _HeroCaption extends StatelessWidget {
  const _HeroCaption({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final l in lines)
          Text(
            l,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              height: 1.35,
              letterSpacing: WallPaperTheme.captionLetterSpacing,
              color: WallPaperTheme.paper.withValues(alpha: 0.74),
            ),
          ),
      ],
    );
  }
}

/// ig-note 卡中卡（B1）：
/// 左線 1px paper@.45、padding 13/0/13/17、襯底 rgba(5,15,17,.18) 橫向漸隱、
/// 上方小標 14 sans paper@.7（「IG 發想／未發布」）、內文 serif 17 lh1.65 ls.04em。
class _IgNote extends StatelessWidget {
  const _IgNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        HeroCard._igNotePaddingH,
        HeroCard._igNotePaddingV,
        0,
        HeroCard._igNotePaddingV,
      ),
      decoration: const BoxDecoration(
        border: Border(
          left: BorderSide(
            width: 1,
            color: Color(0x73EEE9DC), // paper@.45
          ),
        ),
        // rgba(5,15,17,.18) 橫向漸隱（90deg → Flutter left→right）
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0x2E050F11), // rgba(5,15,17,.18)
            Color(0x00050F11),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
              'IG 發想／未發布',
              style: TextStyle(
                fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                fontSize: WallPaperTheme.base,
                letterSpacing: WallPaperTheme.emToPx(0.08, WallPaperTheme.base),
                color: WallPaperTheme.paper.withValues(alpha: 0.7),
              ),
            ),
          ),
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
              fontSize: WallPaperTheme.igNote,
              height: 1.65,
              letterSpacing: WallPaperTheme.emToPx(0.04, WallPaperTheme.igNote),
              color: WallPaperTheme.paper,
            ),
          ),
        ],
      ),
    );
  }
}

/// 底部文字塊：kicker → title（serif56 手動斷行）→ body（3 行）→ footer。
/// 「圖＋scrim＋文字」同一 Stack、文字 bottom 錨定（B1 鐵則）。
class _HeroCopy extends StatelessWidget {
  const _HeroCopy({
    required this.kicker,
    required this.titleLines,
    required this.bodyLines,
    required this.footerMeta,
    required this.pageLabel,
    required this.maxWidth,
  });

  final String kicker;
  final List<String> titleLines;
  final List<String> bodyLines;
  final String? footerMeta;
  final String? pageLabel;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // kicker：14px sage ls .16em、mb 12
        Padding(
          padding: const EdgeInsets.only(bottom: HeroCard._kickerToTitle),
          child: Text(
            kicker,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              letterSpacing: WallPaperTheme.kickerLetterSpacing,
              color: WallPaperTheme.sage,
            ),
          ),
        ),
        // title：serif 56 / 500 / lh 1.14 / ls .055em、手動斷行、
        // max-width 720（min(卡寬, 720)）、text-shadow 0 3 24 rgba(0,0,0,.22)
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: _minOf(maxWidth, 720),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < titleLines.length; i++)
                Text(
                  titleLines[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
                    fontSize: WallPaperTheme.heroTitle,
                    fontWeight: FontWeight.w500,
                    height: 1.14,
                    leadingDistribution: TextLeadingDistribution.even,
                    letterSpacing: WallPaperTheme.heroTitleLetterSpacing,
                    color: WallPaperTheme.paper,
                    shadows: const [
                      Shadow(
                        color: Color(0x38000000), // rgba(0,0,0,.22)
                        offset: Offset(0, 3),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        // body：15px lh 1.75 paper@.83 max-width 620、mt 18、3 行
        if (bodyLines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: HeroCard._titleToBody),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _minOf(maxWidth, 620),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < bodyLines.length; i++)
                    Text(
                      bodyLines[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                        fontSize: WallPaperTheme.storyBody,
                        height: 1.75,
                        leadingDistribution: TextLeadingDistribution.even,
                        letterSpacing:
                            WallPaperTheme.bodyLetterSpacing(WallPaperTheme.storyBody),
                        color: WallPaperTheme.paper.withValues(alpha: 0.83),
                      ),
                    ),
                ],
              ),
            ),
          ),
        // footer：mt 19、pt 13、上線 paper@.2、左 meta（14 muted）右頁碼（serif18 paper）
        if (footerMeta != null || pageLabel != null)
          Padding(
            padding: const EdgeInsets.only(
              top: HeroCard._bodyToFooter,
            ),
            child: Container(
              padding: const EdgeInsets.only(top: HeroCard._footerTopPadding),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(
                    width: 1,
                    color: Color(0x33EEE9DC), // paper@.2
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (footerMeta != null)
                    Expanded(
                      child: Text(
                        footerMeta!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                          fontSize: WallPaperTheme.base,
                          height: 1.4,
                          letterSpacing: WallPaperTheme.metaLetterSpacing,
                          color: WallPaperTheme.muted,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (pageLabel != null)
                    Text(
                      pageLabel!,
                      style: TextStyle(
                        fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
                        fontSize: WallPaperTheme.heroPage,
                        color: WallPaperTheme.paper,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// min helper（避免 import math 只為一個函數）。
double _minOf(double a, double b) => a < b ? a : b;
