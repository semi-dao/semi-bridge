// [小葵 2026-09-24 開源整備] 開發機路徑改寫——把 hardcode 的絕對路徑
// 換成環境變數 + $HOME 展開。本地開發者設 BRIDGE_APP_HOME 即可對位。
// [2026-12-28 修] 原檔所有 `$` 被 shell 跳脫成字面 `\$`（插值從未生效），
// 且從未被 import（孤兒）——本輪接線時抓到，整檔重寫。
import 'dart:io';

/// 展開開頭的 ~ 與 $HOME，並解析 BRIDGE_APP_HOME 覆寫。
String resolveDevPath(String path) {
  var p = path;
  final home = Platform.environment['HOME'] ?? '';
  final override = Platform.environment['BRIDGE_APP_HOME'];
  // [2026-12-28 修] BRIDGE_APP_HOME 優先——原版 `~/` 分支先命中就把
  // `~/Developer/bridge_app` 換成 $HOME/...，override 分支永遠走不到（CI 實證）。
  if (override != null && override.isNotEmpty) {
    p = p.replaceAll('~/Developer/bridge_app', override);
    p = p.replaceAll('/Developer/bridge_app', override);
  }
  if (p.startsWith('~/')) {
    p = '$home/${p.substring(2)}';
  } else if (p.contains('/Developer/bridge_app')) {
    final projectRoot = override ?? '$home/Developer/bridge_app';
    p = p.replaceAll('/Developer/bridge_app', projectRoot);
  }
  if (p.contains('~')) p = p.replaceAll('~', home);
  return p;
}

/// [公開版 2026-12-28] 專案根常量——供 agent tool 的 `const` 路徑使用。
/// 病歷：脫敏把 `/Users/<owner>/Developer/bridge_app` 換成 `'<HOME>/...'` 字面字串，
/// `const` 又不能吃 `Platform.environment` 插值 → 工具拿 `<HOME>` 當真路徑去 cd/ls → 全紅。
/// 正解：`const _projectRoot = repoRootPlaceholder` 保留「公開版不寫死個人路徑」，
/// 執行期一律經 [resolveDevPath] 展開（$HOME 或 BRIDGE_APP_HOME 覆寫）。
const String repoRootPlaceholder = '~/Developer/bridge_app';

/// 執行期專案根（跟隨 BRIDGE_APP_HOME 或 $HOME）。
String get repoRoot => resolveDevPath(repoRootPlaceholder);
