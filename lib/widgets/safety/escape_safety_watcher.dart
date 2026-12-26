// [Esc 安全機制 2026-12-22 Blue 拍板] 根節點全域 Esc 監聽器
//
// 掛在根 Shortcuts 層（BridgeShortcuts 的 Shortcuts→Actions 之間）。
// 鐵則實作：僅當有 agent 在跑（且機制判定要攔）才消費事件；否則放行，
// 維持既有行為（關彈窗、關 Quick Assistant 等——quick_assistant_window.dart
// 的 Esc 關窗是獨立引擎子視窗，本就不受本層影響）。
//
// 放行機制（本倉 Flutter 3.41 實查）：回呼回傳 false（未處理）時，
// ShortcutManager 沿 focus 樹往上找下一個 Shortcuts 層繼續處理
// （_recursivelyInvoke 命中回 true 才停）。本層只做「有 agent 才攔」的
// 閘門，其餘事件原樣交還既有 Esc 消費者（彈窗等）。
// 註：flutter 3.41 無 FallbackAction（該類不存在於此版本），不用。
//
// 為何走 app-level（Shortcuts/Actions）而非 hotkey_manager system scope：
// HotKeyManager.init 本 App 未全域初始化（hotkey_manager 0.2.3 未 init
// 就 register 會拋），且 Esc 屬特殊鍵、全域 grab 會踩到其他 App 的
// Esc 語意。app-level 在「App 有焦點」時生效——自己的 agent 自己停。
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';

import '../../services/safety/escape_safety_service.dart';

/// Esc 安全機制攔截 Intent。
class EscapeSafetyIntent extends Intent {
  const EscapeSafetyIntent();
}

/// Esc 安全機制的根層攔截器——包在根 Shortcuts 的 Actions 內側。
class EscapeSafetyWatcher extends StatelessWidget {
  final Widget child;
  const EscapeSafetyWatcher({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      // 只綁 Esc 單鍵（無修飾鍵）——Cmd+Esc 等組合不碰。
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.escape):
            const EscapeSafetyIntent(),
      },
      child: Actions(
        actions: {
          EscapeSafetyIntent: CallbackAction<EscapeSafetyIntent>(
            onInvoke: (_) {
              // true＝消費（暫停/繼續/全停，事件到此為止）；
              // false＝放行（未處理，Shortcuts 續往上找既有 Esc 消費者）。
              return EscapeSafetyService.instance.onEscapePressed();
            },
          ),
        },
        child: child,
      ),
    );
  }
}
