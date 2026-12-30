// lib/core/dev_paths.dart
// 開發機路徑正門——const placeholder + 執行期展開。
//
// 為什麼存在：repo 內多處 `const _projectRoot = '/Users/<owner>/Developer/bridge_app'`
// 硬編碼開發機絕對路徑，脫敏同步到公開倉時被換成 `<HOME>` 字面 → CI / 他人機器
// 拿假路徑去 cd/ls → ProcessException。正解＝const 用 placeholder、使用點走
// resolveDevPath() 執行期展開（$HOME 或 BRIDGE_APP_HOME 環境變數覆寫）。

import 'dart:io';

/// 專案根 placeholder（`~` 不會被 shell 展開，要程式展開）
const String repoRootPlaceholder = '~/Developer/bridge_app';

/// 執行期展開 placeholder：
/// - `~/Developer/bridge_app`（專案根）→ BRIDGE_APP_HOME 直接當根（CI workflow
///   設 `BRIDGE_APP_HOME=${{ github.workspace }}`，語義是專案根不是 HOME）
/// - 其他 `~/...` → `$HOME/...`
/// - 其他字串原樣回傳
String resolveDevPath(String placeholder) {
  if (placeholder == repoRootPlaceholder) {
    final override = Platform.environment['BRIDGE_APP_HOME'];
    if (override != null && override.isNotEmpty) return override;
  }
  final home = Platform.environment['HOME'] ?? '/';
  if (placeholder.startsWith('~/')) {
    return '$home${placeholder.substring(1)}';
  }
  return placeholder;
}
