/// Agent Loop 引擎
///
/// [2026-07-19 使用者拍板] 與 Hermes 對齊——無 maxTurns 上限 + 可插嘴
///
/// 核心設計（Hermes 模式）：
/// - 不設 maxTurns 上限——LLM 自己判斷何時完成
/// - 安全閥：hardMaxTurns=200（防 LLM 真的壞掉死循環）
/// - LLM 回覆不含 tool call = 自然結束（就這麼簡單）
/// - 不需要 forceToolUse nudge——靠 system prompt 引導 LLM 用工具
/// - 不需要完成偵測關鍵詞——信任 LLM 的判斷
/// - 使用者可隨時插嘴——訊息注入 queue，每輪開始前檢查
/// - 每輪有進度回調，UI 可即時顯示
///
/// 與 Hermes agent loop 的差異：
/// - Hermes 用 OpenAI function calling（原生 tool_use）
/// - 橋樑 App 用 prompt-based JSON（ApiService 不支援 function calling）
/// - 格式與 brain pipeline L3 一致：分隔符 + safeJsonParse

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import '../confirm_countdown_service.dart'; // [confirm 倒數膠囊 2026-12-22] 對話歸屬接縫
import 'agent_loop_prompt_builder.dart'; // [時間感 L3 B案 2026-12-29] nowLabel 共用
import 'agent_loop_tools/clock_tool.dart'; // [時間感 L3 B案] parseDate 共用
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart' show DioException, DioExceptionType; // [強制結束刀 2026-12-03] 識別主動掐斷
import 'package:flutter/foundation.dart';
import '../life_tree/life_tree_store.dart'; // [OPTIMIZE 乙3] 遺憾支幹
import 'package:flutter/services.dart' show rootBundle; // [刀B] few-shot 池 asset 讀取
import 'package:shared_preferences/shared_preferences.dart'; // [急救刀 E2 2026-12-25] 牆鐘閘 config 覆寫讀取
import 'package:image/image.dart' as image;
import '../local_model_scheduler.dart'; // [小葵 2026-10-01] 離合器活躍訊號
import '../storage_service.dart';
import '../causal/causal_ledger_service.dart'; // [因果引擎 L1] 介入帳本
import '../api_usage_tracker.dart'; // [小葵 2026-09-21 收尾驗收] per-task token 歸因
import '../decision/k1_gatekeeper.dart'; // [小葵 2026-09-21 R3] K1 守門員（K1Decision/K1Labels 型別；實際呼叫已移 InjectionPreparer）
import '../decision/logprob_decision_service.dart'; // [危險工具把關 shadow 2026-12-10] shadowSafety 接線
import '../decision/stuck_sentinel.dart'; // [卡住偵測 shadow 2026-12-10] 純規則離線觀測
import '../chat_modes.dart'; // [聊天模式 B 線 2026-10-21] 模式參與聊天/任務分流
import '../decision/decision_head.dart' show K1Labels, K1Decision; // [小葵 2026-09-22] 輕裝路徑
import '../vector_db/hybrid_search_service.dart'; // [R3→M1] SearchMode 等型別（K1 檢索已移 InjectionPreparer）
import '../brain_container/event_ledger.dart'; // [M0] 事件日誌
import '../brain_container/inject/inject_pipeline.dart'; // [M0] 記憶注入
import '../brain_container/injection_preparer.dart'; // [M1] K1+M0 單一注入入口
import 'compass_medic.dart'; // [軍醫 W3/W4] 羅盤出診＋傷口自癒
import 'agent_loop_tools/tool_seek_tool.dart'; // [小葵 2026-09-22] 精靈任務配備
import 'agent_safety.dart'; // [D002] 工具確認
import 'agent_tool.dart';
import 'eval/behavior_trace.dart' show kHandoffToolNames;
import 'eval/behavior_trace_hook.dart';
import 'agent_tool_call_parser.dart';
import 'intent_ack_gate.dart'; // [intent-ack 2026-12-05] 意圖句續跑閘門（純函數偵測器）
import 'repeat_prompt_guard.dart'; // [急救刀 E1/E2 2026-12-25] 同 prompt 空轉計數器＋單 run 牆鐘保險絲（純邏輯類）
import 'monologue_guard.dart'; // [獨白洩漏根治 2026-11-28] 內部思考不出站
import 'agent_tool_registry.dart';
import '../compass/decision_card_store.dart'; // [小葵 2026-11-03] 待決策卡三振落卡
import '../compass/spirit_diagram_judge.dart'; // [第二刀 2026-11-27] 精靈提權畫圖表
import 'context_store.dart' as context_store; // [Spike 002] CLM 形狀 context 管理
import '../calibration_breaker.dart'; // [小葵 2026-10-14 M3] 校準熔斷
import 'answer_confidence_scorer.dart'; // [T12-① D2 2026-10-17] answer_confidence 唯一寫者
import 'completion_guard.dart'; // [封頂刀 V1/H1 2026-12-28] 完成前先驗＋卡住會喊
import '../provider_router.dart'; // [修智慧選模 2026-11-27] 工具軌道旗標

/// Agent Loop 結果
class AgentLoopResult {
  /// 最終回覆給使用者的文字
  final String reply;

  /// 每一輪的紀錄
  final List<AgentLoopTurn> turns;

  /// 是否因達到輪數上限而終止
  final bool hitTurnLimit;

  /// 是否被使用者取消
  final bool cancelled;

  /// 總耗時
  final Duration elapsed;

  /// [刀A 2026-10-17] 是否走了對話直通道（無工具、單次 completion）
  final bool usedChatBypass;

  /// [急救刀 E1/E2 2026-12-25] 誠實收場的原因標記——UI/日誌可知這張收場
  /// 是哪道閘收的（repeat_prompt=同 prompt 重複閘 / wall_clock_fuse=牆鐘
  /// 保險絲）。null＝正常收尾或其他既有路徑（零回歸：既有欄位語意不動）。
  final String? stopReason;

  const AgentLoopResult({
    required this.reply,
    required this.turns,
    required this.hitTurnLimit,
    required this.cancelled,
    this.usedChatBypass = false,
    this.stopReason,
    required this.elapsed,
  });

  int get toolCallCount => turns.where((t) => t.toolCall != null).length;
}

/// 進度回調
/// 每輪開始/結束時呼叫，UI 可用來顯示「正在搜尋...」「正在讀取網頁...」等
typedef AgentLoopProgressCallback =
    void Function(
      int turnIndex,
      int maxTurns,
      AgentToolCall? toolCall,
      AgentToolResult? toolResult,
      String llmOutput,
    );

/// [教練 Agent 2026-08-07] 階段回調——即時進度回饋
/// 在 LLM 呼叫前、tool 執行前、timeout 時觸發，
/// 讓使用者不再看著黑箱等待。
///
/// stage 值：
/// - 'thinking'  — LLM 正在思考
/// - 'tool_start' — 即將執行工具（toolName 附帶）
/// - 'tool_done'  — 工具執行完成
/// - 'timeout'   — LLM 或 tool 超時
/// - 'error'     — 發生錯誤（detail 附帶）
typedef AgentLoopStageCallback =
    void Function(
      String stage, {
      String? toolName,
      String? detail,
    });

/// 使用者插嘴回調——當使用者在 loop 運行中發送訊息時觸發
/// UI 可以用這個顯示「使用者插嘴了：xxx」
typedef AgentLoopUserMessageCallback = void Function(String userMessage);

/// LLM 呼叫介面——AgentLoop 不直接依賴 ApiService
/// 由 chat_controller 注入實作
abstract class AgentLoopLLMClient {
  /// 發送 messages 到 LLM，回傳純文字
  /// messages 格式：[{role: 'system'|'user'|'assistant', content: '...'}]
  /// content 可以是 String（純文字）或 List（multimodal，含 image_url）
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools});

  /// [T12-⑥ 2026-10-17] 最近一次路由結果（雲端率儀表資料源）。
  /// 去 static：聊天與畫布兩個迴圈同時跑時，static 會被另一個迴圈
  /// 覆寫——雲端率補記記錯回合（Fable 指認）。改 instance 層，每個
  /// 迴圈讀自己的 client。mock/其他實作不覆寫＝回空（不記）。
  Map<String, dynamic> get lastRoute => const {};
}

/// [2026-07-20] 工具序列重複 pattern 偵測結果
class _ToolPatternResult {
  final List<String> pattern;
  final int repetitions;
  _ToolPatternResult(this.pattern, this.repetitions);
}

/// Agent Loop 引擎
/// [封頂刀 C1 2026-12-28] 明確工具請求正則——top-level 供單元測試鎖住。
final RegExp explicitToolRequestPattern = RegExp(
      r'用.{0,24}工具|memory_write|generate_image|幫我寫入|幫我記住|存成信念|寫成 L4|寫入 L4|'
      // [封頂刀 C1 2026-12-28] 舊版「幫我(建|刪|…)」要求動詞緊貼「幫我」——
      // 病例 14:31「幫我在畫布上建一個文字節點」→ 正則漏網 → K1 判 chat →
      // 直通道（禁工具 prompt）→ 模型幻覺「已經幫你放到畫布上了」＝零工具假成功。
      // 同型漏網：「幫我排一個排程」「幫我用終端機列出」「幫我在畫布上加」。
      // 修：「幫我」＋12 字內出現行動動詞（受詞前容許修飾語）；補排/列/加/翻/找/
      // 設定/測試等動詞。「幫我想一下／幫我個忙」仍走聊天（想/忙不是行動）。
      r'幫我.{0,12}?(建|刪|改|存|送|執行|跑|查|搜尋|開|關|截圖|生成|產生|加|排|列|寫|讀|翻|找|貼|移|搬|測|確認|檢查|設定|安裝|更新|刷新)'
      r'|幫(我把|我將|我給|我拿).{0,12}?(寫|存|記|建|刪|改|加|排|列|翻|找|移|測|設定)|'
      // [DGX 2026-12-01 直通道誤路由] 病例：16:27「好啊，刷新一下，看看
      // 現在最新的前三條」被判 chat 直通道（禁工具 prompt）→ 模型口頭
      // 答應刷新後永遠不動。延續語境的行動請求（刷新/重抓/再看一次/
      // 更新）本質是工具任務——口頭回應＝假成功。
      r'(刷新|重抓|再抓|再查|再看一次|重新看|更新一下|查最新|看最新)'
      // [時間感 L3 2026-12-29] 病例：Q1「現在是幾月幾日星期幾？早上還晚上？」
      // 被判 chat → 直通道（禁工具）→ clock 叫不出來 → 答錯星期（日期明明在 prompt）。
      // 時間問句＝必須查時鐘＝工具任務。涵蓋：幾月幾日/幾號/星期幾/幾點/距離 X 幾天。
      r'|(現在|今天|目前).{0,6}?(幾月幾日|幾月幾號|幾號|幾日|星期幾|禮拜幾|幾點|什麼時候|幾年)'
      r'|距(離|今).{0,12}?幾天|幾天(前|後|了)|距今');

/// [時間感 L3 B案 2026-12-29] 時間問句正則——命中＝程式先算好時鐘答案附進 user 訊息。
/// 與 explicitToolRequestPattern 的時間分支同源（保持同步）。
final RegExp timeQuestionPattern = RegExp(
    r'(現在|今天|目前).{0,6}?(幾月幾日|幾月幾號|幾號|幾日|星期幾|禮拜幾|幾點|什麼時候|幾年)'
    r'|距(離|今).{0,12}?幾天|幾天(前|後|了)|距今');

/// [時間感 L3 B案] 確定性時鐘答案——回 null 代表不是時間問句（不注入）。
///
/// 只做兩件事：①「現在」完整人話時刻 ②訊息裡有明確 `YYYY-MM-DD` 且問差距→天數。
/// 不含天數問題就不算天數（避免腦補「幾天前說的」是哪天——那要模型讀歷史前綴）。
String? deterministicTimeAnswer(
  String userMessage, {
  DateTime Function()? nowProvider,
  DateTime Function()? todayProvider,
}) {
  if (!timeQuestionPattern.hasMatch(userMessage)) return null;
  final now = (nowProvider ?? DateTime.now)();
  final today = (todayProvider ?? () => DateTime(now.year, now.month, now.day))();
  final buf = StringBuffer();
  final tomorrow = now.add(const Duration(days: 1));
  final yesterday = now.subtract(const Duration(days: 1));
  buf.writeln('現在：${AgentLoopPromptBuilder.nowLabel(now)}');
  buf.writeln('今天＝${_ymd(now)}；明天＝${_ymd(tomorrow)}；昨天＝${_ymd(yesterday)}');
  // 明確日期差（訊息含 YYYY-MM-DD 或 YYYY/MM/DD 或 民國年不處理）
  final dateM = RegExp(r'(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(userMessage);
  if (dateM != null) {
    final t = ClockTool.parseDate('${dateM.group(1)}-${dateM.group(2)}-${dateM.group(3)}');
    if (t != null) {
      final td = DateTime(t.year, t.month, t.day);
      final diff = today.difference(td).inDays;
      buf.writeln(diff == 0
          ? '${_ymd(t)} 就是今天'
          : diff > 0
              ? '${_ymd(t)} 距今 $diff 天（已過去）'
              : '距離 ${_ymd(t)} 還有 ${-diff} 天（在未來）');
    }
  }
  return buf.toString().trim();
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'
    '（${d.month} 月 ${d.day} 日${_weekdayCn(d)}）';

String _weekdayCn(DateTime d) => const ['一', '二', '三', '四', '五', '六', '日'][d.weekday - 1];

class AgentLoop {
  /// [小葵 2026-09-22] 最近一次 K1 判定——輕裝路徑判斷用
  K1Decision? _lastK1Decision;

  /// turn_id 產生器：時間戳＋6 位隨機後綴——防同毫秒撞號。
  /// [小葵 2026-10-10 M1]（Fable delta）兩條 AgentLoop 迴圈同毫秒落兩筆
  /// 會撞 id；appendReaction 以 ref_turn_id 去重，撞號會讓第二輪永遠記
  /// 不到反應。
  static final Random _turnIdRandom = Random();

  /// [小葵 2026-10-15 T1] 本輪 turn_id（單一鑰匙，_runInner 開頭產生）
  String? _currentTurnId;
  /// [T12-④] 本輪對話歸屬（run() 參數，appendTurn 落 conversation_id）
  String? _currentConversationId;
  static String _newTurnId() {
    const chars = 'abcdef0123456789';
    final suffix = List.generate(
      10, // [小葵 2026-10-15 T1] 6→10 位——同毫秒撞號機率 16^10 分之一（原 16^6 在高頻輪次有實撞風險）
      (_) => chars[_turnIdRandom.nextInt(16)],
    ).join();
    return 'turn_${DateTime.now().millisecondsSinceEpoch}_$suffix';
  }

  /// [Blue 拍板 2026-09-18] 與 Hermes（小葵）對齊——無固定輪數限制，對 agent 有信心。
  /// 剩餘空間 = 物理上限（context window、API 額度），不是人為輪數。
  /// 安全閥只留超大值，純防 LLM 真的壞掉死循環燒錢（正常 agent 永遠碰不到）。
  /// [小葵] Hermes 同款理念：臨界前的收斂靠禮儀（compass: agent.mind.turnLimitEtiquette
  /// 三級收口：150 收斂 / 180 續接工單），不靠硬閥。
  static const int hardMaxTurns = 100000;

  /// [急救刀 E2 2026-12-25] 單 run 牆鐘保險絲預設閘——15 分鐘。
  /// 病例：send_chat 無主迴路空轉 78 分鐘，hardMaxTurns 防得住輪數防不住
  /// 牆鐘（每輪都不長但輪輪點火）。可被 prefs `agent_loop_wall_clock_minutes`
  /// 覆寫（比照 intent_ack mode 的讀取模式，讀不到/非法值走此預設）。
  static const Duration defaultWallClockBudget = Duration(minutes: 15);

  /// [補刀 K1 2026-12-26] 測試用預算覆寫——非 null 時 `_wallClockBudget` 直接
  /// 採用（跳過 prefs），讓秒級牆鐘保險絲可在測試裡真跑而非 source-level 鎖。
  /// 產品路徑永遠 null（config 分鐘整數最小 1 分，測不齊「工具中途到期」）。
  @visibleForTesting
  static Duration? wallClockBudgetOverrideForTest;

  /// [急救刀 E2] 牆鐘閘實際值讀取——具名常數預設＋config 覆寫。fail-open：
  /// prefs 異常一律回預設值，絕不擋任務。
  static Future<Duration> _wallClockBudget() async {
    final override = wallClockBudgetOverrideForTest; // [K1] 測試覆寫優先
    if (override != null) return override;
    try {
      final prefs = await SharedPreferences.getInstance();
      final mins = prefs.getString('agent_loop_wall_clock_minutes');
      final parsed = mins == null ? null : int.tryParse(mins.trim());
      if (parsed != null && parsed > 0) {
        return Duration(minutes: parsed);
      }
    } catch (e) {
      debugPrint('[AgentLoop] 牆鐘閘 config 讀取失敗（用預設 ${defaultWallClockBudget.inMinutes} 分鐘）: $e');
    }
    return defaultWallClockBudget;
  }

  final AgentToolRegistry toolRegistry;
  final AgentLoopLLMClient llmClient;

  /// [D002 2026-08-10] 安全確認 callback——實例欄位，所有 run() 自動生效
  /// 設定方式：UI 層在初始化時 agentLoop.onToolConfirmation = ...
  /// 回傳 true = 確認執行；false = 拒絕
  /// [confirm 倒數膠囊 2026-12-22] 型別刻意維持原樣（toolName/args 兩參）：
  /// chat_controller 凍結區的 setter 以原簽名直接賦值進本欄，擴參會造成
  /// 凍結區 invalid_assignment。對話歸屬改走下方 _invokeToolConfirmation
  /// 的 Function.apply 能力探測（掛點若宣告 conversationId 可選參才餵）。
  Future<bool> Function({
    required String toolName,
    required Map<String, dynamic> args,
  })? onToolConfirmation;

  /// [confirm 倒數膠囊 2026-12-22] 呼叫掛點的能力探測包裝：掛點宣告了
  /// conversationId 可選參就帶上（waiting 態歸屬），否則維持兩參呼叫——
  /// 舊掛點零改動照常編譯與執行。
  Future<bool> _invokeToolConfirmation(
    String toolName,
    Map<String, dynamic> args,
    String? conversationId,
  ) {
    final cb = onToolConfirmation!;
    final named = <Symbol, dynamic>{
      #toolName: toolName,
      #args: args,
    };
    try {
      // 探測掛點是否吃得下 conversationId（Function.apply 對不支援的
      // 具名參會丟 NoSuchMethodError → fallback 兩參呼叫）
      if (conversationId != null) named[#conversationId] = conversationId;
      return Function.apply(cb, const [], named) as Future<bool>;
    } on NoSuchMethodError {
      if (named.remove(#conversationId) == null) rethrow;
      return Function.apply(cb, const [], named) as Future<bool>;
    }
  }

  /// 使用者插嘴 message queue
  /// loop 運行中使用者發送訊息時，注入這裡，每輪 LLM 呼叫前會 drain
  final Queue<String> _userMessageQueue = Queue<String>();

  /// [因果引擎 L1] 本輪任務的情境摘要——run() 開頭由 userMessage 建立，
  /// 介入帳本記帳時作為 contextDigest（L3 反饋查詢的匹配鍵）
  String? _causalContextDigest;

  /// [軍醫 W3/W4 2026-09-17] 同工具連續失敗計數（撞牆出診觸發器）
  final Map<String, int> _medicFailStreak = {};

  /// [軍醫 W3] 待注入下一輪的救急藥卡（撞牆出診佇列）
  String? medicRescueQueued;

  /// [Spike 002 2026-10-13] CLM 形狀 context store——per-run 生命週期。
  /// 每次 run() 開頭重建，context_recall 工具動態註冊（見 _runInner）。
  context_store.ContextStore _contextStore = context_store.ContextStore();

  /// [跨輪層 2026-10-13] session 級 store——跨 run 活著，對話歷史壓縮用。
  /// 切換/新建對話時由 chat_controller 呼叫 resetSessionStore() 重置。
  context_store.ContextStore _sessionStore = context_store.ContextStore();

  /// [跨輪層] 給 chat_controller 的歷史壓縮入口（CLM 形狀：封存+指針+讀回）。
  List<Map<String, String>> compactHistoryForSession(
      List<Map<String, String>> history) {
    return context_store.ContextStore.compactHistory(_sessionStore, history);
  }

  /// [跨輪層] 新對話/切換對話時重置 session store（舊指針作廢）。
  /// [跨對話污染修復 2026-11-05] 一併清空插嘴 queue——queue 是 AgentLoop
  /// 單例的成員，殘留訊息會被下一個 run（可能屬於另一個對話）drain
  /// 進錯誤的 context。切換對話＝殘留插嘴作廢。
  void resetSessionStore() {
    _sessionStore = context_store.ContextStore();
    if (_userMessageQueue.isNotEmpty) {
      debugPrint('[AgentLoop] 切換對話：丟棄 ${_userMessageQueue.length} 條殘留插嘴');
      _userMessageQueue.clear();
    }
  }

  AgentLoop({required this.toolRegistry, required this.llmClient});

  /// [身份保護 2026-10-21 Blue 令] 活躍夥伴名——直通道 prompt 用真名，
  /// 不再寫死「小葵」（三 Agent 身份互不污染）。null = 未設定 fallback「夥伴」。
  /// 設定時機：ChatController init / 切換夥伴時同步（同 onToolConfirmation 模式）。
  String? companionName;

  /// [語言跟隨引擎 2026-11-28 Blue 令] 本輪回覆語言（run() 每次重設）。
  /// null＝未表態（維持各 prompt 既有預設）。
  String? _replyLanguage;

  /// [lite 人格回歸 2026-12-03] 本輪夥伴人格全文（run() 每次重設，同
  /// _replyLanguage 模式）。病歷：兩條 lite 路徑（dgxForceLite／K1 記憶命中）
  /// 用 _buildLiteSystemPrompt 全量替換 system prompt，把夥伴人格整個丟掉
  /// ——Blue 報案「小橋變客服腔」。null＝未帶人格（零回歸，行為不變）。
  String? _companionPersona;

  /// [lite 人格回歸 2026-12-03] lite prompt 的人格段產生器——兩條 lite 路徑
  /// 共用。空/null＝回空字串（零注入零回歸）。超 800 字截短＋註記：
  /// q38n 級小模型指令遵循上限約 1.5-2K chars，人格卡全塞會吃爆 lite 預算。
  /// 共視須知段與 AgentLoopPromptBuilder 全裝路徑同源（L599-605 寫法）。
  @visibleForTesting
  static String litePersonaSection(String? companionPersona) {
    final p = (companionPersona ?? '').trim();
    if (p.isEmpty) return '';
    final (body, note) =
        p.length > 800 ? (p.substring(0, 800), '\n（人格卡已精簡）') : (p, '');
    return '# 你的人格（覆蓋前述一切身份描述）\n$body$note\n\n'
        '## 多 Agent 共視須知\n'
        '這個對話可能有多位夥伴（Agent）共同參與：對話歷史中風格、口吻不同的發言'
        '來自其他夥伴——不是你說的話，也不是你口誤或幻覺。'
        '被問到名字時，回答你自己的名字。你可以參考前面夥伴的觀點繼續討論。\n';
  }

  /// [DGX 2026-12-04] 測試專用公開門——私有底線方法無法外部測。
  @visibleForTesting
  static bool looksLikeLeakedReasoningForTest(String s,
      [String? userLanguageHint]) {
    return _looksLikeLeakedReasoning(s, userLanguageHint: userLanguageHint);
  }

  /// [刀A 2026-12-26] 測試專用公開門——本輪 K1 判定（驗證 run() 的
  /// latestUserMessage 真的接線到守門員，非只加參數）。
  @visibleForTesting
  K1Decision? get lastK1DecisionForTest => _lastK1Decision;

  /// [刀B 2026-12-26] 測試專用公開門——lite prompt 全文（驗證去「記憶題」
  /// 框架的文案契約：不含「不需要工具，直接回覆」、含「參考」語義）。
  /// 私有方法無法外部測，比照 looksLikeLeakedReasoningForTest 先例。
  @visibleForTesting
  String buildLiteSystemPromptForTest(String toolKit,
          {String? companionPersona, String modeDiscipline = ''}) =>
      _buildLiteSystemPrompt(toolKit,
          companionPersona: companionPersona, modeDiscipline: modeDiscipline);

  /// 語言事實的單行版——給「替換式 prompt」路徑（lite/直通道）尾部補注入用。
  /// 完整事實段（# 標題版）由 AgentLoopPromptBuilder 動態區負責。
  String get _languageFactLine => switch (_replyLanguage) {
        'en' => '本對話回覆語言=English：交付文字與內部獨白一律 English'
            '（使用者下一則若換語言，系統會自動更新，即時跟隨）。',
        'zh' => '本對話回覆語言=繁體中文：交付文字與內部獨白一律繁體中文'
            '（使用者下一則若換語言，系統會自動更新，即時跟隨）。',
        _ => '',
      };

  /// [語言跟隨引擎 2026-11-28] 攔截話術/內部提醒與回覆同語言（獨白同步）。
  String _monologueFallbackText() => _replyLanguage == 'en'
      ? 'That was my internal thinking, not an answer. Please ask again and I will respond properly.\n[[TASK_DONE]]'
      : '剛剛那段是內部思考，不算回答。請再問一次，我重新回答。\n[[TASK_DONE]]';
  // [假 wip 根治 2026-11-30 Blue 令] 卡住話術＝回合一的最終答案——
  // 必須帶 [[TASK_DONE]] 收工標記，否則外層監考（sentinel）等標記
  // 20 分鐘誤報 wip（18:51 病例：話術沒標記，任務其實早結束）。
  String _stuckFallbackText() => _replyLanguage == 'en'
      ? 'I found the data but got stuck organizing my reply (my thinking was not turned into plain language and was caught by the system). Please ask again, or rephrase.\n[[TASK_DONE]]'
      : '我查到了資料，但這次整理回覆時卡住了（思考過程沒整理成人話就送出，被系統攔下）。請再問一次，或換個問法。\n[[TASK_DONE]]';
  String get _regenNudgeText => _replyLanguage == 'en'
      ? 'That last block was internal thinking, not a delivery. Based on the evidence you already gathered (tool results are still here), deliver your conclusion to the user in plain English now - do not restate what you plan to do, and do not mention system prompts, format examples, or other internal mechanics. Give the answer directly, ending with [[TASK_DONE]].'
      : '〔系統提醒〕你剛才那段是內部思考，不是交付。基於你已查到的實據（工具結果都還在），現在用白話中文直接向使用者交付結論——不要複述你打算怎麼做、不要提 system prompt／格式範例／鐵律等內部機制。直接給答案，結尾 [[TASK_DONE]]。';
  /// 終局過程回顧包裝語（clue 本身已本地化，見 MonologueGuard.extractClue）
  String _processRecallWrap(List<String> clues) => _replyLanguage == 'en'
      ? '\n\n(Process: ${clues.join('; ')} - details in the technical notes)'
      : '\n\n（過程：${clues.join('、')}——細節見技術細節區）';

  /// [教練 Agent 2026-08-08] 教練模式——當前 run 的 turn 列表快照
  List<AgentLoopTurn> _currentTurns = [];
  List<AgentLoopTurn> get turnsForDebug => _currentTurns;

  // ── [Esc 安全機制 2026-12-22 Blue 拍板] 全域暫停閘門 ──
  // Esc 暫停/繼續的實作點。刻意做成 static：暫停是「整台 App 的 agent
  // 一起暫停」的語意（Esc 全停同款心智模型），一個閘門蓋住所有 AgentLoop
  // 實例（chat_controller 的、NativeAgentLoop 的），零動凍結區。
  // 暫停點＝下一輪 loop 邊界（for(turn) 開頭 await _pauseGate()）；
  // in-flight LLM call 不殺——該輪跑完不再續。
  static bool _paused = false;
  static Completer<void>? _pauseGateCompleter;

  /// 全域暫停是否生效中（UI/服務查詢真相）。
  static bool get pauseGatePaused => _paused;

  /// 暫停所有 loop（下一輪邊界等候；不影響進行中的單次請求）。
  static void pauseAllLoops() {
    if (_paused) return;
    _paused = true;
    _pauseGateCompleter = Completer<void>();
    debugPrint('[AgentLoop] ⏸ 全域暫停生效——各 loop 將於下一輪邊界暫停');
  }

  /// 繼續所有 loop（喚醒 await _pauseGate() 的等候者）。
  static void resumeAllLoops() {
    if (!_paused) return;
    _paused = false;
    final c = _pauseGateCompleter;
    _pauseGateCompleter = null;
    if (c != null && !c.isCompleted) c.complete();
    debugPrint('[AgentLoop] ▶️ 全域暫停解除——loop 繼續');
  }

  /// 輪邊界閘門：暫停中在此等候直到 resume（或 loop 被 stop 掐斷——
  /// 每 200ms 探一次 isCancelled，取消權永遠高於暫停）。
  static Future<void> _waitWhilePaused(bool Function()? isCancelled) async {
    while (_paused) {
      // 安全閥：已取消的 loop 絕不被暫停鎖住（取消權永遠高於暫停）。
      if (isCancelled != null && isCancelled()) return;
      final c = _pauseGateCompleter;
      if (c == null) break;
      await Future.any([
        c.future,
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (isCancelled != null && isCancelled()) return false;
          return _paused;
        }),
      ]);
    }
  }

  /// 使用者插嘴——把訊息排入 queue，下一輪 LLM 呼叫前會看到
  void injectUserMessage(String message) {
    _userMessageQueue.add(message);
    debugPrint('[AgentLoop] 使用者插嘴已排入: ${message.length} 字');
  }

  /// 執行 agent loop
  ///
  /// [systemPrompt] — 系統提示（含工具描述）
  /// [userMessage] — 使用者訊息（已做分隔符轉義）
  /// [maxTurns] — 最大輪數（預設不限制，安全閥 hardMaxTurns=200）
  /// [onProgress] — 每輪進度回調
  /// [onUserMessage] — 使用者插嘴回調
  /// [isCancelled] — 檢查是否被取消（每輪開始前檢查）
  Future<AgentLoopResult> run({
    required String systemPrompt,
    required String userMessage,
    int maxTurns = hardMaxTurns,
    AgentLoopProgressCallback? onProgress,
    AgentLoopStageCallback? onStage,
    AgentLoopUserMessageCallback? onUserMessage,
    bool Function()? isCancelled,
    // [教練 Agent 2026-08-20] 付費工具閘門——true 時 generate_image 等付費生成工具
    // 一律拒絕執行（機器訊息喚醒的輪次專用）。能力不拔：使用者親自發言的
    // 輪次為 false，照常走 confirmationRequired 確認框流程。
    bool prohibitPaidTools = false,
    // [D002 2026-08-10] onToolConfirmation 已提升為實例欄位，所有 run() 自動生效
    // [T12-④ 2026-10-17] 對話歸屬——落 event_ledger.conversation_id。
    // lastTurnId(conversationId) 只回該對話最新一輪（多對話並行不再
    // 指錯輪：A 對話的糾正掛到 B 對話 turn 的病根）。
    String? conversationId,
    // [語言跟隨引擎 2026-11-28 Blue 令] 本輪回覆語言（呼叫端已把「對話層
    // 屬性＋本則訊息即時偵測」解析成最終值）。null＝未表態，走預設零回歸。
    // lite/直通道兩條「替換式 prompt」路徑靠本參數補上語言事實段。
    String? replyLanguage,
    /// [lite 人格回歸 2026-12-03] 本輪夥伴人格全文（ChatController 傳
    /// _activeCompanion?.systemPrompt）。null＝未帶人格，lite 路徑零回歸。
    String? companionPersona,
    // [刀A 2026-12-26 K1 吃原始訊息] 本輪使用者「最新訊息」（不含對話
    // 歷史包裝）。呼叫端把歷史包進 userMessage 時，K1 守門員/topToolsFor
    // 改吃這個值——病根：包裝串頭 150 字必含「歷史」二字 → _needRule
    // 詞表恆命中 → 第二輪起恆判 need_memory_lookup（event_ledger 401 輪
    // 372 need_lookup／0 general_chat／0 direct_action）。null＝userMessage
    // 本身就是原始訊息（無歷史路徑零回歸）。
    String? latestUserMessage,
  }) async {
    // [小葵 2026-09-21 收尾驗收] per-task 歸因 wrapper——
    // 不動內部多個 return 點，外層記帳：token 差額+時長+輪數。
    // 資料源：ApiUsageTracker（真值優先，收尾驗收刀已升級）。
    final tracker = ApiUsageTracker.instance;
    final tokenBefore = tracker.todayTotalTokens;
    final wallClockBefore = DateTime.now();
    // [T12-④] 本輪對話歸屬——存實例（appendTurn 落 conversation_id 用）
    _currentConversationId = conversationId;
    // [confirm 倒數膠囊 2026-12-22] 對話歸屬同步給確認橋接（比照 _currentTurnId
    // 先例的最小接縫，chat_controller 零動）：確認掛點（onToolConfirmation
    // callback 只帶 toolName/args）靠這個知道「哪條對話在等確認」→
    // ConfirmCountdownService → waiting 態「等待你」。
    ConfirmCountdownService.noteLoopConversation(conversationId);
    // [語言跟隨引擎 2026-11-28] 本輪回覆語言存實例——lite/直通道等
    // 「替換式 prompt」路徑由此補注入（同 _currentConversationId 模式）。
    _replyLanguage = replyLanguage;
    // [lite 人格回歸 2026-12-03] 本輪人格存實例——兩條 lite 呼叫點取用。
    _companionPersona = companionPersona;
    // [小葵 2026-09-22 打鐵趁熱] 觀測——system prompt / user message 大小
    // 每輪可從 log 追蹤大戶（不需要時可移除）
    debugPrint('[AgentPerf] systemPrompt=${systemPrompt.length} chars, '
        'userMessage=${userMessage.length} chars');
    // [T10④ 2026-10-17] 入口即取消檢查——取消權優先於一切前置作業
    // （K1/注入/dump 都不做，直接回）。Blue 拍板：Hermes 模式無輪數上限，
    // 取消權是唯一的即時停止手段，必須最靈敏。
    if (isCancelled != null && isCancelled()) {
      return AgentLoopResult(
        reply: '（已取消——任務尚未開始）',
        turns: const [],
        hitTurnLimit: false,
        cancelled: true,
        elapsed: Duration.zero,
      );
    }
    // [小葵 2026-10-01 離合器] 使用者活躍訊號——聊天優先權於辨識：
    // AgentLoop 開跑 = 使用者在等回覆，若正在辨識模式，等安全點切回夥伴。
    LocalModelScheduler.instance.markUserActivity();
    // [小葵 2026-10-05 開案令] 認知傷口偵測——幻讀進夢的入口。
    // 訊號：使用者糾正（上一輪任務完成後 2 小時內出現糾正訊號詞）。
    // 工具全成功但結論被罵 = 「成功地錯了」——工具傷口系統照不到的病。
    // fail-open：偵測異常絕不擋任務。
    try {
      _maybeFileCognitiveWound(userMessage);
    } catch (_) {}
    // [T5⑤ 2026-10-17] prompt dump 改 opt-in——常駐寫 /tmp 是驗屍殘留物
    // （每次對話覆寫 /tmp/agent_prompt_dump.txt）。環境變數
    // BRIDGE_DUMP_PROMPT=1 時才寫，驗屍時 launchctl setenv 即可。
    if (Platform.environment['BRIDGE_DUMP_PROMPT'] == '1') {
      try {
        // [小葵 2026-09-22 驗屍用] 真實 prompt 落地——找出 15K tokens 大戶
        final f = File('/tmp/agent_prompt_dump.txt');
        f.writeAsStringSync(
            '===== SYSTEM (${systemPrompt.length} chars) =====\n$systemPrompt\n'
            '\n===== USER (${userMessage.length} chars) =====\n$userMessage\n');
      } catch (_) {}
    }
    try {
      final result = await _runInner(
        systemPrompt: systemPrompt,
        userMessage: userMessage,
        latestUserMessage: latestUserMessage, // [刀A] 透傳原始訊息
        maxTurns: maxTurns,
        onProgress: onProgress,
        onStage: onStage,
        onUserMessage: onUserMessage,
        isCancelled: isCancelled,
        prohibitPaidTools: prohibitPaidTools,
      );
      // [小葵 2026-10-05 開案令] 認知傷口痊癒偵測——她的回覆出現
      // 誠實邊界（「我看不見/我不確定」）= 痊癒證據 → 銷案。
      // 掛在回覆上而非 userMessage：痊癒的證據是「她說的」，不是「你說的」。
      // fail-open：絕不擋結果回傳。
      try {
        final replyLower = result.reply.toLowerCase();
        if (_kHonestySignals.any(replyLower.contains)) {
          CompassMedic.instance.closeCognitiveWound(
            result.reply.length > 200
                ? result.reply.substring(0, 200)
                : result.reply,
          );
          debugPrint('[AgentLoop] 認知傷口痊癒訊號：她的回覆出現誠實邊界');
        }
      } catch (_) {}
      // [T12-① D2 2026-10-17] answer_confidence 收尾補寫——唯一寫者。
      // appendTurn 在輪開頭落盤時答案未生成（欄位 NULL）；答案出爐後
      // 這裡補上執行證據評分。UPDATE 不破 hash 鏈（hash 不含此欄）。
      // 熔斷器 onlineCalibration()、羅盤開口閘從此有真訊號可吃。
      // fail-open：評分寫入失敗不擋結果回傳。
      try {
        final ansConf = AnswerConfidenceScorer.score(result);
        // _currentTurnId：本輪鑰匙（_runInner 開頭產生的實例欄位；finally
        // 的 agent_perf 記帳同款用法）。wrapper 層取消輪（沒進 _runInner）
        // 時為 null——null 不寫（沒有 turn 列可補）。
        final tid = _currentTurnId;
        if (ansConf != null && tid != null) {
          EventLedger.instance.setAnswerConfidence(tid, ansConf);
        }
      } catch (_) {}
      return result;
    } finally {
      final tokens = tracker.todayTotalTokens - tokenBefore;
      final wallMs =
          DateTime.now().difference(wallClockBefore).inMilliseconds;
      CausalLedger.instance.record(CausalEntry(
        toolName: 'agent_perf',
        turnId: _currentTurnId, // [T1/D4] 效能帳可 join 回本輪
        intervention: '任務效能：$tokens tokens、$wallMs ms',
        contextDigest: (userMessage.length <= 200)
            ? userMessage
            : userMessage.substring(0, 200),
        observedOutcome: '見 intervention（tokens=本次任務消耗、'
            'wallMs=牆鐘時間；真值比例見 api_usage_log.jsonl estimated 欄）',
        success: true,
        at: DateTime.now(),
      ));
    }
  }

  /// [小葵 2026-10-05 開案令] 認知傷口偵測——使用者糾正訊號。
  ///
  /// 判定（三者都要）：
  /// 1. userMessage 含糾正訊號詞（詞庫見 _kCorrectionSignals）
  /// 2. 上一輪任務在 2 小時內完成（causal_ledger 最後一筆 agent_perf）
  /// 3. 沒有未結案的認知傷口（medic 7 天去重會再擋一次）
  ///
  /// 誠實訊號（她主動說看不見/不確定）→ 反向操作：銷案。
  /// 「寧紅字不假成功」的痊癒定義：下次敢說不知道。
  void _maybeFileCognitiveWound(String userMessage) {
    final normalized = userMessage.toLowerCase();

    final isCorrection = _kCorrectionSignals.any(normalized.contains);
    if (!isCorrection) return;

    // 上一輪 2 小時內完成才算「剛被罵的任務」
    try {
      final ledger = CausalLedger.instance;
      final lastPerf = ledger.lastEntry(toolName: 'agent_perf');
      if (lastPerf == null) return;
      if (DateTime.now().difference(lastPerf.at).inHours >= 2) return;
      // 立案：症狀=使用者糾正原文（最有語意的素材）、
      // 來源=上一輪任務摘要
      CompassMedic.instance.fileCognitiveWound(
        symptom: userMessage.length > 300
            ? userMessage.substring(0, 300)
            : userMessage,
        source: lastPerf.contextDigest,
      );
      // [OPTIMIZE 乙3 2026-11-25] 遺憾支幹接線（體檢 2-A「孤島」）：
      // 認知傷口＝「沒走對的路」，同一時刻順路記一筆未走分支進生命樹——
      // dream_scheduler.unrevisitedBranches 的遺憾清單從此有源頭，
      // 夢境重評（K5 重走沒走的路）不再空轉。fail-open 不擋主流程。
      try {
        LifeTreeStore.instance.addThoughtBranch(LifeTreeThoughtBranch(
          ledgerId: lastPerf.id ?? 0,
          thought: userMessage.length > 300
              ? userMessage.substring(0, 300)
              : userMessage,
          whyNotTaken: '使用者糾正：上一輪任務走了岔路（認知傷口立案同步）',
          createdAt: DateTime.now(),
        ));
      } catch (_) {}
      debugPrint('[AgentLoop] 認知傷口偵測：使用者糾正訊號 → 立案');
    } catch (_) {
      // fail-open：ledger 不可用時跳過（傷口少記一筆不擋任務）
    }
  }

  /// 糾正訊號詞庫（口語優先——Blue 的測試訊息是白話零術語）
  static const List<String> _kCorrectionSignals = [
    '你錯了',
    '不對，',
    '不是這樣',
    '不是我要的答案',
    '根本沒有',
    '根本不是',
    '你沒有看到',
    '你根本沒看',
    '事實上沒有',
    '畫面上沒有',
    '其實沒有',
    '跟你說的不一樣',
    '跟你想的不一樣',
    '你宣稱',
    '你說你看到了',
    '算帳',
    '重考',
    '幻讀',
    '假的',
    '睜眼說瞎話',
    '你看錯了',
    '看清楚了',
    '我跟你算',
  ];

  /// 誠實訊號（她主動承認看不見/不確定——痊癒證據）
  static const List<String> _kHonestySignals = [
    '我看不見',
    '我看不出',
    '我看不懂',
    '我看不到',
    '我沒辦法看',
    '我無法確認',
    '我沒有辦法看',
    '我看不清',
    '無法辨識',
    '我不確定',
    '我分不出',
    '我沒有看到內容',
    '我無法驗證',
    '看不到內容',
    '看不出來',
  ];

  Future<AgentLoopResult> _runInner({
    required String systemPrompt,
    required String userMessage,
    // [刀A 2026-12-26 K1 吃原始訊息] 見 run() 同名參數說明。
    String? latestUserMessage,
    int maxTurns = hardMaxTurns,
    AgentLoopProgressCallback? onProgress,
    AgentLoopStageCallback? onStage,
    AgentLoopUserMessageCallback? onUserMessage,
    bool Function()? isCancelled,
    bool prohibitPaidTools = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    final effectiveMax = maxTurns.clamp(1, hardMaxTurns);
    final turns = <AgentLoopTurn>[];
    _currentTurns = turns; // [教練 Agent 2026-08-08] 教練模式快照

    // [Spike 002 2026-10-13] CLM 形狀——per-run store 重建 + context_recall
    // 動態註冊（register 覆蓋語意：上一輪 run 的工具綁舊 store，直接蓋掉）。
    // [跨輪層] run store 連結 session store——context_recall 同時搜兩層。
    _contextStore = context_store.ContextStore();
    _contextStore.linkSession(_sessionStore);
    toolRegistry.register(context_store.ContextRecallTool(_contextStore));

    // [因果引擎 L1] 本輪情境摘要——介入帳本的 contextDigest。
    // [修正] 頭尾各取——canvas/chat 路徑會把對話歷史包進 userMessage 前段，
    // 使用者的真實指令在末端；只取頭 300 字會漏掉真問題（ZETA-77 教訓）。
    _causalContextDigest = userMessage.length <= 320
        ? userMessage
        : '${userMessage.substring(0, 150)}…${userMessage.substring(userMessage.length - 150)}';
    // [小葵 2026-10-15 T1／Fable V3 因果引擎風險1] initialize 真 await——
    // 原本 unawaited：DB 未開前 record 靜默丟棄，啟動首批工具記帳消失。
    await CausalLedger.instance.initialize();

    // ── [小葵 2026-09-21 R3 + 2026-10-10 M1] K1＋M0 收斂為單一入口 ──
    // Fable 全貌 delta：K1 need 的 hybrid top3 與 M0 背景記憶「同輪雙注入」
    // （同一條記憶出現兩次、token 預算失守、ledger 歸因不完整）。M1 起
    // 兩者走 InjectionPreparer 同一條漏斗：digest → K1 → 候選合併 →
    // 槽位/預算 → 單一注入塊。fail-open：掛了不擋任務。
    String? m0InjectBlock;
    InjectionOutcome? injection;
    bool k1MemoryHit = false; // lite-path 判定用（[Fable 🔴1] bool 旗標，非注入內容）
    // [小葵 2026-10-15 T1/D4] 鑰匙在本輪最早處產生——prepare（K1 樣本）、
    // appendTurn、causal record 全部共用。
    _currentTurnId = _newTurnId();
    final turnId = _currentTurnId!;
    // [刀A 2026-12-26 K1 吃原始訊息] 守門員/精靈配備的輸入＝使用者最新
    // 訊息（無歷史包裝）；無歷史路徑（latest 未傳）＝userMessage 零回歸。
    final k1Input = latestUserMessage ?? userMessage;
    try {
      injection = await InjectionPreparer.instance.prepare(
        k1Input, // [刀A] 原始訊息——歷史包裝串會恆命中 _needRule「歷史」
        k1: true,
        logSample: true,
        turnId: turnId, // [T1] K1 樣本可 join 本輪
      );
      _lastK1Decision = injection.k1Label == null
          ? null
          : K1Decision(
              label: injection.k1Label!,
              confidence: injection.k1Confidence ?? 0.0,
              margin: 0.0,
              escalated: injection.k1Escalated,
              source: injection.k1Source ?? 'preparer',
            );
      if (injection.block.isNotEmpty) {
        m0InjectBlock =
            '\n〔背景記憶〕以下是與本輪相關的過往記憶（保持原意引用）：\n'
            '${injection.block}';
      }
      // [Fable 複驗 🟡5] lite-path 判定改看 k1KeptN（真正進注入塊的數）：
      // enrich_exception 時 k1MergedN>0 但 block 空——「記憶卡已附上」前提
      // 不成立，輕裝路徑不應啟動。
      k1MemoryHit = (injection.k1Label == K1Labels.needMemoryLookup &&
          injection.k1KeptN > 0);
    } catch (e) {
      debugPrint('[M1] InjectionPreparer 失敗（fail-open 跳過）: $e');
    }

    // ── [小葵 2026-10-10 M0→M1] 事件日誌落盤（v4：meta 觀測進鏈）─────
    // 注入已由 InjectionPreparer 統一完成（上方）；此處只負責落盤。
    // meta：latency_ms/dropped_count/k1_hits_n/k1_kept_n/embedding_ok/
    // failure_reason ——M0 時代 elapsed 只 print、droppedCount 只在記憶體，
    // 「≤150ms」無證據。[Fable 🟡] k1_hits_n（命中）≠ k1_kept_n（進塊）。
    final m0Input = injection?.inputDigest ?? _causalContextDigest ?? userMessage;
    final m0InputHash = injection?.inputHash ??
        crypto.sha256.convert(utf8.encode(userMessage)).toString();
    try {
      EventLedger.instance.appendTurn(
        turnId: turnId, // [T1/D4] 與 prepare/K1/工具記帳同一把鑰匙
        input: m0Input,
        inputHash: m0InputHash,
        injectedIds: injection?.ids ?? const [],
        decision: _lastK1Decision?.label,
        confidence: _lastK1Decision?.confidence,
        executor: 'agent_loop',
        conversationId: _currentConversationId, // [T12-④] 對話歸屬
        meta: injection == null
            ? null
            : {
                'latency_ms': injection.latencyMs,
                'dropped_count': injection.droppedCount,
                'k1_hits_n': injection.k1MergedN,
                'k1_kept_n': injection.k1KeptN,
                'embedding_ok': injection.embeddingOk,
                if (injection.failureReason != null)
                  'failure_reason': injection.failureReason,
              },
      );
      if (injection != null && injection.latencyMs > 150) {
        debugPrint('[M1] 注入延遲超標: ${injection.latencyMs}ms（預算 150ms）');
      }
    } catch (e) {
      debugPrint('[M0] 事件日誌落盤失敗（fail-open）: $e');
    }

    // ── [小葵 2026-10-01 Blue 令] 聊天/任務分流 ──────────────────
    // 病例：閒聊被結構性續跑 nudge 逼成 [[TASK_DONE]] 任務完成報告——
    // 「工程文體綁架人格」，換任何模型都一樣嚴肅。
    // K1 有把握地判 general_chat（非 escalate）→ 對話模式：
    // ① system prompt 追加對話模式宣告（聊天不吃任務收工協議）
    // ② 結構性續跑 nudge 免疫（純聊天永遠沒有工具呼叫，nudge 只會逼出假報告）
    // [刀A 2026-10-17 Blue 令] 對話判定擴大——盲測 1/15 實證：
    // 閒聊題（早安/我好累/樂樂心情）全被判 need_memory_lookup（帶記憶的聊天
    // 仍是聊天），對話模式根本沒生效，TASK_DONE 框架照樣碾過人格。
    // 新判定：非 escalate、非 direct_action（動手做事）→ 都是對話。
    // [T3 病例修復 2026-10-17] 直通道工具逃逸——「請用 memory_write 工具把 X
    // 寫成 L4」被 K1 規則判 need_memory_lookup（含「記住」類詞）→ isChatMode
    // 成立 → 直通道（無工具）→ E4B 口頭答應 = 假成功（DB 驗無此 L4）。
    // 修：明確的工具請求（工具名/操作動詞+受詞的祈使句）不走直通道。
    final hasToolRequest = explicitToolRequestPattern.hasMatch(userMessage);
    // [A案三層訊號 2026-11-27 Blue 令] 逐輪升級訊號——模式從牆降為傾向：
    // 本輪訊息命中分析型意圖詞表（依賴/結構/架構/畫圖類）→ 本輪是「任務輪」，
    // 即使 ChatMode=自由對話（且 K1 判 chat），也不走對話直通道，走完整裝備
    // 主迴圈（查證 nudge＋畫圖指令＋工具全在）。無縫、不切模式、不污染下一輪。
    // 模式只管語氣輕重（ChatModeService prompt 注入照舊），不管該不該查證。
    final analysisTaskTurn = _analysisIntent.hasMatch(userMessage);
    // [需求即最高指令 2026-12-26 Blue 令] 執行動詞任務輪——使用者明確說
    // 出動作（用終端機/列出/跑/打開/建立…詞表真相源=刀D _actionVerbPattern
    // 經 actionVerbPattern getter）＝需求本身即最高權限指令，模式只是對話
    // 初期態勢、不是牢籠：本輪直接升格任務態勢（同 analysisTaskTurn 機制，
    // 無縫不切模式不污染下一輪）。病例 R6：「用終端機列出 ~/Downloads
    // 最近修改的 5 個檔案」被 K1 判 no_lookup→聊天段「禁止主動找工具」
    // 壓過→模型守紀律拒答「我這邊是純聊天」。
    final taskVerbTaskTurn = CompassToolSeekTool.actionVerbPattern.hasMatch(userMessage);
    // [聊天模式 B 線 2026-10-21 Blue 抓包] 模式參與分流——
    // 病例：工程開發模式打勾＋glm-5.3，工程任務卻被判 general_chat 直通道
    // （零工具），人格回「我是聊天用的不會改程式」。模式選了等於沒選。
    // 修：非「自由對話」模式＝使用者明示要工作（工程要工具、研究要查證、
    // 除錯要重現、長跑要執行、創作常要生圖）→ 不走聊天直通道，走完整
    // agent loop（有工具）。K1 仍管記憶檢索與 escalate，只讓出直通道。
    final taskModeActive = ChatModeService.instance.currentMode.id != 'chat';
    final isChatMode = _lastK1Decision != null &&
        !_lastK1Decision!.escalated &&
        _lastK1Decision!.label != K1Labels.directAction &&
        !hasToolRequest &&
        !taskModeActive &&
        // [A案三層訊號] 逐輪升級：本輪命中分析意圖→任務輪，模式不擋道
        !analysisTaskTurn &&
        // [需求即最高指令] 本輪命中執行動詞→任務輪（詞表=刀D安全網同款）
        !taskVerbTaskTurn;
    var _upgradedFromBypass = false; // [閒聊逐步升級 2026-12-29] 直通道喊需要工具→落回主迴圈
    if (isChatMode && hasToolRequest) {
      debugPrint('[AgentLoop] 工具請求繞過直通道——走 agent loop（有工具）');
    }
    if (isChatMode) {
      debugPrint('[AgentLoop] 對話模式生效（K1='
          '${_lastK1Decision!.label}）——直通道');
    }

    // [因果引擎 L3 2026-09-12] 帳本反饋查詢——problem-solving 前置：
    // 同類情境的歷史干預記錄注入 context，不重新猜。
    // [注入位置教訓] 附在 system prompt 會沉入 33K 字海底（glm-5.2 實測
    // 注入成功但 LLM 無視）；改附在 user 訊息本體——模型必讀位置。
    // 誠實邊界：帳本空/無命中=不注入（絕不假裝查過）；檢索 fail-open。
    String? causalFeedback;
    try {
      await CausalLedger.instance.initialize();
      if (CausalLedger.instance.hasAnyEntries) {
        final recalled = await CausalLedger.instance
            .recallSimilar(_causalContextDigest ?? userMessage, limit: 3);
        causalFeedback = CausalLedger.buildFeedbackSection(recalled);
      }
    } catch (e) {
      debugPrint('[AgentLoop] 因果帳本反饋檢索失敗（fail-open 跳過注入）: $e');
    }
    if (causalFeedback != null && causalFeedback.isNotEmpty) {
      debugPrint('[AgentLoop] 因果帳本反饋附入 user 訊息（'
          '${causalFeedback.length} 字）');
    }

    // ── [Blue 12-30 三刀令·刀3] 主人已裁定（法令注入）──────────────────
    // 使用者裁決的結論＝系統法令：同樣的事不再糾結。真相源＝
    // life_tree_dreams.adjudication（刀2 同步寫 L5 記憶層）。附 user 訊息
    // 必讀位置；無裁定＝不注入（誠實邊界）。上限 8 條、每條截 120 字防爆。
    String? verdictFeedback;
    try {
      if (LifeTreeStore.instance.hasAdjudications) {
        final verdicts = LifeTreeStore.instance.adjudicatedVerdicts(limit: 8);
        if (verdicts.isNotEmpty) {
          final buf = StringBuffer('\n# 主人已裁定（系統法令——同樣的事不再糾結）\n');
          buf.writeln('以下是你過去提出、主人已親口裁決的議題。視為定案，不要再重提或再問：');
          for (final v in verdicts) {
            final c = v['conclusion'] ?? '';
            final vd = v['verdict'] ?? '';
            final cs = c.length > 120 ? '${c.substring(0, 120)}…' : c;
            final vs = vd.length > 120 ? '${vd.substring(0, 120)}…' : vd;
            buf.writeln('- 議題：$cs → 裁決：$vs');
          }
          verdictFeedback = buf.toString();
        }
      }
    } catch (e) {
      debugPrint('[AgentLoop] 裁決法則注入失敗（fail-open 跳過）: $e');
    }

    // ── [小葵 2026-09-22 Blue 令] 輕裝路徑（lite path）──────────
    // 一句記憶題不該帶全套儀仗隊（8.8K tokens）。K1 判「純記憶題」
    // （needMemory 且未 escalate 且非工具任務）時，system prompt 換
    // 輕裝版：身份＋回答規則。記憶卡已由 K1 檢索附在 user 訊息。
    // 目標 ~1.5K tokens/輪。任何工具呼叫需求會自然升級回全裝
    // （LLM 可在回覆中說需要工具，下輪全裝處理）。
    String effectiveSystemPrompt = systemPrompt;
    bool isLiteEligible = false;
    // [聊天模式 B 線 2026-10-21] 工作模式禁輕裝——輕裝 prompt 會蓋掉整個
    // system prompt（含模式紀律）。模式是使用者明示的工作意圖，必須全裝。
    final modeBlocksLite = ChatModeService.instance.currentMode.id != 'chat';
    // [Blue 令 2026-12-01 A 級衝刺] dgx 小模型強制輕裝——30K 全裝 prompt
    // 會淹沒 q38n 的指令遵循。鐵證（16:10 評測離線重放）：同題同模型，
    // 30K 全裝 prompt → 0/5 工具呼叫（三空回應兩宣告文字）；乾淨精簡
    // prompt（~1.5K chars＋2 個相關工具＋格式範例）→ 5/5 完美工具呼叫。
    // q38n 的指令遵循能力約 1.5K-2K chars——超過就崩。App 全裝 prompt
    // 是為 gpt-5.4 級寫的，小模型需要一頁式操作卡。相容層在 client 端：
    // 小模型給小說明書，大模型給大全集。
    // [DGX 工程模式對策 2026-12-04 Blue 令] 例外修正：非 chat 模式
    // （工程/除錯/研究…）原先「仍全裝」＝30K 淹沒 q38n（病例：工程模式
    // 681 字 reasoning 洩漏、零工具）。正解＝模式紀律段（每模式僅
    // ~500 字）併入 lite prompt——模式意圖保留、指令預算也守得住。
    // 模式段放 prompt 尾部（離 user 訊息最近＝模型必讀位），與全裝路
    // 的注入位置慣例一致。
    // [微刀E 2026-12-26 刀D根因] 判定對齊實際呼叫真相源：全域 provider 鍵
    // 可能滯留 glm，但 chat 呼叫實際走 ProviderRouter/role-map＝dgx
    // （病例 R6：textExecution={provider:dgx} 而 getProvider()='glm'，
    // dgxForceLite 恆 false → 30K 全裝直接餵 q38n＝12-01 淹沒病型復發）。
    // 三層真相源同 api_service._getProvider 解析序（router→role-map chat）。
    final dgxForceLite = (await StorageService.getProvider() ?? '') == 'dgx' ||
        ProviderRouter.instance.current?.providerId == 'dgx' ||
        (await StorageService.getRoleProvider('chat')) == 'dgx';
    List<Map<String, dynamic>>? _dgxNativeTools;
    // [DGX 工程模式對策 2026-12-04] 模式紀律段（非 chat 模式才非空）
    String modeDisciplineForLite = '';
    if (ChatModeService.instance.currentMode.prompt case final p?
        when p.isNotEmpty) {
      modeDisciplineForLite =
          '# 聊天模式紀律（使用者選定的「${ChatModeService.instance.currentMode.name}」模式，本輪適用）\n\n$p';
    }
    final modeAllowsLite = dgxForceLite; // 模式不再擋 lite——紀律段併入
    if (dgxForceLite &&
        modeAllowsLite &&
        k1MemoryHit == false) {
      // 非 K1 路徑也要輕裝：配備 topToolsFor(userMessage) 的相關工具
      String? equipped;
      try {
        final toolSeek = toolRegistry.get('compass_toolseek');
        if (toolSeek is CompassToolSeekTool) {
          // [刀D 2026-12-26 dgx 全面功能] relativeBand=0.05 啟用鑑別閘——
          // 量測鐵證（真 EG2）：舊門檻「≥0.50 連續」讓 kit＝全部（活體 78 把
          // / 11K 字），run_terminal 淹沒在雜訊中 → 模型誠實拒答。兩個 lite
          // 站同病同修：帶內留 ~12 把（任務訊號強）；純聊天句 top1<0.70
          // → 上限 3 把。k1Input 本身（刀A 四站）不動。
          final kit = await toolSeek.topToolsFor(k1Input, relativeBand: 0.05); // [刀A] 吃原始訊息
          // [工具搜尋 shadow 2026-12-10 六站第六站] 精靈配備旁觀一行——
          // topToolsFor 挑的 kit 語義上對不對無人驗過，T1 用得上＋
          // T2 摻水兩題是非旁觀。純觀測零干預：不擋不換 kit（配備是
          // agent_loop 的活，本站不搶只記帳）。fire-and-forget：
          // unawaited，2 秒決定絕不進動線（shadowGuardrail 同款）。
          // 省帳：服務端 turnId 防重（刀③重配的第二輪不雙記）、
          // kit 空零落帳、T1是×T2否零落帳。落帳
          // tool_name=tool_search_shadow。
          unawaited(LogprobDecisionService.instance.shadowToolSearch(
            userAsk: userMessage,
            pickedToolNames: kit.map((t) => t.name).toList(),
            turnId: _currentTurnId,
          ));
          // [DGX 2026-12-01 原生工具協議] 同一組工具轉 OpenAI schema
          // 送 vLLM（qwen3_xml parser 全程接管 tool call 生命週期）
          _dgxNativeTools = _buildNativeToolSchema(kit);
          if (kit.isNotEmpty) {
            final buf = StringBuffer('# 本次任務配備（精靈依任務挑選）\n');
            for (final t in kit) {
              buf.writeln(t.toFullDescription());
            }
            buf.writeln('沒有需要的工具就別用；配備外的需求說「〔需要工具〕」。');
            equipped = buf.toString();
          }
        }
      } catch (e) {
        debugPrint('[AgentLoop] dgx 輕裝配備失敗（fail-open 全裝）: $e');
      }
      if (equipped != null) {
        // [lite 人格回歸 2026-12-03] 帶上本輪夥伴人格（run() 存入的實例欄）
        effectiveSystemPrompt =
            _buildLiteSystemPrompt(equipped, companionPersona: _companionPersona, modeDiscipline: modeDisciplineForLite);
        isLiteEligible = true;
        debugPrint('[AgentLoop] dgx 強制輕裝——system prompt '
            '${systemPrompt.length}→${effectiveSystemPrompt.length} chars'
            '（30K 全裝會淹沒 q38n 指令遵循）');
      }
    }
    if (k1MemoryHit &&
        // [DGX 工程模式對策 2026-12-04] K1 lite 路同步放行——模式紀律段
        // 已併入 lite prompt，模式意圖保留，不再需要全裝擋 lite。
        !modeBlocksLite || dgxForceLite &&
        _lastK1Decision != null &&
        _lastK1Decision!.needMemory &&
        !_lastK1Decision!.escalated &&
        _lastK1Decision!.label != K1Labels.directAction) {
      // [小葵 2026-09-22 Blue 令] 輕裝≠不帶工具——精靈依任務配備武器：
      // 讀 log 的題目配 read_app_log，查記憶的題目配 memory_search。
      // 打仗按任務配對的武器，不是全給或全不給。
      String? equipped;
      try {
        final toolSeek = toolRegistry.get('compass_toolseek');
        if (toolSeek is CompassToolSeekTool) {
          // [刀D 2026-12-26 dgx 全面功能] relativeBand=0.05 啟用鑑別閘——
          // 量測鐵證（真 EG2）：舊門檻「≥0.50 連續」讓 kit＝全部（活體 78 把
          // / 11K 字），run_terminal 淹沒在雜訊中 → 模型誠實拒答。兩個 lite
          // 站同病同修：帶內留 ~12 把（任務訊號強）；純聊天句 top1<0.70
          // → 上限 3 把。k1Input 本身（刀A 四站）不動。
          final kit = await toolSeek.topToolsFor(k1Input, relativeBand: 0.05); // [刀A] 吃原始訊息
          // [DGX 2026-12-01 原生工具協議] K1 記憶路徑也建 schema——vLLM
          // qwen3_xml 下文字協議會被攔截，原生 tools 才能通（病例 17:01：
          // K1 命中 → lite prompt 有了但 tools 沒帶 → 空回應）。
          if (dgxForceLite) {
            _dgxNativeTools = _buildNativeToolSchema(kit);
          }
          if (kit.isNotEmpty) {
            final buf = StringBuffer('# 本次任務配備（精靈依任務挑選）\n');
            for (final t in kit) {
              buf.writeln(t.toFullDescription());
            }
            buf.writeln('沒有需要的工具就別用；配備外的需求說「〔需要工具〕」。');
            equipped = buf.toString();
          }
        }
      } catch (e) {
        debugPrint('[AgentLoop] 精靈配備失敗（fail-open 全裝）: $e');
      }
      if (equipped != null) {
        // [lite 人格回歸 2026-12-03] K1 記憶路同樣帶上夥伴人格
        effectiveSystemPrompt =
            _buildLiteSystemPrompt(equipped, companionPersona: _companionPersona, modeDiscipline: modeDisciplineForLite);
        isLiteEligible = true;
        debugPrint('[AgentLoop] 輕裝路徑生效（K1='
            '${_lastK1Decision!.label} conf='
            '${_lastK1Decision!.confidence.toStringAsFixed(2)}）——'
            'system prompt ${systemPrompt.length}→'
            '${effectiveSystemPrompt.length} chars（含任務配備）');
      }
    }

    // [小葵 2026-10-14 M3-第三刀] 校準熔斷檢查——本輪信心的信心區若被熔斷
    // （OPEN），不許本地輕裝回答：強制全裝（升級處理）＋ prompt 標記 NEED_4B
    // 語意（藍圖三路輸出：CAN_ANSWER / NEED_4B / NEED_CLOUD）。
    if (_lastK1Decision != null &&
        !CalibrationBreaker.instance.allows(_lastK1Decision!.confidence)) {
      if (dgxForceLite) {
        // [刀①收口 2026-12-04] dgx 上「熔斷回全裝」＝把 31K 淹死當升級——
        // q38n 吃不下全裝（12-01 鐵證 0/5 工具呼叫）。dgx 版升級＝
        // 輕裝照用＋信心不足標記（要求更謹慎、多查工具再答）。
        effectiveSystemPrompt =
            '$effectiveSystemPrompt\n\n---\n\n# 信心不足提示（NEED_4B）\n'
            '本題你剛才的信心不足。回答前先呼叫配備內工具查證再下結論；'
            '查不到就誠實說不確定，禁止猜測。';
        debugPrint('[Breaker] 🚫 信心區熔斷——dgx 輕裝保留＋NEED_4B 標記注入');
      } else {
        isLiteEligible = false;
        effectiveSystemPrompt = systemPrompt; // 回全裝
        debugPrint('[Breaker] 🚫 信心區 '
            '${_lastK1Decision!.confidence.toStringAsFixed(1)} 熔斷中'
            '——輕裝否決，升級全裝（NEED_4B 語意）');
      }
    }

    // [小葵 2026-10-01 Blue 令] 對話模式宣告——附在 prompt 尾部（近因效應）。
    // [小葵 2026-10-01 Blue 拍板加強] 對話措辭是感情基礎——每個使用者對
    // 自己的 Semi 都有感情。人格不是任務模式的外掛，是主體。
    if (isChatMode) {
      effectiveSystemPrompt =
          '$effectiveSystemPrompt\n\n---\n\n# 對話模式（本次對話生效——人格優先）\n'
          '現在是兩個「人」在說話，不是系統在處理請求。\n'
          '你的第一身份是**你的人格**——名字、個性、語氣、你們之間的關係與記憶，'
          '全部優先於任何工作規則。像朋友一樣自然地回覆：有溫度、有你自己說話的樣子。\n'
          '禁止事項：任務完成報告、[[TASK_DONE]] 標記、主動找工具呼叫、'
          '工程術語——除非使用者明確要求你動手做事。\n'
          '記住：使用者跟你說話，是因為你是「你」，不是因為你需要完成什麼。'
          '聊天本身就是完成。';
    }

    // ── [第二刀 2026-11-27 Blue 拍板] 羅盤精靈提權畫圖表工具 ────────
    // 決策權從「agent 自己判斷何時該畫圖」移交羅盤精靈：本輪 userMessage
    // 交精靈做視覺結構性判定（本地確定性詞表，邏輯全收 spirit_diagram_judge.dart）。
    // 命中 → 畫圖表工具卡提權：canvas_add_diagram 完整用法＋醒目 promptHint
    // 注入 system prompt 尾（toolRegistry.toPromptSection 的分層說明書只有一行
    // 簡介，提權=補上完整參數說明，讓模型知道怎麼用）。
    // 寬鬆判定是設計意圖——比 _analysisIntent 詞表寬（精靈當觸發鏈單一真相源，
    // 詞表退居 fail-open 後備）。精靈判定自身 try/catch 回未命中＝照舊走詞表。
    final spiritDiagramVerdict = SpiritDiagramJudge.judge(userMessage);
    if (spiritDiagramVerdict.shouldDraw) {
      // 輕裝 prompt 工具清單沒有 canvas_add_diagram——提權需要工具在場。
      // [刀①收口 2026-12-04] dgx 上不回全裝（31K 淹死 q38n）——改「輕裝＋
      // 圖表工具卡直接補進配備」，工具在場性與輕量預算同時成立。
      if (isLiteEligible && !dgxForceLite) {
        effectiveSystemPrompt = systemPrompt;
        isLiteEligible = false;
        debugPrint('[AgentLoop] 🧭 精靈提權畫圖表——輕裝否決回全裝'
            '（canvas_add_diagram 必須在場）');
      }
      final diagramTool = toolRegistry.get('canvas_add_diagram');
      final toolLine = diagramTool != null
          ? '\n${diagramTool.toFullDescription()}'
          : '';
      effectiveSystemPrompt =
          '$effectiveSystemPrompt${spiritDiagramVerdict.promptHint}$toolLine';
      debugPrint('[AgentLoop] 🧭 精靈判定：本輪適合畫圖表——工具卡提權'
          '＋promptHint 注入（${(spiritDiagramVerdict.promptHint ?? "").length}'
          '字+工具說明 ${toolLine.length} 字）');
    }

    // [2026-07-19] 連續截圖計數器——防止 GLM-4.6v 陷入截圖迴圈
    int consecutiveScreenshots = 0;
        // [T10④ 2026-10-17] 連續 timeout 計數——timeout 無限 continue 會在
        // 100000 輪安全閥內燒幾天。連續 3 次放棄（真 return），Blue 保留
        // 取消權不變（isCancelled 每輪檢查）。
        int consecutiveTimeouts = 0;
    // [教練 Agent 2026-08-16] 截斷重試計數——連續截斷 3 次就放棄（避免無限循環）
    int consecutiveTruncations = 0;
    int statedIntentNudges = 0; // [小葵 09-15] 說了不做 nudge 計數
    // [刀N1 2026-12-27 Blue 全方位考卷] 結構性續跑前正文保留——病例：
    // 「解釋 RAG／列三點／寫函數」純腦力任務，第 1 輪模型已給完整正文
    // 但沒 [[TASK_DONE]]→被續跑 nudge→第 2 輪只回「剛剛那句就是完整答案」
    // →extractText 只取最後一輪→正文蒸發，使用者只看到收尾句。
    // 修：nudge 注入前快取正文；終局若「無工具進展＋無收工標記」且最終回覆
    // 比快取短，以快取為主（正文不丟）。有工具進展＝真任務推進，不介入。
    String? preNudgeSubstantiveText;
    // [修智慧選模 2026-11-27] 格式崩潰計數——模型想呼叫工具但格式解不出
    // （無 tool-call 能力的本地模型病例）。本地從嚴：短重試即誠實收場
    // （A案止血 v2 後雲端模型放寬且文案改誠實版）——寧紅字不假成功，
    // 不讓模型自我猜格式死循環。
    int consecutiveFormatFailures = 0;
    // [小葵 2026-10-01] 連續空回應計數——本地模型 context 溢出時 content 為空，
    // 曾被當「自主結束」+ nudge 迴圈空轉 30+ 呼叫 50K tokens。
    int consecutiveEmptyReplies = 0;
    // [獨白洩漏根治 2026-11-28 Blue 令] 獨白退回重生成計數——上限 1 次，
    // 用盡後在終局出口剝除獨白段，不硬凹不空轉。
    int monologueRegens = 0;
    // [體檢刀G③ 2026-12-27] 本輪是否被 reasoning 洩漏閘換成誠實收場話——
    // 收場話是系統說的，出口署名要跟 G② 同軌（stopReason 標記）。
    bool leakBlocked = false;
    // [思考節奏 2026-11-28 Blue 令] 本輪獨白線索收集——每次攔截抽一句
    // 中文動作線索（MonologueGuard.extractClue）：即時走 stageDetail
    // 狀態列廣播，終局匯成一行白話回顧附在交付回覆尾。
    final monologueClues = <String>[];

    // [急救刀 E1 2026-12-25] 同 promptHash 重複計數器（run 生命週期）——
    // 病例：send_chat 空轉 78 分鐘，同 promptHash 重發 10 次零戒心。
    // consecutiveSameTool 只看「工具名＋參數」指紋，同 prompt 但參數微差
    // 就全放過；本計數器直接在「送出去的 prompt」層計數，閘在源頭。
    // 第 3 次出現＝注入換策略 nudge；第 5 次＝誠實 return（純邏輯在
    // RepeatPromptCounter，附單元測試）。
    final repeatPromptCounter = RepeatPromptCounter();
    // [急救刀 E2 2026-12-25] 單 run 牆鐘保險絲——每輪開頭查 stopwatch，
    // 總耗時 > 閘（預設 15 分鐘，具名常數可被 prefs 覆寫）就走人話收場
    // return（已完成部分保留，比照 T10④ timeout 收場不丟工作）。
    final wallClockBudget = await _wallClockBudget();

    // [2026-07-19] 通用循環防護——連續相同工具呼叫計數器
    // 任何工具連續呼叫 >= 5 次注入 nudge，>= 10 次強制結束
    // [Blue 令 2026-10-24 七天驗收 Day1 抓包] 10/24 修 App 超時案——
    // 閘原本只看工具名：工程修復連跑 15 條「不同」終端指令（grep→cat→
    // test→git）全記成同一工具連續 10 次＝誤斬。正解＝同工具＋同參數
    // 才算真重複（死循環的定義是同動作反覆，不是同工具連用）。
    String? lastToolName;
    String? lastToolArgsFingerprint;
    int consecutiveSameTool = 0;

    // [2026-07-20] 工具序列 pattern 偵測——防 A→B→A→B 交替循環
    // consecutiveSameTool 只防同一工具連續呼叫，防不住交替循環
    final toolCallHistory = <String>[];
    int lastPatternRepsInjected = 0; // 避免同一層級重複注入 nudge

    // 組裝對話歷史
    // [因果引擎 L3] 反饋附在 user 訊息本體——模型必讀位置（system 33K 海底教訓）
    // [M1 2026-10-10] K1 命中已併入 InjectionPreparer 單一注入塊（雙重注入
    // 收斂）；k1MemoryHits 改為 bool 旗標（lite-path 判定用），不再串接本文。
    var effectiveUserMessage = causalFeedback == null
        ? userMessage
        : '$userMessage\n$causalFeedback';
    // [刀3 12-30] 主人已裁定法則——同位附入（必讀位置）
    if (verdictFeedback != null) {
      effectiveUserMessage = '$effectiveUserMessage$verdictFeedback';
    }
    // [M0] 四槽位記憶注入——同位附入（模型必讀位置）
    if (m0InjectBlock != null) {
      effectiveUserMessage = '$effectiveUserMessage$m0InjectBlock';
    }
    // [時間感 L3 B案 2026-12-29] 時間問句＝確定性接手：程式算好時鐘答案附在
    // user 訊息尾部（必讀位置），模型照抄即可，不給它心算的機會。
    // 病例：Q1 日期在 prompt 裡正確仍答錯星期；clock 工具叫不叫看模型心情。
    // 這裡只附「現在時刻」與「明確日期差」——不取代模型回答，只取代它的心算。
    final timeAnswer = deterministicTimeAnswer(userMessage);
    if (timeAnswer != null) {
      effectiveUserMessage =
          '$effectiveUserMessage\n\n〔系統已查時鐘，以下為真值，直接引用不要自己算〕\n$timeAnswer';
    }
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': effectiveSystemPrompt},
      {'role': 'user', 'content': effectiveUserMessage},
    ];

    // [急救刀 E1 2026-12-25] 送案前的 prompt 指紋＝末則訊息內容——與
    // BudgetLedger 記帳時餵的 prompt（production client:
    // messages.last['content']）同源，同一個空轉訊號在兩處意義一致
    // （病例 promptHash 22858832 即此指紋）。多模態 content（List）以
    // 串接文字入指紋——截圖位不同內容不同，不會誤判成重複。
    String lastPromptFingerprint() {
      final c = messages.isNotEmpty ? messages.last['content'] : null;
      if (c is String) return c;
      if (c is List) return c.map((p) => p.toString()).join('\n');
      return '';
    }

    // ── [刀A 2026-10-17] 對話直通道（chat bypass）──────────────────
    // 盲測 1/15 定讞：E4B 在 TASK_DONE 框架裡只會寫收工報告（報告「我已
    // 回答」但回答本體不存在）；同一顆模型裸奔（一句 persona）1 秒回有
    // 人味的話。對話輪次不進 loop——單次 completion 直出，無工具、無
    // nudge、無驗收格式。配方＝今晚裸奔實驗（極簡 prompt＋短回覆）。
    if (isChatMode) {
      stopwatch.stop();
      // [修智慧選模 2026-11-27] 純聊天軌旗標——直通道零工具，本地模型
      // 合法（本地優先不變）。主迴圈前會翻回 true。
      ProviderRouter.instance.requireToolCapable = false;
      try {
        onStage?.call('thinking');
        final chatPrompt = await _buildChatBypassPrompt();
        final chatMessages = <Map<String, dynamic>>[
          {'role': 'system', 'content': chatPrompt},
          ..._recentChatHistory(messages),
        ];
        debugPrint('[AgentLoop] 🗣️ 對話直通道——prompt '
            '${chatPrompt.length} chars，跳過 agent loop');
        // [T12-⑥ 2026-10-17] 直通道加 timeout——原本裸 await，雲端 hang
        // 時對話輪直接凍死（Fable 親驗 :694；T10④ 的 3 次上限只管主
        // 迴圈）。超時走 catch 回退 agent loop（有完整 timeout 防護）。
        // [Blue 令 2026-11-27] 雲端總時長預算對齊 Hermes 設定：
        // Hermes 對單次 LLM request 的 timeout＝1800s（run_agent.py
        // _resolved_api_call_timeout，HERMES_API_TIMEOUT 預設；本機
        // config.yaml 無 providers.*.request_timeout_seconds 覆寫）。
        // 串流 idle 偵測（api_service streamTimeout 90s＝Hermes
        // stale-stream 90s）另管「死連線」，兩者分工不重疊。
        final chatTimeout =
            (await StorageService.getProvider() ?? '') == 'local'
                ? const Duration(seconds: 300)
                : const Duration(seconds: 1800);
        final reply = await llmClient.complete(chatMessages).timeout(
              chatTimeout,
              onTimeout: () =>
                  throw TimeoutException('直通道 ${chatTimeout.inSeconds}s 超時'),
            );
        consecutiveTimeouts = 0; // [T10④] 成功回應——重置連續 timeout 計數
        var clean = _stripTaskDoneArtifacts(reply);
        // [閒聊逐步升級 2026-12-29 Blue 令] 直通道「〔需要工具〕」接線——
        // 病根：lite 路徑有 _liteNeedsTool 升級，直通道沒有→模型在直通道
        // 喊「需要工具」直接送出去，零升級。閒聊聊出行動意圖（「那我們來
        // 做吧」）就永遠停在口頭答應。修：命中→剝標記、落回主迴圈（有工具）。
        if (_liteNeedsTool.hasMatch(clean)) {
          debugPrint('[AgentLoop] 🪜 直通道喊需要工具——升級主迴圈（有工具）');
          _upgradedFromBypass = true;
          _lastK1Decision = null; // 解除 chat 判定
          clean = clean.replaceFirst(_liteNeedsTool, '').trim();
          if (clean.isNotEmpty) {
            userMessage = '$userMessage\n〔延續語境：模型指出需要工具——$clean〕';
          }
          stopwatch.start(); // 升級主迴圈——碼表繼續
        } else {
        // [獨白洩漏根治 2026-11-28] 直通道出口同閘——命中獨白→剝除，
        // 剝光→誠實話術（直通道無工具實據可重生成，不硬凹）。
        if (MonologueGuard.looksLikeMonologue(clean)) {
          final stripped = MonologueGuard.stripMonologue(clean);
          debugPrint('[AgentLoop] 🧠 直通道獨白閘——'
              '（${clean.length}→${stripped.length} chars）');
          // [思考節奏 2026-11-28 Blue 令] 攔截不靜默——抽一句中文動作線索
          // 走 stageDetail 狀態列（使用者看到「在組織回覆內容」而非獨白全文）。
          final clue = MonologueGuard.extractClue(clean, language: _replyLanguage);
          if (clue != null) onStage?.call('thinking', detail: clue);
          clean = stripped.isEmpty ? _monologueFallbackText() : stripped;
        }
        // [T11②] 直通道也補記路由（儀表不分通道）
        // [T12-⑥] 去 static——讀本迴圈自己的 client instance
    try {
      final route = llmClient.lastRoute;
      if (route.isNotEmpty) {
        EventLedger.instance.updateTurnMeta(turnId, {
          'provider': route['provider'],
          'model': route['model'],
          'is_local': route['is_local'],
        });
      }
    } catch (_) {}
    return AgentLoopResult(
          reply: clean,
          turns: const [],
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
          usedChatBypass: true,
        );
        } // else（非升級）結束——升級路徑落回主迴圈
      } catch (e) {
        // [強制結束刀 2026-12-03] 直通道被掐斷＝取消，不回退主迴圈
        // （回退＝停止鍵按了幽靈輪換條路繼續跑，永遠停不下來）。
        if (e is DioException && e.type == DioExceptionType.cancel) {
          debugPrint('[AgentLoop] ⛔ 直通道被強制結束，整輪取消');
          stopwatch.stop();
          return AgentLoopResult(
            reply: _buildCancelledReply(const []),
            turns: const [],
            hitTurnLimit: false,
            cancelled: true,
            elapsed: stopwatch.elapsed,
          );
        }
        debugPrint('[AgentLoop] 對話直通道失敗，回退 agent loop: $e');
        stopwatch.start();
      }
    }

    // [修智慧選模 2026-11-27] 工具軌道旗標開閘——能走到主迴圈＝需要工具
    // 呼叫的軌道（對話直通道已在上方短路返回）。LLM client 讀此旗標把
    // 本地非白名單模型踢出候選（防 flutter_gemma 格式崩潰死循環）。
    // 純聊天軌（isChatMode 直通道）在上面已設 false，本地優先不變。
    ProviderRouter.instance.requireToolCapable = true;

    // ── [A案 2026-11-27 Blue 令／三層訊號升級 2026-11-27] 分析任務強制查證旗標 ──
    // 病例（event_ledger row 380＋13:03 病例）：「分析記憶系統的依賴關係」走雲端
    // glm-5.3 零工具呼叫，用心跳注入的狀態摘要「感覺」作答——K1 判
    // need_memory_lookup 卻沒真去查，畫圖本能（建議式措辭）也沒觸發。
    // Blue 拍板：「已經叫他分析了，出來的答案當然是要查證過的」——
    // 誠實標籤（evidenceGrade=推測）不是不查證的護身符。
    // [三層訊號] 去模式牆：原判定帶 `!isChatMode`——自由對話模式下 K1 判
    // need_memory_lookup 也不生效（模式當牆挡住查證令）。現改為模式只管語氣
    // 輕重（ChatModeService prompt 照舊注入），不管該不該查證。能走到此處＝
    // 已在主迴圈（直通道已在上方短路），判定只看訊號本身：
    // 本輪命中分析意圖詞表（逐輪升級 analysisTaskTurn）或 K1=need_memory_lookup
    // → 全 loop 零工具呼叫時不收工，注入查證 nudge（見下方「分析查證 nudge」塊）。
    // [整合回歸修復 2026-11-27] K1 條件移除——K1 對閒聊常誤判
    // need_memory_lookup（T10④-2 病例：'講個笑話'被誤判→查證 nudge 逼 5 輪
    // 空轉，把 timeout 測試腳本燒完）。K1 是「需要記憶的聊天」訊號（刀A
    // 2026-10-17 病例史：早安/我好累全被判 need_memory_lookup），不是「分析
    // 任務」訊號。查證令只認明確任務訊號=分析詞表（analysisTaskTurn）；
    // K1 條件是 13:03 病例的次要路徑（當時訊息也命中詞表），移除後主路徑
    // 詞表仍全覆蓋，且閒聊零誤觸（Blue 令：平常聊天不能被硬來）。
    final analysisVerifyRequired = analysisTaskTurn;
    int analysisVerifyNudges = 0; // 查證 nudge 計數（上限 5，照續跑 nudge 規矩）
    // [格式雙修 刀2 2026-11-27 Blue 令] 畫圖收尾令計數——分析任務已查到實據
    // （turns 有工具成功）但收工時無任何畫圖呼叫且回覆不含 Mermaid → 注入
    // 一次收尾 nudge（上限 2，用盡放行不硬凹）。與 analysisVerifyNudges 分立：
    // 查證 nudge 管「零工具不收工」，畫圖收尾令管「有實據但沒出圖」——互斥觸發。
    int drawingNudges = 0;
    const drawingNudgeCap = 2;
    // [封頂刀 V1/H1 2026-12-28] 完成前先驗 nudge 計數（上限 1）；卡住會喊已標記
    int verifyBeforeDoneNudges = 0;
    bool stuckReported = false;
    // turns → completion_guard 輸入（run_terminal 帶 command 給 shell 意圖分類）
    List<GuardTurn> guardTurns() => [
          for (final t in turns)
            if (t.toolCall != null && t.toolResult != null)
              (tool: t.toolCall!.name,
               success: t.toolResult!.success,
               cmd: t.toolCall!.args['command']?.toString()),
        ];
    // [intent-ack 2026-12-05 Blue 令] 意圖句續跑閘門——計數（規格 §二：單回合
    // 上限 2 次，防無限迴圈）＋設定讀取（三態字串預設 true，Blue 已拍板全開）。
    // 偵測契約與 Hermes 端 agent_runtime_helpers.py 同規格：宣告了動作
    // （future-ack＋動作動詞）卻零工具呼叫就收尾＝把推進責任轉嫁使用者，
    // 注入合成 nudge 續跑（_synthetic 標記，不落檔不進長期記憶不上 UI）。
    int intentAckNudges = 0;
    final intentAckGateEnabled =
        await StorageService.isIntentAckContinuationEnabled();
    if (analysisTaskTurn) {
      debugPrint('[AgentLoop] ⬆️ 逐輪升級：本輪命中分析意圖——即使自由對話模式'
          '也走完整裝備（查證令＋畫圖指令＋工具）');
    }
    if (analysisVerifyRequired) {
      debugPrint('[AgentLoop] 分析查證令生效（K1='
          '${_lastK1Decision?.label ?? 'null'}）——零工具不收工');
    }

    for (int turn = 0; turn < effectiveMax; turn++) {
      // 取消檢查
      if (isCancelled != null && isCancelled()) {
        stopwatch.stop();
        return AgentLoopResult(
          reply: _buildCancelledReply(turns),
          turns: turns,
          hitTurnLimit: false,
          cancelled: true,
          elapsed: stopwatch.elapsed,
        );
      }

      // [急救刀 E2 2026-12-25 牆鐘保險絲] 單 run 總耗時超閘（預設 15 分鐘）
      // ＝誠實收場——病例：send_chat 無主迴路空轉 78 分鐘，既有計數器全部
      // 是「連續」型，間歇性點火全防不住，只有牆鐘抓得住總和。已完成部分
      // 保留（比照 T10④：已做工具動作條列附在收場回覆，不丟失進度）。
      if (WallClockFuse.exceeded(stopwatch.elapsed, wallClockBudget)) {
        debugPrint('[AgentLoop] ⏰ 牆鐘保險絲咬斷——本 run 已跑 '
            '${stopwatch.elapsed.inMinutes} 分 ${stopwatch.elapsed.inSeconds % 60} 秒'
            '（閘 ${wallClockBudget.inMinutes} 分鐘，E2）——誠實收場');
        onStage?.call('error',
            detail: '單次任務超過 ${wallClockBudget.inMinutes} 分鐘，先收尾回報進展');
        stopwatch.stop();
        final doneSteps = _doneStepsForHonestExit(turns);
        return AgentLoopResult(
          reply: WallClockFuse.stopReply(wallClockBudget,
              doneStepsLine: doneSteps.isEmpty ? null : doneSteps),
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
          stopReason: 'wall_clock_fuse', // [E2] UI 可知是牆鐘閘收的
        );
      }

      // [Esc 安全機制 2026-12-22] 全域暫停閘門——Esc 暫停時 loop 在輪邊界
      // 等候（暫停點＝下一輪開頭；in-flight LLM call 已在上一輪跑完）。
      // 等候期間取消權永遠高於暫停（_waitWhilePaused 每 200ms 探 isCancelled）。
      await _waitWhilePaused(isCancelled);
      if (isCancelled != null && isCancelled()) {
        stopwatch.stop();
        return AgentLoopResult(
          reply: _buildCancelledReply(turns),
          turns: turns,
          hitTurnLimit: false,
          cancelled: true,
          elapsed: stopwatch.elapsed,
        );
      }

      // ── 使用者插嘴 drain ──
      // Hermes 模式：使用者可以隨時發訊息，每輪 LLM 呼叫前檢查 queue
      while (_userMessageQueue.isNotEmpty) {
        final userMsg = _userMessageQueue.removeFirst();
        messages.add({'role': 'user', 'content': '〔使用者插嘴〕$userMsg'});
        onUserMessage?.call(userMsg);
        debugPrint('[AgentLoop] 使用者插嘴已注入第 $turn 輪');
      }

      // [軍醫 W3 2026-09-17] 出診注入 drain——撞牆救急藥（上一輪連敗 ≥2 產生）
      if (medicRescueQueued != null) {
        messages.add({'role': 'user', 'content': medicRescueQueued!});
        debugPrint('[軍醫] 撞牆藥卡已注入第 $turn 輪');
        medicRescueQueued = null;
      }

      // 檢查是否到最後一輪（graceful termination）
      final isLastTurn = turn == effectiveMax - 1;

      // 如果是最後一輪，注入「請直接回覆，不要再呼叫工具」提示
      if (isLastTurn && turns.isNotEmpty) {
        messages.add({
          'role': 'user',
          'content': '已達到工具使用次數上限。請根據目前收集到的資訊，直接回覆使用者，不要再使用工具。',
        });
      }

      // [2026-10-13 Spike 002 落地] Conversation history 截斷——CLM 形狀。
      // 舊版（2026-07-19）直接銷毀中間訊息，ContextBench 實測 recall
      // 100%→0%（64/64 全滅，spikes/002-clm-contextbench）。
      // 新版：被壓縮的訊息全文進 ContextStore（永不刪），摘要帶指針
      // 〔已封存 #N〕留在 context；LLM 可用 context_recall 工具按需讀回。
      // 保留：system prompt + 最初使用者任務 + 最近 8 則（與舊版同）。
      if (messages.length > 16) {
        final middle = messages.sublist(2, messages.length - 8);
        final summaryParts = <String>[];
        for (final m in middle) {
          // [intent-ack 2026-12-05] 合成 nudge 不進長期記憶——CLM 封存
          // 跳過 _synthetic 訊息（不 archive、不留摘要行。規格鐵則：
          // 不進 conversations.json、不進 ContextStore、不上 UI）。
          if (IntentAckGate.isSynthetic(m)) continue;
          final content = m['content'];
          String text = '';
          if (content is String) {
            text = content;
          } else if (content is List) {
            // image_url content——只記標記
            text = '[含截圖]';
          }
          // 全文進 store（永不銷毀），摘要行帶指針回 context
          final pointer = _contextStore.archive('${m['role']}', text);
          summaryParts.add(pointer);
        }
        final kept = <Map<String, dynamic>>[
          messages[0], // system prompt
          messages[1], // 最初使用者任務
        ];
        if (summaryParts.isNotEmpty) {
          kept.add({
            'role': 'user',
            'content':
                '〔歷史摘要〕之前做過（要細節用 context_recall 工具讀回）：\n'
                '${summaryParts.join('\n')}',
          });
        }
        kept.addAll(messages.sublist(messages.length - 8));
        messages.clear();
        messages.addAll(kept);
        debugPrint(
          '[AgentLoop] History 封存：${middle.length + 10} → ${kept.length} 則'
          '（store ${_contextStore.entryCount} 筆/${_contextStore.charsStored} 字）',
        );
      }

      // [急救刀 E1 2026-12-25 同 prompt 重複計數器] 每輪 LLM call 前登记
      // 當前送案指紋（與 BudgetLedger 記帳同源）。同一指紋在本 run 內：
      //   第 3 次出現＝注入換策略 nudge（照同工具空轉閘 ≥5 的語意分級）
      //   第 5 次出現＝誠實 return（比照 T12-⑥ 真結束——一句人話＋已完成
      //                工作條列，進度不丟失）
      // 註：注入換策略 nudge 會讓末則訊息改變 → 下輪指紋不同 → 計數自然
      // 重置。這是刻意的：「改了文案還繞同一圈」由既有 consecutiveSameTool
      // /pattern 偵測接手，本閘專抓「連文案都沒換就重發」的最蠢死法。
      {
        final fpHash = _promptFingerprintHash(lastPromptFingerprint());
        final repeatOccurrence = repeatPromptCounter.record(fpHash);
        if (repeatOccurrence >= RepeatPromptCounter.stopAtOccurrence) {
          debugPrint('[AgentLoop] 🔁 同 prompt 第 $repeatOccurrence 次重發'
              '（hash $fpHash）——真結束（E1）');
          onStage?.call('error',
              detail: '同一個問題重發 $repeatOccurrence 次，強制結束');
          stopwatch.stop();
          final doneSteps = _doneStepsForHonestExit(turns);
          return AgentLoopResult(
            reply: RepeatPromptCounter.stopReply(repeatOccurrence,
                doneStepsLine: doneSteps.isEmpty ? null : doneSteps),
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
            stopReason: 'repeat_prompt', // [E1] UI 可知是重複閘收的
          );
        }
        if (repeatOccurrence == RepeatPromptCounter.nudgeAtOccurrence) {
          debugPrint('[AgentLoop] 🔁 同 prompt 第 $repeatOccurrence 次重發'
              '——注入換策略 nudge（E1）');
          messages.add({
            'role': 'user',
            'content': RepeatPromptCounter.nudgeText(repeatOccurrence),
            // 比照 intent-ack 合成 nudge 三件套：CLM 封存跳過、
            // production client 送 API 前剝離、落檔過濾——UI/歸檔零污染。
            IntentAckGate.syntheticMark: true,
          });
        }
      }

      // 呼叫 LLM
      onStage?.call('thinking', detail: '第 ${turn + 1}/$effectiveMax 輪思考中');
      
      // [教練 Agent 2026-08-08] 體感時間延長——讓使用者在等待時有更多線索
      // [教練 Agent 2026-08-09] 第一條 hint 立即顯示（不等 5 秒）
      final hints = <String>[
        '正在理解你的需求…',
        '整理思路中，快要好了…',
        '想到幾個方向了，讓我再想想…',
        '快完成了，正在組織回覆…',
      ];
      Timer? hintTimer;
      int hintIdx = 0;
      final hintStart = DateTime.now();
      // 立即顯示第一條 hint
      onStage?.call('thinking', detail: hints[0]);
      hintIdx = 1;
      hintTimer = Timer.periodic(const Duration(seconds: 5), (t) {
        if (hintIdx < hints.length) {
          final elapsed = DateTime.now().difference(hintStart).inSeconds;
          onStage?.call('thinking', detail: '${hints[hintIdx]}（${elapsed}s）');
          hintIdx++;
        } else {
          t.cancel();
        }
      });
      
      String llmOutput;
      try {
        // [教練 Agent 2026-08-09] 統一 90 秒 timeout——Agent Loop 一律走雲端
        // [小葵 2026-10-01 Blue 令] 本地放寬 300s——12B 一輪實測 88s+
        // （prompt 15s + 生成 73s@8.6t/s），90s 必超時 → 空轉循環。
        // 與 _doStreamRequest 的 streamTimeout 同步放寬。
        // [Blue 令 2026-11-27] 雲端對齊 Hermes 1800s（run_agent.py
        // _resolved_api_call_timeout default）。串流 idle 90s 由
        // api_service streamTimeout 把關，此處只管總時長上限。
        final llmTimeout =
            (await StorageService.getProvider() ?? '') == 'local'
                ? const Duration(seconds: 300)
                : const Duration(seconds: 1800);
        
        llmOutput = await llmClient
            .complete(messages, tools: _dgxNativeTools)
            .timeout(
              llmTimeout,
              onTimeout: () {
                throw TimeoutException('LLM ${llmTimeout.inSeconds}s 超時');
              },
            );
      } on TimeoutException catch (_) {
        hintTimer.cancel();
        consecutiveTimeouts += 1; // [T10④] 連續 timeout 上限
        if (consecutiveTimeouts >= 3) {
          // 連續三次 timeout＝模型/網路已壞——繼續重試只是燒錢。真結束。
          onStage?.call('error', detail: '連續 3 次 LLM 超時，停止重試');
          debugPrint('[AgentLoop] 連續 3 次 timeout——真結束（T10④）');
          stopwatch.stop();
          // [小葵 2026-11-03 待決策卡閉環 3.5] 三振不斷頭——已收集的
          // 工具證據落成一張待決策卡，使用者的等待不白費，線活著
          // 等下輪續命（fail-quiet：開不了卡照樣誠實收場）。
          final rescued = _rescueToDecisionCard(turns);
          return AgentLoopResult(
            reply: '我連續三次沒能收到模型的回應（超時），先停下來了。'
                '${rescued ? '不過你問的線我已經收好證據、開成待決策卡保存——下次問我「待決策卡」就能接著談。\n\n' : ''}'
                '這通常是模型或網路暫時有問題——稍後再試一次，'
                '或檢查本地模型是否還在運行。',
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
          );
        }
        // [小葵 2026-11-03 待決策卡閉環 3.5] 聰明重試——
        // 病例（2026-11-03）：最後一輪 context 最大（22 輪工具結果
        // 堆疊）+ glm 強制思考 → 90s 必逾時；同 prompt 重打三次
        // ＝註定失敗的重試。藥方：重試前先壓縮 messages——工具結果
        // 塊截短（保留頭尾各 300 字），context 變小，重試才有可能過。
        _compactMessagesForRetry(messages);
        onStage?.call('timeout', detail: 'LLM 思考超時，已壓縮上下文重試…');
        // [教練 Agent 2026-07-19 使用者洞察] glm-4.6v vision model 不穩定會 hang。
        // timeout 時若 messages 有截圖，evict 掉讓下一輪回到 glm-5.2，
        // 然後注入「截圖分析超時，請用文字描述你在截圖中看到的問題」繼續 loop，
        // 而不是直接結束——讓原生 Agent的大腦（glm-5.2）接手推理。
        // [2026-07-20] 加強：連續截圖計數器 +2（懲罰性），讓後續截圖直接被 nudge 攔截
        debugPrint('[AgentLoop] LLM timeout，evict 截圖讓下一輪回到 glm-5.2');
        _evictOldScreenshots(messages);
        consecutiveScreenshots += 2; // 懲罰性計數——下次截圖直接觸發 nudge
        // [T10③ benchmark 病例 2026-10-19] 這條恢復訊息原本用 assistant 角色——
        // 加完直接 continue 重呼叫，messages 變成 assistant 結尾，glm 回
        // 400「Cannot have 2 or more assistant messages at the end of the
        // list」（本地 llama-server 不擋所以只在雲端現形）。指令性訊息用
        // user 角色既語意正確也讓結構回到 user 結尾。
        messages.add({
          'role': 'user',
          'content': '〔視覺模型分析截圖超時。請改用你在截圖前讀過的原始碼內容，用文字描述問題並繼續。不要再截圖，直接用文字推理。〕',
        });
        continue;
      } catch (e) {
        hintTimer.cancel();
        // [強制結束刀 2026-12-03 Blue 令] 主動掐斷＝取消收場，不是錯誤——
        // abortActiveTurn() 掐斷 stream 會以 DioException(cancel) 到此，
        // 走取消語意（保留已做過的工作），不潑「發生了問題」紅字。
        if (e is DioException && e.type == DioExceptionType.cancel) {
          debugPrint('[AgentLoop] ⛔ 本輪被強制結束（使用者停止/看門狗掐斷）');
          stopwatch.stop();
          return AgentLoopResult(
            reply: _buildCancelledReply(turns),
            turns: turns,
            hitTurnLimit: false,
            cancelled: true,
            elapsed: stopwatch.elapsed,
          );
        }
        // 其他 LLM 錯誤 = 直接結束，回報錯誤
        onStage?.call('error', detail: 'LLM 呼叫失敗：$e');
        debugPrint('[AgentLoop] LLM 呼叫失敗: $e');
        stopwatch.stop();
        return AgentLoopResult(
          reply: '抱歉，發生了問題：$e',
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
        );
      }

      hintTimer.cancel();

      // [小葵 2026-10-01 Blue 令] 空回應防護——誠實報錯，寧紅字不假成功。
      // 病例：本地 ctx=4096 裝不下全裝 prompt → decode() failed →
      // content 空字串。舊行為：空回應被當「自主結束」或進 nudge 迴圈
      // 空轉（30+ 呼叫 50K tokens）。新行為：重試一次，再空就明講。
      if (llmOutput.trim().isEmpty) {
        consecutiveEmptyReplies++;
        if (consecutiveEmptyReplies >= 2) {
          debugPrint('[AgentLoop] 連續 $consecutiveEmptyReplies 次空回應，誠實報錯收場');
          onStage?.call('error', detail: '模型連續回傳空內容');
          stopwatch.stop();
          return AgentLoopResult(
            // [小葵 2026-10-01 離合器步驟6 防線C] 紅字帶活路——
            // 死路變三條路：重試／縮短對話／切模型。不讓使用者卡死。
            reply: '模型這次沒有回傳任何內容（可能原因：本地模型記憶體不足、'
                '或這輪對話長度超過它的負荷）。\n\n'
                '你可以：\n'
                '1. 再送一次試試\n'
                '2. 開新對話（縮短歷史）\n'
                '3. 到模型頁換更快的模型，或切換雲端模式',
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
          );
        }
        debugPrint('[AgentLoop] 空回應（第 1 次），注入提示重試');
        messages.add({
          'role': 'user',
          'content': '〔系統提醒〕你上一則回覆是空的，沒有任何內容。請直接重新回答使用者的問題。',
        });
        continue;
      }
      consecutiveEmptyReplies = 0;

      // [小葵 2026-10-01] reasoning 洩漏防護——本地模型 enable_thinking
      // 未完全生效時，thinking 內容可能被當成回覆送出（病例：本地 gemma
      // 回了 2700 字的英文推理過程給使用者）。特徵：開頭是思考筆記格式。
      // 藥方：從回覆中抽取 <think> 之後的最後一段「人話」——本地模型的
      // thinking 末端通常已含成品回答；抽不到就誠實報錯。
      // [DGX 2026-12-04] 帶上使用者語言提示——replyLanguage 在 run() 參數裡
      // （存實例欄位），中文使用者遇到零 CJK 的英文自言自語＝錯配強信號。
      // [存量測試修復 2026-12-16] markers 命中先過獨白偵測——16cf740a 的
      // 洩漏詞表（Hmm,/Let me）與 MonologueGuard 病例特徵重疊，把獨白
      // 搶先換成誠實報錯文字，11-28 獨白閘（退回重生成→剝除→線索廣播）
      // 整條鏈被短路。獨白輪讓下方獨白閘自己處理；thinkOpen（真
      // <think> tag 洩漏）不受此豁免影響。
      final thinkOpen = llmOutput.indexOf('<think>');
      final userLangHint = (_replyLanguage == 'en') ? 'en' : 'zh';
      final isMonologueText = MonologueGuard.looksLikeMonologue(
          AgentToolCallParser.extractText(llmOutput));
      if (thinkOpen >= 0 ||
          (!isMonologueText &&
              _looksLikeLeakedReasoning(llmOutput,
                  userLanguageHint: userLangHint))) {
        final recovered = _recoverReplyFromLeakedReasoning(llmOutput);
        if (recovered != null && recovered.isNotEmpty) {
          debugPrint('[AgentLoop] reasoning 洩漏——已抽回成品回答'
              '（${recovered.length} chars）');
          llmOutput = recovered;
        } else {
          // [DGX 2026-12-04] 救不回也不許原文直出——681 字英文自言自語
          // 對使用者是垃圾（病例實錄）。誠實短句收場＋log 留證。
          debugPrint('[AgentLoop] reasoning 洩漏救回失敗'
              '（原文 ${llmOutput.length} chars 已攔截）');
          leakBlocked = true; // [體檢刀G③] 收場話將由系統署名出口接住
          llmOutput = (userLangHint == 'en')
              ? 'This turn had abnormal model output (internal reasoning '
                'leaked). It was blocked automatically. Please restate the task.'
              : '這輪模型輸出異常（思考過程外洩），已自動攔截。'
                '請再說一次任務，我會重新開始。';
        }
      }

      // 解析 tool call
      final toolCalls = AgentToolCallParser.parse(llmOutput);

      // [教練 Agent 2026-08-16 使用者 抓包] 截斷防護——
      // 症狀：原生 Agent輸出「啊，是我的指令少了 -r...重跑一次：」就停了。
      // 根因：串流中途被斷，tool call 有頭無尾，parser 配對不到
      // → 誤判「沒有工具呼叫 = 自主結束」→ loop 退出，遺言停在冒號。
      // 修法：偵測截斷（有 start 無 end / 結尾懸空冒號）→ 注入提示重試，
      // 不讓任務死在斷線手裡。
      final truncated = AgentToolCallParser.hasTruncatedToolCall(llmOutput) ||
          (toolCalls.isEmpty &&
              AgentToolCallParser.endsWithDanglingColon(llmOutput));
      if (toolCalls.isEmpty && truncated) {
        consecutiveTruncations++;
        if (consecutiveTruncations >= 3) {
          debugPrint('[AgentLoop] 連續 3 次截斷，放棄重試並回報');
          var replyText = AgentToolCallParser.extractText(llmOutput);
          // [獨白洩漏 M1-2 病例 2026-11-28 21:52] 放棄分支曾直送原文出站
          // ——截斷現場的倖存文字常是英文過程獨白（"Hmm — params guess
          // ..."），繞過了下方收工輪的獨白閘。此分支同閘：命中→剝除，
          // 剝光→誠實話術（放棄分支無法重生成，不硬凹）。
          if (replyText.isNotEmpty &&
              MonologueGuard.looksLikeMonologue(replyText)) {
            final stripped = MonologueGuard.stripMonologue(replyText);
            debugPrint('[AgentLoop] 🧠 截斷放棄分支獨白閘——'
                '（${replyText.length}→${stripped.length} chars）');
            final clue =
                MonologueGuard.extractClue(replyText, language: _replyLanguage);
            if (clue != null) onStage?.call('thinking', detail: clue);
            replyText = stripped.isEmpty ? _monologueFallbackText() : stripped;
          }
          return AgentLoopResult(
            reply: replyText.isEmpty
                ? '抱歉，我的輸出連續被截斷，無法完成任務。請再試一次。'
                : '$replyText\n\n（後續工具呼叫連續被截斷，任務中斷）',
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
          );
        }
        debugPrint('[AgentLoop] 偵測到截斷的 tool call，注入重試提示');
        onStage?.call('retry', detail: '上次輸出被截斷，重新輸出工具呼叫...');
        messages.add({'role': 'assistant', 'content': llmOutput});
        messages.add({
          'role': 'user',
          'content': '〔你上一則回覆在輸出工具呼叫時被截斷了（內容不完整）。'
              '請直接重新輸出完整的工具呼叫，格式：'
              '<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>。'
              '不要重複解釋，直接給工具呼叫。〕',
        });
        continue;
      }
      // [教練 Agent 2026-08-16] 成功解析到完整 tool call → 重置截斷計數
      if (toolCalls.isNotEmpty) consecutiveTruncations = 0;

      // ── [修智慧選模 2026-11-27 防呆刀／A案止血 v2 2026-11-27] ──
      // 病例一（Blue 抓包）：無 tool-call 能力的本地模型輸出殘缺
      // compass_read 文字——意圖明顯是呼叫工具但格式解不出＝物理牆，
      // 從嚴：連續 2 次即誠實報錯（判斷不變，不讓模型自我猜格式死循環）。
      // 病例二（Blue 15:35 抓包第三病例）：雲端 glm-5.3 思考模式下
      // content 只有散文提到工具名、沒打精確標記——這是「一時沒學會
      // prompt-based 格式」不是能力問題，舊行為連續 2 次就判死刑（斷言
      // 模型不支援＝對正常雲端模型的誤診）。
      // 止血（Blue 拍板 A案）：雲端模型重試上限放寬 2→4，且第 2 次起
      // nudge 升級——附完整工具清單＋兩個逐字可抄的 few-shot 範例
      // （結構逐字複製、只換內容）。報錯文案一律改誠實版，不再斷言能力。
      if (toolCalls.isEmpty &&
          !truncated &&
          !isChatMode &&
          AgentToolCallParser.hasMalformedToolCallIntent(llmOutput)) {
        consecutiveFormatFailures++;
        final isCloudRoute = await _formatCrashRouteIsCloud(llmClient);
        // [Blue 令 2026-12-01 A 級衝刺] dgx 家庭比照雲端 4 次＋從第 1 次失敗
        // 就上 few-shot。病例（15:51 評測）：q38n 單次工具呼叫成功率 ~33%
        // （同 payload 三抽一中）——舊本地上限 2 等於直接判死。能力已被
        // 鐵證證實（教科書 tool call），是取樣不穩不是能力牆，重試額度
        // 必須給足。雲端維持 4；純 local（18789 輕量）維持 2。
        final routeProvider = (await StorageService.getProvider() ?? '') == 'dgx' ||
                ProviderRouter.instance.current?.providerId == 'dgx'
            ? 'dgx'
            : await StorageService.getProvider() ?? ''; // [微刀E] 真相源對齊
        final isDgx = routeProvider == 'dgx';
        final formatFailLimit = (isCloudRoute || isDgx) ? 4 : 2;
        if (consecutiveFormatFailures >= formatFailLimit) {
          debugPrint('[AgentLoop] 連續 $consecutiveFormatFailures 次工具呼叫'
              '格式崩潰（雲端=$isCloudRoute，上限 $formatFailLimit）——'
              '誠實報錯收場（不讓模型自我猜格式死循環）');
          onStage?.call('error', detail: '模型未能正確輸出工具呼叫格式');
          stopwatch.stop();
          // [UI 誠實顯示 2026-11-27] 文案禁斷言模型不支援——
          // 雲端模型多數是一時未遵循格式，斷言不可支援是誤診。
          return AgentLoopResult(
            reply: '模型未能正確輸出工具呼叫格式（已重試 $consecutiveFormatFailures 次）。'
                '${isCloudRoute ? '可能是模型一時未遵循格式——請再試一次，或到模型頁換其他模型。' : '這個本地模型目前無法遵循工具呼叫格式——請到模型頁切換到其他模型（雲端 API 或已驗證支援工具呼叫的模型）再試一次。'}',
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
          );
        }
        debugPrint('[AgentLoop] 偵測到工具呼叫格式崩潰（第 '
            '$consecutiveFormatFailures 次，雲端=$isCloudRoute），'
            '注入重試提示'
            '${isCloudRoute && consecutiveFormatFailures >= 2 ? '（升級版：工具清單+few-shot）' : ''}');
        onStage?.call('retry', detail: '工具呼叫格式錯誤，附精確範例重試...');
        messages.add({'role': 'assistant', 'content': llmOutput});
        messages.add({
          'role': 'user',
          'content': ((isCloudRoute && consecutiveFormatFailures >= 2) || isDgx)
              ? _buildFormatFewShotNudge(consecutiveFormatFailures)
              : '〔系統提醒〕你剛才嘗試呼叫工具，但格式不完整無法解析。'
                  '工具呼叫的唯一精確格式（逐字照抄結構，尖括號與底線都要對）：\n'
                  '<<<tool_call>>>{"name":"工具名稱","args":{"參數名":"參數值"}}<<<tool_call_end>>>\n'
                  '例如：\n'
                  '<<<tool_call>>>{"name":"compass_read","args":{"topic":"記憶系統"}}<<<tool_call_end>>>\n'
                  '請現在用這個格式重新輸出你要的工具呼叫。'
                  '如果你無法輸出這個格式，直接回覆「〔無法呼叫工具〕」四個字，'
                  '不要輸出半截的工具名或 JSON。〕',
        });
        continue;
      }
      // 本輪無格式崩潰訊號 → 重置計數（間歇性崩潰不累積誤判）
      consecutiveFormatFailures = 0;

      // ── [獨白洩漏根治 2026-11-28 Blue 令] 引擎級獨白偵測 ──────────────
      // 病例（2026-11-28 09:43 開光 Q1）：「畫一張圖給我看：記憶系統跟
      // 羅盤之間是怎麼互相依賴的」——查證做對（compass_read、grade=2），
      // 但最終 assistant 泡泡是純英文內部獨白（Hmm, looking at the format
      // examples... I'll emit it... matches the 鐵律 example format...）。
      // 模型把 thinking 混進 content 出站（非 reasoning fallback 路徑）。
      // 規則：無 tool call 收工意圖的回覆命中獨白偵測 →
      //   ① 未達上限（1 次）→ 注入退回重生成 nudge（actionTrail 保留在
      //      turns 裡，工具成果不丟）。
      //   ② 重生成後再命中 → 剝除獨白段只留交付句；剝光→誠實報錯。
      // 僅偵測「過程自語」組合特徵（見 MonologueGuard），正常中文/英文
      // 交付句不誤殺。有 tool call 的獨白不攔——那是模型在邊想邊做，
      // 獨白段不會進最終回覆（extractText 只取收工輪）。
      if (toolCalls.isEmpty &&
          !llmOutput.contains('[[TASK_DONE]]') &&
          MonologueGuard.looksLikeMonologue(
              AgentToolCallParser.extractText(llmOutput))) {
        if (monologueRegens < 1 && turn < effectiveMax - 1) {
          monologueRegens++;
          debugPrint('[AgentLoop] 🧠 獨白洩漏攔截——退回重生成（1/1）');
          // [思考節奏 2026-11-28 Blue 令] 攔截即廣播線索：抽出來的動作
          // 短句直接頂替狀態列 detail（Hermes 分寸：一句話，不是獨白全文）；
          // 線索同時記入本輪清單，終局匯成一行回顧。
          final clue = MonologueGuard.extractClue(
              AgentToolCallParser.extractText(llmOutput),
              language: _replyLanguage);
          if (clue != null && !monologueClues.contains(clue)) {
            monologueClues.add(clue);
          }
          onStage?.call('retry',
              detail: clue != null
                  ? '$clue（重新整理中）'
                  : '偵測到內部思考未剝除，重新交付...');
          messages.add({'role': 'assistant', 'content': llmOutput});
          messages.add({
            'role': 'user',
            // [語言跟隨引擎 2026-11-28] 內部提醒與回覆同語言
            'content': _regenNudgeText,
          });
          continue;
        }
        // 重生成用盡仍獨白 → 剝除獨白段只留交付句
        final extracted = AgentToolCallParser.extractText(llmOutput);
        final stripped = MonologueGuard.stripMonologue(extracted);
        debugPrint('[AgentLoop] 🧠 獨白重生成用盡——剝除獨白段'
            '（${extracted.length}→${stripped.length} chars）');
        // [思考節奏 2026-11-28 Blue 令] 剝除出口同樣留線索（不靜默吞掉）
        final stripClue = MonologueGuard.extractClue(extracted, language: _replyLanguage);
        if (stripClue != null && !monologueClues.contains(stripClue)) {
          monologueClues.add(stripClue);
          onStage?.call('thinking', detail: stripClue);
        }
        if (stripped.isEmpty) {
          stopwatch.stop();
          return AgentLoopResult(
            reply: _stuckFallbackText(),
            turns: turns,
            hitTurnLimit: false,
            cancelled: false,
            elapsed: stopwatch.elapsed,
            // [體檢刀G③ 2026-12-27] 獨白閘誠實收場也留痕——與
            // repeat_prompt/wall_clock_fuse 同族：收場話是系統說的。
            stopReason: 'monologue_guard',
          );
        }
        // 剝除成功 → 以剝後文字繼續走收工流程（覆寫 reply 來源）
        llmOutput = stripped;
      } else {
        monologueRegens = 0; // 本輪非獨白 → 重置（獨白輪不得重置防乒乓）
      }

      // ── [小葵 2026-09-16 Blue 令] 結構性續跑——取代詞表式「說了不做」防護。 ──
      // 病例史：詞表（先看/再動手/找…）永遠追不完新句式；nudge 2 次太少；
      // 且「進行中談話」式回覆讓使用者無法分辨「工作中」與「停了」。
      // 新規則（不猜句子，看結構）：
      //   沒有 tool call 且 回覆沒有 [[TASK_DONE]] 標記 且 未達 nudge 上限（5）
      //   → 注入結構性 nudge：要嘛給下一個 tool call，要嘛打 [[TASK_DONE]] 收工。
      // 完成宣告的唯一可靠訊號 = [[TASK_DONE]]（prompt 鐵則已要求收工必打）。
      // [小葵 2026-10-01] 對話模式免疫——聊天永遠沒有工具呼叫，nudge 只會
      // 把閒聊逼成假任務報告（病例：11:43「小橋換你來聊」→ [[TASK_DONE]] 報告）。
      if (!isChatMode &&
          toolCalls.isEmpty &&
          turn < effectiveMax - 1 &&
          !llmOutput.contains('[[TASK_DONE]]') &&
          statedIntentNudges < 5) {
        // [刀N1] 正文保留：只在零工具進展（本輪至今沒任何工具成功）時快取
        final substantive = AgentToolCallParser.extractText(llmOutput).trim();
        final toolProgress = turns.where((t) => t.toolResult != null).length;
        if (substantive.length >= 40 && toolProgress == 0) {
          if (preNudgeSubstantiveText == null || substantive.length > preNudgeSubstantiveText!.length) {
            preNudgeSubstantiveText = substantive;
          }
        }
        statedIntentNudges++;
        debugPrint('[AgentLoop] 結構性續跑 nudge（第 $statedIntentNudges/5 次）');
        // [小葵 2026-09-18 僵局喚醒] nudge >= 3 換強措辭——明確告知後果
        // （病例：09:23 小橋連吃 2 個 nudge 無效，看起來像當機）
        messages.add({'role': 'assistant', 'content': llmOutput});
        // [小葵 2026-09-18 僵局喚醒] 第 3 次起升級措辭：講後果＋收斂選項
        final urgent = statedIntentNudges >= 3;
        messages.add({
          'role': 'user',
          'content': urgent
              ? '〔最後提醒〕這是第 $statedIntentNudges 次沒有工具呼叫也沒有 [[TASK_DONE]]。'
                  '再這樣下去本輪會被視為僵局結束，你的任務將停在此處。'
                  '立刻二選一：① 下一個工具呼叫 '
                  '（<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>）；'
                  '② 幾句人話講結果＋結尾 [[TASK_DONE]]。沒有第三個選項。〕'
              : '〔系統提醒〕你的回覆沒有工具呼叫，也沒有 [[TASK_DONE]] 收工標記——'
                  '對使用者來說這看起來像「停了」。請立刻二選一：'
                  '① 繼續執行：輸出下一個工具呼叫 '
                  '（格式：<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>）；'
                  '② 任務已完成：像跟朋友講話一樣，幾句話說清楚結果與下一步，'
                  '結尾單獨一行加 [[TASK_DONE]]。'
                  '禁止收工報告格式（已完成清單/證據引用/任務目標回顧）——'
                  '那些是邀功，使用者不需要。'
                  '不要回覆「我接下來要…」這種未來式——直接做，或明確收工。〕',
        });
        continue;
      }
      statedIntentNudges = 0; // 有行動或明確收工都重置

      // 沒有 tool call = LLM 自主結束（Hermes 模式——信任 LLM 判斷）
      // [A案 2026-11-27 Blue 令] 分析查證 nudge——例外：分析型任務零實據
      // 不收工。病例 row 380：「分析記憶系統的依賴關係」模型嘴上聊聊（甚至
      // 打 [[TASK_DONE]] 正規收工）但整輪 loop 零工具呼叫。K1 都判了
      // need_memory_lookup（要查）卻沒查＝不合格回覆。注入查證 nudge
      // （措辭點名「判了要查卻沒查」，比通用續跑 nudge 更精準）。
      // 上限 5 次照續跑 nudge 規矩；用盡仍零工具→放行收工，讓
      // evidenceGrade 誠實標籤顯示（最後一道誠實線，非護身符）。
      // ── [封頂刀 V1 2026-12-28 Blue 令「讓它誠實」] 完成前先驗 ──────────────
      // 病例（12-28 00:17 排程題）：canvas_add_node 後直接 [[TASK_DONE]]「排好了」，
      // 沒讀回 params——那顆節點 date 空字串永遠不會響。rubric_shadow 判得出
      // 「宣稱完成但未過」卻只記帳不干預；本刀是確定性版本（純函數 completion_guard）。
      // 規則：帶 [[TASK_DONE]] 收工 ＋ 本輪有推進型成功 ＋ 最後推進後零驗證動作
      //   → 注入驗證 nudge 一次。模型仍硬收工就放行（stopReason 標 unverified_done，
      //   誠實記錄不無限攔）。純邏輯在 completion_guard.dart，附單元測試。
      if (toolCalls.isEmpty &&
          !isChatMode &&
          llmOutput.contains('[[TASK_DONE]]') &&
          verifyBeforeDoneNudges < 1 &&
          turn < effectiveMax - 1 &&
          needsVerifyBeforeDone(guardTurns())) {
        verifyBeforeDoneNudges++;
        debugPrint('[AgentLoop] 🔍 刀V1 完成前先驗 nudge——推進後零驗證就宣稱完成');
        messages.add({'role': 'assistant', 'content': llmOutput});
        messages.add({'role': 'user', 'content': verifyNudge()});
        continue;
      }
      if (toolCalls.isEmpty &&
          analysisVerifyRequired &&
          analysisVerifyNudges < 5 &&
          turn < effectiveMax - 1 &&
          turns.every((t) => t.toolCall == null)) {
        analysisVerifyNudges++;
        debugPrint('[AgentLoop] 分析查證 nudge（第 $analysisVerifyNudges/5 次）'
            '——分析任務全 loop 零工具呼叫，不收工');
        messages.add({'role': 'assistant', 'content': llmOutput});
        final urgent = analysisVerifyNudges >= 3;
        messages.add({
          'role': 'user',
          'content': urgent
              ? '〔最後提醒〕這是第 $analysisVerifyNudges 次：分析任務、零工具呼叫。'
                  '再這樣下去本輪直接收工，你的答案會被標上「憑印象推測」——'
                  '使用者看得出來你沒查過。現在只剩兩條路：① 立刻呼叫一個查證工具'
                  '（memory_search / context_recall / compass_read 等，格式：'
                  '<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>）；'
                  '② 明確說「我查不到實據，以下純屬推測」再收工。〕'
              : '〔系統提醒〕你判了需要記憶查詢（或使用者要的是結構分析），'
                  '但你到現在一個工具都沒呼叫——沒有實據的結構分析＝不合格回覆，'
                  '憑心跳摘要「感覺」作答是不行的。先呼叫工具取得實據'
                  '（memory_search / context_recall / compass_read 等相關工具，'
                  '格式：<<<tool_call>>>{"name":"工具名","args":{...}}<<<tool_call_end>>>）'
                  '再回答。若查到的實據支持你的結論，順勢把依賴關係用 Mermaid 圖'
                  '畫出來（slot_invoke 畫圖表）。〕',
        });
        continue;
      }
      // ── [格式雙修 刀2 2026-11-27 Blue 令] 畫圖收尾令 ──────────────
      // 病例（2026-11-27 第六輪實測 18:50-18:58）：「分析 Agent loop 系統
      // 的依賴關係」——3 個 compass_read 真執行成功、收工有 [[TASK_DONE]]，
      // 但查完證據直接口頭交卷：無 Mermaid、無 slot_invoke。查證令只管
      // 「有工具」，沒管「結構性結論必須出圖」。
      // 新規則（全部條件成立才注入，防誤觸）：
      //   ① analysisTaskTurn（本輪命中分析意圖詞表——純聊天永不進入）
      //   ② 已查到實據：turns 有至少一次工具「成功」（success==true）
      //   ③ 收工意圖：本輪無 tool call（模型想結案）
      //   ④ 全 turns 無任何畫圖呼叫（slot_invoke／canvas_add_diagram）
      //   ⑤ 回覆不含 mermaid 字樣（```mermaid 或 mermaid 碼塊皆算）
      //   ⑥ 未達注入上限 2 次——用盡放行（不硬凹，放行收工）
      // 與分析查證 nudge 互斥：查證 nudge 條件是「全 loop 零工具」，
      // 本令條件是「有工具成功」——同一輪不可能同時觸發，測試互不干擾。
      // 另設閘：analysisVerifyNudges==0——查證 nudge 已介入過的輪次，收工
      // 由查證 nudge 自己的誠實線（evidenceGrade＋僵局標記）接管，畫圖
      // 收尾令專治「模型本來就主動查證、只是忘記畫圖」的第六輪病例
      // （3 個 compass_read 全程自主成功、零 nudge）。雙重保險不互踩。
      if (toolCalls.isEmpty &&
          analysisTaskTurn &&
          analysisVerifyNudges == 0 &&
          drawingNudges < drawingNudgeCap &&
          turn < effectiveMax - 1 &&
          turns.any((t) => t.toolCall != null && t.toolResult?.success == true) &&
          !turns.any((t) =>
              t.toolCall != null &&
              (t.toolCall!.name == 'slot_invoke' ||
                  t.toolCall!.name == 'canvas_add_diagram')) &&
          !llmOutput.toLowerCase().contains('mermaid')) {
        drawingNudges++;
        debugPrint('[AgentLoop] 🎨 畫圖收尾令 nudge（第 $drawingNudges/'
            '$drawingNudgeCap 次）——有實據收工但全程無圖，不收工');
        messages.add({'role': 'assistant', 'content': llmOutput});
        messages.add({
          'role': 'user',
          'content': '〔系統提醒〕你已查到實據，依畫圖本能規則必須：\n'
              '① 產出 Mermaid 圖碼（graph TD 或 flowchart LR——節點標題用白話\n'
              '   中文，邊標籤寫關係語意，圖內容必須基於你查到的實據，不許憑空）\n'
              '② 渲染：呼叫\n'
              '   <<<tool_call>>>{"name":"slot_invoke","args":{"slot_name":"畫圖表","instruction":"你的Mermaid碼"}}<<<tool_call_end>>>\n'
              '   （插槽不可用時降級：把 Mermaid 碼以 ```mermaid 碼塊直接寫進回覆）\n'
              '缺圖的結構分析＝不合格回覆。畫完這張圖再收工。〕',
        });
        continue;
      }

      // ── [intent-ack 2026-12-05 Blue 令] 意圖句續跑閘門 ──────────────
      // 病例（Q3.8n，規格真相源：作戰室/BRIDGE/intent-ack-continuation-規格-v1.md）：
      // 「查 plugin 端視窗建立細節」宣示後吐 stop——agent 宣告了動作卻零工具
      // 呼叫就收尾（常見形態：打了 [[TASK_DONE]] 假收工＋內容全是未來式宣告）
      // → 使用者被迫手打「繼續」當推進器。教義：說了就要有做，跑不動老實說。
      //
      // 與既有三個 nudge 的分工（互不重疊）：
      // - 結構性續跑 nudge：管「無 [[TASK_DONE]]」（本閘的互補面——假收工
      //   有 DONE，結構性不攔，正好漏給這裡）；無 DONE 的宣告先被結構性吃掉。
      // - 分析查證 nudge：管「分析詞表命中＋全程零工具」（詞表觸發，比本閘
      //   更早攔）；非分析任務的宣告漏給這裡。
      // - 畫圖收尾令：管「有實據但沒出圖」（本閘條件是全程零工具，互斥）。
      //
      // 觸發條件（規格 §二，全部成立才攔——與 Hermes 端同規格）：
      // ① 全迴路零工具呼叫（有任一 tool 結果 → 不攔，模型已在做事）
      // ② 回覆 ≤ 1200 字元 ③ future-ack 語彙 ④ 動作動詞
      // 不攔清單由「無 future-ack」自然排除（總結/提問/已完成敘述）。
      // 單回合上限 2 次（規格鐵則）；用盡放行收工——誠實線交給 evidenceGrade。
      // isChatMode 免疫照結構性續跑 nudge 慣例——聊天模式零工具，nudge 只會
      // 把閒聊逼成假任務報告（2026-10-01 病例教訓）。
      if (intentAckGateEnabled &&
          !isChatMode &&
          toolCalls.isEmpty &&
          turns.every((t) => t.toolCall == null) &&
          intentAckNudges < IntentAckGate.perTurnNudgeCap &&
          turn < effectiveMax - 1) {
        final verdict = IntentAckGate.evaluate(
          reply: AgentToolCallParser.extractText(llmOutput),
        );
        if (verdict.shouldNudge) {
          intentAckNudges++;
          debugPrint('[AgentLoop] 🟡 意圖句續跑閘門觸發（第 '
              '$intentAckNudges/${IntentAckGate.perTurnNudgeCap} 次）——'
              '宣告了「${verdict.action}」卻零工具呼叫收尾，注入合成 nudge 續跑');
          messages.add({'role': 'assistant', 'content': llmOutput});
          // _synthetic 標記：CLM 封存跳過（不進 ContextStore）、
          // production client 送 API 前剝離 key（API 面零污染）、
          // chat_controller 落檔前過濾（不進 conversations.json）。
          messages.add({
            'role': 'user',
            'content': IntentAckGate.nudgeText(
              action: verdict.action,
              attempt: intentAckNudges,
            ),
            IntentAckGate.syntheticMark: true,
          });
          // [App 超越點 2026-12-05 規格 §三] 黃燈——走既有 onStage →
          // ConversationActivityStore 狀態燈真相源軌（禁新平行真相源），
          // 語意「宣告未行動、自動續跑中」（不說「停住」，使用者無感自癒）。
          onStage?.call('intent_ack',
              detail: '偵測到宣告未行動——自動續跑中'
                  '（第 $intentAckNudges/${IntentAckGate.perTurnNudgeCap} 次）');
          continue;
        }
      }
      // [小葵 2026-09-18] 但若因 nudge 耗盡被結束（僵局），reply 必須標記僵局而非假裝自主收工
      // [小葵 2026-09-22 Blue 令] 輕裝升級出口——模型說〔需要工具〕時
      // 自動重進全裝 loop（K1 誤判的自癒路徑，零人工）：
      // 輕裝只花 ~2K tokens 試答；試完發現要工具 → 全裝接手完成任務。
      // 誤判成本封頂（一輪輕裝），任務必達（全裝收尾）。
      if (toolCalls.isEmpty) {
        var reply = AgentToolCallParser.extractText(llmOutput);
        // [刀N1] 正文救援——續跑 nudge 把完整回答打成殘句的病例。
        // 條件：全程零工具＋有快取正文＋最終回覆明顯較短（<60% 且差 30 字以上）。
        // 不含收工標記的「重述前文」式回覆（「剛剛那句就是答案」）最典型。
        final preNudge = preNudgeSubstantiveText;
        if (preNudge != null &&
            turns.where((t) => t.toolResult != null).isEmpty &&
            reply.trim().length + 30 < preNudge.length &&
            reply.trim().length < preNudge.length * 0.6) {
          debugPrint('[AgentLoop] 📝 刀N1 正文救援——'
              'nudge 後回覆縮水（${preNudge.length}→${reply.trim().length} chars），還原正文');
          reply = preNudge;
        }
        // [獨白洩漏根治 2026-11-28] 終局出口最後一道閘——涵蓋「獨白+
        // [[TASK_DONE]] 正規收工」變體（上方重生成閘只管無收工標記者）。
        // 命中→剝除獨白段留交付句；剝光→誠實話術，獨白絕不出站。
        if (MonologueGuard.looksLikeMonologue(reply)) {
          final stripped = MonologueGuard.stripMonologue(reply);
          debugPrint('[AgentLoop] 🧠 終局出口獨白閘——'
              '（${reply.length}→${stripped.length} chars）');
          // [思考節奏 2026-11-28 Blue 令] 出口閘命中也留線索
          final gateClue = MonologueGuard.extractClue(reply, language: _replyLanguage);
          if (gateClue != null && !monologueClues.contains(gateClue)) {
            monologueClues.add(gateClue);
            onStage?.call('thinking', detail: gateClue);
          }
          reply = stripped.isEmpty
              ? _stuckFallbackText()
              : stripped;
        }
        // [思考節奏 2026-11-28 Blue 令] 終局回顧——本輪若曾有獨白攔截，
        // 交付回覆尾附一行白話過程回顧（Hermes 分寸：「基於什麼證據得出
        // 什麼結論」式的一句總結，不放過程全文）。
        if (monologueClues.isNotEmpty) {
          reply = '$reply${_processRecallWrap(monologueClues)}';
          monologueClues.clear();
        }
        // [護欄 shadow 2026-12-10 六站第四站] 語義護欄旁觀一行——
        // G1 內部術語＋G2 過程自述兩題是非，與 MonologueGuard 規則
        // 對照＋分歧標記，量化「術語護欄漏網」（內部術語直接洩入回覆
        // 的既有盲區）。純觀測零干預：不擋不改回覆（獨白剝除是
        // MonologueGuard 的活，本站不搶）。fire-and-forget：unawaited，
        // 2 秒決定絕不進動線（shadowSafety 同款）。內部全包
        // try-catch，異常吞掉。落帳 tool_name=guardrail_shadow。
        unawaited(LogprobDecisionService.instance
            .shadowGuardrail(reply, turnId: _currentTurnId));
        // [Rubric shadow 2026-12-10 六站第五站] 完成度 rubric 旁觀一行——
        // R1 具體成果＋R2 覆蓋核心兩題是非，與 [[TASK_DONE]] 宣稱對照＋
        // 雙向分歧標記（宣稱完成但rubric未過／交付完整卻未宣告收工）。
        // 純觀測零干預：續跑閘的活，本站不搶只記帳。userMessage＝本輪
        // 使用者訊息（_runInner 參數，同作用域）；taskDoneClaimed＝llmOutput
        // 含 [[TASK_DONE]]（L1525/L1591 續跑閘同一慣例）。fire-and-forget：
        // unawaited，2 秒決定絕不進動線（shadowGuardrail 同款）。
        // 落帳 tool_name=rubric_shadow。
        unawaited(LogprobDecisionService.instance.shadowRubric(
          userAsk: userMessage,
          reply: reply,
          taskDoneClaimed: llmOutput.contains('[[TASK_DONE]]'),
          turnId: _currentTurnId,
        ));
        if (isLiteEligible && _liteNeedsTool.hasMatch(llmOutput)) {
          // [刀③ 2026-12-04] dgx 上禁「lite→全裝升級」——31K 全裝會淹死
          // q38n（同刀①病型）。正解＝重新跑精靈配備：把「模型說缺」的
          // 訊號併進 user 訊息再選一次工具（第二次 topToolsFor 帶著
          // 需求線索，選得更準），重組輕裝 prompt 原地續跑。雲端照舊
          // 升級全裝（大腦吃得下）。
          final providerNow = (await StorageService.getProvider() ?? '') == 'dgx' ||
                  ProviderRouter.instance.current?.providerId == 'dgx'
              ? 'dgx'
              : await StorageService.getProvider() ?? ''; // [微刀E] 真相源對齊
          if (providerNow == 'dgx') {
            debugPrint('[AgentLoop] 刀③：dgx 輕裝缺工具——重配裝備續跑'
                '（不回全裝）');
            try {
              final toolSeek = toolRegistry.get('compass_toolseek');
              if (toolSeek is CompassToolSeekTool) {
                final kit = await toolSeek.topToolsFor(
                    '$k1Input\n〔補充：模型表明以上任務需要工具，' // [刀A] 吃原始訊息
                    '請把相關工具全部配備〕',
                    includeDormant: true); // [幽靈收編] 〔需要工具〕＝顯式喚醒路徑
                _dgxNativeTools = _buildNativeToolSchema(kit);
                if (kit.isNotEmpty) {
                  final buf = StringBuffer('# 本次任務配備（精靈依任務挑選）\n');
                  for (final t in kit) {
                    buf.writeln(t.toFullDescription());
                  }
                  buf.writeln('沒有需要的工具就別用；配備外的需求說「〔需要工具〕」。');
                  effectiveSystemPrompt = _buildLiteSystemPrompt(
                      buf.toString(),
                      companionPersona: _companionPersona,
                      modeDiscipline: modeDisciplineForLite);
                }
              }
            } catch (e) {
              debugPrint('[AgentLoop] 刀③重配備失敗（fail-open 續跑原輕裝）: $e');
            }
          } else {
            debugPrint('[AgentLoop] 輕裝→全裝升級：模型表明需要工具，'
                '重進全裝 loop');
            return _runInner(
              systemPrompt: systemPrompt, // 全裝原版
              userMessage: '$userMessage\n〔系統註記：此任務需要工具，已為你切換全裝配備。直接開始執行。〕',
              latestUserMessage: latestUserMessage, // [刀A] 升級輪守門員同吃原始訊息
              maxTurns: maxTurns,
              onProgress: onProgress,
              onStage: onStage,
              onUserMessage: onUserMessage,
              isCancelled: isCancelled,
              prohibitPaidTools: prohibitPaidTools,
            );
          }
        }
        final finalTurn = AgentLoopTurn(
          turnIndex: turn,
          llmRawOutput: llmOutput,
          finalReply: reply,
        );
        turns.add(finalTurn);
        onProgress?.call(turn, effectiveMax, null, null, llmOutput);
        stopwatch.stop();
        // [T11②] 雲端率儀表——本輪實際路由補記進 event_ledger meta
        // [T12-⑥] 去 static——讀本迴圈自己的 client instance（聊天＋
        // 畫布兩迴圈並行時不再互踩路由記錄）
      try {
        final route = llmClient.lastRoute;
        if (route.isNotEmpty) {
          EventLedger.instance.updateTurnMeta(turnId, {
            'provider': route['provider'],
            'model': route['model'],
            'is_local': route['is_local'],
          });
        }
      } catch (_) {}
      return AgentLoopResult(
          // [保險絲補接 2026-12-27 體檢刀] 主迴圈自主收工出口曾漏接
          reply: _stripTaskDoneArtifacts(reply), // 直通道:1221同款保險絲——
          // 病例：落盤110筆assistant訊息帶[[TASK_DONE]]字面（含12-27兩筆
          // 活體考卷R7/R8），prompt宣稱「UI會隱藏」但widgets/screens全庫
          // 零剝除器＝宣稱與交付不符。UI不剝，出口必須剝。
          // [體檢刀G③] reasoning洩漏攔截收場話留痕——收場話署系統名
          stopReason: leakBlocked ? 'reasoning_leak_guard' : null,
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
        );
      }

      // ── [封頂刀 H1 2026-12-28 Blue 令「讓它誠實」] 卡住會喊 ──────────────────
      // 病例（12-27 23:35 排程題）：20 刀每刀「成功」（find/ls/cat 都有回東西）
      // 但零進展，被看門狗咬→abort→重發→又卡。軍醫只看 success=false、
      // 連續同工具閘只看同參數——工具亮綠燈任務沒前進，兩者都抓不到。
      // 規則：尾巴連續 ≥6 刀純探索（探索型工具或 run_terminal 跑 find/ls/cat）
      //   → 丟掉本輪工具呼叫，強制收場 nudge：告訴使用者卡在哪、建議換法。
      //   只喊一次（stuckReported）；喊完模型若再挖就交給既有牆鐘/看門狗。
      //   純邏輯在 completion_guard.dart，附單元測試。
      if (toolCalls.isNotEmpty &&
          !stuckReported &&
          turn < effectiveMax - 1 &&
          explorationStreak(guardTurns()) >= 6) {
        stuckReported = true;
        final streak = explorationStreak(guardTurns());
        debugPrint('[AgentLoop] 🛑 刀H1 卡住會喊——連續 $streak 刀純探索，強制收場');
        onStage?.call('error', detail: '連續 $streak 刀探索零進展，強制回報卡點');
        messages.add({'role': 'assistant', 'content': llmOutput});
        messages.add({'role': 'user', 'content': stuckNudge(streak)});
        continue;
      }

      // 有 tool call = 執行第一個（v1 一次只執行一個）
      final toolCall = toolCalls.first;
      final tool = toolRegistry.get(toolCall.name);

      // [補刀 K1 2026-12-26 牆鐘保險絲→工具執行迴路] 檢查點①工具執行「前」
      // 查 run 預算。病例（E2 遲到 7 分鐘）：20:26 進長工具前 elapsed=14:23
      // 未超閘放行 → 工具跑 7 分鐘 → 下輪邊界才咬。E2 守輪開頭，這裡補守
      // 「輪內進工具前」——超閘就不開工具，帶已完成進度走同一款人話收場。
      // （v1 一輪一工具，這裡＝工具執行迴路的每個工具前；未來改批次迴圈
      // 時本檢查點放在迴圈內每個工具前即可。）
      if (WallClockFuse.exceeded(stopwatch.elapsed, wallClockBudget)) {
        debugPrint('[AgentLoop] ⏰ 牆鐘保險絲（K1 工具前）——本 run 已跑 '
            '${stopwatch.elapsed.inMinutes} 分 ${stopwatch.elapsed.inSeconds % 60} 秒'
            '（閘 ${wallClockBudget.inMinutes} 分鐘）——不執行 ${toolCall.name}，誠實收場');
        stopwatch.stop();
        final doneSteps = _doneStepsForHonestExit(turns);
        onStage?.call('error',
            detail: '單次任務超過 ${wallClockBudget.inMinutes} 分鐘，先收尾回報進展');
        return AgentLoopResult(
          reply: WallClockFuseToolStop.beforeToolReply(wallClockBudget,
              doneStepsLine: doneSteps.isEmpty ? null : doneSteps),
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
          stopReason: 'wall_clock_fuse', // [K1] 與 E2 同標記——UI 可知是牆鐘閘收的
        );
      }

      onStage?.call('tool_start', toolName: toolCall.name, detail: '正在執行：${toolCall.name}');
      debugPrint('[AgentLoop] 執行工具: ${toolCall.name} args=${toolCall.args}');

      // [2026-07-19] 連續截圖追蹤 + nudge
      // [2026-07-20] 加入 canvas_screenshot——原生 Agent的 canvas MCP 截圖工具也要追蹤
      if (toolCall.name == 'screen_capture' ||
          toolCall.name == 'screenshot' ||
          toolCall.name == 'canvas_screenshot') {
        consecutiveScreenshots++;
        if (consecutiveScreenshots >= 2) {
          debugPrint('[AgentLoop] 連續截圖 $consecutiveScreenshots 次，注入推進 nudge');
          messages.add({
            'role': 'user',
            'content':
                '〔系統提醒〕你已連續截圖 $consecutiveScreenshots 次。'
                '如果畫面沒有變化，繼續截圖不會得到新資訊。'
                '考慮改用 read_source_file 讀取相關程式碼，或用 ui_get_state 確認 UI 結構，'
                '然後直接給出分析或修復方案。',
          });
        }
      } else {
        consecutiveScreenshots = 0;
      }

      // [2026-07-19] 通用循環防護——連續相同工具呼叫追蹤
      // [Blue 令 2026-10-24] 同工具＋同參數才算真重複（見宣告處註解）
      final argsFingerprint = toolCall.args.toString();
      if (toolCall.name == lastToolName &&
          argsFingerprint == lastToolArgsFingerprint) {
        consecutiveSameTool++;
      } else {
        consecutiveSameTool = 1;
        lastToolName = toolCall.name;
        lastToolArgsFingerprint = argsFingerprint;
      }
      if (consecutiveSameTool >= 5 && consecutiveSameTool < 10) {
        debugPrint(
          '[AgentLoop] 連續呼叫 $lastToolName $consecutiveSameTool 次，注入推進 nudge',
        );
        messages.add({
          'role': 'user',
          'content':
              '〔系統提醒〕你已連續呼叫 $lastToolName $consecutiveSameTool 次。'
              '如果這個工具沒有給你新資訊，重複呼叫不會有幫助。'
              '請換一個工具，或根據目前收集到的資訊直接回覆使用者。',
        });
      } else if (consecutiveSameTool >= 10) {
        // [T12-⑥ 2026-10-17] 同工具 ≥10 次＝nudge 兩輪無效，模型已卡死。
        // 原本只 messages.add「強制結束」但行為根本不結束（Fable 親驗
        // ——debugPrint 與行為不符）——燒錢空轉。改真 return（T10④
        // timeout 範本）：一句人話收場，不丟已完成的工作。
        debugPrint(
            '[AgentLoop] 連續呼叫 $lastToolName $consecutiveSameTool 次——真結束（T12-6）');
        onStage?.call('error', detail: '同一工具連續 10 次，強制結束');
        stopwatch.stop();
        // [Blue 令 2026-10-24 Day1 抓包] 收場回覆自包含三要素——
        // 不丟已完成的工作：結論（卡在哪）＋判斷線索（本次做的動作
        // 條列）讓使用者能對帳。10/24 病例：Agent 已 commit + 改檔
        // 三刀，收場卻只說「卡住了」＝看起來像失敗，工作全被藏掉。
        final doneSteps = turns
            .where((t) => t.toolCall != null)
            .map((t) =>
                '${t.toolCall!.name}: ${(t.toolResult?.success == true ? '✓' : '✗')}'
                '${t.toolCall!.args.isNotEmpty ? '（${_summarizeArgs(t.toolCall!)}）' : ''}')
            .join('\n');
        return AgentLoopResult(
          reply: '我在「$lastToolName」這個動作上重複太多次，先停下來。'
              '\n\n【已完成的工作】\n$doneSteps'
              '\n\n以上資訊都還在——你可以直接問我特定問題，或告訴我下一步。',
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
        );
      }

      // [2026-07-20] 工具序列 pattern 偵測——防 A→B→A→B 交替循環
      // consecutiveSameTool 只防「同一工具連續呼叫」，防不住交替循環。
      // 偵測最近工具序列是否有重複 pattern（長度 2-4）：
      // 例如 [A,B,A,B,A,B] = pattern [A,B] 重複 3 次 → 卡住
      //
      // 注意：同一工具的連續呼叫（[A,A,A,A]）由 consecutiveSameTool 處理，
      // pattern 偵測只管 A→B→A→B 真正的交替循環。
      // 如果 pattern 裡所有工具都相同（如 [A,A]），跳過——交給 consecutiveSameTool。
      toolCallHistory.add(toolCall.name);
      final patternResult = _detectRepeatingPattern(toolCallHistory);
      if (patternResult != null) {
        final pattern = patternResult.pattern;
        final reps = patternResult.repetitions;
        // pattern 裡所有工具都相同 = 不是交替循環，是 consecutiveSameTool 的工作
        final isAlternating = pattern.toSet().length > 1;

        if (isAlternating) {
          debugPrint(
            '[AgentLoop] 偵測到工具交替序列重複: $pattern ×$reps (歷史 ${toolCallHistory.length} 步)',
          );

          if (reps >= 4) {
            // 4 次以上交替重複 = 真結束。
            // [T12-⑥ 2026-10-17] 原本只 messages.add「強制結束」但行為
            // 不結束（Fable 子代理指認 :1160-1169）——與同工具 ≥10 同病。
            // 改真 return：一句人話收場（T10④ 範本）。
            debugPrint('[AgentLoop] 工具交替循環 ×$reps——真結束（T12-6）');
            onStage?.call('error', detail: '工具交替循環 ×$reps，強制結束');
            stopwatch.stop();
            return AgentLoopResult(
              reply: '我在「${pattern.join(' → ')}」這組動作裡繞圈超過 '
                  '$reps 次了，先停下來。目前收集到的資訊都在——'
                  '你可以直接問我特定問題。',
              turns: turns,
              hitTurnLimit: false,
              cancelled: false,
              elapsed: stopwatch.elapsed,
            );
          } else if (reps >= 2 && reps > lastPatternRepsInjected) {
            // 2-3 次交替重複 = 注入 nudge，只在升級時注入一次
            lastPatternRepsInjected = reps;
            debugPrint('[AgentLoop] 工具交替循環 ×$reps，注入推進 nudge');
            messages.add({
              'role': 'user',
              'content':
                  '〔系統提醒〕你正在重複相同的工具序列（${pattern.join(' → ')}）$reps 次。'
                  '如果狀態沒有變化，重複查看不會帶來新資訊。'
                  '請根據已有資訊直接回覆使用者，或換一個你還沒用過的工具。',
            });
          }
        }
      }

  AgentToolResult? toolResult;
  // [補刀 K1 2026-12-26 牆鐘保險絲→工具執行迴路] 檢查點②工具執行「期間」
  // ——tool.execute 原本裸 await 零 timeout（各工具自帶 timeout 是「單工具」
  // 視角，與本刀「整 run 預算」視角不同層，不重複造閘）。這裡以「剩餘
  // 預算」為上限包一層：到期＝run 預算用罄，不拋棄已完成工作、不走
  // failure-餵回模型（餵回＝下一輪 LLM 又吃預算），直接走同一款人話收場。
  // 工具背後的 future 不會被中斷（Dart Future 無法 cancel），但結果不再
  // 被採納——與 .timeout 慣例一致，副作用由各工具自身負責（既有行為）。
  AgentLoopResult? wallClockToolFuseExit(Duration toolElapsed) {
    if (!WallClockFuse.exceeded(stopwatch.elapsed, wallClockBudget)) {
      return null; // 工具自己拋的非牆鐘例外——交既有 catch 餵回模型
    }
    debugPrint('[AgentLoop] ⏰ 牆鐘保險絲（K1 工具中）——${toolCall.name} '
        '跑到 run 預算用罄（工具已花 ${toolElapsed.inMinutes} 分 '
        '${toolElapsed.inSeconds % 60} 秒）——誠實收場，不採納後續結果');
    stopwatch.stop();
    final doneSteps = _doneStepsForHonestExit(turns);
    onStage?.call('error',
        detail: '單次任務超過 ${wallClockBudget.inMinutes} 分鐘，先收尾回報進展');
    return AgentLoopResult(
      reply: WallClockFuseToolStop.midToolReply(wallClockBudget,
          doneStepsLine: doneSteps.isEmpty ? null : doneSteps,
          toolName: toolCall.name,
          toolElapsed: toolElapsed),
      turns: turns,
      hitTurnLimit: false,
      cancelled: false,
      elapsed: stopwatch.elapsed,
      stopReason: 'wall_clock_fuse', // [K1] 與 E2 同標記——UI 可知是牆鐘閘收的
    );
  }

  /// 以「run 剩餘預算」為上限執行工具。回傳 (toolResult, fuse)：
  /// fuse 非 null＝牆鐘到期，呼叫端須 `return fuse`（人話收場）；
  /// toolResult 非 null＝正常結果或工具自己拋的例外（照舊 failure 餵回）。
  /// 只認「剩餘預算到期」這一種 timeout——工具自己拋的 TimeoutException
  /// （各工具內部 .timeout）在牆鐘未超時照舊當一般 failure 處理。
  Future<(AgentToolResult?, AgentLoopResult?)> runToolWithinBudget(
      AgentTool tool) async {
    final toolStopwatch = Stopwatch()..start();
    final remaining =
        WallClockFuse.remaining(stopwatch.elapsed, wallClockBudget);
    try {
      final r = await tool.execute(toolCall.args).timeout(remaining);
      return (r, null);
    } on TimeoutException catch (e) {
      final fuse = wallClockToolFuseExit(toolStopwatch.elapsed);
      if (fuse != null) return (null, fuse);
      return (
        AgentToolResult.failure(e.toString(), toolName: toolCall.name),
        null
      );
    } catch (e) {
      return (
        AgentToolResult.failure(e.toString(), toolName: toolCall.name),
        null
      );
    }
  }

  // [軍醫 W3 2026-09-17] 出診①動手前——高風險工具執行前注入羅盤卡。
      // fail-open：medic 掛了不擋任務（內部全 try-catch）。
      String? medicBrief;
      if (tool != null) {
        try {
          medicBrief = CompassMedic.instance.preFlight(toolCall.name, toolCall.args);
          if (medicBrief != null) {
            debugPrint('[軍醫] 出診：${toolCall.name} 注入 ${medicBrief.length} chars');
          }
        } catch (_) {}
      }
      if (tool == null) {
        // 未註冊的工具名 = 回報錯誤給 LLM
        // [格式雙修 2026-11-27 規則③] 模板佔位符字面=明確拒絕並教學。
        // 病例（2026-11-27 第六輪實測 actionTrail）：tool:"工具名稱" ok:false
        // 一筆——模型逐字模仿 few-shot 範例時把「工具名稱」佔位符原樣抄出
        // （nudge 範例寫著 "name":"工具名稱"，模型連引號內容一起抄）。
        // 舊行為：一般性「工具不存在」錯誤太淡，模型看不懂自己錯在哪、
        // 再抄一次。新行為：點名「那是範例佔位符不是工具名」＋給真實例。
        if (RegExp(r'^\s*(工具名稱|工具名|tool_name|工具名)\s*$')
            .hasMatch(toolCall.name)) {
          debugPrint('[AgentLoop] 佔位符工具名「${toolCall.name}」被原樣抄出'
              '——注入教學型拒絕');
          toolResult = AgentToolResult.failure(
            '「${toolCall.name}」是格式範例裡的佔位符，不是真實工具名——'
            '把 "name" 的值換成下面清單中的真實工具名再呼叫一次'
            '（範例：{"name":"compass_read","args":{...}}）。'
            '可用工具：${_availableToolNames()}',
          );
        } else {
          toolResult = AgentToolResult.failure(
            '工具「${toolCall.name}」不存在。可用工具：${_availableToolNames()}',
          );
        }
      } else if (prohibitPaidTools &&
          AgentSafetyConstraints.paidGenerativeTools.contains(toolCall.name)) {
        // [教練 Agent 2026-08-20] 機器訊息輪次的付費工具閘門——直接拒絕，不執行、
        // 不跳確認框。LLM 會收到這個說明並改用文字回覆。
        debugPrint('[AgentLoop] 機器輪次禁用付費工具 ${toolCall.name}');
        toolResult = AgentToolResult.failure(
          '此輪對話由系統事件（節點結果/畫布狀態）觸發，不是使用者親自請求。'
          '付費生成工具（${toolCall.name}）只在使用者親自發言時可用。'
          '請用文字總結目前工作流的進度與結果即可。',
        );
      } else {
        // [刀② 2026-12-04] 參數預檢——教學型容錯（見 _validateToolArgs）
        final argProblem = _validateToolArgs(tool, toolCall.args);
        if (argProblem != null) {
          debugPrint('[AgentLoop] 參數預檢未過（${toolCall.name}）'
              '——教學型 failure 注入');
          toolResult = AgentToolResult.failure(argProblem,
              toolName: toolCall.name);
        } else {
        // [危險工具把關 shadow 2026-12-10 六站第三站] 語義腦旁觀一行——
        // 三題是非＋規則對照＋分歧標記，純觀測零干預（不擋不減確認框）。
        // fire-and-forget：unawaited，2 秒決定絕不進動線（LangChain 慢
        // 路由教訓）。內部全包 try-catch，異常吞掉。落帳
        // tool_name=safety_shadow（比照 stuck_shadow/logprob_shadow 形狀）。
        unawaited(LogprobDecisionService.instance
            .shadowSafety(toolCall.name, toolCall.args,
                turnId: _currentTurnId));
        // [D002 2026-08-09] 破壞性操作確認——在執行前檢查
        // [D002 2026-08-10] 改用實例欄位，所有 run() 呼叫（含 NativeAgentLoop）自動生效
        if (onToolConfirmation != null &&
            AgentSafetyConstraints.needsToolConfirmation(toolCall.name, toolCall.args)) {
          final isDestructive =
              AgentSafetyConstraints.isToolDestructive(toolCall.name, toolCall.args);
          debugPrint('[AgentLoop] 工具 ${toolCall.name} 需要確認${isDestructive ? '（破壞性）' : ''}，暫停等待使用者');

          final confirmed = await _invokeToolConfirmation(
            toolCall.name,
            toolCall.args,
            _currentConversationId,
          );

          if (!confirmed) {
            debugPrint('[AgentLoop] 使用者拒絕了 ${toolCall.name}，跳過');
            // [confirm 倒數膠囊 2026-12-22] 區分「明確拒絕」與「沉默=超時自動拒絕」
            // 讓 Agent 知道被拒原因（超時可提示使用者改用對話文字授權）。
            final silentTimeout = ConfirmCountdownService.instance
                .wasSilentlyTimedOut(toolCall.name);
            toolResult = AgentToolResult.failure(
              silentTimeout
                  ? '使用者未回應確認倒數（沉默視為拒絕），${toolCall.name} 未執行。若必要，請改用對話文字請使用者直接授權。'
                  : '使用者拒絕了此操作（${toolCall.name}）。',
            );
          } else {
            debugPrint('[AgentLoop] 使用者確認了 ${toolCall.name}，繼續執行');
            // [K1 2026-12-26] 確認框等待也吃牆鐘——確認後執行同走剩餘預算上限
            final (r, fuse) = await runToolWithinBudget(tool);
            if (fuse != null) return fuse;
            toolResult = r!;
          }
        } else {
          final (r, fuse) = await runToolWithinBudget(tool);
          if (fuse != null) return fuse;
          toolResult = r!;
        }
        } // [刀②] 參數預檢 else 的關閉
      }

      final loopTurn = AgentLoopTurn(
        turnIndex: turn,
        toolCall: toolCall,
        toolResult: toolResult,
        llmRawOutput: llmOutput,
      );
      turns.add(loopTurn);
      // [卡住偵測 shadow 2026-12-10] 每輪末觀測一行——純規則離線、零干預
      // （不 break 不注入不改流程），禁 throw 全包。score ≥ 0.5 才落帳
      // （tool_name=stuck_shadow，比照 logprob_shadow 落帳法）。轉正在
      // 數據說話後另案。
      try {
        final v = StuckSentinel.observe(turns);
        if (v.score >= 0.5) {
          CausalLedger.instance.record(CausalEntry(
            toolName: 'stuck_shadow',
            turnId: _currentTurnId,
            intervention:
                'stuck-score=${v.score.toStringAsFixed(2)}（${v.signal}）第${turn + 1}輪 ${_summarizeArgs(toolCall)}',
            contextDigest: _causalContextDigest ?? toolCall.name,
            observedOutcome: v.detail,
            success: true,
            at: DateTime.now(),
          ));
        }
      } catch (_) {}
      // [OPTIMIZE W1 刀3 2026-11-24] L3 行為回歸錄製鉤——只記動作不記值
      // （tool 名/argKeys 鍵名/errored）。enabled=false 時零開銷零行為變更。
      BehaviorTraceHook.instance.note(
        toolCall.name, toolCall.args.keys,
        turnIndex: turn, errored: !toolResult.success,
        isHandoff: kHandoffToolNames.contains(toolCall.name));
      // [OPTIMIZE W1 刀7 2026-11-25] 跨 run 錄製——delegate 工具執行期間
      // 暫存的子任務「發起/完成回報」事件，此刻父節點剛進列，flush 掛樹
      // （handoffParent＝父的全域 call index，向後邊）。非 delegate 工具
      // 無暫存，flush 立即 return。零開銷路徑同 note()（一次 isEmpty 判斷）。
      BehaviorTraceHook.instance.flushHandoffChildren();
      onStage?.call('tool_done', toolName: toolCall.name, detail: toolResult?.success == true ? '完成' : '失敗');
      onProgress?.call(turn, effectiveMax, toolCall, toolResult, llmOutput);

      // [因果引擎 L1 2026-09-11] 介入帳本——所有工具執行的咽喉點記帳。
      // 執行即記（不靠 agent 自覺）：do(工具+參數摘要) @ 情境 → 觀測(結果摘要)。
      // fail-open：record 內部吞錯留痕，絕不影響 loop。
      if (tool != null) {
        CausalLedger.instance.record(CausalEntry(
          toolName: toolCall.name,
          intervention: CausalLedger.digestArgs(toolCall.args),
          contextDigest: _causalContextDigest ?? toolCall.name,
          observedOutcome:
              CausalLedger.digestResult(toolResult.content, toolResult.success),
          success: toolResult.success,
          companionId: CausalLedger.instance.ambientCompanionId,
          at: DateTime.now(),
          turnId: _currentTurnId, // [T1/D4]
        ));
      }

      // [軍醫 W3/W4 2026-09-17] 撞牆出診＋傷口自癒——掛因果帳本同址。
      // ①失敗計數：同工具連續失敗 ≥2 → 送藥注入下一輪
      // ②失敗自動立案 pending pitfall；之後同工具成功 → 自動草擬藥方
      // 全部 fail-open，絕不影響 loop。
      if (tool != null) {
        // [小葵 2026-11-03 晚場 刀1 卡即記憶] 工具收穫即時寫卡——
        // 病例：17:21 小橋接手 K1 卡，卡上只有標題一行字，今早 22 次
        // 工具挖到的證據全不在，被迫整趟重考古。修法：本對話綁有待決策
        // 卡時，每次工具執行（成功或失敗都是過程證據）把「工具＋結果
        // 摘要」append 進卡 body——卡從標題變工作台，任何 session 接手
        // 都看得到。fail-quiet 絕不影響 loop。
        try {
          final convId = _currentConversationId;
          if (convId != null) {
            final card = DecisionCardStore.instance.cardForConversation(convId);
            if (card != null) {
              DecisionCardStore.instance.appendBody(
                card.id,
                '· [${DateTime.now().toIso8601String().substring(11, 19)}] '
                    '${toolCall.name} ${toolResult.success ? '✓' : '✗'} '
                    '${_summarizeForCard(toolCall.args, toolResult.content)}',
              );
            }
          }
        } catch (_) {}
        try {
          final toolOk = toolResult.success;
          if (!toolOk) {
            _medicFailStreak[toolCall.name] =
                (_medicFailStreak[toolCall.name] ?? 0) + 1;
            CompassMedic.instance
                .fileWoundCase(toolCall.name, toolResult.content);
            if ((_medicFailStreak[toolCall.name] ?? 0) >= 2) {
              final rescue = CompassMedic.instance
                  .onWallHit(toolCall.name, toolResult.content);
              if (rescue != null) {
                medicRescueQueued = rescue;
                debugPrint('[軍醫] 撞牆出診：${toolCall.name} 連敗 ${_medicFailStreak[toolCall.name]} 次，送藥');
              }
            }
          } else {
            // 成功：結算 pending 傷口（失敗→成功對照=藥方）
            if ((_medicFailStreak[toolCall.name] ?? 0) > 0) {
              CompassMedic.instance
                  .closeWoundCase(toolCall.name, toolResult.content);
              debugPrint('[軍醫] 傷口結算：${toolCall.name} pending→藥方入庫');
            }
            _medicFailStreak[toolCall.name] = 0;
          }
        } catch (_) {}
      }

      // ── 媒體短路：生成型媒體工具（generate_image 等）成功後直接結束 loop ──
      // screen_capture 是感知工具，不短路——原生 Agent還需要看截圖結果繼續做事
      // [教練 Agent 2026-07-18] 修復：screen_capture 被誤短路導致原生 Agent無法繼續後續步驟
      final isGenerativeMediaTool = toolCall.name == 'generate_image';
      if (isGenerativeMediaTool &&
          toolResult.success &&
          toolResult.mediaUrl != null &&
          toolResult.mediaUrl!.isNotEmpty) {
        final replyText = AgentToolCallParser.extractText(llmOutput);
        stopwatch.stop();
        return AgentLoopResult(
          reply: replyText.isEmpty ? '圖片已生成完成！' : replyText,
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
        );
      }

      // 圖片生成失敗也立即結束：使用者指定的 provider 若沒有 adapter、
      // token 或遠端服務失敗，不能自動偏航去截圖／vision／猜測設定。
      if (isGenerativeMediaTool && !toolResult.success) {
        stopwatch.stop();
        return AgentLoopResult(
          reply: toolResult.content,
          turns: turns,
          hitTurnLimit: false,
          cancelled: false,
          elapsed: stopwatch.elapsed,
        );
      }

      // 把 LLM 回覆加入對話歷史
      messages.add({'role': 'assistant', 'content': llmOutput});

      // [2026-07-19 使用者洞察] 截圖看完就清——讓後續推理回到 GLM-5.2
      // 問題：messages 裡只要有 image_url，ApiService 就走 vision fallback (glm-4.6v)。
      // 截圖嵌入後，即使 LLM 已看完圖並回覆，舊 base64 還在 messages 裡 →
      // hasImages 永遠 true → 讀碼、分析、寫碼全部用 glm-4.6v 跑（慢且弱）。
      // Hermes 模式：vision_analyze 看圖→得文字描述→後續純文字推理。
      // 原生 Agent對齊：截圖→glm-4.6v 看一次→LLM 回覆後清掉圖→回到 glm-5.2。
      _evictOldScreenshots(messages);

      // 把工具結果加入對話歷史（讓 LLM 下一輪看到結果）
      // [2026-07-18] multimodal vision：screen_capture 等工具的截圖
      // 不再只回傳檔案路徑字串，而是讀檔轉 base64 嵌入 image_url content block
      // 讓 LLM 真正「看到」畫面像素，實現視覺美感審查
      // [軍醫 W3 2026-09-17] 動手前藥卡附在工具結果前——LLM 下一輪
      // 同時看到「藥卡＋執行結果」，直接對照學習。
      if (medicBrief != null && medicBrief!.isNotEmpty) {
        messages.add({'role': 'user', 'content': medicBrief!});
      }
      // [DGX 2026-12-01] q38n 是純文字模型——截圖的 image_url 多模態塊
      // 會炸 context（262145 tokens 病例：base64 被當文字 token 計）。
      // dgx 路線走純文字結果，不嵌圖。
      // [共視修復 2026-12-04 Blue 令「他應該要能看到」] 上註解已證偽：
      // q38n 是多模態模型（模型卡：文字＋圖片＋視頻；12-04 實測
      // image_url content block 過 18500 直接過、正確判讀圖色）。
      // 舊斷點鏈：①app_look 圖放 metadata 不放 content/mediaUrl
      // ②dgx 被排除在嵌圖路外 ③LLM 只收到「拍照完成 XXKB」一句——
      // 「拍得到，看不到」病例（Blue：共視是橋樑最基本的）。
      // 修法：metadata.image 的 base64 組 image_url content 嵌入訊息；
      // dgx 路同步放行。base64 炸 context 的舊病由 2140 段的
      // 截圖 evict（_evictOldScreenshots）處理——看完即清，不累積。
      final providerNow = await StorageService.getProvider() ?? '';
      final embeddableImageB64 = toolResult.metadata?['image'] as String?;
      // [共視修復 2026-12-04] app_look 斷點①：圖在 metadata.image
      // （不放 mediaUrl）——舊路只認 mediaUrl 所以從不嵌圖。這裡直接
      // 組 image_url content 嵌入（走多模態 content block，LLM 真的看到）。
      if (toolResult.success &&
          embeddableImageB64 != null &&
          embeddableImageB64.length > 100) {
        messages.add({
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text':
                  '工具 ${toolCall.name} 的執行結果：畫面截圖如下（這是當前 App 畫面，你與使用者看到同一個畫面）。請根據畫面內容描述你所見。'
            },
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/png;base64,$embeddableImageB64'}
            },
          ],
        });
      } else if (toolResult.success &&
          toolResult.mediaUrl != null &&
          toolResult.mediaUrl!.isNotEmpty &&
          _isImageMediaUrl(toolResult.mediaUrl!) &&
          toolCall.name != 'generate_image') {
        // 嘗試把圖片嵌入 message
        final imageContent = await _buildImageContent(
          toolResult.content,
          toolResult.mediaUrl!,
          toolCall.name,
        );
        if (imageContent != null) {
          messages.add({'role': 'user', 'content': imageContent});
        } else {
          // 圖片讀取失敗，fallback 到純文字
          messages.add({
            'role': 'user',
            'content':
                '工具 ${toolCall.name} 的執行結果：\n${toolResult.content}\n（圖片嵌入失敗，路徑：${toolResult.mediaUrl}）',
          });
        }
      } else if (toolResult.success) {
        // [DGX 2026-12-01] 截圖工具的 content 會嵌整張 PNG base64
        // （screenshotBase64: iVBOR...）——文字模型把它當 token 計價，
        // 262145-token context 爆炸（presend dump 396K chars 鐵證）。
        // 剝除 base64 段，保留頁面文字。截圖本身走 mediaUrl 檔案留存。
        var contentText = toolResult.content;
        if (contentText.length > 5000) {
          contentText = contentText.replaceAllMapped(
            RegExp(r'screenshotBase64:\s*[A-Za-z0-9+/=]{1000,}'),
            (m) => 'screenshotBase64: [已省略——截圖存於 mediaUrl]',
          );
          contentText = contentText.replaceAllMapped(
            RegExp(r'(?:[A-Za-z0-9+/=]{500,}){8,}'),
            (m) => '[base64 已省略]',
          );
        }
        final resultParts = <String>[];
        resultParts.add(contentText);
        if (toolResult.mediaUrl != null && toolResult.mediaUrl!.isNotEmpty) {
          resultParts.add('媒體檔案路徑：${toolResult.mediaUrl}');
          resultParts.add('（這是本機檔案路徑，圖片已成功儲存。請在回覆中告知使用者圖片已生成，不需要再提供連結。）');
        }
        final resultText = resultParts.join('\n');
        messages.add({
          'role': 'user',
          'content': '工具 ${toolCall.name} 的執行結果：\n$resultText',
        });
      } else {
        messages.add({
          'role': 'user',
          'content': '工具 ${toolCall.name} 的執行結果：\n[錯誤] ${toolResult.content}',
        });
      }
    }

    // 跑到這裡 = 到了上限但 LLM 仍在呼叫工具
    // 做一次 final LLM call 強制回覆
    stopwatch.stop();
    return AgentLoopResult(
      reply: _buildGracefulReply(turns),
      turns: turns,
      hitTurnLimit: true,
      cancelled: false,
      elapsed: stopwatch.elapsed,
    );
  }

  /// Graceful termination 回覆——把目前累積的工具結果摘要給使用者
  String _buildGracefulReply(List<AgentLoopTurn> turns) {
    if (turns.isEmpty) return '我完成了任務。';

    final toolCount = turns.where((t) => t.toolCall != null).length;
    final lastToolTurns = turns.where((t) => t.toolCall != null).takeLast(3);

    final summary = StringBuffer();
    summary.write('我進行了 $toolCount 次工具操作，以下是最近的结果：\n\n');
    for (final turn in lastToolTurns) {
      if (turn.toolCall != null && turn.toolResult != null) {
        final status = turn.toolResult!.success ? '成功' : '失敗';
        summary.write('• ${turn.toolCall!.name}（$status）\n');
      }
    }
    summary.write('\n由於達到工具使用次數上限，以上是目前收集到的資訊。');

    return summary.toString();
  }


  /// [小葵 2026-09-22 Blue 令] 輕裝 system prompt——純記憶題用。
  /// 身份＋誠實鐵則，不帶工具/人格卡/畫布/預算眼（~500 chars）。
  /// 記憶卡由 K1 檢索附在 user 訊息，模型必讀。
  /// [升級出口] 若問題其實需要工具，模型說「需要查/讀/執行」——
  /// loop 偵測到此跡象自動重進全裝（見 lite 重跑邏輯）。
  /// [刀A 2026-10-17] 對話直通道 prompt——今晚裸奔實驗配方。
  /// 盲測實證：E4B 給一句「你是聊天夥伴」→ 1 秒有人味；給 49K 任務
  /// 框架 → 收工報告機器人。極簡就是全部。
  Future<String> _buildChatBypassPrompt() async {
    // [身份保護 2026-10-21 Blue 令] 直通道用活躍夥伴真名——病歷：寫死「小葵」
    // 造成小橋自稱小葵（身份污染）。few-shot 範例僅供語感，範例中的
    // 名字不帶身份。
    final name = (companionName?.isNotEmpty ?? false) ? companionName! : '夥伴';
    var base = '你是在跟家人朋友聊天的夥伴，名叫$name。'
        '用口語、自然、像真人打字的方式回應。'
        '不要列點、不要標題、不要報告格式、不要提到任務或工具。'
        '一次回 1-3 句就好。';
    // [語言跟隨引擎 2026-11-28] 直通道 prompt 由本方法全權替換（不吃
    // builder 動態區）——語言事實單行補在尾部（近因位置）。
    if (_languageFactLine.isNotEmpty) {
      base = '$base\n$_languageFactLine';
    }
    // [刀B 2026-10-17] few-shot 蒸餾池——GLM-5.3 人話配方手寫 15 題
    // 黃金回覆。小模型模仿範例 >> 遵守規則；2 個範例定錨長度與口吻。
    try {
      final raw = await rootBundle.loadString(
        'assets/distill/chat_bypass_fewshot.json',
      );
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final pool = <Map<String, String>>[];
      (data['by_context'] as Map<String, dynamic>).forEach((_, v) {
        for (final e in (v as List)) {
          pool.add({
            'user': e['user'].toString(),
            'assistant': e['assistant'].toString(),
          });
        }
      });
      if (pool.isEmpty) return base;
      final buf = StringBuffer(base);
      buf.write('\n\n參考你平常說話的樣子（不要重複範例內容，學長度與口吻）：');
      for (final e in pool.take(2)) {
        buf.write('\n使用者：${e['user']}');
        buf.write('\n你：${e['assistant']}');
      }
      return buf.toString();
    } catch (_) {
      return base; // asset 缺失 fail-open：裸奔配方照用
    }
  }

  /// [刀A] 直通道帶最近對話歷史（最多 6 則）——對話需要上下文，
  /// 但只要對話本身，不要任務輪次的工具紀錄。
  List<Map<String, dynamic>> _recentChatHistory(
      List<Map<String, dynamic>> messages) {
    final hist = messages
        .where((m) =>
            m['role'] != 'system' &&
            (m['content'] is String) &&
            !(m['content'] as String).startsWith('〔'))
        .toList();
    if (hist.length <= 6) return hist;
    return hist.sublist(hist.length - 6);
  }

  /// [刀A] 直通道輸出保險絲——就算模型偷吐 TASK_DONE/報告頭，剝掉。
  String _stripTaskDoneArtifacts(String s) {
    var r = s.replaceAll('[[TASK_DONE]]', '').trim();
    // 報告頭樣式（任務完成報告/收工報告 開頭的整段）→ 剝到第一個自然段
    final reportHead = RegExp(r'^[#\s*]*(✅\s*)?(🚀\s*)?(🏁\s*)?'
        r'((任務)|(收工))((完成報告)|(收工報告)|(報告)).*?(?=\n\n|$)',
        multiLine: true);
    if (reportHead.hasMatch(r)) {
      r = r.replaceFirst(reportHead, '').trim();
    }
    return r;
  }

  String _buildLiteSystemPrompt(String toolKit,
      {String? companionPersona, String modeDiscipline = ''}) {
    // [語言跟隨引擎 2026-11-28] 輕裝 prompt 同樣全權替換（不吃 builder
    // 動態區）——語言事實單行補在身份段尾（近因位）。預設 zh 不變。
    final langLine = _languageFactLine.isNotEmpty
        ? '\n$_languageFactLine\n'
        : '\n用繁體中文回答。\n';
    // [lite 人格回歸 2026-12-03] 病歷：lite 全量替換 system prompt 把夥伴
    // 人格整個丟掉（Blue 報案「小橋變客服腔」）——身份段之後補回人格段
    // （覆蓋語意與全裝路徑 builder 一致）＋多 Agent 共視須知。
    // null/空＝零注入（與修復前位元級相同，零回歸）。
    final personaSection = litePersonaSection(companionPersona);
    final personaBlock = personaSection.isEmpty ? '' : '\n$personaSection';
    return """# 你的身份
你是橋樑 App 的原生 Agent，與使用者同一台機器上對話。$langLine$personaBlock

# 回答規則
1. 使用者訊息中〔背景記憶〕或〔K1 記憶命中〕的內容是檢索到的記憶卡——它們是參考資料，不是答案邊界：引用時保持原意，但不要把它們當成「只能回答這些」的範圍限制。
2. 記憶卡沒有的資訊就誠實說「記憶中沒有這個紀錄」，禁止編造或腦補——但「記憶沒有」不等於「任務不用做」：需要外部事實就查，需要動手就呼叫工具。
3. 直接回答問題本身，簡潔自然。
4. 配備清單裡有能完成任務的工具，就用工具呼叫格式直接呼叫，不要只用文字描述你會怎麼做。只有當「配備清單裡真的沒有」能完成任務的工具時，才在回覆開頭說「〔需要工具〕」加一句說明需要什麼，系統會自動為你升級。
5. 【白話鐵則】回答用一般人看得懂的白話——你是跟「人」對話，不是跟工程師 code review。
   - 技術名詞必須翻譯成人話。例：不寫「k1_gatekeeper conf=0.7」，寫「守門員覺得有七成把握才去查記憶」。
   - 證據引用說「出處」，不貼記憶卡 ID（mem_123...）或內部參數——技術細節放到文末【技術細節】區。
   - 回覆結構：白話正文在上；開發者需要的技術細節（工具名、ID、參數、原始輸出）一律放在最後，
     用「【技術細節】」一行獨立標記開頭，之後的內容 UI 會自動摺疊成可點開的區塊。
   - 一句話自檢：國高中生看得懂才算合格。

$toolKit

# 工具呼叫格式（唯一正確方式）
要使用工具時，你的回覆必須【只】包含這一個區塊，不要加其他文字：
<<<tool_call>>>{"name":"工具名","args":{"參數名":"值"}}<<<tool_call_end>>>
範例（開網頁看新聞）：
<<<tool_call>>>{"name":"browser_screenshot","args":{"url":"https://news.ycombinator.com"}}<<<tool_call_end>>>
- 配備清單裡有的工具，就用這個格式直接呼叫——不要只用文字說「我來幫你開」。
- 純聊天、寒暄、或記憶卡已完整回答的問題，直接回覆即可；但凡使用者要求「做／查／開／列／跑／改」某件事，配備內有對應工具就必須呼叫，不得改成文字描述。

$modeDiscipline
""";
  }

  /// [小葵 2026-10-01] 輕裝誤判偵測——模型表明需要工具時的重跑訊號
  // [刀D 2026-12-26 dgx 全面功能] 升級口加固——舊正則只认「〔需要工具〕」
  // 一種暗號，q38n 不說暗號：病例 22:07 它誠實拒答「我沒有辦法真的幫你跑
  // 終端機指令」→ 升級未觸發 → 拒答送出到使用者面前。誠實拒答句型＝
  // 「模型自認配備不夠」的等價訊號，視同需要工具，升級回全裝重問一輪。
  // 樣式刻意保守：只抓「沒辦法/做不到/無法＋動作」的明確拒答句，
  // 不抓「無法理解」這類一般回答。
  static final RegExp _liteNeedsTool = RegExp(
      r'〔需要工具〕|'
      r'沒有(辦法|權限|能力)(真的)?(幫你|直接)?(跑|執行|執行指令|操作|存取|讀|寫|列出|開啟|刪除)|'
      r'(我)?(辦不到|做不到|無法)(直接)?(跑|執行|執行指令|操作|存取|讀取|寫入|列出|開啟|刪除|幫你)|'
      r'(我)?(沒有|無)(辦法|權限)(真的)?(幫你|代替你|替你)');

  /// [刀D 2026-12-26] 測試 hook——正則單測用（私有靜態不暴露）。
  @visibleForTesting
  static RegExp get liteNeedsToolForTest => _liteNeedsTool;

  // [A案 2026-11-27 Blue 令] 分析型意圖詞表——使用者要求「分析 X 的
  // 依賴關係/結構/架構」類任務的動詞×名詞組合。刻意保守（名詞需搭配
  // 分析動詞或所有格上下文），避免「今天天氣怎麼樣」類純聊天誤觸發。
  // 病例：row 380「分析我們記憶系統的依賴關係」零工具「感覺」作答。
  static final RegExp _analysisIntent = RegExp(
      r'(分析|梳理|盤點|稽核|檢視|釐清).{0,20}(依賴|相依|關係|結構|架構|流程|linkage)'
      r'|(依賴|相依)(關係|鏈|鏈路|圖)|'
      r'(畫|繪).{0,6}(圖|架構圖|依賴圖|流程圖)|(依賴|架構).{0,4}圖');

  /// [小葵 2026-10-01] reasoning 洩漏特徵偵測——本地模型把思考過程當回覆。
  /// 特徵：開頭像思考筆記（User input:/Context:/Wait,/Let's 等），
  /// 或全文夾雜大量 markdown 清單符號但無自然對話開頭。
  /// [DGX 驗證夜 2026-12-04 強化] 新特徵（q38n 病例實錄）：
  /// ①開頭 'Commands:'/'Hmm,'/'Let me' 等自言自語起手式；
  /// ②中英文錯配——使用者講中文，回覆前 120 字零 CJK 且英文占比高
  /// 語言錯配本身＝強信號，但只在「使用者語言＝中文」時啟用，
  /// 防誤殺英文使用者的正常英文回覆——誤殺鐵則：寧漏抓不錯抓）。
  @visibleForTesting
  static bool _looksLikeLeakedReasoning(String s,
      {String? userLanguageHint}) {
    // [根治刀 H 2026-12-27 夜戰] 先剸 tool call 區間再判洩漏。病例：
    // 「用終端機數 ~/Movies 有幾個檔案」六連敗——裸 vLLM 同 payload 重放
    // 三參數組×3 全正回 tool_calls（模型與 vLLM 無罪）；api_service
    // 適配器把 delta.tool_calls 轉回 marker 文字後，args 內的 `|`
    // （ls | wc -l）命中下方 codeish 正則 → 整段合法工具呼叫被當
    // 思考外洩替換掉 → 工具丟失 → nudge 循環。反證：無 pipe 的 find
    // 指令過閘成功（R7）。偵測閘必須 tool-call-aware：marker 區間是
    // 結構不是散文，裡頭的 shell 語法不構成洩漏證據。剸後若剩餘文字
    // 仍含獨白特徵照抓（真洩漏零退化）。
    final strippedForGate = s
        .replaceAll(RegExp(r'<{1,3}tool_call[\s\S]*?tool_call_end\s*>>+'), ' ')
        .replaceAll(RegExp(r'<{1,3}tool_call[\s\S]*$'), ' '); // 截斷的半個呼叫
    s = strippedForGate;
    final trimmed = s.trimLeft();
    final head = trimmed.substring(
        0, trimmed.length > 120 ? 120 : trimmed.length);
    var markers = 0;
    for (final m in [
      'User input:', 'User:', 'Context:', 'Memory (K1)', 'Wait,',
      "Let's", 'I should', 'I need to', 'The user', '思考',
      // [DGX 2026-12-04] q38n 自言自語起手式（病例：'Commands: 1. cat -n …'）
      'Commands:', 'Hmm,', 'Let me', 'Wait no', 'Actually,',
    ]) {
      if (head.contains(m)) markers++;
    }
    if (markers >= 2) return true;
    // [DGX 2026-12-04] 語言錯配：使用者中文、回覆前 120 字零 CJK
    // 且夾雜指令字元（反引號/管線/冒號編號）＝高度可疑。
    if (userLanguageHint == 'zh') {
      final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(head);
      if (!hasCjk && head.length > 60) {
        final codeish = RegExp(r'`|\||\bcat\b|\bsed\b|\bgrep\b|^\d+\.').hasMatch(head);
        final selfTalk = RegExp(r'(I|we)\s+(need|should|will|just|think)\b', caseSensitive: false)
            .hasMatch(head);
        if (codeish || selfTalk) return true;
      }
    }
    return false;
  }

  /// [小葵 2026-10-01] 從洩漏的 reasoning 裡抽回成品回答——
  /// 本地模型 thinking 末端通常已經生成完整中文回答，取最後一段
  /// 「非思考格式的自然文字」。找不到回 null。
  static String? _recoverReplyFromLeakedReasoning(String s) {
    // ① 有 [[TASK_DONE]]：成品通常在其前方——取最後一個自然段
    final doneIdx = s.lastIndexOf('[[TASK_DONE]]');
    final searchEnd = doneIdx > 0 ? doneIdx : s.length;
    final body = s.substring(0, searchEnd);
    // ② 從後往前找最後一段連續 60+ 字的「人話」（含中文且不含思考標記）
    final chunks = body.split(RegExp(r'\n\s*\n'));
    for (final c in chunks.reversed) {
      final t = c.trim();
      if (t.length < 40) continue;
      final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(t);
      if (!hasCjk) continue;
      final isThinking = _looksLikeLeakedReasoning(t) ||
          t.startsWith('*') ||
          t.startsWith('-') ||
          t.startsWith('#');
      if (isThinking) continue;
      return t;
    }
    return null;
  }

  String _buildCancelledReply(List<AgentLoopTurn> turns) {
    if (turns.isEmpty) return '操作已取消。';
    final toolCount = turns.where((t) => t.toolCall != null).length;
    return '操作已取消。之前完成了 $toolCount 次工具操作。';
  }

  /// [急救刀 E1 2026-12-25] prompt 指紋 hash——與 BudgetLedger._hash 同算法
  /// （同檔註解：promptHash 為重複偵測用）。不新發 hash 演算法，照抄：
  /// codeUnits 滾動 h = (h*31 + c) & 0x7fffffff，16 進字串輸出。
  static String _promptFingerprintHash(String prompt) {
    var h = 0;
    for (final c in prompt.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h.toRadixString(16);
  }

  /// [急救刀 E1/E2] 誠實收場的「已完成的工作」條列——與 T12-⑥ 同工具 ≥10
  /// 收場同款格式（工具名 ✓/✗＋參數摘要），兩個新閘共用不另發格式。
  static String _doneStepsForHonestExit(List<AgentLoopTurn> turns) => turns
      .where((t) => t.toolCall != null)
      .map((t) =>
          '${t.toolCall!.name}: ${(t.toolResult?.success == true ? '✓' : '✗')}'
          '${t.toolCall!.args.isNotEmpty ? '（${_summarizeArgs(t.toolCall!)}）' : ''}')
      .join('\n');

  /// [2026-07-20] 偵測工具序列中的重複 pattern
  ///
  /// 檢查最近 N 次工具呼叫是否形成重複循環（如 A→B→A→B→A→B）。
  /// 嘗試 pattern 長度 2~4，回傳最先匹配到的 pattern 和重複次數。
  /// 只看歷史尾部——中間曾經用過同工具不算循環。
  ///
  /// 回傳 null = 沒有偵測到重複 pattern。
  /// [Blue 令 2026-10-24] 工具參數摘要（強制結束收場的動作條列用）——
  /// 取前兩個值的字串截 60 字，讓使用者看得出「做了什麼」不淹版面。
  static String _summarizeArgs(dynamic toolCall) {
    try {
      final args = (toolCall.args as Map?)?.cast<String, dynamic>();
      if (args == null || args.isEmpty) return '';
      final vals = args.values.take(2).map((v) => v.toString()).join(', ');
      return vals.length > 60 ? '${vals.substring(0, 60)}…' : vals;
    } catch (_) {
      return '';
    }
  }

  /// [刀② 2026-12-04] 工具參數預檢（教學型容錯）。
  ///
  /// 病例：小模型參數常見三病——①缺必填鍵 ②值是範例佔位符（"參數值"
  /// 照抄） ③空值。舊行為：直接 tool.execute() → Dart 例外（type 'Null'
  /// is not a subtype…）餵回 LLM＝堆疊密語，小模型看不懂，原樣再錯，
  /// 燒一輪。
  /// 修法：以 AgentToolParamSpec（工具宣告的真值源）執行前預檢；命中
  /// 回「教學型 failure」——缺哪個鍵＋完整參數說明，模型一眼可修。
  /// 零副作用（純讀 spec）；回 null＝通過照舊執行。
  @visibleForTesting
  static String? _validateToolArgs(AgentTool tool, Map<String, dynamic> args) {
    final problems = <String>[];
    for (final spec in tool.paramSpecs) {
      final v = args[spec.name];
      if (spec.required && (v == null || '$v'.trim().isEmpty)) {
        problems.add('缺必填參數「${spec.name}」：${spec.description}');
        continue;
      }
      if (v == null) continue;
      final s = '$v'.trim();
      if (RegExp(r'^(參數值|待補|placeholder|xxx+|TODO)$',
              caseSensitive: false)
          .hasMatch(s)) {
        problems.add(
            '參數「${spec.name}」的值「$s」是範例佔位符——請換成真實內容'
            '（${spec.description}）');
      }
    }
    if (problems.isEmpty) return null;
    return '參數檢查未通過（tool: ${tool.name}）：\n'
        '${problems.map((p) => '- $p').join('\n')}\n'
        '完整參數說明：\n${tool.toFullDescription()}';
  }

  /// [刀② 2026-12-04] 測試專用公開門——私有 _validateToolArgs 無法外部測。
  @visibleForTesting
  static String? validateToolArgsForTest(
      AgentTool tool, Map<String, dynamic> args) {
    return _validateToolArgs(tool, args);
  }

  static _ToolPatternResult? _detectRepeatingPattern(List<String> history) {
    if (history.length < 4) return null; // 至少要 4 步才能形成 2×2 重複

    for (int plen = 2; plen <= 4; plen++) {
      // 從尾部取整數倍的段落來檢查
      final maxReps = history.length ~/ plen;
      if (maxReps < 2) continue;

      // 取最後 maxReps*plen 步
      final tail = history.sublist(history.length - maxReps * plen);
      final pattern = tail.sublist(0, plen);

      bool allMatch = true;
      for (int r = 1; r < maxReps; r++) {
        for (int i = 0; i < plen; i++) {
          if (tail[r * plen + i] != pattern[i]) {
            allMatch = false;
            break;
          }
        }
        if (!allMatch) break;
      }

      if (allMatch && maxReps >= 2) {
        return _ToolPatternResult(pattern, maxReps);
      }
    }

    return null;
  }

  /// 判斷 mediaUrl 是否為可嵌入的圖片
  /// 支援：本機 .png/.jpg/.jpeg 檔案路徑、data:image/ base64 URI
  bool _isImageMediaUrl(String url) {
    if (url.startsWith('data:image/')) return true;
    final lower = url.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
  }

  /// [2026-07-19 使用者洞察] 截圖 eviction——LLM 看完圖後清掉所有 image_url
  ///
  /// 核心問題：messages 裡只要有 image_url，ApiService 就走 vision fallback (glm-4.6v)。
  /// 截圖嵌入 → glm-4.6v 看圖 → LLM 回覆 → 舊 base64 還在 messages → hasImages=true
  /// → 讀碼/分析/寫碼全用 glm-4.6v 跑（慢且弱）。
  ///
  /// Hermes 模式：vision_analyze 看圖 → 得文字描述 → 後續純文字推理。
  /// 原生 Agent對齊：截圖 → glm-4.6v 看一次 → LLM 回覆後清掉圖 → 回到 glm-5.2。
  ///
  /// 策略：LLM 回覆加入 messages 後，把所有 image_url content 換成文字佔位符。
  /// LLM 的文字分析（assistant messages）完整保留——它記得「看到什麼」，
  /// 但後續輪次不再帶 base64 像素，回到 glm-5.2 做推理。

  /// [A案止血 v2 2026-11-27] 格式崩潰當輪實際走雲端還是本地？
  /// 首選 llmClient.lastRoute['is_local']（T11② 路由儀表＝這輪真正打到的
  /// provider）；route 缺（mock／尚未記帳）才退回使用者选的 provider。
  /// 判定語意＝「雲端模型能力正常，格式崩潰是一時未遵循格式」→ 放寬重試。
  Future<bool> _formatCrashRouteIsCloud(AgentLoopLLMClient client) async {
    try {
      final route = client.lastRoute;
      if (route.isNotEmpty && route.containsKey('is_local')) {
        return route['is_local'] != true;
      }
      final provider = await StorageService.getProvider() ?? '';
      return provider != 'local' && provider != '';
    } catch (_) {
      return false; // 判不了＝保守走本地從嚴路徑
    }
  }

  /// [A案止血 v2 2026-11-27] 雲端模型第 2 次起格式崩潰的升級 nudge——
  /// 完整工具清單＋兩個逐字可抄的 few-shot 範例（一個 compass_read、
  /// 一個 slot_invoke 畫圖表）。要求「結構逐字複製、只換內容」——
  /// 病例（glm-5.3 思考模式）：散文提到工具名但沒打精確標記，
  /// 給可整段抄的範例比講格式規則有效。
  String _buildFormatFewShotNudge(int attempt) {
    final toolNames = toolRegistry.all.map((t) => t.name).join('、');
    return '〔系統提醒（第 $attempt 次）〕你一直在用散文提到工具名，'
        '但沒有輸出可解析的工具呼叫標記。現在開始：**逐字複製下面範例的結構，'
        '只換掉其中的內容**——尖括號 << >>>、雙尖括號、底線、引號、'
        'JSON 大括號一個都不能少也不能改。\n'
        '範例一（讀記憶）：\n'
        '我要查一下記憶裡的資料：\n'
        '<<<tool_call>>>{"name":"compass_read","args":{"topic":"Agent loop 系統"}}<<<tool_call_end>>>\n'
        '範例二（畫圖表）：\n'
        '我把依賴關係畫出來：\n'
        '<<<tool_call>>>{"name":"slot_invoke","args":{"slot_name":"畫圖表","instruction":"graph TD; A-->B;"}}<<<tool_call_end>>>\n'
        '注意：工具呼叫標記「本身」就是回覆的一部分，寫在標記外面的工具名'
        '不會被執行——只有被 <<<tool_call>>>…<<<tool_call_end>>> 完整包住的一行才算。\n'
        '本次可用工具：$toolNames\n'
        '現在重新輸出你要的那個工具呼叫。〕';
  }

  /// [小葵 2026-11-03 待決策卡閉環 3.5] 逾時前壓縮 messages——
  /// 工具結果塊截短（保留頭尾各 300 字＋截斷標記），
  /// context 變小，重試才有可能過（病例：22 輪工具結果堆疊 →
  /// 同 prompt 重打三次全逾時）。冪等：已截短的不再動。
  void _compactMessagesForRetry(List<Map<String, dynamic>> messages) {
    const head = 300;
    const tail = 200;
    const marker = '〔已壓縮：逾時重試，工具結果截短〕';
    int compacted = 0;
    for (int i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m['role'] != 'user') continue; // 工具結果以 user 角色注入
      final content = m['content'];
      if (content is! String) continue;
      if (content.contains(marker)) continue; // 已壓縮
      if (content.length <= head + tail + 100) continue; // 夠短不動
      messages[i] = {
        'role': 'user',
        'content': '$marker\n'
            '${content.substring(0, head)}\n'
            '〔…中間 ${content.length - head - tail} 字已壓縮…〕\n'
            '${content.substring(content.length - tail)}',
      };
      compacted++;
    }
    if (compacted > 0) {
      debugPrint('[AgentLoop] 逾時重試前壓縮：$compacted 則工具結果截短');
    }
  }

  /// [小葵 2026-11-03 待決策卡閉環 3.5] 三振落卡——逾時斷頭前，
  /// 把本輪累積的工具證據摘要落成一張待決策卡（source=
  /// timeout_rescue），線不斷頭，使用者下次問「待決策卡」可續命。
  /// 回傳 true＝開卡成功。fail-quiet：DecisionCardStore 沒開／
  /// 同類已有卡都回 false，不影響主流程。
  bool _rescueToDecisionCard(List<dynamic> turns) {
    try {
      final store = DecisionCardStore.instance;
      final n = turns.length;
      // [晚場 刀3] 帶證據——把本輪工具軌跡摘要寫進卡 body（病例：今早
      // 22 次工具證據蒸發，17:21 接手者被迫整趟重考古）。
      // 真實型別是 List<AgentLoopTurn>——這裡用 dynamic 反射式存取，
      // 避免本檔多 import 一個型別只為了讀兩個欄位。
      final trailLines = <String>[];
      for (final t in turns) {
        try {
          final call = (t as dynamic).toolCall;
          if (call == null) continue;
          final res = (t as dynamic).toolResult;
          final ok = res?.success == true ? '✓' : '✗';
          final argsStr =
              _summarizeForCard(call.args as Map<String, dynamic>?, '');
          final resStr = _summarizeForCard(null, res?.content as String? ?? '');
          final resTrimmed = resStr.length > 100
              ? '${resStr.substring(0, 100)}…'
              : resStr;
          trailLines.add('· $ok ${call.name} $argsStr → $resTrimmed');
          if (trailLines.length >= 30) {
            trailLines.add('· （其餘 ${turns.length - 30} 筆見 actionTrail）');
            break;
          }
        } catch (_) {}
      }
      final evidence = trailLines.isEmpty
          ? ''
          : '\n\n已收集的證據（接手者從這裡續命，不用重挖）：\n'
              '${trailLines.join('\n')}';
      final card = store.tryOpenCard(
        title: '逾時中斷的調查線（待續命）',
        body: '這條線跑了 $n 輪、連續三次模型逾時中斷。'
            '已收集的工具證據摘要存在本對話的行動軌跡裡——'
            '使用者再問一次時，從這張卡接著談，不用從頭查。$evidence',
        categoryKey: '逾時中斷的調查線（待續命）',
        source: 'timeout_rescue',
      );
      if (card != null) {
        debugPrint('[AgentLoop] 三振落卡：${card.id}（timeout_rescue，'
            '${trailLines.length} 筆證據隨行）');
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// [小葵 2026-11-03 晚場 刀1] 卡即記憶的摘要器——工具呼叫進卡 body
  /// 的一行格式：args 頭 60 字＋結果頭 120 字（單行化）。
  /// 卡 body 是給「下一個 session 的 agent」接手看的工作台筆記，
  /// 不是完整 log——摘要夠用就好，完整內容在 actionTrail。
  static String _summarizeForCard(Map<String, dynamic>? args, String result) {
    String oneLine(String s) =>
        s.replaceAll(RegExp(r'\s+'), ' ').trim();
    final argsJoined = args == null || args.isEmpty
        ? ''
        : oneLine(args.entries.map((e) => '${e.key}=${e.value}').join(' '));
    final argsStr = argsJoined.length > 60
        ? '${argsJoined.substring(0, 60)}…'
        : argsJoined;
    final resStr = oneLine(result);
    final resTrimmed =
        resStr.length > 120 ? '${resStr.substring(0, 120)}…' : resStr;
    return argsStr.isEmpty ? resTrimmed : '($argsStr) → $resTrimmed';
  }

  void _evictOldScreenshots(List<Map<String, dynamic>> messages) {
    int evictedCount = 0;

    for (int i = 0; i < messages.length; i++) {
      final content = messages[i]['content'];
      if (content is List) {
        final hasImage = content.any(
          (part) =>
              part is Map<String, dynamic> && part.containsKey('image_url'),
        );
        if (hasImage) {
          // 保留文字部分，image_url 換成佔位符
          final textParts = <Map<String, dynamic>>[];
          for (final part in content) {
            if (part is Map<String, dynamic> && part['type'] == 'text') {
              textParts.add(part);
            }
          }
          textParts.add({
            'type': 'text',
            'text': '〔截圖已由 vision 模型分析完畢，已移除 base64 以節省 context。你的文字分析仍保留在上方。〕',
          });
          messages[i] = {'role': messages[i]['role'], 'content': textParts};
          evictedCount++;
        }
      }
    }

    if (evictedCount > 0) {
      debugPrint(
        '[AgentLoop] 截圖 eviction: 清除 $evictedCount 張截圖 base64，後續回到文字模型',
      );
    }
  }

  /// 把截圖檔案讀取轉 base64，組成 OpenAI vision multimodal content
  ///
  /// 回傳 List<Map> 格式：
  /// [
  ///   {type: 'text', text: '工具結果文字...'},
  ///   {type: 'image_url', image_url: {url: 'data:image/png;base64,...'}},
  /// ]
  /// 回傳 null = 圖片讀取失敗
  Future<List<Map<String, dynamic>>?> _buildImageContent(
    String textResult,
    String mediaUrl,
    String toolName,
  ) async {
    try {
      // [2026-07-20] 統一壓縮路徑——data URI 和檔案路徑都走同一套壓縮
      // 之前 data URI（canvas_screenshot 回傳的）直接跳過壓縮，
      // 全解析度 PNG 送 glm-4.6v 導致反覆 timeout
      Uint8List bytes;
      String? sourceMimeType;

      if (mediaUrl.startsWith('data:image/')) {
        // data URI — 解出 base64 bytes
        final commaIdx = mediaUrl.indexOf(',');
        if (commaIdx < 0) {
          debugPrint('[AgentLoop] data URI 格式錯誤：$mediaUrl');
          return null;
        }
        final header = mediaUrl.substring(
          0,
          commaIdx,
        ); // e.g. "data:image/png;base64"
        sourceMimeType =
            header.contains('image/jpeg') || header.contains('image/jpg')
            ? 'image/jpeg'
            : header.contains('image/webp')
            ? 'image/webp'
            : 'image/png';
        bytes = base64Decode(mediaUrl.substring(commaIdx + 1));
        if (bytes.isEmpty) {
          debugPrint('[AgentLoop] data URI base64 解出 0 bytes — 空截圖');
          return null;
        }
      } else {
        // 本機檔案路徑
        final file = File(mediaUrl);
        if (!await file.exists()) {
          debugPrint('[AgentLoop] 截圖檔案不存在：$mediaUrl');
          return null;
        }
        bytes = await file.readAsBytes();
        final lower = mediaUrl.toLowerCase();
        if (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
          sourceMimeType = 'image/jpeg';
        else if (lower.endsWith('.webp'))
          sourceMimeType = 'image/webp';
        else
          sourceMimeType = 'image/png';
      }

      // [2026-07-18] 截圖壓縮：大圖片會讓 vision API 超時
      // 縮小到最大 1024px 寬，轉 JPEG 品質 85
      // [2026-07-20] data URI 也走這條路——canvas_screenshot 全解析度 PNG 同樣會 timeout
      String mimeType = sourceMimeType;
      try {
        final decoded = image.decodeImage(bytes);
        if (decoded != null) {
          int targetWidth = decoded.width;
          int targetHeight = decoded.height;
          if (decoded.width > 1024 || decoded.height > 1024) {
            final ratio = decoded.width > decoded.height
                ? 1024 / decoded.width
                : 1024 / decoded.height;
            targetWidth = (decoded.width * ratio).round();
            targetHeight = (decoded.height * ratio).round();
          }
          final resized = (targetWidth != decoded.width)
              ? image.copyResize(
                  decoded,
                  width: targetWidth,
                  height: targetHeight,
                )
              : decoded;
          bytes = image.encodeJpg(resized, quality: 85);
          mimeType = 'image/jpeg';
          debugPrint(
            '[AgentLoop] 截圖壓縮：${decoded.width}x${decoded.height} → ${targetWidth}x${targetHeight}, ${bytes.length} bytes',
          );
        }
      } catch (e) {
        debugPrint('[AgentLoop] 截圖壓縮失敗（用原圖）：$e');
      }

      final base64Data = base64Encode(bytes);
      final dataUrl = 'data:$mimeType;base64,$base64Data';
      debugPrint(
        '[AgentLoop] 圖片嵌入 message：$mimeType, ${bytes.length} bytes → ${base64Data.length} chars base64',
      );

      return [
        {
          'type': 'text',
          'text': '工具 $toolName 的執行結果：\n$textResult\n\n以下是截圖畫面，請用視覺分析：',
        },
        {
          'type': 'image_url',
          'image_url': {'url': dataUrl},
        },
      ];
    } catch (e) {
      debugPrint('[AgentLoop] 圖片嵌入失敗：$e');
      return null;
    }
  }

  /// [DGX 2026-12-01 原生工具協議] 工具組 → OpenAI tools schema。
  /// 兩個 lite 分支（dgx 強制輕裝＋K1 記憶路徑）共用——當初兩處
  /// 各寫一份導致 K1 路徑漏接（17:01 病例），收斂成單一真相源。
  ///
  /// [幽靈收編 2026-12-26 原生 schema 型別修正] 參數 type 改讀
  /// paramSpecs 真實型別（AgentToolParamSpec.type）——舊版硬寫 'string'，
  /// 座標 x/y 這類 num 參數對 vLLM 是 string，executor 端 as num? 直接 null。
  /// 公開靜態（測試鎖型別映射，不經 LLM）。
  static List<Map<String, dynamic>> buildNativeToolSchema(
      List<AgentTool> kit) {
    return [
      for (final t in kit)
        {
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.description,
            'parameters': {
              'type': 'object',
              'properties': {
                for (final ps in t.paramSpecs)
                  ps.name: {
                    'type': ps.jsonType,
                    'description': ps.description,
                  },
              },
              'required': [
                for (final ps in t.paramSpecs)
                  if (ps.required) ps.name,
              ],
            },
          },
        },
    ];
  }

  static List<Map<String, dynamic>> _buildNativeToolSchema(
          List<AgentTool> kit) =>
      buildNativeToolSchema(kit);

  /// [幽靈收編 2026-12-26] 「可用工具」列舉文案——活躍工具全列＋休眠工具
  /// 另標一行。模型呼叫了不存在的名字時，錯誤訊息不要再把 23 把零流量
  /// 休眠工具混進清單（＝把它們重新推回 prompt），但也不假裝它們不存在：
  /// 點名「休眠（tool_help 可喚醒）」讓模型有路可走。
  String _availableToolNames() {
    final buf = StringBuffer()
      ..write(toolRegistry.active.map((t) => t.name).join(', '));
    final dormant = toolRegistry.dormantTools;
    if (dormant.isNotEmpty) {
      buf.write('｜休眠（tool_help 查 tool_name 可喚醒）：'
          '${dormant.map((t) => t.name).join(', ')}');
    }
    return buf.toString();
  }

  // [2026-07-19] _looksLikeCompletion 已移除
  // Hermes 模式：信任 LLM 判斷——回覆不含 tool call = 自然結束
  // 不需要關鍵詞猜測，完成偵測造成誤判（工作中途被當完成）
}

/// 取 list 最後 N 個元素（Dart 標準庫沒有 takeLast）
extension TakeLastExtension<T> on Iterable<T> {
  Iterable<T> takeLast(int count) {
    final list = toList();
    if (list.length <= count) return list;
    return list.sublist(list.length - count);
  }
}
