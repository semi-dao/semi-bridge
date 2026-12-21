// chat_injection_route.dart
// [向量庫補完計劃 §C4 2026-12-20] 注入軌意圖分派——chat_controller L2113
// 凍結法觸點背後的實作本體（薄殼放這裡，重活全部在 facade 側，凍結域 diff 最小化）。
//
// 案卷：/data/農場資料庫/Blue資料區/作戰室/BRIDGE/C4-意圖路由接注入軌-案卷.md
// 契約（fact 路零漂移）：意圖=fact 或分類器拋錯時，本函數的召回組裝與
// 舊直調路「同一實作同一物件」——facade.contextFormatted() 對
// BrainContainerService.getFormattedContext 是純直通（同單例同參數），
// 由「意圖層只決定選哪條路、不改寫 fact 路一行程式碼」結構性保證。
// 快照鎖單測鎖的就是這個結構（源碼鎖＋直通斷言，見
// test/services/search/c4_injection_route_snapshot_test.dart）。
//
// 降級語意＝fail-quiet：意圖分類／新策略支路任何炸裂 → debugPrint 一筆、
// 降回 getFormattedContext 現行路徑（比照 L2136 分層注入同款），對話永不擋。

import 'package:flutter/foundation.dart';

import 'package:bridge_app/services/brain_container/brain_container_service.dart';
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:bridge_app/services/search/memory_search_facade.dart';

/// 注入軌意圖分派（C4 唯一語意注入組裝點的入口收口）。
class ChatInjectionRoute {
  ChatInjectionRoute._();
  static final ChatInjectionRoute instance = ChatInjectionRoute._();

  /// 依 [userMessage] 意圖選召回策略，回傳注入用格式化上下文字串。
  ///
  /// · fact（預設）→ [BrainContainerService.getFormattedContext] 直通（零漂移）
  /// · decision_history → facade.contextForIntent（retrieve limit 放大＋時間降權）
  /// · blind_spot     → facade.contextForIntent（drift 顯著議題旁證擴召回）
  Future<String> assemble({required String userMessage}) async {
    // 先只取意圖標籤（純規則零 I/O），fact 路直接降回現行呼叫——
    // 新行為只存在于非 fact 分支，fact 分支與改前逐字相同。
    MemoryIntent? intent;
    try {
      intent = MemorySearchFacade.instance.classifyIntent(userMessage);
    } catch (e) {
      debugPrint('[C4] 意圖分類失敗（fail-quiet，走現行路徑）: $e');
    }
    if (intent == null || intent == MemoryIntent.fact) {
      return BrainContainerService.instance.getFormattedContext(userMessage);
    }
    debugPrint('[C4] 意圖路由: intent=${intent.value} → 非預設召回策略');
    try {
      return await MemorySearchFacade.instance
          .contextForIntent(query: userMessage, intent: intent);
    } catch (e) {
      debugPrint('[C4] 意圖策略失敗（fail-quiet，降回現行路徑）: $e');
      return BrainContainerService.instance.getFormattedContext(userMessage);
    }
  }
}
