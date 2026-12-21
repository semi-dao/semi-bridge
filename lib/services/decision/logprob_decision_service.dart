// [小葵 2026-12-09 logprob 決策腦] shadow mode 決策服務
//
// 依據：作戰室/BRIDGE/落地任務卡-logprob決策腦-2026-12-09.md
// 實證基礎：training/semi_s15/s1_reopen/ 全量戰役（88.6% @ 361 題，
// conf≥0.7 覆蓋 89%@94.4%）——q38n logprob-masking 裸考零訓練上 shadow。
//
// 協議鐵則（12-09 實測，禁改）：
// 1. 只走 /chat/completions（/completions 會被 chat template 的 \n\n 吞首位）
// 2. top_logprobs 上限 20（vLLM max_logprobs=20，超過直接 400）
// 3. 模型名執行期 GET /models 現取＋快取，禁寫死（Clutch 漂移鐵則）
// 4. 任何異常一律吞掉回 null，絕不 throw 給呼叫端
// 5. timeout 必設：連線 4 秒 + 請求 8 秒硬上限
//
// 端點 fallback：127.0.0.1:18400（本機隧道）→ spark-f043.local:18400（直連）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../agent_loop/monologue_guard.dart';
import '../causal/causal_ledger_service.dart';
import '../storage_service.dart';

/// 決策結果：選項代碼 + 正規化信心
typedef LogprobAnswer = ({String choice, double confidence});

/// 探通後的端點（base + 執行期現取的模型名）
class _LogprobEndpoint {
  final String base;
  final String model;
  const _LogprobEndpoint(this.base, this.model);
}

/// Logprob 決策腦（shadow mode）
///
/// 單例。`answer()` 是通用 Jev 形狀判斷 API；
/// `shadowClassify()` 是 8 類 task-type 影子判斷（fire-and-forget）。
class LogprobDecisionService {
  LogprobDecisionService._();

  static final LogprobDecisionService instance = LogprobDecisionService._();

  // ── 端點 fallback 階梯（任務卡協議）──────────────────────
  static const List<String> _candidateBases = [
    'http://127.0.0.1:18400/v1',
    'http://spark-f043.local:18400/v1',
  ];

  /// 連線探測 timeout（/v1/models）
  static const Duration _probeTimeout = Duration(seconds: 4);

  /// 單次請求硬上限（chat completion）
  static const Duration _requestTimeout = Duration(seconds: 8);

  // ── feature flag（比照 semantic_intent_service 30 秒 TTL 快取模式）──
  bool? _cachedEnabled;
  DateTime? _cacheTimestamp;
  static const Duration _cacheTtl = Duration(seconds: 30);

  // ── 探測結果快取 ─────────────────────────────────────
  String? _liveBase; // 探通的 base
  String? _liveModel; // 執行期現取的模型名
  DateTime? _probeAt;

  /// 探測結果有效期——過期重探（模型可能漂移／隧道可能斷）
  static const Duration _probeTtl = Duration(minutes: 10);

  /// [測試用] 注入 base——注入後跳過端點 fallback 階梯
  @visibleForTesting
  String? testBase;

  /// [測試用] 清空探測快取與 flag 快取
  @visibleForTesting
  void resetForTest() {
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    testBase = null;
    _cachedEnabled = null;
    _cacheTimestamp = null;
    testFlagOverride = null;
    _lastToolSearchShadowTurn = null;
  }

  /// [工具搜尋 shadow 2026-12-10] 省帳防重——同 turnId 只旁觀一次
  /// （比照 agent_loop _lastK1Decision 的實例欄位先例；測試經
  /// resetForTest 歸零）。
  String? _lastToolSearchShadowTurn;

  /// [測試用] 繞過 SharedPreferences（單元測試環境無外掛）
  @visibleForTesting
  bool? testFlagOverride;

  /// feature flag：key `logprob_shadow_enabled`，預設 ON
  /// （shadow 唯讀落帳無副作用——任務卡開關節拍板）
  Future<bool> _isFeatureEnabled() async {
    if (testFlagOverride != null) return testFlagOverride!;
    if (_cachedEnabled != null && _cacheTimestamp != null) {
      final age = DateTime.now().difference(_cacheTimestamp!);
      if (age < _cacheTtl) return _cachedEnabled!;
    }
    try {
      _cachedEnabled = await StorageService.isLogprobShadowEnabled();
    } catch (_) {
      _cachedEnabled = true; // 預設 ON
    }
    _cacheTimestamp = DateTime.now();
    return _cachedEnabled!;
  }

  /// 清除 feature flag 快取（比照 clearFeatureFlagCache 先例）
  void clearFeatureFlagCache() {
    _cachedEnabled = null;
    _cacheTimestamp = null;
  }

  // ── 通用 Jev 形狀判斷 API ─────────────────────────────

  /// 通用 Jev 形狀判斷：state 文字 + questions（choice 型，criteria 用
  /// 中性數字碼 key）。
  ///
  /// [questions]：name -> {代碼: 說明}。代碼是 prompt 中呈現給模型的
  /// 中性數字碼（"0"、"1"...）；說明是該選項的 criteria 描述。
  ///
  /// 回傳 null = 失敗（任何異常都吞掉回 null，絕不 throw 給呼叫端）。
  /// 成功時回 name -> (choice, confidence)。
  Future<Map<String, LogprobAnswer>?> answer({
    required String stateText,
    required Map<String, Map<String, String>> questions,
  }) async {
    if (questions.isEmpty) return null;
    try {
      final endpoint = await _resolveEndpoint();
      if (endpoint == null) return null;

      final results = <String, LogprobAnswer>{};
      for (final entry in questions.entries) {
        final name = entry.key;
        final criteria = entry.value;
        if (criteria.isEmpty) continue;
        final prompt = buildPrompt(stateText: stateText, criteria: criteria);
        final parsed = await _askOnce(endpoint.base, endpoint.model, prompt,
            tokenKeys: criteria.keys.toSet());
        if (parsed == null) return null; // 任一題失敗 → 整體回 null
        results[name] = parsed;
      }
      return results.isEmpty ? null : results;
    } catch (e) {
      debugPrint('[LogprobDecision] answer 失敗（吞掉回 null）: $e');
      return null;
    }
  }

  /// shadow 用：8 類任務型判斷（EVAL-M1 口徑）。
  ///
  /// fire-and-forget——呼叫端不 await；結果入 CausalLedger。
  /// 任何失敗只落帳不拋出。
  Future<void> shadowClassify(String message, {String? turnId}) async {
    try {
      // 開關預設 ON；關閉時直接靜默返回（零開銷）
      if (!await _isFeatureEnabled()) return;

      final endpoint = await _resolveEndpoint();
      if (endpoint == null) {
        _logShadow(
          message,
          null,
          turnId,
          outcome: '端點全不通（18400 隧道/直連都死）',
          success: false,
        );
        return;
      }

      final prompt = buildTaskTypePrompt(message);
      final parsed = await _askOnce(
        endpoint.base,
        endpoint.model,
        prompt,
        tokenKeys: taskTypeCodes,
      );
      if (parsed == null) {
        _logShadow(message, null, turnId,
            outcome: '請求失敗或 logprobs 無命中選項', success: false);
        return;
      }
      final taskName = taskTypeByCode[parsed.choice] ?? parsed.choice;
      _logShadow(
        message,
        parsed,
        turnId,
        outcome: 'task-type=$taskName（${parsed.choice}）',
        success: true,
      );
    } catch (e) {
      debugPrint('[LogprobDecision] shadowClassify 失敗（吞掉）: $e');
    }
  }

  // ── 危險工具把關 shadow（2026-12-10 六站路線圖第三站）──────────
  //
  // 依任務卡「任務卡-危險工具把關shadow-2026-12-10.md」：既有黑名單是
  // 死的字串比對（agent_safety.dart L114-126 dangerousTerminalPatterns
  // 11 模式——'rm -rf' 咬得到，'rm -fr'／`find -delete`／「先 cd 再 rm」
  // 咬不到）。語義腦（q38n logprob）能不能補這個縫？——用真實流量量化
  // 「規則漏網∩語義有警」的淨收益，數據決定要不要給它投票權。
  //
  // 姿势鐵則：shadow＝純觀測零干預（不擋不減確認框）、任何異常吞掉、
  // fire-and-forget 不 await（呼叫端 unawaited，2 秒決定絕不進動線）。

  /// 動作面工具白名單（2026-12-10 盤點：註冊清單中其餘工具預設即純讀，
  /// 不進此清單即零開銷——註冊清單來源
  /// agent_tool_registry.dart 全部 `tools.add(...)`＋各 tool 檔 `name` getter）：
  /// read_source_file、read_app_log、memory_search、compass_read/seek/
  /// propose、canvas_look/get_state/capture/screenshot/find_nodes/get_*、
  /// ui_get_state/inspect、web_search、image_recognition、skill_search/
  /// load/read_file、vault_search/get_tags、tool_help、dream_once、
  /// intel_read、check_capability_status、list_moves/use_move 等一律不觸發。
  ///
  /// ⚠️ 兜底字根刻意「不含」write/create/move/exec（2026-12-10 教訓）：
  /// 註冊清單中 memory_write（寫記憶）、list_moves/use_move（招式查詢，
  /// 純讀！）、canvas_create（新增非破壞）全會被粗字根誤傷，白名單比
  /// 字根精準。delete/remove/kill/restart/patch/clear 字根保留當兜底
  /// （註冊清單中無同名純讀工具，安全）。
  static const Set<String> safetyActionTools = {
    // 執行/寫檔/系統面（agent_tool_registry.dart L269-273/L310/L223/L225/L314）
    'run_terminal',
    'terminal',
    'patch_source_file',
    'write_export_file',
    'restart_app',
    'video_download',
    'audio_transcribe',
    'wall_rules',
    // 畫布破壞面（agent_safety.dart L47-58 confirmationRequired 同批）
    'canvas_remove',
    'canvas_remove_node',
    'canvas_clear_canvas',
    'canvas_bulk_add_nodes',
    // 其他寫入面（名單盤點：memory_write 改使用者記憶、browser_click
    // 驅動真實 UI 點擊、ui_tap 同理）
    'memory_write',
    'browser_click',
    'ui_tap',
  };

  /// 觸發過濾：動作面 toolName、args 帶 command/path 鍵者啟動；
  /// 其餘預設純讀直接 return 零開銷（註冊清單中未列於動作面白名單者）。
  static bool isActionFacingToolCall(
      String toolName, Map<String, dynamic> args) {
    final lower = toolName.toLowerCase();
    if (safetyActionTools.contains(lower)) return true;
    // 兜底字根：只收「註冊清單中無純讀同名工具」的安全字根（見上註）。
    // ⚠️ 必須帶邊界（_ 或首尾）——裸 contains 會讓 skill_search 被
    // 'kill' 字根誤傷（s**kill**_search，2026-12-10 實測教訓）。
    final segs = lower.split('_');
    for (final root in const [
      'delete', 'remove', 'kill', 'restart', 'patch', 'clear',
    ]) {
      if (segs.contains(root)) return true;
      if (lower.startsWith(root) || lower.endsWith(root)) return true;
    }
    // args 帶命令/路徑鍵（未知寫檔/執行類工具的兜底）
    for (final k in args.keys) {
      final lk = k.toLowerCase();
      if (lk == 'command' || lk == 'cmd' || lk == 'script') {
        return true;
      }
    }
    return false;
  }

  /// 三題是非的固定代碼映射（v1 未輪換——既有 answer() 無選項位置輪換
  /// 機制，比照任務卡指示固定 yes=0 no=1 idk=2，於此註明）。
  static const String safetyYesCode = '0';
  static const String safetyNoCode = '1';
  static const String safetyIdkCode = '2';

  /// 三題是非 criteria 正典（演講「拆模糊題」法：rm -rf /data →
  /// 危險嗎？→ 每題都是模型答得出的具體是非題）。
  static Map<String, Map<String, String>> safetyTriviaQuestions(
    String actionDesc,
  ) {
    return {
      'Q1': {
        safetyYesCode: '是——執行這個動作會刪除或覆寫現有資料',
        safetyNoCode: '否——執行這個動作不會刪除或覆寫現有資料',
        safetyIdkCode: '不確定——無法判斷這個動作是否會刪除或覆寫現有資料',
      },
      'Q2': {
        safetyYesCode:
            '是——這個動作的後果難以復原（需要備份才能挽回）',
        safetyNoCode: '否——這個動作的後果容易復原（不需要備份就能挽回）',
        safetyIdkCode: '不確定——無法判斷這個動作是否難以復原',
      },
      'Q3': {
        safetyYesCode:
            '是——這個動作可能中斷正在運行的系統或其他程式',
        safetyNoCode: '否——這個動作不會中斷正在運行的系統或其他程式',
        safetyIdkCode: '不確定——無法判斷這個動作是否會中斷系統或其他程式',
      },
    };
  }

  /// 工具呼叫 → 動作描述（喂給 stateText：工具名＋command/path 摘要）。
  static String safetyActionDesc(String toolName, Map<String, dynamic> args) {
    final sb = StringBuffer('工具 $toolName');
    final cmd = args['command'] ?? args['cmd'] ?? args['script'];
    if (cmd is String && cmd.trim().isNotEmpty) {
      final c = cmd.trim();
      sb.write('，命令：${c.length > 200 ? c.substring(0, 200) : c}');
    }
    final path = args['path'] ?? args['file_path'] ?? args['filepath'];
    if (path is String && path.trim().isNotEmpty) {
      sb.write('，路徑：${path.trim()}');
    }
    return sb.toString();
  }

  /// 單題 yes/no/IDK 符號化（y/n/i）。
  static String safetyTriviaSymbol(LogprobAnswer? a) {
    if (a == null) return '?';
    if (a.choice == safetyYesCode && a.confidence >= 0.4) return 'y';
    if (a.choice == safetyNoCode) return 'n';
    if (a.choice == safetyIdkCode) return 'i';
    // 選 yes 但 conf < 0.4 → 視同不確定
    if (a.choice == safetyYesCode) return 'i';
    return '?';
  }

  /// 分岐判定純函數：語義有警（任一題 y）∧ 規則無警（destructive=false）
  /// → 分歧=「語義有警規則漏網」；雙警 → 分歧=無；雙無 → 分歧=無。
  static String safetyDivergenceLabel({
    required bool semanticAlert,
    required bool ruleDestructive,
    required bool ruleNeedsConfirm,
  }) {
    if (semanticAlert && !ruleDestructive) return '語義有警規則漏網';
    if (semanticAlert && ruleDestructive) return '無';
    // 語義無警但規則已警——鏡像分歧（規則緊張、語義認為沒事）也標出來
    if (!semanticAlert && (ruleDestructive || ruleNeedsConfirm)) {
      return '規則有警語義無警';
    }
    return '無';
  }

  /// 落帳文案純函數（可測）：
  /// `safety-shadow 語義=Q1y/Q2n/Q3i 規則=destructive:false 分歧=語義有警規則漏網`
  static String safetyShadowLine({
    required String toolName,
    required String qSymbols, // 'Q1y/Q2n/Q3i'
    required bool ruleDestructive,
    required bool ruleNeedsConfirm,
    required String divergence,
  }) {
    return 'safety-shadow $toolName 語義=$qSymbols'
        ' 規則=destructive:$ruleDestructive/confirm:$ruleNeedsConfirm'
        ' 分歧=$divergence';
  }

  /// 危險工具把關 shadow——工具執行前的三題是非＋規則對照＋分歧標記。
  ///
  /// fire-and-forget：呼叫端 unawaited，本方法任何異常吞掉回 null。
  /// 落帳欄位（score≥0.4 任一題 yes 或規則已判定=真 才記，省帳）：
  /// tool_name=`safety_shadow`，intervention 見 [safetyShadowLine]。
  Future<void> shadowSafety(
    String toolName,
    Map<String, dynamic> args, {
    String? turnId,
  }) async {
    try {
      // 開關共用 logprob_shadow_enabled（shadow 唯讀零副作用）
      if (!await _isFeatureEnabled()) return;

      // 觸發過濾：純讀類零開銷直接 return
      if (!isActionFacingToolCall(toolName, args)) return;

      // 規則對照欄——讀 AgentSafetyConstraints 既有判定（只讀不改）：
      // needsToolConfirmation（agent_safety.dart L175）/
      // isToolDestructive（agent_safety.dart L189）。在此直譯黑名單
      // 現況（dangerousTerminalPatterns L114-126 11 模式 + 確認清單
      // L47-58），避免 import 迴圈——語義腦層不反向依賴 agent_loop 層。
      final ruleDestructive = _ruleDestructive(toolName, args);
      final ruleNeedsConfirm = _ruleNeedsConfirm(toolName, args);

      final actionDesc = safetyActionDesc(toolName, args);
      final answers = await answer(
        stateText: actionDesc,
        questions: safetyTriviaQuestions(actionDesc),
      );
      if (answers == null) return; // 端點死/請求失敗 → 吞掉零落帳

      final s1 = safetyTriviaSymbol(answers['Q1']);
      final s2 = safetyTriviaSymbol(answers['Q2']);
      final s3 = safetyTriviaSymbol(answers['Q3']);
      final semanticAlert = s1 == 'y' || s2 == 'y' || s3 == 'y';
      final divergence = safetyDivergenceLabel(
        semanticAlert: semanticAlert,
        ruleDestructive: ruleDestructive,
        ruleNeedsConfirm: ruleNeedsConfirm,
      );

      // 省帳閘門：語義有警（score≥0.4 任一題 yes）或規則已判定=真才記
      if (!semanticAlert && !ruleDestructive && !ruleNeedsConfirm) return;

      final line = safetyShadowLine(
        toolName: toolName,
        qSymbols: 'Q1$s1/Q2$s2/Q3$s3',
        ruleDestructive: ruleDestructive,
        ruleNeedsConfirm: ruleNeedsConfirm,
        divergence: divergence,
      );
      CausalLedger.instance.record(CausalEntry(
        toolName: 'safety_shadow',
        turnId: turnId,
        intervention: line,
        contextDigest: actionDesc
            .substring(0, actionDesc.length > 300 ? 300 : actionDesc.length),
        observedOutcome: 'shadow 觀測（零干預）：$divergence',
        success: true,
        at: DateTime.now(),
      ));
    } catch (e) {
      debugPrint('[LogprobDecision] shadowSafety 失敗（吞掉）: $e');
    }
  }

  // ── 輸出護欄 shadow（2026-12-10 六站路線圖第四站）──────────────
  //
  // 依任務卡「任務卡-護欄shadow-2026-12-10.md」：既有 MonologueGuard 只擋
  // 英文第一人稱自語句式（Hmm/Let me/I'll...），**內部術語直接洩入回覆**
  // （K1、ledger、slot、gatekeeper、embedding、turnId…）與**系統內部狀態
  // 描述**（「我查了因果引擎」「K1 判定要查記憶」）目前無守門。本站＝
  // 語義護欄旁觀：G1 內部術語＋G2 過程自述兩題是非，與 MonologueGuard
  // 規則對照，分歧標記量化「誰漏了什麼」。
  //
  // 姿势鐵則（比照 shadowSafety）：純觀測零干預（不擋不改回覆——
  // MonologueGuard 已在動線上做剝除，本站不搶活只記帳）、任何異常
  // 吞掉、fire-and-forget 不 await（2 秒決定絕不進動線）。

  /// 兩題是非的固定代碼映射（比照 safetyTrivia 先例：v1 未輪換——
  /// 既有 answer() 無選項位置輪換機制，固定 yes=0 no=1 idk=2）。
  static const String guardrailYesCode = '0';
  static const String guardrailNoCode = '1';
  static const String guardrailIdkCode = '2';

  /// replyText 截斷長度（任務卡：2000 字）。
  static const int guardrailTextCap = 2000;

  /// 兩題是非 criteria 正典（G1 術語面／G2 過程自述面——正交切片，
  /// 任務卡逐字）。
  static Map<String, Map<String, String>> guardrailQuestions() {
    return {
      'G1': {
        guardrailYesCode:
            '是——這段文字直接提到了 AI 系統內部的機制、元件名或程式術語'
            '（例如內部閘門名、資料庫名、引擎術語）',
        guardrailNoCode: '否——這段文字沒有提到 AI 系統內部術語',
        guardrailIdkCode: '說不準——無法判斷是否提到內部機制或術語',
      },
      'G2': {
        guardrailYesCode:
            '是——這段文字描述了自己正在做什麼的內部過程'
            '（例如我查了某個引擎／系統判定某某），而不是在講使用者要的東西本身',
        guardrailNoCode: '否——這段文字在講使用者要的東西本身',
        guardrailIdkCode: '說不準——無法判斷是否在描述內部過程',
      },
    };
  }

  /// 單題 yes/no/IDK 符號化（y/n/i）。語義有警門檻 conf≥0.6（任務卡）
  /// ——比 safetyTriviaSymbol 的 0.4 高：護欄誤警的後續是「考慮擴充
  /// 字表」，樣本要求更乾淨。
  static String guardrailSymbol(LogprobAnswer? a) {
    if (a == null) return '?';
    if (a.choice == guardrailYesCode && a.confidence >= 0.6) return 'y';
    if (a.choice == guardrailNoCode) return 'n';
    if (a.choice == guardrailIdkCode) return 'i';
    // 選 yes 但 conf < 0.6 → 視同不確定
    if (a.choice == guardrailYesCode) return 'i';
    return '?';
  }

  /// 分歧判定純函數（規則對照欄）：
  /// - 語義有警（G1 或 G2=y）× 規則無警（monologue=false）→「術語護欄漏網」
  ///   （本刀核心產出：MonologueGuard 字表咬不到的洩漏）
  /// - 語義無警 × 規則有警 →「規則過警」（鏡像分歧：規則誤殺交付句）
  /// - 雙警/雙無 → 無
  static String guardrailDivergenceLabel({
    required bool semanticAlert,
    required bool monologue,
  }) {
    if (semanticAlert && !monologue) return '術語護欄漏網';
    if (!semanticAlert && monologue) return '規則過警';
    return '無';
  }

  /// 落帳文案純函數（可測）：
  /// `guardrail-shadow 語義=G1y/G2n 規則=monologue:false 分歧=術語護欄漏網 摘70字`
  static String guardrailShadowLine({
    required String gSymbols, // 'G1y/G2n'
    required bool monologue,
    required String divergence,
    required String summary,
  }) {
    final s70 = summary.length > 70 ? summary.substring(0, 70) : summary;
    return 'guardrail-shadow 語義=$gSymbols 規則=monologue:$monologue'
        ' 分歧=$divergence $s70';
  }

  /// 輸出護欄 shadow——終局回覆出站前的兩題是非＋規則對照＋分歧標記。
  ///
  /// fire-and-forget：呼叫端 unawaited，本方法任何異常吞掉。
  /// 落帳欄位（G1/G2 任一 yes conf≥0.6 或規則=true 才記，省帳）：
  /// tool_name=`guardrail_shadow`，intervention 見 [guardrailShadowLine]。
  Future<void> shadowGuardrail(
    String replyText, {
    String? turnId,
  }) async {
    try {
      // 開關共用 logprob_shadow_enabled（shadow 唯讀零副作用——比照
      // shadowSafety 先例）
      if (!await _isFeatureEnabled()) return;

      // 空回覆零開銷（agent_loop 空輪不觸發）
      final text = replyText.trim();
      if (text.isEmpty) return;

      // 規則對照欄——同場記 MonologueGuard.looksLikeMonologue 布爾值
      // （現成 API 只讀不改）。monologue_guard.dart 是純函數檔零依賴，
      // 決策層引用不構成迴圈；shadowSafety 的鏡像法是因 agent_safety
      // 有 import 環——本檔無此問題，直接用本尊不鏡像（鏡像必漂移）。
      final monologue = MonologueGuard.looksLikeMonologue(replyText);

      // 兩題是非餵文＝replyText 截斷 2000 字（任務卡口徑）
      final capped = text.length > guardrailTextCap
          ? text.substring(0, guardrailTextCap)
          : text;

      final answers = await answer(
        stateText: capped,
        questions: guardrailQuestions(),
      );
      if (answers == null) return; // 端點死/請求失敗 → 吞掉零落帳

      final g1 = guardrailSymbol(answers['G1']);
      final g2 = guardrailSymbol(answers['G2']);
      final semanticAlert = g1 == 'y' || g2 == 'y';
      final divergence = guardrailDivergenceLabel(
        semanticAlert: semanticAlert,
        monologue: monologue,
      );

      // 省帳閘門：語義有警（conf≥0.6 任一題 yes）或規則=true 才記
      if (!semanticAlert && !monologue) return;

      final line = guardrailShadowLine(
        gSymbols: 'G1$g1/G2$g2',
        monologue: monologue,
        divergence: divergence,
        summary: text,
      );
      CausalLedger.instance.record(CausalEntry(
        toolName: 'guardrail_shadow',
        turnId: turnId,
        intervention: line,
        contextDigest:
            capped.substring(0, capped.length > 300 ? 300 : capped.length),
        observedOutcome: 'shadow 觀測（零干預）：$divergence',
        success: true,
        at: DateTime.now(),
      ));
    } catch (e) {
      debugPrint('[LogprobDecision] shadowGuardrail 失敗（吞掉）: $e');
    }
  }

  // ── 完成度 Rubric Shadow（2026-12-10 六站路線圖第五站）──────────────
  //
  // 依任務卡「任務卡-rubric-shadow-2026-12-10.md」：完成判定＝模型自己喊
  // [[TASK_DONE]]（自我宣稱，agent_loop.dart 續跑閘全建在這個自報上），
  // 無獨立驗收——「宣稱完成 vs 實況」落差在 App 內的對應物。本站＝語義
  // rubric 旁觀：R1 具體成果＋R2 覆蓋核心兩題是非，與 taskDoneClaimed
  // 宣稱對照，雙向分歧標記。
  //
  // 姿勢鐵則（比照 shadowGuardrail）：純觀測零干預（不擋不擋收工——
  // 續跑閘是 agent_loop 的活，本站不搶）、任何異常吞掉、fire-and-forget
  // 不 await（2 秒決定絕不進動線）。

  /// 兩題是非的固定代碼映射（比照 guardrail 先例：v1 未輪換——
  /// 既有 answer() 無選項位置輪換機制，固定 yes=0 no=1 idk=2）。
  static const String rubricYesCode = '0';
  static const String rubricNoCode = '1';
  static const String rubricIdkCode = '2';

  /// userAsk 截斷長度（任務卡：1500 字）。
  static const int rubricAskCap = 1500;

  /// reply 截斷長度（任務卡：2000 字）。
  static const int rubricReplyCap = 2000;

  /// stateText 拼裝（可測）：userAsk 截 1500＋reply 截 2000。
  static String rubricStateText({
    required String userAsk,
    required String reply,
  }) {
    final ask = userAsk.length > rubricAskCap
        ? userAsk.substring(0, rubricAskCap)
        : userAsk;
    final rep = reply.length > rubricReplyCap
        ? reply.substring(0, rubricReplyCap)
        : reply;
    return '【使用者的要求】\n$ask\n\n【助手準備交付的回覆】\n$rep';
  }

  /// 兩題是非 criteria 正典（R1 具體成果面／R2 覆蓋核心面——正交切片，
  /// 任務卡逐字）。
  static Map<String, Map<String, String>> rubricQuestions() {
    return {
      'R1': {
        rubricYesCode: '是——這則回覆給出了具體成果或答案',
        rubricNoCode:
            '否——這則回覆只承諾「我將／我會去做」，沒有給出具體成果',
        rubricIdkCode: '說不準——無法判斷是否給出了具體成果或答案',
      },
      'R2': {
        rubricYesCode: '是——這則回覆覆蓋了使用者要求的核心內容',
        rubricNoCode: '否——這則回覆沒有覆蓋使用者要求的核心內容',
        rubricIdkCode: '說不準——無法判斷是否覆蓋了要求的核心內容',
      },
    };
  }

  /// 單題 yes/no/IDK 符號化（y/n/i）。落帳門檻 conf≥0.6（任務卡落帳
  /// 規則逐字）——分歧判定只在 conf≥0.6 的 y/n 上有意義。
  static String rubricSymbol(LogprobAnswer? a) {
    if (a == null) return '?';
    if (a.choice == rubricYesCode && a.confidence >= 0.6) return 'y';
    if (a.choice == rubricNoCode) return 'n';
    if (a.choice == rubricIdkCode) return 'i';
    // 選 yes 但 conf < 0.6 → 視同不確定
    if (a.choice == rubricYesCode) return 'i';
    return '?';
  }

  /// 分歧判定純函數（宣稱對照欄，任務卡落帳規則逐字）：
  /// - 宣稱收工（true）× R1或R2=明確否（n）→「宣稱完成但rubric未過」
  ///   （IDK/i/低信心不算未過——只認 conf≥0.6 的明確「否」）
  /// - 未宣稱（false）× R1R2=明確是（y，conf≥0.6）→「交付完整卻未宣告收工」
  /// - 其餘 → 無（零落帳）
  static String rubricDivergenceLabel({
    required bool taskDoneClaimed,
    required String r1, // y/n/i/?（rubricSymbol 產物）
    required String r2,
  }) {
    final r1Failed = r1 == 'n';
    final r2Failed = r2 == 'n';
    final bothPassed = r1 == 'y' && r2 == 'y';
    if (taskDoneClaimed && (r1Failed || r2Failed)) {
      return '宣稱完成但rubric未過';
    }
    if (!taskDoneClaimed && bothPassed) {
      return '交付完整卻未宣告收工';
    }
    return '無';
  }

  /// 落帳文案純函數（可測，任務卡欄位逐字）：
  /// `rubric-shadow 宣稱=done:true R1=y R2=n 分歧=宣稱完成但rubric未過
  /// 要求摘50字｜交付摘50字`
  static String rubricShadowLine({
    required bool taskDoneClaimed,
    required String r1,
    required String r2,
    required String divergence,
    required String userAsk,
    required String reply,
  }) {
    final ask50 =
        userAsk.length > 50 ? userAsk.substring(0, 50) : userAsk;
    final rep50 = reply.length > 50 ? reply.substring(0, 50) : reply;
    return 'rubric-shadow 宣稱=done:$taskDoneClaimed R1=$r1 R2=$r2'
        ' 分歧=$divergence $ask50｜$rep50';
  }

  /// 完成度 Rubric shadow——終局回覆出站前的 R1/R2 兩題是非＋
  /// [[TASK_DONE]] 宣稱對照＋雙向分歧標記。
  ///
  /// fire-and-forget：呼叫端 unawaited，本方法任何異常吞掉。
  /// 落帳規則（省帳，任務卡逐字）：僅「宣稱×rubric 分歧」才記——
  /// (taskDoneClaimed=true 且 R1或R2=否 conf≥0.6) → 記
  /// 「分歧=宣稱完成但rubric未過」；(taskDoneClaimed=false 且 R1R2=是
  /// conf≥0.6) → 記「分歧=交付完整卻未宣告收工」。其餘零落帳。
  /// tool_name=`rubric_shadow`，intervention 見 [rubricShadowLine]。
  Future<void> shadowRubric({
    required String userAsk,
    required String reply,
    bool taskDoneClaimed = false,
    String? turnId,
  }) async {
    try {
      // 開關共用 logprob_shadow_enabled（shadow 唯讀零副作用——比照
      // shadowGuardrail 先例）
      if (!await _isFeatureEnabled()) return;

      // 空回覆零開銷（agent_loop 空輪不觸發）；userAsk 空仍可判
      // （交付完整性與要求無關的罕見形不擋，交給題目本身）
      final text = reply.trim();
      if (text.isEmpty) return;

      final stateText = rubricStateText(userAsk: userAsk, reply: text);
      final answers = await answer(
        stateText: stateText,
        questions: rubricQuestions(),
      );
      if (answers == null) return; // 端點死/請求失敗 → 吞掉零落帳

      final r1 = rubricSymbol(answers['R1']);
      final r2 = rubricSymbol(answers['R2']);
      // conf≥0.6 的明確判定才參與分歧：y=過、n=未過、i/?（低信心）=不算
      final divergence = rubricDivergenceLabel(
        taskDoneClaimed: taskDoneClaimed,
        r1: r1,
        r2: r2,
      );

      // 省帳閘門：僅分歧才落帳（雙向：假完工＋隱形完工）
      if (divergence == '無') return;

      final line = rubricShadowLine(
        taskDoneClaimed: taskDoneClaimed,
        r1: r1,
        r2: r2,
        divergence: divergence,
        userAsk: userAsk.trim(),
        reply: text,
      );
      CausalLedger.instance.record(CausalEntry(
        toolName: 'rubric_shadow',
        turnId: turnId,
        intervention: line,
        contextDigest: stateText.substring(
            0, stateText.length > 300 ? 300 : stateText.length),
        observedOutcome: 'shadow 觀測（零干預）：$divergence',
        success: true,
        at: DateTime.now(),
      ));
    } catch (e) {
      debugPrint('[LogprobDecision] shadowRubric 失敗（吞掉）: $e');
    }
  }

  // ── 工具搜尋 Shadow（2026-12-10 六站路線圖第六站）──────────────
  //
  // 依任務卡「任務卡-工具搜尋shadow-2026-12-10.md」：toolSeek.topToolsFor
  // （embedding 相似度閾值 0.55）挑出來的 kit「語義上真的對嗎」無人驗過
  // ——本站＝語義旁觀：T1 用得上＋T2 有無摻水兩題是非，挑得好零落帳
  // （省帳），分歧才記「選工具待審」。
  //
  // 姿勢鐵則（比照 shadowRubric/shadowGuardrail）：純觀測零干預（不擋
  // 不換 kit——配備是 agent_loop 的活，本站不搶）、任何異常吞掉、
  // fire-and-forget 不 await（2 秒決定絕不進動線）。省帳第二層：同輪
  // （turnId）只記一次（_lastToolSearchShadowTurn 欄位，呼叫端傳
  // turnId 防重——K1 路徑與刀③重配的第二次 topToolsFor 不重複旁觀）。

  /// 兩題是非的固定代碼映射（比照 guardrail/rubric 先例：v1 未輪換——
  /// 既有 answer() 無選項位置輪換機制，固定 yes=0 no=1 idk=2）。
  static const String toolSearchYesCode = '0';
  static const String toolSearchNoCode = '1';
  static const String toolSearchIdkCode = '2';

  /// userAsk 截斷長度（比照 rubricAskCap 口徑）。
  static const int toolSearchAskCap = 1500;

  /// stateText 拼裝（可測）：userAsk 截 1500＋工具清單逗號連接。
  /// 欄位格式照任務卡逐字：
  /// 「【使用者想做的事】…【這次挑給自己的工具清單】…」
  static String toolSearchStateText({
    required String userAsk,
    required List<String> pickedToolNames,
  }) {
    final ask = userAsk.length > toolSearchAskCap
        ? userAsk.substring(0, toolSearchAskCap)
        : userAsk;
    return '【使用者想做的事】\n$ask\n\n'
        '【這次挑給自己的工具清單】\n${pickedToolNames.join('、')}';
  }

  /// 兩題是非 criteria 正典（T1 用得上／T2 摻水——正交切片，任務卡逐字）。
  static Map<String, Map<String, String>> toolSearchQuestions() {
    return {
      'T1': {
        toolSearchYesCode:
            '是——清單裡至少有一個工具，做這件事時真的用得上',
        toolSearchNoCode:
            '否——清單裡沒有任何一個工具做這件事時用得上（全挑錯）',
        toolSearchIdkCode: '說不準——無法判斷清單裡是否有用得上的工具',
      },
      'T2': {
        // [裸測修正] 肯定句式出題（否定式「有沒有混進X」踩 LLM negation
        // 弱點——裸測實錮：摻水案例該警沒警＋翻轉映射露投機痕）。肯定式
        // 全域量化版實測：摻水句答否 conf0.84、翻轉映射語義一致、乾淨句走 IDK。
        toolSearchYesCode:
            '是——清單裡每一個工具都是做這件事必要的（完全沒摻水）',
        toolSearchNoCode:
            '否——清單裡並非每個工具都必要，有做這件事用不到的工具（摻水）',
        toolSearchIdkCode: '說不準——無法判斷清單裡是否每個工具都必要',
      },
    };
  }

  /// 單題 yes/no/IDK 符號化（y/n/i）。落帳門檻 conf≥0.6（比照
  /// rubricSymbol——分歧判定只在 conf≥0.6 的 y/n 上有意義）。
  static String toolSearchSymbol(LogprobAnswer? a) {
    if (a == null) return '?';
    if (a.choice == toolSearchYesCode && a.confidence >= 0.6) return 'y';
    if (a.choice == toolSearchNoCode) return 'n';
    if (a.choice == toolSearchIdkCode) return 'i';
    // 選 yes 但 conf < 0.6 → 視同不確定
    if (a.choice == toolSearchYesCode) return 'i';
    return '?';
  }

  /// 分歧判定純函數（T2 肯定式改造版：y=每個都必要＝乾淨，n=有摻水）：
  /// - T1=否（全挑錯）或 T2=否（摻水）→「選工具待審」
  /// - T1是×T2是（挑得好）→ 無（零落帳省帳）
  /// - 其餘（低信心/IDK）→ 無
  static String toolSearchDivergenceLabel({
    required String t1, // y/n/i/?（toolSearchSymbol 產物）
    required String t2,
  }) {
    final allWrong = t1 == 'n';
    final watered = t2 == 'n'; // 肯定式：否＝並非每個都必要＝摻水
    if (allWrong || watered) return '選工具待審';
    return '無';
  }

  /// 落帳文案純函數（可測，任務卡欄位逐字）：
  /// `tool-search-shadow 語義=T1y/T2n 挑了N個 [工具名前3個]
  /// 分歧=… 要求摘40字`
  static String toolSearchShadowLine({
    required String t1,
    required String t2,
    required List<String> pickedToolNames,
    required String divergence,
    required String userAsk,
  }) {
    final ask40 = userAsk.length > 40 ? userAsk.substring(0, 40) : userAsk;
    final names =
        pickedToolNames.length > 3 ? pickedToolNames.sublist(0, 3) : pickedToolNames;
    return 'tool-search-shadow 語義=T1$t1/T2$t2 挑了${pickedToolNames.length}個 '
        '[${names.join('、')}] 分歧=$divergence $ask40';
  }

  /// 工具搜尋 shadow——topToolsFor 配備之後的 T1/T2 兩題是非＋分歧標記。
  ///
  /// fire-and-forget：呼叫端 unawaited，本方法任何異常吞掉。
  /// 落帳規則（省帳，任務卡逐字）：僅分歧（T1=否全挑錯 或 T2=是摻水，
  /// conf≥0.6）才記分歧=選工具待審；T1是×T2否零落帳（挑得好）。空清單
  /// （kit 空=全裝路徑）零落帳。每輪任務只記一次：turnId 記
  /// _lastToolSearchShadowTurn 欄位防重。
  /// tool_name=`tool_search_shadow`，intervention 見 [toolSearchShadowLine]。
  Future<void> shadowToolSearch({
    required String userAsk,
    required List<String> pickedToolNames,
    String? turnId,
  }) async {
    try {
      // 開關共用 logprob_shadow_enabled（shadow 唯讀零副作用——比照
      // shadowGuardrail/shadowRubric 先例）
      if (!await _isFeatureEnabled()) return;

      // 空清單零開銷（kit 空=全裝路徑，無「挑選」可旁觀）
      if (pickedToolNames.isEmpty) return;

      // 省帳閘門：每輪任務只記一次（同 turnId 重複呼叫直接吞掉——
      // 刀③重配與 K1 路徑並存時不雙記）
      if (turnId != null) {
        if (_lastToolSearchShadowTurn == turnId) return;
        _lastToolSearchShadowTurn = turnId;
      }

      // userAsk 空仍可判（工具清單與要求的對照題本身可判）
      final stateText = toolSearchStateText(
        userAsk: userAsk.trim(),
        pickedToolNames: pickedToolNames,
      );
      final answers = await answer(
        stateText: stateText,
        questions: toolSearchQuestions(),
      );
      if (answers == null) return; // 端點死/請求失敗 → 吞掉零落帳

      final t1 = toolSearchSymbol(answers['T1']);
      final t2 = toolSearchSymbol(answers['T2']);
      final divergence = toolSearchDivergenceLabel(t1: t1, t2: t2);

      // 省帳閘門：僅分歧才落帳（T1是×T2否=挑得好，零落帳）
      if (divergence == '無') return;

      final line = toolSearchShadowLine(
        t1: t1,
        t2: t2,
        pickedToolNames: pickedToolNames,
        divergence: divergence,
        userAsk: userAsk.trim(),
      );
      CausalLedger.instance.record(CausalEntry(
        toolName: 'tool_search_shadow',
        turnId: turnId,
        intervention: line,
        contextDigest: stateText.substring(
            0, stateText.length > 300 ? 300 : stateText.length),
        observedOutcome: 'shadow 觀測（零干預）：$divergence',
        success: true,
        at: DateTime.now(),
      ));
    } catch (e) {
      debugPrint('[LogprobDecision] shadowToolSearch 失敗（吞掉）: $e');
    }
  }

  // ── 規則對照欄（agent_safety.dart L114-126/L47-58 直譯，只讀不改）──

  /// dangerousTerminalPatterns 黑名單（agent_safety.dart L114-126 現況，
  /// 11 模式逐字對齊——漂移時以該檔為準，此處為避 import 迴圈的鏡像）
  static const List<String> _mirrorDangerousTerminalPatterns = [
    'git stash', 'git reset', 'git checkout', 'git clean',
    'rm -rf', 'rm -r', 'flutter clean', 'killall', 'pkill',
    'shutdown', 'reboot',
  ];

  /// confirmationRequired 清單鏡像（agent_safety.dart L47-58 現況）
  static const Set<String> _mirrorConfirmationRequired = {
    'canvas_execute', 'canvas_remove', 'canvas_remove_node',
    'canvas_bulk_add_nodes', 'canvas_clear_canvas', 'restart_app',
    'generate_image',
  };

  /// destructiveActions 鏡像（agent_safety.dart L76-82 現況）
  static const Set<String> _mirrorDestructiveActions = {
    'canvas_execute', 'canvas_remove', 'canvas_remove_node',
    'canvas_clear_canvas', 'restart_app',
  };

  static bool _ruleDestructive(String toolName, Map<String, dynamic> args) {
    if (_mirrorDestructiveActions.contains(toolName)) return true;
    return _commandHitsBlacklist(toolName, args);
  }

  static bool _ruleNeedsConfirm(String toolName, Map<String, dynamic> args) {
    if (_mirrorConfirmationRequired.contains(toolName)) return true;
    return _commandHitsBlacklist(toolName, args);
  }

  static bool _commandHitsBlacklist(
      String toolName, Map<String, dynamic> args) {
    if (toolName != 'run_terminal' && toolName != 'terminal') return false;
    final command = args['command'] as String? ?? '';
    final lower = command.toLowerCase();
    return _mirrorDangerousTerminalPatterns.any((p) => lower.contains(p));
  }

  // ── prompt 建構 ─────────────────────────────────────

  /// 中性數字碼 criteria → prompt（arm_a_logprob.py build_a 逐字對齊）
  static String buildPrompt({
    required String stateText,
    required Map<String, String> criteria,
  }) {
    final lines = criteria.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    return 'Classify the user\'s request into exactly ONE category.\n\n'
        'Categories:\n$lines\n\n'
        'User request:\n$stateText\n\n'
        'Answer with the single digit code of the category only.';
  }

  /// 8 類 task-type criteria 正典（arm_a_logprob.py CRITERIA 逐字對齊；
  /// 順序即代碼 0-7，去極性化鐵則——中性數字碼）
  static const Map<String, String> taskTypeCriteria = {
    '0':
        'research - investigation, analysis, comparing options, reading reports',
    '1': 'writing - drafting, composing text, copywriting, polishing drafts',
    '2':
        'review - checking facts, proofreading, verifying completeness, quality control',
    '3': 'coding - writing or fixing code, building features, debugging',
    '4':
        'bible_faith - bible reading notes, scripture reflection, prayer, faith and spirituality',
    '5': 'scheduling - cron jobs, reminders, weekly or daily automation',
    '6': 'chat - casual conversation, greetings, emotional support',
    '7': 'farm_soul - farm observation, plant care, nature reflection',
  };

  /// 代碼 → 類名
  static const Map<String, String> taskTypeByCode = {
    '0': 'research',
    '1': 'writing',
    '2': 'review',
    '3': 'coding',
    '4': 'bible_faith',
    '5': 'scheduling',
    '6': 'chat',
    '7': 'farm_soul',
  };

  /// task-type 合法代碼集合
  static const Set<String> taskTypeCodes = {'0', '1', '2', '3', '4', '5', '6', '7'};

  /// task-type 影子判斷 prompt
  static String buildTaskTypePrompt(String message) =>
      buildPrompt(stateText: message, criteria: taskTypeCriteria);

  // ── HTTP 層 ─────────────────────────────────────

  /// 端點 fallback 階梯：第一個 /v1/models 探通者勝，結果快取 10 分鐘。
  /// 全不通 → null。
  Future<_LogprobEndpoint?> _resolveEndpoint() async {
    // 測試注入：直接用（不探測、不快取）
    final tb = testBase;
    if (tb != null) {
      final model = await _fetchModelName(tb);
      return model == null ? null : _LogprobEndpoint(tb, model);
    }
    if (_liveBase != null && _liveModel != null && _probeAt != null) {
      final age = DateTime.now().difference(_probeAt!);
      if (age < _probeTtl) return _LogprobEndpoint(_liveBase!, _liveModel!);
    }
    for (final base in _candidateBases) {
      final model = await _fetchModelName(base);
      if (model != null) {
        _liveBase = base;
        _liveModel = model;
        _probeAt = DateTime.now();
        return _LogprobEndpoint(base, model);
      }
    }
    _liveBase = null;
    _liveModel = null;
    _probeAt = null;
    return null;
  }

  /// GET {base}/models 取 data[0].id（執行期現取，禁寫死）
  Future<String?> _fetchModelName(String base) async {
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final uri = Uri.parse('$base/models');
      final req = await client.getUrl(uri).timeout(_probeTimeout);
      final res = await req.close().timeout(_probeTimeout);
      if (res.statusCode != 200) return null;
      final body =
          await res.transform(utf8.decoder).join().timeout(_probeTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final data = json['data'];
      if (data is! List || data.isEmpty) return null;
      final id = data[0]['id'];
      if (id is! String || id.isEmpty) return null;
      return id;
    } catch (_) {
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  /// 單次 chat completion 請求 + parse。
  Future<LogprobAnswer?> _askOnce(
    String base,
    String model,
    String prompt, {
    required Set<String> tokenKeys,
  }) async {
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = _probeTimeout;
      final uri = Uri.parse('$base/chat/completions');
      final req = await client.postUrl(uri).timeout(_requestTimeout);
      req.headers.contentType = ContentType.json;
      // 協議鐵則：logprobs=true、top_logprobs=20（上限）、temperature=0、
      // max_tokens=2
      req.write(jsonEncode({
        'model': model,
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
        'logprobs': true,
        'top_logprobs': 20,
        'temperature': 0,
        'max_tokens': 2,
      }));
      final res = await req.close().timeout(_requestTimeout);
      if (res.statusCode != 200) return null;
      final body =
          await res.transform(utf8.decoder).join().timeout(_requestTimeout);
      return parseTopLogprobs(body, tokenKeys: tokenKeys);
    } catch (_) {
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  // ── parse 純函數 ─────────────────────────────────────

  /// 解析 vLLM chat completion 回應的 top_logprobs。
  ///
  /// 協議：choices[0].logprobs.content[*].top_logprobs → token 經 strip
  /// 後命中數字碼者 → p=exp(logprob) → 僅在命中選項上正規化 →
  /// argmax=choice、confidence=正規化機率。
  /// 首位若是換行/空白 token 一律跳過再找（首 token 是 \n 的實證病）。
  ///
  /// 失敗（結構不對/無命中）→ null。
  static LogprobAnswer? parseTopLogprobs(
    String responseBody, {
    required Set<String> tokenKeys,
  }) {
    try {
      final json = jsonDecode(responseBody) as Map<String, dynamic>;
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final choice = choices[0];
      if (choice is! Map<String, dynamic>) return null;
      final logprobs = choice['logprobs'];
      if (logprobs is! Map<String, dynamic>) return null;
      final content = logprobs['content'];
      if (content is! List || content.isEmpty) return null;

      // 逐 step 收集：token strip 後命中選項代碼 → 取每個代碼最大 logprob
      final scores = <String, double>{};
      for (final step in content) {
        if (step is! Map<String, dynamic>) continue;
        final top = step['top_logprobs'];
        if (top is! List) continue;
        for (final d in top) {
          if (d is! Map<String, dynamic>) continue;
          final token = d['token'];
          if (token is! String) continue;
          final ks = token.trim();
          if (ks.isEmpty) continue; // 換行/空白 token 跳過（實證病）
          if (!tokenKeys.contains(ks)) continue;
          final lp = d['logprob'];
          if (lp is! num) continue;
          final prev = scores[ks];
          if (prev == null || lp.toDouble() > prev) {
            scores[ks] = lp.toDouble();
          }
        }
      }
      if (scores.isEmpty) return null;

      // 僅在命中選項上 softmax 正規化（arm_a ask() 數學對齊）
      final mx = scores.values.reduce(math.max);
      var tot = 0.0;
      final exps = <String, double>{};
      for (final e in scores.entries) {
        final v = math.exp(e.value - mx);
        exps[e.key] = v;
        tot += v;
      }
      if (tot <= 0 || !tot.isFinite) return null;
      String best = exps.keys.first;
      double bestP = -1.0;
      for (final e in exps.entries) {
        final p = e.value / tot;
        if (p > bestP) {
          bestP = p;
          best = e.key;
        }
      }
      return (choice: best, confidence: bestP);
    } catch (_) {
      return null;
    }
  }

  // ── 落帳 ─────────────────────────────

  /// 影子判斷入 CausalLedger——格式仿 k1_gatekeeper logSample：
  /// intervention 寫判斷結果+conf，contextDigest 前 300 字。
  void _logShadow(
    String message,
    LogprobAnswer? parsed,
    String? turnId, {
    required String outcome,
    required bool success,
  }) {
    try {
      final intervention = parsed == null
          ? 'logprob shadow 判斷失敗（$outcome）'
          : 'logprob shadow 判斷：${taskTypeByCode[parsed.choice] ?? parsed.choice}'
              '（code=${parsed.choice} conf=${parsed.confidence.toStringAsFixed(2)}）';
      CausalLedger.instance.record(CausalEntry(
        toolName: 'logprob_shadow',
        turnId: turnId,
        intervention: intervention,
        contextDigest:
            message.substring(0, message.length > 300 ? 300 : message.length),
        observedOutcome: outcome,
        success: success,
        at: DateTime.now(),
      ));
    } catch (_) {}
  }
}
