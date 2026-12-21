// presence_mcp_hook_test.dart
// [共視游標 Layer A 2026-12-18] MCP hook 測試（比照 bridge_mcp_server_test.dart
// 同源模式）：
// 1. _handleAppTapCore 座標確定 → PresenceStore 停駐「小葵」（fire-and-forget
//    hook 存在且生效，回傳不阻斷）。
// 2. app_look target=app 分支有 parkAgent hook（源碼鎖，防手滑移除）。
// 3. hook 純旁掛：onAppTap 未接線（回錯誤）時不誤停駐？——規格：座標確定即停駐，
//    以實際行為鎖定。
@TestOn('mac-os')
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/bridge_mcp_server.dart';
import 'package:bridge_app/services/presence_store.dart';

// _handleAppTapCore 為 private，比照既有 T8③ 模式用同源原始碼＋公開面驗證。
// 公開面：直接組一個 server、掛 onAppTap spy，走 _handleAppTapCore 等價路徑
// （core 邏輯＝先 park 再 call onAppTap）。此處以源碼斷言＋store 行為雙鎖。
void main() {
  final src = BridgeMcpServer.sourceForConsistencyTest;

  setUp(() => PresenceStore.instance.resetForTest());

  test('LBA-1 app_tap core 有 parkAgent hook（座標模式）', () {
    // _handleAppTapCore 區段內必須呼叫 parkAgent('小葵', x, y)
    final core = RegExp(
            r"Future<Map<String, dynamic>> _handleAppTapCore[\s\S]*?return await onAppTap!\([\s\S]*?\);")
        .firstMatch(src);
    expect(core, isNotNull, reason: '_handleAppTapCore 解析失敗（原始碼漂移）');
    expect(core!.group(0), contains("PresenceStore.instance.parkAgent('小葵'"),
        reason: 'app_tap 座標模式未接共視游標 hook');
  });

  test('LBA-2 app_look target=app 有 parkAgent hook', () {
    expect(src, contains("case 'app_look'"));
    final look = RegExp(r"case 'app_look'[\s\S]*?case 'app_type'")
        .firstMatch(src);
    expect(look, isNotNull);
    expect(look!.group(0), contains("parkAgent('小葵'"),
        reason: 'app_look target=app 未接共視游標 hook');
  });

  test('LBA-3 hook 不阻斷——parkAgent 純同步記帳不 throw', () {
    // 行為鎖：parkAgent 對各種畸形輸入都不擲 exceptions（fire-and-forget 前提）
    PresenceStore.instance.parkAgent('小葵', 120, 240);
    expect(PresenceStore.instance.agents.single.name, '小葵');
    expect(PresenceStore.instance.agents.single.x, 120);
    PresenceStore.instance.parkAgent('', 1, 1); // 空名 → 忽略
    PresenceStore.instance.parkAgent('小葵', double.nan, 1); // NaN → 忽略
    expect(PresenceStore.instance.agents.length, 1);
    expect(PresenceStore.instance.agents.single.x, 120); // 未被污染
  });

  test('LBA-4 指紋章色 map——小葵＝#E879A9 粉紫', () {
    expect(PresenceStore.agentAccentColors['小葵'], 0xFFE879A9);
  });
}
