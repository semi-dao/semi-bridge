// 靜讀彈窗（12-09 工單F）：報紙牆「點選任一格，展開靜讀」的落地。
// 壳＝比照 now_wall_panel._openSectionSheet 先例（Dialog＋TierStyle），
// 不另發明 reader。內文可捲、SelectableText、背景/✕關閉（Dialog 預設）。
import 'package:flutter/material.dart';

import '../../../theme/bridge_design_system.dart';
import '../../../theme/tier.dart';
import '../../../theme/tier_style.dart';
import 'wall_paper_theme.dart';

/// 一節＝小標＋可捲內文。
class QuietReadSection {
  const QuietReadSection({this.label, required this.text});
  final String? label;
  final String text;
}

class QuietReadDialog extends StatelessWidget {
  const QuietReadDialog({
    super.key,
    required this.kicker,
    this.title,
    this.sections = const [],
    this.placeholder,
    this.fullWidth = false,
  });

  /// 卡 kicker（例「01 水流／生活流水帳」）＝彈窗標題。
  final String kicker;

  /// 大字標題（serif 卡紙調；null → 不顯示）。
  final String? title;
  final List<QuietReadSection> sections;

  /// 全空時的降級文案（不是假連結，白話告知）。
  final String? placeholder;

  /// [12-09 刀A·結果即節點] 全幅模式——畫布交付節點的結果全文用
  /// （內容長、寬一點好讀）。false＝報紙牆原行為（640 上限），零回歸。
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Dialog(
      insetPadding: fullWidth
          ? const EdgeInsets.all(64)
          : const EdgeInsets.all(48),
      backgroundColor: WallPaperTheme.cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        side: BorderSide(color: colors.borderDefault.withValues(alpha: .55)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: fullWidth ? 980 : 640, maxHeight: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(kicker,
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(
                                color: colors.textSecondary,
                                letterSpacing: 1.2)),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(context)),
                ],
              ),
              if (title != null) ...[
                const SizedBox(height: 4),
                Text(title!,
                    style: TierStyle.of(context, Tier.cardTitle)
                        .toTextStyle()
                        .copyWith(
                            color: colors.textPrimary,
                            fontFamilyFallback:
                                WallPaperTheme.serifFamilyFallback,
                            fontSize: 24,
                            height: 1.35)),
              ],
              const SizedBox(height: 14),
              Flexible(
                child: sections.isEmpty
                    ? Text(
                        placeholder ?? '（這一格還在等你的故事）',
                        style: TierStyle.of(context, Tier.cardBody)
                            .toTextStyle()
                            .copyWith(color: colors.textMuted))
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final s in sections) ...[
                              if (s.label != null)
                                Padding(
                                  padding: const EdgeInsets.only(
                                      top: 10, bottom: 4),
                                  child: Text(s.label!,
                                      style: TierStyle.of(context,
                                              Tier.cardCaption)
                                          .toTextStyle()
                                          .copyWith(
                                              color: colors.textTertiary,
                                              letterSpacing: 1)),
                                ),
                              SelectableText(s.text,
                                  style: TierStyle.of(context, Tier.cardBody)
                                      .toTextStyle()
                                      .copyWith(
                                          color: colors.textPrimary,
                                          height: 1.75)),
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
