/// Agent Loop — Tool Registry
///
/// 管理所有可被 AgentLoop 呼叫的工具。
/// 工具來源：
/// 1. BridgeAction adapter（browse/vision/image/document/desktopFiles）
/// 2. BrainContainer 檢索（memory_search）
/// 3. S19 瀏覽器自動化（browser_navigate/browser_screenshot/browser_click）
///
/// 設計原則：
/// - 工具用 name 註冊，LLM 透過 name 呼叫
/// - 未註冊的工具名 = 解析器跳過，AgentLoop 繼續（不 crash）
/// - 工具可以動態新增（未來 Skill 系統可以註冊自訂工具）

import 'agent_tool.dart';
import 'agent_loop_tools/tool_seek_tool.dart'; // [小葵 2026-09-22] 工具櫃檯
// [小葵 2026-09-22] unawaited + debugPrint（櫃檯預熱用）
import 'dart:async' show unawaited;
import 'package:flutter/foundation.dart' show debugPrint;
import 'agent_loop_tools/bridge_action_tool.dart';
import 'agent_loop_tools/memory_search_tool.dart';
import 'agent_loop_tools/memory_write_tool.dart';
import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart'; // [刀2] gateway 落庫前 isInitialized 檢查
import 'package:bridge_app/services/brain_container/memory_gateway.dart'; // [記憶收斂戰線・刀2 2026-11-25] L0/L4 落庫收編
import 'package:bridge_app/services/memory_layer_service.dart' show MemoryLayer; // [刀2] 層參數
import 'agent_loop_tools/use_move_tool.dart'; // [Blue 拍板] 招式工具
import 'agent_loop_tools/compass_tools_agent.dart';
import 'agent_loop_tools/compass_seek_agent_tool.dart';
import 'agent_loop_tools/dream_once_tool.dart'; // [小葵 2026-09-21 R5] 夢境沉思
import 'agent_loop_tools/browser_automation_tool.dart';
import 'agent_loop_tools/screen_capture_tool.dart';
import 'agent_loop_tools/canvas_capture_tool.dart'; // [教練 Agent 2026-08-21] 兩個意識——原生 Agent看見畫布
import 'agent_loop_tools/canvas_look_tool.dart'; // [教練 Agent 2026-08-22] 周邊視覺——場景直感
import 'agent_loop_tools/local_vision_analyze_tool.dart'; // [向量工作流] 本地 Gemma 視覺分析
import 'agent_loop_tools/video_download_tool.dart'; // [影片分析] yt-dlp 下載影片
import 'agent_loop_tools/frame_extract_tool.dart'; // [影片分析] ffmpeg 場景偵測截圖
import 'agent_loop_tools/audio_transcribe_tool.dart'; // [影片分析] Whisper 語音轉文字
import 'agent_loop_tools/local_code_generate_tool.dart'; // [向量工作流] 本地模型程式碼生成
import 'agent_loop_tools/delegate_subagent_tool.dart'; // [向量工作流維度1] 多模型協同——派子代理用外部 LLM
import 'agent_loop_tools/delegate_batch_tool.dart'; // [向量工作流維度1] 批次平行派多個子代理
import 'agent_loop_tools/two_rod_task_tool.dart'; // [兩棒制引擎常駐化 2026-12-18] 偵察棒→實作棒→驗收官打迴圈
import 'agent_loop_tools/canvas_remove_tool.dart';
import 'agent_loop_tools/decision_card_agent_tool.dart'; // [小葵 2026-11-03] 待決策卡拍板流
import 'agent_loop_tools/canvas_find_nodes_tool.dart';
import 'agent_loop_tools/check_capability_status_tool.dart';
import 'agent_loop_tools/open_setting_field_tool.dart';
// [Phase 1 2026-07-17] 自維修工具
import 'agent_loop_tools/read_source_file_tool.dart';
import 'agent_loop_tools/patch_source_file_tool.dart';
import 'agent_loop_tools/run_terminal_tool.dart';
import 'agent_loop_tools/read_app_log_tool.dart';
import 'agent_loop_tools/clock_tool.dart';
import 'agent_loop_tools/github_lookup_tool.dart'; // [2026-12-28 github-lookup] Blue 令：agent 要能查 repo 內部資源
import 'agent_loop_tools/restart_app_tool.dart';
import 'agent_loop_tools/ui_automation_tool.dart';
import 'agent_loop_tools/app_senses_tools.dart'; // [開光 v0.4] 內建感官
import 'mcp_canvas_tools.dart'; // [Phase 0 Track A 2026-07-17] — 不衝突，MCP 版已改名 Mcp 前綴
import 'agent_loop_tools/write_export_file_tool.dart';
import 'agent_loop_tools/wall_rules_tool.dart'; // [T2 寫檔缺口 2026-11-30]
import 'vault_agent_tools.dart'; // [教練 Agent 2026-07-22] Phase 4 Agent Vault 工具
import 'agent_loop_tools/concept_extract_tool.dart'; // [清單1-P3 2026-12-10] 概念抽取批次入口
import 'agent_knowledge_tools.dart'; // [教練 Agent 2026-07-22] Phase E Agent 本地知識庫工具
import 'agent_get_script_tool.dart'; // [搬遷 2026-09-13] 招式全文讀取
import 'agent_workflow_tools.dart'; // [教練 Agent 2026-07-22] Phase F 控制面板整合工具
import '../causal/causal_fork_tool.dart'; // [因果引擎 L4 2026-09-12] 狀態分叉工具
import '../collab/intel_tools.dart'; // [TRIO M2 2026-09-22] 共享情報池工具
import '../collab/swarm_tools.dart'; // [TRIO M4 2026-09-22] 蜂群作戰六關工具
import '../skills/skill_catalog.dart'; // [插槽輕量化 T4 2026-10-13] skill 搜尋/載入工具
import '../skills/skill_tools.dart';
import '../sop/sop_run_tool.dart'; // [SOP.md 刀②] sop_run 執行層工具
import '../sop/sop_runner.dart'; // SopToolRegistrySeam（執行接縫）
import '../sop/sop_tools.dart'; // [SOP.md 渲染器 刀⓪ 2026-12-10] sop_render 工具
import '../entity_graph/entity_graph_service.dart'; // 刀⓪ 工具層圖層
import '../memory_store.dart';
import '../project_door_store.dart';
import '../digital_asset_registry_store.dart';
import '../slots/slot_registry.dart'; // [插槽輕量化 T4] 停用卡名單
import 'agent_loop_tools/slot_request_tool.dart'; // [插槽行為化 v2 2026-11-26] 羅盤精靈工具管家
import 'agent_loop_tools/slot_invoke_tool.dart'; // [插槽行為化 v2] 網頁插槽軟通道

/// [T2-4 補刀3 2026-12-01] 瀏覽器服務靜態持有人——跨 controller 生命
/// 週期的單一接線點。
class AgentToolRegistryShared {
  static dynamic browserAutomationService;
}

/// [幽靈收編第一步 2026-12-26 工具面止血] 休眠群（dormant groups）。
///
/// 病根：95 個註冊工具中 66 個在 causal_ledger 零流量（12-10→12-26
/// 973 筆帳），但它們照樣進每輪配備候選（topToolsFor 迭代 registry.all）
/// ＝每輪都在跟活工具搶名額、稀釋精靈匹配。處置＝清單制標記：默認不進
/// 配備清單與「可用工具」列舉；handler 原封不動（get() 仍拿得到），
/// 顯式喚醒路徑＝tool_help(tool_name) 查到完整用法後即可呼叫、
/// 〔需要工具〕重配備帶 includeDormant。
///
/// ⚠️ 只標「整組零流量」的工具群；同檔案內有流量的兄弟不標
/// （ui_get_state/ui_navigate 各 1 筆不在列；read_source_file/run_terminal/
/// read_app_log 有流量，自修補系只標 patch_source_file/restart_app）。
/// 新工具預設活躍——要進這張表得有帳本零流量證據。
class DormantToolGroups {
  DormantToolGroups._();

  /// 群名 → 工具名清單（單一真相源；測試鎖「六組都在、活工具不在」）。
  static const Map<String, List<String>> groups = {
    '開光系': ['app_look', 'app_tap', 'app_scroll'],
    '蜂群系': [
      'swarm_muster',
      'swarm_open',
      'swarm_gate_pass',
      'swarm_commit',
      'swarm_abort',
      'swarm_close',
      'swarm_status',
    ],
    '決策卡': ['decision_cards', 'decision_propose', 'decision_resolve'],
    '瀏覽器系': ['browser_navigate', 'browser_screenshot', 'browser_click'],
    '多媒體系': [
      'audio_transcribe',
      'frame_extract',
      'video_download',
      'local_vision_analyze',
      'local_code_generate',
    ],
    '自修補系': ['patch_source_file', 'restart_app'],
  };

  /// 休眠工具名集合（群表攤平，查詢用）。
  static final Set<String> names = {
    for (final list in groups.values) ...list,
  };

  /// 依群名標記（registry 建構時用；未註冊的名字安靜跳過——
  /// browser_* 沒接線時本來就不在 registry）。
  static void markDormantByGroups(
    AgentToolRegistry registry, [
    Iterable<String>? onlyGroups,
  ]) {
    for (final entry in groups.entries) {
      if (onlyGroups != null && !onlyGroups.contains(entry.key)) continue;
      for (final n in entry.value) {
        registry.markDormant(n);
      }
    }
  }
}

class AgentToolRegistry {
  final Map<String, AgentTool> _tools = {};

  /// [幽靈收編 2026-12-26] 休眠名單——默認不進配備/列舉，handler 保留。
  final Set<String> _dormant = {};

  AgentToolRegistry({List<AgentTool>? tools}) {
    if (tools != null) {
      for (final tool in tools) {
        register(tool);
      }
    }
  }

  /// 標記工具為休眠（名字不存在＝不做事，動態增減安全）。
  void markDormant(String toolName) {
    if (_tools.containsKey(toolName)) _dormant.add(toolName);
  }

  /// 解除休眠（顯式喚醒後要讓它常駐時用）。
  void wakeDormant(String toolName) => _dormant.remove(toolName);

  bool isDormant(String toolName) => _dormant.contains(toolName);

  /// 全部註冊工具（含休眠——handler 面，get/all 语义不變）。
  List<AgentTool> get all => _tools.values.toList();

  /// [幽靈收編 2026-12-26] 活躍工具＝配備候選與「可用工具」列舉的唯一來源。
  /// 休眠工具不在此列（默認不出現在每輪 prompt 工具清單），但可經
  /// tool_help／includeDormant 重配備喚醒。
  List<AgentTool> get active =>
      _tools.values.where((t) => !_dormant.contains(t.name)).toList();

  /// 休眠工具清單（觀測／測試用；按註冊順序）。
  List<AgentTool> get dormantTools =>
      _tools.values.where((t) => _dormant.contains(t.name)).toList();

  /// 預設工具集——使用所有已實作的工具
  ///
  /// [screenCaptureEnabled] — screen_capture feature flag（預設 false，隱私優先）
  /// [screenCaptureExecutor] — screen_capture 執行器（不傳則用 stub）
  factory AgentToolRegistry.withDefaults({
    required dynamic bridgeActionExecutor,
    required dynamic brainContainerService,
    dynamic browserAutomationService,
    bool screenCaptureEnabled = false,
    ScreenCaptureExecutor? screenCaptureExecutor,
    OnNavigateToSetting? onNavigateToSetting,
    McpCanvasExecutor? mcpCanvasExecutor, // [Phase 0 Track A 2026-07-17]
    UiActionExecutor? uiActionExecutor, // [Phase 2 2026-07-18] UI 操作工具
    void Function(String vaultId, String content, String source)?
        vaultSendToCanvasCallback, // [教練 Agent 2026-07-22] Phase 4
  }) {
    final tools = <AgentTool>[];

    // BridgeAction 工具
    tools.add(BrowseTool(bridgeActionExecutor));
    tools.add(GithubLookupTool()); // [2026-12-28 github-lookup] Blue 令：agent 要能查 repo 內部資源
    tools.add(ClockTool()); // [時間感 L3 2026-12-28] 隨手時鐘＋程式算天數（禁心算）
    tools.add(VisionTool(bridgeActionExecutor));
    tools.add(GenerateImageTool(bridgeActionExecutor));
    tools.add(DocumentTool(bridgeActionExecutor));
    tools.add(DesktopFilesTool(bridgeActionExecutor));

    // 大腦容器檢索
    tools.add(MemorySearchTool(brainContainerService));
    // [T3② 2026-10-17] memory_write——L4 必過 BeliefGate（≥3 證據），
    // agent 路徑 manualOverride 永遠 false；L0 走腦容器寫入管線。
    // [記憶收斂戰線・刀2 2026-11-25] L0/L4 落庫改走 MemoryGateway.writeFact
    //（W4 內聯 INSERT 與 W5 mirrorL0ToAgentMemories 雙雙退役——agent_memories
    // 真相源＋memories 向量鏡像由 gateway ④ 步同管線原生雙落庫，丁1 補圓的
    // 「先寫主再鏡像」fail-open 雙寫在此消滅，report §3.2-④）。
    tools.add(MemoryWriteTool(
      // L0：一般記憶——gateway 雙落庫（agent_memories L9 原始層＝原鏡像落點；
      // memories 鏡像筆帶嵌入進向量檢索）。tags 透傳——topic:<key> 主題鍵
      // 靠 gateway ③ 步進寫時合併（OPTIMIZE W2+W5 2026-11-24 語義不變）。
      onL0Write: (content, tags) async {
        try {
          if (!BrainDatabase.instance.isInitialized) return false;
          final result = await MemoryGateway.instance.writeFact(
            content: content,
            layer: MemoryLayer.l9Raw, // 原 W5 鏡像落點（長期域原始層）
            tags: tags,
            source: MemorySource.chat, // agent 寫入標記為 chat 來源（enum 無 agent 值）
            // gate 只設 L4——L9 不經 gate；manualOverride 保持預設 false。
          );
          if (result.agentMemoryId == null) {
            debugPrint('[memory_write] L0 經 gateway 落庫失敗'
                '（flags=${result.degradedFlags}）');
            return false;
          }
          return true;
        } catch (_) {
          return false;
        }
      },
      // L4：信念層——memory_write_tool 上游已過 BeliefGate（拒絕根本不會
      // 到這裡）；manualOverride=true 只作 gateway 側 gate 直通旗，杜絕
      // 同斷言雙跑（比照 W2 收編同款處理）。
      onL4Write: (content, tags) async {
        try {
          if (!BrainDatabase.instance.isInitialized) return false;
          final result = await MemoryGateway.instance.writeFact(
            content: content,
            layer: MemoryLayer.l4Environment,
            tags: tags,
            source: MemorySource.chat,
            memoryType: 'belief', // 原 W4 內聯 INSERT 的 memory_type 語義保留
            manualOverride: true, // gate 已在 memory_write_tool 上游把過
          );
          return result.agentMemoryId != null;
        } catch (_) {
          return false;
        }
      },
    ));
    // 🥋 [Blue 拍板 2026-09-12] 招式工具——對話中使出/查詢訓練AI夥伴錄的招式
    tools.add(UseMoveTool());
    tools.add(ListMovesTool());

    // [三步長肉 Step 3 · 小葵 2026-09-07] 羅盤系統——
    // Agent 動系統前必讀羅盤；規則修改走 propose（白名單制治理）
    tools.add(CompassReadTool());
    tools.add(CompassProposeTool());
    tools.add(CompassSeekTool()); // [小葵 2026-09-10 Blue 令] 目的導向檢索+滾動升級

    // [小葵 2026-09-21 R5] 夢境沉思——反思入生命樹（迴路閉環最後一塊）
    tools.add(DreamOnceTool());

    // [TRIO M2 2026-09-22] 共享情報池——甲踩過的坑乙不用再踩
    tools.add(IntelShareTool());
    tools.add(IntelReadTool());
    tools.add(IntelRefuteTool());

    // [TRIO M4 2026-09-22] 蜂群作戰六關——以終為始＋打破砂鍋＋成本評估
    tools.add(SwarmMusterTool()); // [M5b] 羅盤出陣登記
    tools.add(SwarmOpenTool());
    tools.add(SwarmGatePassTool());
    tools.add(SwarmCommitTool());
    tools.add(SwarmAbortTool());
    tools.add(SwarmCloseTool()); // [M5b] 收兵——AAR+入樹+結案
    tools.add(SwarmStatusTool());

    // 瀏覽器自動化（S19，如果可用）
    // [T2-4 補刀3 2026-12-01] 注入面兜底——controller 每則新對話各自建
    // ChatController，gateway 晚到接線只覆蓋當下兩個實例（00:35 病例：
    // 新 controller 欄位 null＝「工具不存在」第四發）。靜態持有人：
    // gateway 建立服務時登記，registry 組裝時自動取得。
    browserAutomationService ??=
        AgentToolRegistryShared.browserAutomationService;
    if (browserAutomationService != null) {
      tools.add(BrowserNavigateTool(browserAutomationService));
      tools.add(BrowserScreenshotTool(browserAutomationService));
      tools.add(BrowserClickTool(browserAutomationService));
    }

    // Phase 1.5 A3：螢幕感知 + 畫布協作
    // screen_capture 受 feature flag 保護（預設 false，隱私優先）
    tools.add(ScreenCaptureTool(
      executor: screenCaptureExecutor ?? StubScreenCaptureExecutor(),
      enabled: screenCaptureEnabled,
    ));

    // [向量工作流] 本地視覺分析——呼叫本地 Gemma 4 E4B 做圖片分析
    tools.add(LocalVisionAnalyzeTool());

    // [影片分析] 影片下載 + 場景截圖 + 語音轉文字——讓原生 Agent具備完整影片分析能力
    tools.add(VideoDownloadTool());
    tools.add(FrameExtractTool());
    tools.add(AudioTranscribeTool());

    // [向量工作流] 本地模型程式碼生成——原生 Agent寫指令，本地模型寫程式碼，原生 Agent校對修正
    tools.add(LocalCodeGenerateTool());

    // [向量工作流維度1] 多模型協同——派子代理用不同外部 LLM 執行任務
    tools.add(DelegateSubagentTool());

    // [向量工作流維度1] 批次平行派多個子代理——一次派多個子代理同時執行
    tools.add(DelegateBatchTool());

    // [兩棒制引擎常駐化 2026-12-18 Blue 立案] 偵察棒→實作棒→驗收官打回圈
    // ——把兩棒制 SOP 降級為引擎常駐 graph 節點，驗收官固定檢核
    // （白名單指令逐項跑），最多 3 輪，三振回紅字（寧紅字不假成功）。
    tools.add(TwoRodTaskTool());

    // [教練 Agent 2026-08-21] 畫布能力盤點整頓——
    // (a) canvas_place 是永遠失敗的 stub（B1 未實作），佔工具名額只會誤導 LLM → 拔。
    // (b) EntityGraph 版 canvas_connect 與 MCP 版同名撞名（參數簽名還不同：
    //     sourceId/targetId vs fromNodeId/fromPort/toNodeId/toPort），後註冊的
    //     蓋掉前面的——agent 呼叫行為取決於註冊順序，不可靠 → 拔 EntityGraph 版，
    //     畫布連線一律走 MCP（= UI 真實顯示狀態）。
    // [教練 Agent 2026-08-18 雙系統修正] canvas_remove 走混合 executor：
    // 精確刪走 MCP（= UI 顯示狀態），模糊查詢仍走 EntityGraph。
    // 避免「建節點走 MCP / 刪節點走 prefs」分裂——原生 Agent刪的 ≠ 你看到的。
    final entityExecForRemove = EntityGraphCanvasRemoveExecutor();
    if (mcpCanvasExecutor != null) {
      tools.add(CanvasRemoveTool.hybrid(mcpCanvasExecutor,
          entityExec: entityExecForRemove));
      tools.add(CanvasFindNodesTool(entityExecForRemove));
      // [教練 Agent 2026-08-21] 兩個意識的橋樑——雙向視覺。
      // 原生 Agent拍畫布→存檔→mediaUrl→agent loop 自動嵌 image_url→
      // vision LLM 看見像素。放好節點後可親眼驗證視覺呈現。
      tools.add(CanvasCaptureTool(executor: mcpCanvasExecutor));
      // [教練 Agent 2026-08-22 使用者洞察] 三層感官——原生 Agent在 App 裡面，
      // 視覺感受應比外部截圖更直接。canvas_look＝周邊視覺：
      // 直接讀畫布狀態組成空間場景描述，零截圖零延遲。
      // canvas_capture＝注視（看生成圖內容才用）。
      tools.add(CanvasLookTool(executor: mcpCanvasExecutor));
    } else {
      tools.add(CanvasRemoveTool(entityExecForRemove));
      tools.add(CanvasFindNodesTool(entityExecForRemove));
    }

    // P0b: Onboarding 引導工具 — 讓 Agent 能查詢設定狀態 + 帶使用者到設定頁
    tools.add(CheckCapabilityStatusTool());
    tools.add(OpenSettingFieldTool(onNavigate: onNavigateToSetting));

    // [Phase 1 2026-07-17] 自維修工具 — 讓 Agent 能讀程式碼、修改、build、重啟
    tools.add(ReadSourceFileTool());
    tools.add(PatchSourceFileTool());
    tools.add(RunTerminalTool());
    tools.add(ReadAppLogTool());
    tools.add(RestartAppTool());

    // [Phase 2 2026-07-18] UI 操作工具 — 讓 Agent 能看見按鈕、使用按鈕、切換頁面
    final uiExecutor = uiActionExecutor ?? StubUiActionExecutor();
    tools.add(UiGetStateTool(uiExecutor));
    tools.add(UiInspectTool(uiExecutor));
    tools.add(UiNavigateTool(uiExecutor));
    tools.add(UiTapTool(uiExecutor));
    // [開光 v0.4 最後一哩 2026-10-01] 內建 loop 直掛開光感官——
    // 同進程直呼 MCP callbacks（app_scroll/語意 app_tap/app_look）
    tools.add(AppScrollSenseTool());
    tools.add(AppTapSenseTool());
    tools.add(AppLookSenseTool());

    // [Phase 0 Track A 2026-07-17] MCP 畫布工具 — 12 端點直接註冊
    // [教練 Agent 2026-07-19] 暫時移除 CanvasGetStateTool——GLM-5.2 在收到其回傳後穩定 hang
    // [教練 Agent 2026-08-17] GLM-5.3 已穩定，重新啟用 canvas_get_state——原生 Agent「先看現狀」的關鍵能力
    // 配合 canvas_find_nodes（模糊查詢）＋ canvas_remove（模糊刪除）三件一組
    if (mcpCanvasExecutor != null) {
      tools.add(CanvasGetStateTool(mcpCanvasExecutor));
      tools.add(CanvasScreenshotTool(mcpCanvasExecutor));
      tools.add(CanvasGetAnnotationsTool(mcpCanvasExecutor));
      tools.add(CanvasAddNodeTool(mcpCanvasExecutor));
      tools.add(McpCanvasConnectTool(mcpCanvasExecutor));
      tools.add(McpCanvasRemoveTool(mcpCanvasExecutor));
      tools.add(CanvasExecuteTool(mcpCanvasExecutor));
      tools.add(CanvasNavigateTool(mcpCanvasExecutor));
      tools.add(CanvasSendChatTool(mcpCanvasExecutor));
      tools.add(CanvasListTool(mcpCanvasExecutor));
      tools.add(CanvasLoadTool(mcpCanvasExecutor));
      // [刀二 畫布開案紀律 2026-11-30 Blue 令] 開新畫布＋存檔——
      // 病例：41 節點全擠 default 畫布＋canvases.json 空陣列（未存檔態）。
      tools.add(CanvasCreateTool(mcpCanvasExecutor));
      tools.add(CanvasSaveTool(mcpCanvasExecutor));
      // [T2 寫檔缺口 2026-11-30 Blue 令] 指定路徑寫檔（匯出家專用）——
      // 病例：agent 想存週摘要到 bridge_exports，查證後宣判無路可寫
      // （create_document 無路徑參數、run_terminal 白名單無寫檔指令）。
      tools.add(WriteExportFileTool());
      // [此刻牆自然語言排版框架 2026-12-02 Blue 令] wall_rules 工具——
      // 全域對話/桌面 agent 用它即時調版面（get/patch/reset/revert），
      // NowWallRules 盤上參數 → 輪詢重畫。驗收：小橋用對話調出拍板版面。
      tools.add(WallRulesTool());
      // [教練 Agent 2026-07-22] Phase C — Agent 畫布快捷工具
      tools.add(CanvasGetTopologyTool(mcpCanvasExecutor));
      tools.add(CanvasBatchConnectTool(mcpCanvasExecutor));
      tools.add(CanvasLoadTemplateTool(mcpCanvasExecutor));
      tools.add(CanvasHighlightNodeTool(mcpCanvasExecutor));
      tools.add(CanvasPanToNodeTool(mcpCanvasExecutor));
      // [教練 Agent 2026-07-24] 人機共視工具 — CanvasSnapshot
      tools.add(CanvasGetSnapshotTool(mcpCanvasExecutor));
      tools.add(CanvasMoveNodeTool(mcpCanvasExecutor));
      // [教練 Agent 2026-08-26 使用者 基礎規則] 一鍵自動排版——發現重疊直接修
      tools.add(CanvasAutoLayoutTool(mcpCanvasExecutor));
      // [畫圖本能 Phase 2.2 2026-11-27] 建 diagram 節點＋渲染一次完成
      tools.add(CanvasAddDiagramTool(mcpCanvasExecutor));
      // [因果引擎 L4 2026-09-12] 狀態分叉——可執行的反事實（快照→干預→diff→還原）
      tools.add(CausalForkTool(mcpCanvasExecutor));
      tools.add(CanvasDetectCrossingsTool(mcpCanvasExecutor));
      // [教練 Agent 2026-08-16 使用者要求 3] 畫布操盤工具——
      // 白話指令 → 原生 Agent改既有節點內容（改 prompt/label/選項）
      tools.add(CanvasUpdateNodeTool(mcpCanvasExecutor));
      tools.add(CanvasGetNodeParamsTool(mcpCanvasExecutor));
    }

    // [教練 Agent 2026-07-22] Phase 4 — Agent Vault 工具
    tools.add(VaultSearchTool());
    tools.add(VaultGetTagsTool());
    // VaultSendToCanvasTool 需要畫布回呼，在桌面畫面層級注入
    if (vaultSendToCanvasCallback != null) {
      tools.add(VaultSendToCanvasTool(onSendToCanvas: vaultSendToCanvasCallback));
    }
    // [清單1-P3 2026-12-10] 概念抽取批次入口——vault 文字→蜂兵抽取→
    // EntityRelationStore（3D 星系圖譜）。夜戰分批限量（DGX 禮貌）。
    tools.add(ConceptExtractTool());

    // [教練 Agent 2026-07-22] Phase E — Agent 本地知識庫工具
    tools.add(AgentSearchKnowledgeTool());
    tools.add(AgentSaveScriptTool());
    tools.add(AgentSaveMemoryTool());
    // [搬遷 2026-09-13] 招式全文讀取——搜得到還要讀得到（兩階段檢索第二階）
    tools.add(AgentGetScriptTool());

    // [教練 Agent 2026-07-22] Phase F — 控制面板整合工具
    tools.add(AgentApplyWorkflowTool());
    tools.add(CanvasListTemplatesTool());

    // [小葵 2026-11-03 待決策卡閉環 Step 3] 拍板流三件套——
    // 主動回應對話的結構化軌道（查卡/提案/結案）。
    tools.add(DecisionCardsTool());
    tools.add(DecisionProposeTool());
    tools.add(DecisionResolveTool());

    // [插槽輕量化 Task 4 2026-10-13] skill_search/skill_load——
    // 「需要時會想起」本體：metadata 目錄常駐、body 磁碟懶載入。
    // 停用接線：SlotRegistry 非 running 的 skill 卡 → 搜尋/載入一律排除。
    final skillCatalog = SkillCatalog.instance;
    Set<String> disabledSkillNames() =>
        SkillTools.disabledSkillNames(SlotRegistry.instance);
    tools.add(SkillSearchTool(skillCatalog,
        disabledNamesProvider: disabledSkillNames));
    tools.add(SkillLoadTool(skillCatalog,
        disabledNamesProvider: disabledSkillNames));
    // [目錄式 Skill 刀② 2026-12-02 搬家清單5] 附屬檔讀取通道
    tools.add(SkillReadFileTool(skillCatalog,
        disabledNamesProvider: disabledSkillNames));

    // [插槽行為化 v2 2026-11-26 Blue 拍板③] 羅盤精靈工具管家——
    // 「工具去找羅盤精靈要」的「要」本體（slot_request）＋網頁插槽軟通道
    // （slot_invoke，C5 缺口本體）。單一工具＋動態清單（防呆：一卡一工具爆）。
    tools.add(SlotRequestTool());
    tools.add(SlotInvokeTool());

    // [SOP.md 渲染器 刀⓪ 2026-12-10] sop_render——SOP 資料夾→共視畫布。
    // 入口走既有工具通道（紅線3：不開新按鈕）；渲染冪等、寫入走正規
    // setCanvasProps/addRelation 管線。圖層延遲取（工具呼叫當下才建，
    // 避免啟動期搶 DB 連線）。
    tools.add(SopRenderTool(
      graphFactory: () => EntityGraphService.withSqliteCanvasStore(
        memoryStore: MemoryStore(),
        doorStore: ProjectDoorStore(),
        assetStore: DigitalAssetRegistryStore(),
      ),
    ));

    // [SOP.md 刀② 60分檔 2026-12-10] sop_run——執行層活體入口。
    // 序盤器三件套（Runner＋GateFlow 拍板卡＋WriteGate 針孔）組裝。
    // 執行接縫＝本 registry 既有工具通道（tool: 行對位）——
    // seam 的 registry 晚接（registry 本體在本函數尾建，先工具後接線）。
    // 圖服務與 sop_render 同款延遲取。
    final sopRunTool = SopRunTool(
      seam: SopRunToolSeam(
        unitSeam: null,
        graphFor: (c) => EntityGraphService.withSqliteCanvasStore(
          memoryStore: MemoryStore(),
          doorStore: ProjectDoorStore(),
          assetStore: DigitalAssetRegistryStore(),
        ),
      ),
    );
    tools.add(sopRunTool);

    // [教練 Agent 2026-08-17 Token 樹精簡] tool_help 隨需查詢——註冊後自引用
    final registry = AgentToolRegistry(tools: tools);
    // [SOP.md 刀②] 執行接縫後接線——registry 出爐了，把工具通道綁給 sop_run
    sopRunTool.seam.attach(SopToolRegistrySeam(registry));
    registry.register(ToolHelpTool(registry));
    // [小葵 2026-09-22 Blue 設計] 工具櫃檯——向量遞工具（prompt 工具區
    // 從 8.5K 型錄縮成一行指引）
    final toolSeek = CompassToolSeekTool(registry);
    registry.register(toolSeek);
    // [幽靈收編第一步 2026-12-26] 六組零流量工具降休眠——不進配備清單、
    // handler 保留（tool_help／includeDormant 可喚醒）。必須在 tool_help /
    // toolseek 註冊之後標：兩個櫃檯工具本身活躍，且它們的 warmup 只吃活躍面。
    DormantToolGroups.markDormantByGroups(registry);
    unawaited(_warmToolSeek(toolSeek));
    return registry;
  }

  /// [小葵 2026-09-22] 預熱工具向量快取——embedding 模型沒就緒時
  /// 靜默跳過（櫃檯退關鍵字比對，能力不滅只是精度降）
  static Future<void> _warmToolSeek(CompassToolSeekTool toolSeek) async {
    try {
      await toolSeek.warmup();
    } catch (e) {
      debugPrint('[ToolSeek] 預熱跳過: $e');
    }
  }

  void register(AgentTool tool) {
    _tools[tool.name] = tool;
  }

  /// [插槽行為化 v2 2026-11-26] 工具註銷——偵察 S4「只進不出」缺口補齊。
  /// 回傳是否真有移除（名字不存在＝false，不 throw，動態增減安全）。
  bool unregister(String toolName) => _tools.remove(toolName) != null;

  AgentTool? get(String name) => _tools[name];

  bool has(String name) => _tools.containsKey(name);

  /// 產生給 system prompt 的工具描述列表
  ///
  /// [教練 Agent 2026-08-17 Token 樹精簡] 分層說明書——常駐 prompt 只放
  /// 工具名＋一句話用途＋參數名（* = 必填）。參數細節呼叫 tool_help 查。
  ///
  /// [幽靈收編 2026-12-26 櫃檯指引誠實版] 舊文案叫 agent「先呼叫
  /// compass_toolseek」——帳本 0 次，agent 從不遵循；「常用快捷」列還列
  /// 已拔除的 canvas_place（誤導循環）。誠實版只講事實：全裝路徑下工具
  /// 不預載清單，agent 直接以 tool_call 呼叫，不知道名稱就 tool_help 查；
  /// 不夠用說〔需要工具〕。lite 路徑另有「本次任務配備」區（agent_loop）。
  String toPromptSection() {
    final names = active.map((t) => t.name).join('、');
    return '''
## 工具
格式：<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>。可文字+工具呼叫並行；看結果後可繼續呼叫；任務完成直接回覆（不嵌 tool_call）。

本輪可用工具（${active.length} 把，已按任務配備）：$names
參數格式不確定就先呼叫 tool_help（tool_name 填工具名）查完整用法；不確定該用哪把就描述你想做的事呼叫 compass_toolseek。
配備不夠用就在回覆開頭說「〔需要工具〕」加一句需要什麼，系統會為你重配。
''';
  }
}


/// [教練 Agent 2026-08-17 Token 樹精簡] tool_help——隨需查詢工具完整說明。
/// prompt 常駐區只放一句話簡介，LLM 需要參數細節時呼叫此工具，
/// 回傳該工具的 toFullDescription()。
class ToolHelpTool extends AgentTool {
  final AgentToolRegistry registry;
  ToolHelpTool(this.registry);

  @override
  String get name => 'tool_help';

  @override
  String get description =>
      '查詢某工具的完整參數說明。呼叫任何工具前如果不確定參數格式，先用這個查。'
      '休眠工具（不在可用清單）也查得到——查到即可呼叫。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        const AgentToolParamSpec(
          name: 'tool_name',
          description: '工具名稱，例如 canvas_look',
          required: true,
        ),
      ];

  /// [幽靈收編 2026-12-26] 清單文案——活躍工具全列，休眠工具另列一行
  /// （讓 agent 知道它們存在、可經本工具喚醒，而不是幽靈般消失）。
  String _catalog() {
    final buf = StringBuffer()
      ..write(registry.active.map((t) => t.name).join(', '));
    final dormant = registry.dormantTools;
    if (dormant.isNotEmpty) {
      buf.write('｜休眠（tool_help 查後可用）：'
          '${dormant.map((t) => t.name).join(', ')}');
    }
    return buf.toString();
  }

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final toolName = args['tool_name'] as String?;
    if (toolName == null || toolName.trim().isEmpty) {
      return AgentToolResult.failure(
        '請提供 tool_name 參數。可用工具：${_catalog()}',
      );
    }
    final tool = registry.get(toolName.trim());
    if (tool == null) {
      return AgentToolResult.failure(
        '找不到工具「$toolName」。可用工具：${_catalog()}',
      );
    }
    // [幽靈收編 2026-12-26] 顯式喚醒——agent 點名查休眠工具＝它這輪要用，
    // 解除休眠讓它進後續配備（否則 agent 查到了卻呼叫不到＝新誤導循環）。
    if (registry.isDormant(tool.name)) {
      registry.wakeDormant(tool.name);
      return AgentToolResult.success(
        '${tool.toFullDescription()}\n\n'
        '（「${tool.name}」原本休眠，已為你喚醒——現在可以直接呼叫。）',
      );
    }
    return AgentToolResult.success(tool.toFullDescription());
  }
}

// ------------------------------------------------------------------
// [記憶收斂戰線・刀2 2026-11-25] mirrorL0ToAgentMemories 整支刪除。
// 丁1 補圓（體檢 B-01「一記憶一真相源」）的鏡像職責由 MemoryGateway
// .writeFact ④ 步原生雙落庫取代（agent_memories 真相源＋memories 向量
// 鏡像同管線）——「先寫主再鏡像」的 fail-open 雙寫自此消滅（report
// §3.3 遷移映射表 W5 行「消失」）。呼叫點（上方 MemoryWriteTool.onL0Write）
// 同刀改接 gateway。
// ------------------------------------------------------------------

