// local_only_gate.dart
// [T12-⑤ 2026-10-17] localOnly 總閘——adapters 層攔截。
//
// 病史（Fable V3 斷鏈⑦ localOnly 旁路）：vision/image/browse/gemini 四個
// 雲端 adapter 直接打雲端 URL，全不在 getLocalOnly 讀者清單——斷網模式
// 下這些能力照樣出機器（雲端 API 直連）。
//
// 設計（最短攔截半徑）：Dio 層總閘曾經存在但被 revert（454ef758）——
// 這次不重推全域攔截，改在每個雲端 adapter 的 execute() 入口檢查。
// 攔截回 BridgeActionStatus.unsupported＋人話說明（寧紅字不假成功）。
//
// M6 斷網模式的語意：localOnly=true 時「斷網可用」承諾必須成立——
// 雲端生成能力明確拒絕，不是靜默失敗或假裝成功。

import '../../models/bridge_action.dart';
import '../bridge_action_executor.dart';
import '../storage_service.dart';

/// localOnly 閘——雲端 adapter execute() 入口呼叫。
/// 回 null＝通過（可出雲）；非 null＝擋下，直接 return 該結果。
Future<BridgeActionResult?> localOnlyGate(
  BridgeAction action, {
  required String capability,
}) async {
  if (!await StorageService.getLocalOnly()) return null;
  return BridgeActionResult(
    status: BridgeActionStatus.unsupported,
    message: '斷網模式開啟中——$capability 需要雲端服務，已在本機閘門擋下。'
        '（設定：模型切換 → 斷網模式）',
    metadata: {'gated_by': 'local_only', 'capability': capability},
  );
}
