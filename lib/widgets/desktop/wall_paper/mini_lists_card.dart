// 此刻牆（報紙化）· 枕邊索引 mini 卡（工單C）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§B4＋施工規格 §2 工單C mini 節。
//
// 底：110° sage@.035 → 透明，疊 #0a161c（B4）。
// 全 14px，無相片。兩欄 1fr 1fr、gap 13、右欄 padding-left 13＋1px 左線。
// 每欄：h3（mb 4；左＝「夢境列表」sage、右＝「安靜時刻列表」ember）
//   ＋ul：li lh 1.35 paper-soft nowrap、左側 4px muted 圓點、padding-left 11。
// 各 ≤3 筆（C1）；空列表 → 保留 h3＋一行 muted「—」（D1）。
//
// 鐵則：色值/字級全取 WallPaperTheme，LayoutBuilder＋% 定位，禁自創。
import 'package:flutter/widgets.dart';

import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';
import 'wall_story_styles.dart'; // [12-29] expanded 接手 04 心腦標籤

// ---------------------------------------------------------------------------
// 純函數（測試鎖）
// ---------------------------------------------------------------------------

/// li 條目上限（C1：各 ≤3）。
const int kMiniMaxItems = 3;
/// [Blue 12-29 令] 04 心腦欄主體版：整欄放得下 5 條（資訊為王）。
const int kMiniMaxItemsExpanded = 5;

/// 列表清理：去空白行、截前 3 筆（D2：超過就截斷，不撐格）。
List<String> miniListItems(List<String>? titles, {int limit = kMiniMaxItems}) {
  if (titles == null) return const [];
  final cleaned = titles.map((s) => s.trim()).where((s) => s.isNotEmpty);
  return cleaned.take(limit).toList();
}

/// 空列表顯示（D1：保留 h3，下方一行 muted「—」）。
const String kMiniEmptyDash = '—';

// ---------------------------------------------------------------------------
// mini 卡 widget
// ---------------------------------------------------------------------------

/// 枕邊索引（無編號卡：kimi 原稿 mini-lists 無 section-label 前綴數字，
/// 兩個 h3 直接當欄標——B4「mini-lists 兩個 h3 標題：左 sage、右 ember」）。
///
/// [slot] null → 兩欄 h3 仍在、各一行 muted「—」。
class MiniListsCard extends StatelessWidget {
  const MiniListsCard({super.key, this.slot, this.expanded = false});

  final MiniSlot? slot;

  /// [Blue 12-29 令] 04 心腦欄主體版：接手「04 心腦／對話與記憶」標籤
  /// （原 MindCard 畫；深談卡長期無內容→退役）、字級 ×1.15、li 單行省略、
  /// 行距 1.35、內距 16、上限 5 條。＝「夢境列表＋安靜時刻成為這一欄的主要內容」。
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    final ex = expanded;
    final maxN = ex ? kMiniMaxItemsExpanded : kMiniMaxItems;
    final dreams = miniListItems(s?.dreamTitles, limit: maxN);
    final quiets = miniListItems(s?.quietTitles, limit: maxN);
    // [12-30 橫排實測] 帶2 220 高→每段僅 60 邏輯 px：字級放大會把第 2 條擠掉
    // （實機安靜時刻 li 消失）。字級回 base、行高 1.24：h3 22＋2×17.4 剛好。
    final fs = WallPaperTheme.base;
    final liMaxLines = 1; // 單行省略（資訊為王：條數＞兩行）
    final liH = 1.24;

    return DecoratedBox(
      // B4 底：110° sage@.035 → 透明，疊 #0a161c
      decoration: const BoxDecoration(color: Color(0xFF0A161C)),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  // 110°：終點向右上偏 20°（CSS 110° → dx=sin110°≈0.94, dy=-cos110°≈0.342）
                  begin: const Alignment(-0.94, -0.342),
                  end: const Alignment(0.94, 0.342),
                  colors: [
                    WallPaperTheme.sage.withValues(alpha: 0.035),
                    WallPaperTheme.sage.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
          // 內距 9 12（A2）；兩欄 1fr 1fr、gap 13；右欄左線 1px
          Padding(
            padding: ex
                ? const EdgeInsets.fromLTRB(16, 14, 16, 12)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                if (!w.isFinite || w <= 0) return const SizedBox.shrink();
                final gap = 13.0;
                final colW = (w - gap) / 2;
                // [12-29 mini 搬帶2 修] Row 的 cross axis 是鬆約束→_MiniColumn
                // 的 LayoutBuilder 拿無限高→保底閘失效→全列溢出被殼裁
                // （實機第 3 行切半）。鎖高：無限高（測試直挂）則不鎖。
                final h = constraints.maxHeight;
                // [Blue 12-30 令] expanded＝橫向排版：夢境列表上、安靜時刻下，
                // 各吃全寬（窄高欄左右並排會把文字截到剩 4 字）。
                final dreamCol = _MiniColumn(
                  heading: '夢境列表',
                  headingColor: WallPaperTheme.sage,
                  items: dreams,
                  fontSize: fs,
                  liMaxLines: liMaxLines,
                  liHeight: liH,
                );
                final quietCol = _MiniColumn(
                  heading: '安靜時刻',
                  headingColor: WallPaperTheme.ember,
                  items: quiets,
                  fontSize: fs,
                  liMaxLines: liMaxLines,
                  liHeight: liH,
                );
                final Widget lists;
                if (ex) {
                  lists = Column(
                    children: [
                      Expanded(child: dreamCol),
                      Container(
                        height: 1,
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        color: WallPaperTheme.line,
                      ),
                      Expanded(child: quietCol),
                    ],
                  );
                } else {
                  lists = Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: colW, child: dreamCol),
                      SizedBox(width: gap),
                      SizedBox(
                        width: colW,
                        child: Container(
                          padding: const EdgeInsets.only(left: 13),
                          decoration: const BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                width: 1,
                                color: WallPaperTheme.line,
                              ),
                            ),
                          ),
                          child: quietCol,
                        ),
                      ),
                    ],
                  );
                }
                // [Blue 12-29 令] expanded：接手 04 心腦標籤（原 MindCard 畫）
                final body = ex
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const WallSectionLabel.sage(
                              number: '04', text: '心腦／對話與記憶'),
                          const SizedBox(height: 8),
                          Expanded(child: lists),
                        ],
                      )
                    : lists;
                return SizedBox(
                  height: h.isFinite ? h : null,
                  child: body,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 單欄：h3（mb 4）＋li 清單（nowrap 單行截斷、4px muted 圓點、padding-left 11）。
class _MiniColumn extends StatelessWidget {
  const _MiniColumn({
    required this.heading,
    required this.headingColor,
    required this.items,
    this.fontSize = WallPaperTheme.base,
    this.liMaxLines = 1,
    this.liHeight = 1.24,
  });

  final double fontSize;
  final int liMaxLines;
  final double liHeight;

  final String heading;
  final Color headingColor;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    // [12-11 收尾刀] li 行高 1.35→1.24：原 lh 在帶1右槽（clock:mini=5:3）
    // 放不下「h3＋3 條」＝BOTTOM OVERFLOWED BY 3.5 PIXELS 紅字上牆（Blue 抓包）。
    // 微收行高吸收溢出，內容一條不減（資訊為王）；溢位防禦仍留（LayoutBuilder 保底）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          heading,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base, // h3 恆 base：欄窄防截字（li 才放大）
            fontWeight: FontWeight.w500,
            height: 1.3,
            letterSpacing: WallPaperTheme.labelLetterSpacing,
            color: headingColor,
          ),
        ),
        const SizedBox(height: 4), // h3 mb 4
        if (items.isEmpty)
          Text(
            kMiniEmptyDash,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              height: 1.35,
              color: WallPaperTheme.muted,
            ),
          )
        else
          // 保底閘：微收 lh 後仍放不下（極窄/極短槽）→ 按承載降條數，
          // 寧少一條不上紅字。無限高（測試直挂）→ 全數照列。
          // [12-29 修] 原裸 LayoutBuilder 在 Column 內拿無限高→保底閘從沒真算
          // （帶1 3/8 槽剛好夠所以沒炸；搬帶2 變矮即第 3 行被殼裁半）。
          // 改 Expanded：拿 h3 扣完後的有限高。
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
            final lineH = liHeight * fontSize; // 一 li 行高
            final linesPer = liMaxLines; // 每 li 最多行數（保底閘以最壞情況算）
            final avail = box.maxHeight / (lineH * linesPer);
            final n = avail.isFinite
                ? avail.floor().clamp(0, items.length)
                : items.length;
            if (n == 0) {
              return const Text(
                kMiniEmptyDash,
                maxLines: 1,
                style: TextStyle(
                  fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
                  fontSize: WallPaperTheme.base,
                  height: 1.35,
                  color: WallPaperTheme.muted,
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items.take(n))
                  _MiniListItem(
                    text: item,
                    fontSize: fontSize,
                    maxLines: liMaxLines,
                    height: liHeight,
                  ),
              ],
            );
          }),
          ),
      ],
    );
  }
}

/// 單行 li：4px muted 圓點（右距 7）＋nowrap 文字（padding-left 11 語意：
/// 圓點在文字行內左側，點與文繞行在 CSS 是同一 li box——Flutter 以 Row 疊）。
class _MiniListItem extends StatelessWidget {
  const _MiniListItem({
    required this.text,
    this.fontSize = WallPaperTheme.base,
    this.maxLines = 1,
    this.height = 1.24,
  });

  final String text;
  final double fontSize;
  final int maxLines;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 4,
          height: 4,
          margin: const EdgeInsets.only(top: 7, right: 7),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: WallPaperTheme.muted,
          ),
        ),
        Expanded(
          child: Text(
            text,
            maxLines: maxLines,
            softWrap: maxLines > 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: fontSize,
              height: height,
              letterSpacing: WallPaperTheme.bodyLetterSpacing(fontSize),
              color: WallPaperTheme.paperSoft,
            ),
          ),
        ),
      ],
    );
  }
}
