// [教練 Agent Sprint 17 Step 4 — 2026-07-07]
// 橋樑動作狀態與確認卡片：從 chat_screen.dart 提取。
// [A6 2026-12-10] 確認卡擴系統認證閘——requireAuth=true 時「確認執行」
// 先打 SystemAuthService.authenticate()（Touch ID/登入密碼），
// 失敗/取消＝不執行＋卡片誠實紅字「系統認證未完成」；成功才走既有
// onExecute（確認內容層保留不替換——案卷 §三）。
import 'package:flutter/material.dart';

import '../../../models/bridge_action.dart';
import '../../../services/bridge_action_execution_decision_service.dart';
import '../../../services/system_auth_service.dart';
import '../../../theme/app_theme.dart';
import '../helpers/bridge_action_ui_helper.dart';
import 'shared_card_widgets.dart';
import '../../../theme/tier.dart';
import '../../../theme/tier_style.dart';
import '../../../theme/bridge_design_system.dart';

/// 橋樑動作狀態 Chip。
class BridgeActionStatusChip extends StatelessWidget {
  final BridgeAction action;
  final String messageId;
  final int actionIndex;
  final Future<void> Function(
    BridgeAction action, {
    String? messageId,
    int? actionIndex,
    bool confirmed,
  }) onExecute;

  const BridgeActionStatusChip({
    super.key,
    required this.action,
    required this.messageId,
    required this.actionIndex,
    required this.onExecute,
  });

  @override
  Widget build(BuildContext context) {
    final type = action.type.legacyType;
    final isRunning = action.runStatus == BridgeActionRunStatus.running;
    final isCompleted = action.runStatus == BridgeActionRunStatus.completed;
    final isFailed = action.runStatus == BridgeActionRunStatus.failed;
    final statusMessage = action.statusMessage;
    final label = BridgeActionUIHelper.chipLabel(action);
    final showStatus =
        statusMessage != null &&
        statusMessage.isNotEmpty &&
        action.runStatus != BridgeActionRunStatus.pending &&
        !isRunning;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ActionChip(
            avatar: isRunning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    isCompleted
                        ? Icons.check_circle
                        : isFailed
                        ? Icons.refresh
                        : BridgeActionUIHelper.icon(type),
                    size: 16,
                    color: isFailed
                        ? Theme.of(context).colorScheme.error
                        : BridgeDS.successGreen,
                  ),
            label: Text(
              '$label · ${action.runStatus.displayLabel}',
              style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
            ),
            tooltip: action.statusMessage,
            backgroundColor: isFailed
                ? BridgeDS.bgLightRed
                : BridgeDS.bgLightGreen,
            side: BorderSide(
              color: isFailed
                  ? Theme.of(context).colorScheme.error
                  : BridgeDS.successGreen,
            ),
            onPressed: action.canExecute
                ? () => onExecute(
                      action,
                      messageId: messageId,
                      actionIndex: actionIndex,
                      confirmed: false,
                    )
                : null,
          ),
          if (showStatus)
            Container(
              constraints: const BoxConstraints(maxWidth: 420),
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isFailed
                    ? BridgeDS.bgVeryLightRed
                    : AppTheme.surfaceHighlight,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                border: Border.all(
                  color: isFailed
                      ? Theme.of(
                          context,
                        ).colorScheme.error.withValues(alpha: 0.22)
                      : AppTheme.primary.withValues(alpha: 0.16),
                ),
              ),
              child: SelectableText(
                statusMessage,
                style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: AppTheme.textSecondary,
                  height: 1.35,),
              ),
            ),
        ],
      ),
    );
  }
}

/// 橋樑動作確認卡片。
/// [A6 2026-12-10] requireAuth=true → 確認鈕先過系統認證閘
/// （SystemAuthService；失敗/取消不執行＋誠實紅字）。預設 false 零回歸。
class BridgeActionConfirmationCard extends StatefulWidget {
  final BridgeAction action;
  final String messageId;
  final int actionIndex;
  final Future<void> Function(
    BridgeAction action, {
    String? messageId,
    int? actionIndex,
    bool confirmed,
    BridgeActionExecutionOverride executionOverride,
  }) onExecute;
  final Future<void> Function(String messageId, int actionIndex,
      {required String message}) onCancel;
  /// [A6] 敏感操作標記——true＝確認前先系統認證（委託 OS，不自建密碼）
  final bool requireAuth;

  const BridgeActionConfirmationCard({
    super.key,
    required this.action,
    required this.messageId,
    required this.actionIndex,
    required this.onExecute,
    required this.onCancel,
    this.requireAuth = false,
  });

  @override
  State<BridgeActionConfirmationCard> createState() =>
      _BridgeActionConfirmationCardState();
}

class _BridgeActionConfirmationCardState
    extends State<BridgeActionConfirmationCard> {
  /// [A6] 認證失敗/取消 → 誠實紅字（「系統認證未完成」）
  String? _authError;

  /// [A6] 認證閘——requireAuth=true 的確認鈕必經之路。
  /// 回 true＝放行（繼續走 onExecute）；false＝擋下＋紅字。
  Future<bool> _gate() async {
    if (!widget.requireAuth) return true;
    final r = await SystemAuthService.instance.authenticate(
      reason: '確認執行「${BridgeActionUIHelper.label(widget.action.type.legacyType)}」',
    );
    if (r != SystemAuthResult.authenticated) {
      if (mounted) setState(() => _authError = '系統認證未完成——這次沒有執行。');
      return false;
    }
    if (mounted) setState(() => _authError = null);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.action.type.legacyType;
    final isDesktopOrganize =
        widget.action.type == BridgeActionType.desktopFiles;
    final isRunning = widget.action.runStatus == BridgeActionRunStatus.running;
    final isCancelled =
        widget.action.runStatus == BridgeActionRunStatus.failed;
    return Container(
      width: 360,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.28)),
        boxShadow: AppTheme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                ),
                child: Icon(
                  BridgeActionUIHelper.icon(type),
                  size: 18,
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isDesktopOrganize
                      ? '桌面整理計畫需要確認'
                      : '${BridgeActionUIHelper.label(type)}需要確認',
                  style: TierStyle.of(context, Tier.numericEmphasis).toTextStyle().copyWith(color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w900,),
                ),
              ),
              StatusPillLite(
                label: isCancelled
                    ? '已取消'
                    : widget.action.runStatus.displayLabel,
                color: isCancelled ? AppTheme.error : AppTheme.primary,
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            widget.action.statusMessage ?? '這次任務設定為每次詢問，請確認後再執行。',
            style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: AppTheme.textSecondary,
              height: 1.35,),
          ),
          const SizedBox(height: 8),
          SelectableText(
            widget.action.prompt,
            maxLines: 3,
            style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: AppTheme.textMuted,
              height: 1.35,),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 96,
                child: OutlinedButton.icon(
                  onPressed: isRunning || isCancelled
                      ? null
                      : () => widget.onCancel(
                            widget.messageId,
                            widget.actionIndex,
                            message: '已取消這次橋樑動作',
                          ),
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('取消'),
                ),
              ),
              // [A6] 認證失敗/取消 → 誠實紅字（不走SnackBar——卡片本體要留證）
              if (_authError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.gpp_bad_outlined,
                          size: 15, color: AppTheme.error),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _authError!,
                          style: TierStyle.of(context, Tier.cardCaptionBold)
                              .toTextStyle()
                              .copyWith(color: AppTheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isDesktopOrganize)
                FilledButton.icon(
                  onPressed: isRunning || isCancelled
                      ? null
                      : () async {
                          // [A6] 敏感拍板先過系統認證閘
                          if (!await _gate()) return;
                          await widget.onExecute(
                            widget.action
                                .copyWith(requiresConfirmation: false),
                            messageId: widget.messageId,
                            actionIndex: widget.actionIndex,
                            confirmed: true,
                            executionOverride:
                                BridgeActionExecutionOverride.localFirst,
                          );
                        },
                  icon: const Icon(Icons.verified_outlined, size: 16),
                  label: const Text('確認執行'),
                )
              else ...[
                OneShotRouteButton(
                  label: '自動',
                  icon: Icons.auto_mode,
                  filled: true,
                  disabled: isRunning || isCancelled,
                  onPressed: () async {
                    // [A6] 敏感拍板先過系統認證閘
                    if (!await _gate()) return;
                    await widget.onExecute(
                      widget.action.copyWith(requiresConfirmation: false),
                      messageId: widget.messageId,
                      actionIndex: widget.actionIndex,
                      confirmed: true,
                      executionOverride: BridgeActionExecutionOverride.automatic,
                    );
                  },
                ),
                OneShotRouteButton(
                  label: '雲端',
                  icon: Icons.cloud_outlined,
                  disabled: isRunning || isCancelled,
                  onPressed: () async {
                    if (!await _gate()) return;
                    await widget.onExecute(
                      widget.action.copyWith(requiresConfirmation: false),
                      messageId: widget.messageId,
                      actionIndex: widget.actionIndex,
                      confirmed: true,
                      executionOverride: BridgeActionExecutionOverride.cloudFirst,
                    );
                  },
                ),
                OneShotRouteButton(
                  label: '本地',
                  icon: Icons.memory_outlined,
                  disabled: isRunning || isCancelled,
                  onPressed: () async {
                    if (!await _gate()) return;
                    await widget.onExecute(
                      widget.action.copyWith(requiresConfirmation: false),
                      messageId: widget.messageId,
                      actionIndex: widget.actionIndex,
                      confirmed: true,
                      executionOverride: BridgeActionExecutionOverride.localFirst,
                    );
                  },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
