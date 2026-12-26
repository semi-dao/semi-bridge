// [語音打字鈕分離 2026-12-21 Blue 拍板] 「語音打字」鈕＋快速鍵設定彈窗
//
// 位置：發送鈕右邊（三頁輸入列）。圓形、尺寸與發送鈕一致（HoverGlowCircleButton
// 同款語彙，預設 32px——發送鈕本體就是 HoverGlowCircleButton）。
//
// 圖案設計（Blue：「圖案你設計」）：Icons.keyboard_voice_rounded——語意＝「鍵盤＋
// 語音」，正是本鈕「對著輸入框說話、字打進去不送出」的白話圖示。
// 未設定快速鍵＝霧綠（successGreen 半透明，沿用 HoverGlowCircleButton disabled
// 態的圓形視覺語彙）；已設定＝實綠（successGreen）＋鈕右上角 tiny 鍵名角標
// （定寬小膠囊防撐條，比照 chip label 定寬慣例）。
//
// 點鈕 → 快速鍵設定彈窗（比照 PolicyConfirmDialog 的 Dialog＋Tier 樣式先例，
// 文字走 Tier、顏色走 BridgeDSColors）：
// - 未設定：「請按一個鍵」→ 接任何 KeyDownEvent（單鍵或含修飾鍵組合），
//   顯示鍵名即完成並關閉（一鍵到位，無確認按鈕）。
// - 已設定：顯示目前鍵名＋「按新鍵覆蓋」＋「清除」小連結。
library;

import 'dart:async' show unawaited;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/voice/voice_typing_hotkey.dart';
import '../../theme/bridge_design_system.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';
import '../common/hover_glow_circle_button.dart';

class VoiceTypingButton extends StatefulWidget {
  const VoiceTypingButton({super.key});

  @override
  State<VoiceTypingButton> createState() => _VoiceTypingButtonState();
}

class _VoiceTypingButtonState extends State<VoiceTypingButton> {
  @override
  void initState() {
    super.initState();
    VoiceTypingHotkey.instance.addListener(_onHotkeyChanged);
  }

  @override
  void dispose() {
    VoiceTypingHotkey.instance.removeListener(_onHotkeyChanged);
    super.dispose();
  }

  void _onHotkeyChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openDialog() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const VoiceTypingHotkeyDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final svc = VoiceTypingHotkey.instance;
    final ds = BridgeDSColors.of(context);
    final tooltip = svc.isSet
        ? '語音打字（快速鍵 ${svc.label}，按住說話、放開出字）'
        : '語音打字：點此設定快速鍵';
    return SizedBox(
      width: 32,
      height: 32,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          HoverGlowCircleButton(
            icon: Icons.keyboard_voice_rounded,
            // 未設定＝霧綠；已設定＝實綠（successGreen 語義色，禁硬編碼 hex）
            color: svc.isSet
                ? ds.accentGreen
                : ds.accentGreen.withValues(alpha: 0.45),
            tooltip: tooltip,
            onPressed: _openDialog,
          ),
          // 已設定：鈕右上角 tiny 鍵名角標（定寬小膠囊，超出省略號，防撐條）
          if (svc.isSet)
            Positioned(
              top: -2,
              right: -4,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 34),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: ds.surfaceElevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: ds.accentGreen, width: 1),
                ),
                child: Text(
                  svc.label ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: ds.accentGreen,
                      ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════
// 快速鍵設定彈窗
// ════════════════════════════════════════════════════════════════

class VoiceTypingHotkeyDialog extends StatefulWidget {
  const VoiceTypingHotkeyDialog({super.key});

  @override
  State<VoiceTypingHotkeyDialog> createState() => _VoiceTypingHotkeyDialogState();
}

class _VoiceTypingHotkeyDialogState extends State<VoiceTypingHotkeyDialog> {
  /// [測試接縫] 注入假服務（比照 _probeOverride 先例）；null＝正式單例
  @visibleForTesting
  static VoiceTypingHotkey? instanceOverride;

  String? _capturedLabel;
  bool _done = false;
  bool Function(KeyEvent event)? _keyHandler;

  VoiceTypingHotkey get _svc => instanceOverride ?? VoiceTypingHotkey.instance;

  @override
  void initState() {
    super.initState();
    _keyHandler = (KeyEvent event) { _onKeyEvent(event); return true; };
    HardwareKeyboard.instance.addHandler(_keyHandler!);
  }

  @override
  void dispose() {
    if (_keyHandler != null) {
      HardwareKeyboard.instance.removeHandler(_keyHandler!);
    }
    super.dispose();
  }

  void _onKeyEvent(KeyEvent event) {
    if (_done) return;
    if (event is! KeyDownEvent) return;
    // 只按修飾鍵本身→還不算，等一般鍵
    final key = event.logicalKey;
    if (_isModifierOnly(key)) return;
    _done = true;
    final mods = VoiceTypingHotkey.modifiersFromHardware(HardwareKeyboard.instance);
    final label =
        '${VoiceTypingHotkey.modifierLabel(mods)}${VoiceTypingHotkey.keyName(key)}';
    setState(() => _capturedLabel = label);
    unawaited(_svc.setHotkey(key, mods).then((_) {
      if (mounted) Navigator.of(context).pop();
    }));
  }

  static bool _isModifierOnly(LogicalKeyboardKey k) {
    final mods = {
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlRight,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.altRight,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.shiftRight,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.metaRight,
      // [12-22 教訓] fn 鍵（macOS logical keyId=183/63257）＝修飾鍵。
      // hotkey_manager 的 Carbon RegisterEventHotKey 吃不到單獨 fn，
      // 收它＝設了一個永遠不會動的鍵（Blue 實測抓包）。
      const LogicalKeyboardKey(183), // macOS NSFunctionKey (platform)
      const LogicalKeyboardKey(63257), // FFI kFunctionKey
    };
    return mods.contains(k);
  }

  Future<void> _clear() async {
    _done = true; // 停接鍵，防清除瞬間誤capture
    await _svc.clearHotkey();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    final currentLabel = _svc.label;
    return Dialog(
      backgroundColor: ds.surface,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: ds.borderDefault),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.keyboard_voice_rounded,
                    color: ds.accentGreen, size: 24),
                const SizedBox(width: 8),
                Text(
                  '語音打字快速鍵',
                  style: TierStyle.of(context, Tier.cardTitle)
                      .toTextStyle()
                      .copyWith(
                        fontWeight: FontWeight.w900,
                        color: ds.textPrimary,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_capturedLabel != null) ...[
              // 完成態：顯示鍵名即完成（一鍵到位，無需確認按鈕）
              Text(
                '已設定',
                style: TierStyle.of(context, Tier.cardBody)
                    .toTextStyle()
                    .copyWith(color: ds.textSecondary),
              ),
              const SizedBox(height: 8),
              _KeyChip(label: _capturedLabel!),
            ] else if (currentLabel == null) ...[
              Text(
                '請按一個鍵',
                style: TierStyle.of(context, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(
                      fontWeight: FontWeight.w700,
                      color: ds.textPrimary,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                '單鍵或含修飾鍵的組合皆可，按下即完成設定',
                style: TierStyle.of(context, Tier.cardBody)
                    .toTextStyle()
                    .copyWith(color: ds.textTertiary),
                textAlign: TextAlign.center,
              ),
            ] else ...[
              Text(
                '目前快速鍵',
                style: TierStyle.of(context, Tier.cardBody)
                    .toTextStyle()
                    .copyWith(color: ds.textSecondary),
              ),
              const SizedBox(height: 8),
              _KeyChip(label: currentLabel),
              const SizedBox(height: 12),
              Text(
                '按新鍵可直接覆蓋',
                style: TierStyle.of(context, Tier.cardBody)
                    .toTextStyle()
                    .copyWith(color: ds.textTertiary),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: _clear,
                child: Text(
                  '清除',
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(
                        color: ds.accentRed,
                        decoration: TextDecoration.underline,
                      ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 鍵名小膠囊（定寬、置中，比照 chip label 定寬慣例防撐條）
class _KeyChip extends StatelessWidget {
  final String label;
  const _KeyChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 48, maxWidth: 120),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: ds.accentGreen.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ds.accentGreen),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TierStyle.of(context, Tier.cardCaptionBold)
            .toTextStyle()
            .copyWith(
              fontWeight: FontWeight.w800,
              color: ds.accentGreen,
            ),
      ),
    );
  }
}
