/// 模型工具呼叫能力判定（修智慧選模 2026-11-27）
///
/// 病例（Blue 實測抓包 2026-11-27）：對話「分析我們記憶系統的依賴關係」走
/// 「智慧自動選模型」（預設直連），event_ledger meta latency_ms=325 →
/// 路由到本地模型（flutter_gemma）。本地模型對 prompt-based 工具協議
/// `<<<tool_call>>>{json}<<<tool_call_end>>>` 無法穩定輸出（物理牆）——
/// 工具呼叫格式崩潰 → 引擎誤判「無工具=自主結束」→ nudge 自我修正
/// 死循環（輸出殘缺 compass_read 文字），零工具執行。
///
/// 鐵則：**工具軌道（agent loop 需要工具呼叫的輪次）只准路由到
/// tool-call capable 的模型——雲端 API 或白名單內已驗證的本地模型。
/// 本地模型僅限純聊天軌（對話直通道）。**
///
/// 白名單採保守空預設：專案註解（production_agent_loop_llm_client
/// 2026-08-09 舊條）自證「Agent Loop 一律走雲端——本地 gemma-4-e4b
/// 太弱，prompt-based JSON 解析失敗」，目前無已驗證合格的本地模型。
/// 未來本地模型要進工具軌，須通過實測（穩定輸出完整工具呼叫格式）
/// 後才把關鍵字加進白名單——寧可少用本地，不重現死循環。
library;

class ToolCallCapability {
  ToolCallCapability._();

  /// 已驗證支援工具呼叫的本地模型關鍵字白名單（保守空預設，見檔頭說明）。
  static const List<String> toolCapableLocalModelKeywords = <String>[];

  /// 本地模型是否支援工具呼叫——白名單外一律 false。
  static bool localModelSupportsToolCalling(String model) {
    final lower = model.toLowerCase();
    return toolCapableLocalModelKeywords
        .any((k) => k.isNotEmpty && lower.contains(k.toLowerCase()));
  }

  /// 工具軌道是否應跳過此本地模型（路由決策，純函式可單測）。
  static bool shouldSkipLocalForToolTrack({
    required bool toolTrack,
    required String localModel,
  }) =>
      toolTrack && !localModelSupportsToolCalling(localModel);
}
