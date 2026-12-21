// action_trail_card.dart
// [Blue 令 2026-10-24 七天驗收 Day1] 動作軌跡折疊卡——
// Agent 工具過程（grep 讀檔/改檔/跑測試…）原本只在下方摺疊進度區
// 顯示、限時且換對話即消失。本卡把「本輪做了哪些動作」永久留在
// 對話泡泡裡（metadata.actionTrail），預設折疊一行摘要、點開全列。
// 使用者回到對話仍能對帳：當時做了什麼動作→據此判斷下一步。

import 'package:flutter/material.dart';
import '../../../theme/tier.dart';
import '../../../theme/tier_style.dart';
import '../../../theme/bridge_design_system.dart';

class ActionTrailCard extends StatefulWidget {
  const ActionTrailCard({super.key, required this.trail});

  /// metadata['actionTrail']：List<Map> {tool, ok, args?}
  final List<Map<String, dynamic>> trail;

  @override
  State<ActionTrailCard> createState() => _ActionTrailCardState();
}

class _ActionTrailCardState extends State<ActionTrailCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    final okCount =
        widget.trail.where((t) => t['ok'] == true).length;
    final failCount = widget.trail.length - okCount;

    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: ds.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ds.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── 收合列（永遠顯示）──
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.route_outlined,
                      size: 14, color: ds.textSecondary),
                  const SizedBox(width: 6),
                  Text(
                    '動作軌跡 ${widget.trail.length} 步'
                    '${failCount > 0 ? '（$okCount 成功・$failCount 失敗）' : ''}',
                    style: TierStyle.of(context, Tier.listItemTitle)
                        .toTextStyle()
                        .copyWith(color: ds.textSecondary),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 16,
                    color: ds.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          // ── 展開：逐步條列 ──
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final t in widget.trail)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            t['ok'] == true
                                ? Icons.check_circle
                                : Icons.cancel,
                            size: 13,
                            color: t['ok'] == true
                                ? ds.accentGreen
                                : ds.accentRed,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${t['tool'] ?? '?'}'
                              '${(t['args'] as String?)?.isNotEmpty == true ? ' — ${t['args']}' : ''}',
                              style: TierStyle.of(context, Tier.cardBody)
                                  .toTextStyle()
                                  .copyWith(color: ds.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
