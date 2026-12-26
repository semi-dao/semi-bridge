// [confirm 倒數膠囊 2026-12-22] 危險指令確認倒數的顯示元件
//
// 造型鐵則：不彈窗、不搶 focus——膠囊嵌在對話執行狀態列（狀態燈同側），
// 是七狀態詞表 waiting 態「等待你」的視覺延伸。
// 一行摘要＋LinearProgressIndicator 倒數條（確定性元件）＋准許/拒絕鈕。
// 顏色全部走 BridgeDSColors token、文字走 Tier（AGENTS.md 鐵則）。
//
// 真相源＝ConfirmCountdownService（本 widget 純渲染，倒數歸零自動 deny
// 的判定在 service 端 ticker，不靠 widget 計時器——widget 死了拒絕照發）。
import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/companion_state_lexicon.dart';
import '../../services/confirm_countdown_service.dart';
import '../../services/conversation_activity_store.dart';
import '../../theme/bridge_design_system.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';

class ConfirmCountdownCapsule extends StatefulWidget {
  final String conversationId;

  const ConfirmCountdownCapsule({super.key, required this.conversationId});

  @override
  State<ConfirmCountdownCapsule> createState() =>
      _ConfirmCountdownCapsuleState();
}

class _ConfirmCountdownCapsuleState extends State<ConfirmCountdownCapsule> {
  Timer? _secondTicker;

  @override
  void initState() {
    super.initState();
    ConfirmCountdownService.instance.addListener(_onChanged);
    // 秒跳只為倒數條視覺刷新；判定真相在 service 端，這裡死了不影響 deny。
    _secondTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _secondTicker?.cancel();
    ConfirmCountdownService.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final svc = ConfirmCountdownService.instance;
    final req = svc.pendingOf(widget.conversationId);
    if (req == null) return const SizedBox.shrink();

    final ds = BridgeDSColors.of(context);
    final waiting = companionStateVisual(context, CompanionState.waiting);
    final remaining = svc.remainingOf(req);
    final secondsLeft = remaining.inSeconds;
    final progress = req.timeout.inMilliseconds == 0
        ? 0.0
        : (remaining.inMilliseconds / req.timeout.inMilliseconds).clamp(0.0, 1.0);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ds.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: waiting.color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hourglass_bottom_rounded, size: 14, color: waiting.color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${waiting.label}：${req.summary}',
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(
                        color: ds.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$secondsLeft 秒',
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: ds.textTertiary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 倒數條——確定性元件，剩餘比例線性遞減
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: ds.borderSubtle,
              valueColor: AlwaysStoppedAnimation<Color>(waiting.color),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                '沉默＝拒絕',
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: ds.textTertiary),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => svc.reject(req.id),
                child: Text(
                  '拒絕',
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(color: ds.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ds.accentBlue,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 8),
                ),
                onPressed: () => svc.resolve(req.id),
                child: Text(
                  '准許',
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// [listening 心跳接線 2026-12-22] 語音全雙工進行中——把 panel 的 VoiceEngine
/// 狀態打到 ConversationActivityStore 心跳軌（七狀態詞表 listening 態的
/// 真實事件源）。掛在面板既有 ticker 週期上，零新增計時器。
void pulseVoiceListeningBeat(
  String conversationId, {
  required bool voiceListeningActive,
}) {
  if (!voiceListeningActive) return;
  ConversationActivityStore.instance.voiceListeningBeat(conversationId);
}
