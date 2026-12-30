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
  const QuietReadSection({this.label, required this.text, this.replyId});
  final String? label;
  final String text;

  /// [刀1 Blue 12-30 令] 非 null＝這條可回應（夢卡/反思卡 id）——底部長出
  /// 回應框；送出後 onReply(id, 文字)。乒乓球的第一拍。
  final int? replyId;
}

class QuietReadDialog extends StatelessWidget {
  const QuietReadDialog({
    super.key,
    required this.kicker,
    this.title,
    this.sections = const [],
    this.placeholder,
    this.fullWidth = false,
    this.onReply,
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

  /// [刀1 12-30] 回應送出（id＝夢卡/反思卡 id）。null＝純靜讀無回應入口。
  final Future<bool> Function(int id, String text)? onReply;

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
                              if (s.replyId != null && onReply != null) ...[
                                const SizedBox(height: 6),
                                _ReplyBox(
                                  onSend: (t) => onReply!(s.replyId!, t),
                                ),
                                const SizedBox(height: 14),
                              ],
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

/// [刀1 12-30] 回應框——折疊式：預設只一顆「回應」幽靈鈕，點開才長輸入。
/// 送出後收合＋顯示「已送出 ✓」（寧紅字不假成功：失敗顯示原因）。
class _ReplyBox extends StatefulWidget {
  const _ReplyBox({required this.onSend});
  final Future<bool> Function(String text) onSend;
  @override
  State<_ReplyBox> createState() => _ReplyBoxState();
}

class _ReplyBoxState extends State<_ReplyBox> {
  bool _open = false;
  bool _sending = false;
  bool _done = false;
  String? _error;
  final _ctl = TextEditingController();

  Future<void> _submit() async {
    final t = _ctl.text.trim();
    if (t.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final ok = await widget.onSend(t);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) {
        _done = true;
        _open = false;
      } else {
        _error = '送出失敗，請再試一次';
      }
    });
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final body = TierStyle.of(context, Tier.cardBody).toTextStyle();
    if (_done) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('已送出 ✓ 裁決已入帳，Agent 下一輪對話就會記得。',
            style: body.copyWith(color: colors.accentGreen, fontSize: 12)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!_open)
          TextButton.icon(
            key: ValueKey('reply-open-${identityHashCode(this)}'),
            onPressed: () => setState(() => _open = true),
            icon: const Icon(Icons.arrow_back, size: 14),
            label: const Text('回應', style: TextStyle(fontSize: 12)),
            style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28)),
          )
        else ...[
          TextField(
            key: ValueKey('reply-input-${identityHashCode(this)}'),
            controller: _ctl,
            minLines: 2,
            maxLines: 4,
            autofocus: true,
            style: body,
            decoration: InputDecoration(
              hintText: '打回去——你的裁決會成為系統法令',
              hintStyle: body.copyWith(color: colors.textMuted, fontSize: 12),
              isDense: true,
              contentPadding: const EdgeInsets.all(10),
              border: OutlineInputBorder(
                borderRadius: const BorderRadius.all(Radius.circular(10)),
                borderSide: BorderSide(color: colors.borderDefault.withValues(alpha: .6)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: const BorderRadius.all(Radius.circular(10)),
                borderSide: BorderSide(color: colors.borderDefault.withValues(alpha: .6)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: const BorderRadius.all(Radius.circular(10)),
                borderSide: BorderSide(color: colors.accentBlue, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (_error != null) ...[
                Text(_error!,
                    style: body.copyWith(color: colors.accentRed, fontSize: 12)),
                const SizedBox(width: 10),
              ],
              TextButton(
                onPressed: _sending ? null : () => setState(() => _open = false),
                child: const Text('取消', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: ValueKey('reply-send-${identityHashCode(this)}'),
                onPressed: _sending ? null : _submit,
                style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                child: Text(_sending ? '送出中…' : '送出裁決',
                    style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
