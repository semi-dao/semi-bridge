// routine_app_policy.dart
// [訓練→開光真執行 刀3 2026-11-26] 招式可操作 App 白黑名單。
//
// Blue 拍板②：白名單 = 訓練（錄製）時操作過的 App 自動列——recorder 的
// 事件自帶 app 名，不須另存清單（從事件序列即席推導，單一真相源）；
// 黑名單 = 終端機/密碼管理器硬編碼常數，白名單再寬也擋死（黑 > 白）。

import 'package:bridge_app/services/routines/system_routine_recorder.dart';

/// 回放App闸门——先黑後白，黑優先。
class RoutineAppPolicy {
  RoutineAppPolicy._();

  /// 硬黑名單（常數，不可被錄製內容繞過）：終端機與密碼管理器家族。
  /// 比對方式：lowercase 模糊包含（app 名取自 AX/NSWorkspace.localizedName）。
  static const List<String> hardBlacklist = [
    'terminal', 'iterm', 'warp', 'kitty', 'alacritty', 'ghostty',
    '1password', 'keychain', 'keychain access', 'bitwarden',
    'lastpass', 'keepass', 'macos key',
  ];

  /// 該 App 名是否命中硬黑名單
  static bool isBlacklisted(String app) {
    final a = app.toLowerCase();
    return hardBlacklist.any((b) => a.contains(b));
  }

  /// 錄製時操作過的 App 清單（= 白名單，自動推導，零額外存檔）
  static List<String> touchedApps(List<SystemRoutineEvent> events) {
    final seen = <String>{};
    for (final e in events) {
      if (e.app.isNotEmpty) seen.add(e.app);
    }
    return seen.toList()..sort();
  }

  /// 回放准入判定：黑名單一票否決；其餘（錄製碰過的 App）自動放行。
  /// 回傳 (allowed, 拒絕理由)。
  static ({bool allowed, String? reason}) verdictFor(
      List<SystemRoutineEvent> events) {
    for (final app in touchedApps(events)) {
      if (isBlacklisted(app)) {
        return (
          allowed: false,
          reason: '「$app」在硬黑名單（終端機/密碼管理器永不代操作）',
        );
      }
    }
    return (allowed: true, reason: null);
  }
}
