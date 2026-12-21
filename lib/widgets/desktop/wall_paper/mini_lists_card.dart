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

// ---------------------------------------------------------------------------
// 純函數（測試鎖）
// ---------------------------------------------------------------------------

/// li 條目上限（C1：各 ≤3）。
const int kMiniMaxItems = 3;

/// 列表清理：去空白行、截前 3 筆（D2：超過就截斷，不撐格）。
List<String> miniListItems(List<String>? titles) {
  if (titles == null) return const [];
  final cleaned = titles.map((s) => s.trim()).where((s) => s.isNotEmpty);
  return cleaned.take(kMiniMaxItems).toList();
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
  const MiniListsCard({super.key, this.slot});

  final MiniSlot? slot;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    final dreams = miniListItems(s?.dreamTitles);
    final quiets = miniListItems(s?.quietTitles);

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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                if (!w.isFinite || w <= 0) return const SizedBox.shrink();
                final gap = 13.0;
                final colW = (w - gap) / 2;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: colW,
                      child: _MiniColumn(
                        heading: '夢境列表',
                        headingColor: WallPaperTheme.sage,
                        items: dreams,
                      ),
                    ),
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
                        child: _MiniColumn(
                          heading: '安靜時刻列表',
                          headingColor: WallPaperTheme.ember,
                          items: quiets,
                        ),
                      ),
                    ),
                  ],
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
  });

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
            fontSize: WallPaperTheme.base,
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
          LayoutBuilder(builder: (context, box) {
            final avail = (box.maxHeight - 22.2) / 17.4; // 減 h3(18.2)+mb4；lh1.24×14=17.4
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
                for (final item in items.take(n)) _MiniListItem(text: item),
              ],
            );
          }),
      ],
    );
  }
}

/// 單行 li：4px muted 圓點（右距 7）＋nowrap 文字（padding-left 11 語意：
/// 圓點在文字行內左側，點與文繞行在 CSS 是同一 li box——Flutter 以 Row 疊）。
class _MiniListItem extends StatelessWidget {
  const _MiniListItem({required this.text});

  final String text;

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
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
              fontSize: WallPaperTheme.base,
              height: 1.24, // [12-11 收尾刀] 1.35→1.24，吸收 mini 槽 3.5px 溢出
              letterSpacing: WallPaperTheme.bodyLetterSpacing(
                  WallPaperTheme.base),
              color: WallPaperTheme.paperSoft,
            ),
          ),
        ),
      ],
    );
  }
}
