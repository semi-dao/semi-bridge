// [小葵 2026-09-21] R5——夢境沉思 MVP（K5）
//
// Blue 2026-09-20 設計：夢境主幹收反思結論；動態冷門時段（不固定 23:00）。
// 統一迴路 R5：議程三源 → 結論卡 → 入生命樹 → 回饋。
//
// MVP 邊界（誠實標注）：
// - 本版結論卡為「規則引擎」產出（確定論、可測試）；
//   LLM 做夢版（敘事反思）是下一版——介面不變，換心臟即可
// - agent_consensus 需 ≥2 agents 共識；MVP 單 agent 夢先寫
//   branch_type=agent_draft（草稿卡），經 Blue 或第二 agent 複驗後
//   才升級 human_consensus / agent_consensus——不冒充共識
// - 文風鐵則：結論 ≤5 行、白話、禁工程術語

import 'package:flutter/foundation.dart';

import '../compass/compass_self_gauge.dart';
import '../routines/system_routine_player.dart';
import '../routines/system_routine_recorder.dart';
import 'crossroad_backfill.dart'; // [A8] 十字路口回溯補記
import 'global_notice_channel.dart';
import 'intention_fulfillment.dart';
import 'life_tree_store.dart';

/// 一條未結案傷口（來自 compass_pitfalls pending 條目）
class PendingWound {
  final int pitfallId;
  final String toolName; // 受傷的工具
  final String text; // 傷口全文（含症狀）

  const PendingWound({
    required this.pitfallId,
    required this.toolName,
    required this.text,
  });
}

/// [A4 修訂版 2026-12-09 議程 4] 待體檢招式（議程三源由呼叫端組裝制）
/// ——dream_once_tool 注真實數據、測試注假數據。
class RoutineCheckupSubject {
  final String routineId;
  final String name;
  final List<SystemRoutineEvent> events;

  const RoutineCheckupSubject({
    required this.routineId,
    required this.name,
    required this.events,
  });
}

/// 傷口驗證器：回傳 true＝病灶已痊癒（並已銷案改寫 pitfall）
typedef WoundHealer = bool Function(PendingWound wound);

/// [A4 修訂版 2026-12-09 議程 4] shadow 對帳函數——注入式：
/// dream_once_tool 注 `SystemRoutinePlayer.instance.shadowCompare`（真實），
/// 測試注假報告。純函數乾跑，零副作用不動電腦。
typedef RoutineShadowCompare = Map<String, dynamic> Function(
    List<SystemRoutineEvent> events);

/// 一場夢的結果
class DreamResult {
  final String sessionId;
  final int conclusions; // 產出結論卡數
  final int revisited; // 重評遺憾數
  final int backfilled; // [A8] 回溯補記分支數（寫歷史主幹非結論卡）
  final List<String> summary; // 給使用者看的白話摘要

  const DreamResult({
    required this.sessionId,
    required this.conclusions,
    required this.revisited,
    this.backfilled = 0,
    required this.summary,
  });
}

/// 夢境沉思引擎
class DreamService {
  DreamService._();
  static final DreamService instance = DreamService._();

  /// 跑一場夢。
  ///
  /// 議程源由呼叫端組裝（agent tool 組真實數據；測試注入假數據）：
  /// - [redFlags] 儀表紅燈（R4）
  /// - [metrics] 儀表快照（K1/W4 統計）
  /// - [regrets] 遺憾清單（歷史主幹未重評分支）
  /// - [dreamers] 參與者（MVP=單 agent；≥2 才可寫 agent_consensus）
  /// - [routinesForCheckup] 招式體檢源（A4 議程 4——呼叫端組裝制，
  ///   dream_once_tool 注 store 真實全招式、測試注假）
  /// - [conversationLog] 對話源（A7 議程 5——dream_once_tool 注
  ///   agent_memories L8/L9 真實最近對話、測試注假；判定由
  ///   IntentionFulfillment 純函數完成，無 I/O）
  DreamResult runDream({
    required List<String> redFlags,
    required CompassSelfMetrics metrics,
    required List<LifeTreeThoughtBranch> regrets,
    List<PendingWound> pendingWounds = const [],
    WoundHealer? woundHealer,
    List<String> dreamers = const [],
    String? modelUsed,
    List<RoutineCheckupSubject> routinesForCheckup = const [],
    RoutineShadowCompare? shadowCompare,
    List<ConversationLogEntry> conversationLog = const [],
  }) {
    final store = LifeTreeStore.instance;
    final sessionId =
        'dream_${DateTime.now().millisecondsSinceEpoch}';
    final summary = <String>[];
    var conclusions = 0;

    // ── 議程 0：傷口收尾 [Blue 2026-09-21 拍板「夢境收尾」] ──
    // 傷口#38 教訓：病灶修好了（器官建了），但沒人回去結案——
    // 傷口永遠掛著 pending。夢裡主動驗證：痊癒就銷案＋說清楚誰治好的。
    for (final w in pendingWounds) {
      if (woundHealer == null) break;
      try {
        final healed = woundHealer(w);
        if (healed) {
          final id = store.addDream(LifeTreeDream(
            dreamSessionId: sessionId,
            // [Blue 2026-09-21 拍板] 銷案卡=零成本事實驗證（SQL 查表），
            // 通過即自動升級 agent_consensus——非判斷類不需要人確認。
            // （propose/escalate 類仍走全域對話問人）
            branchType: 'agent_consensus',
            conclusion: '一條舊傷口其實已經痊癒，替它銷案了：${_plain(w.text)}',
            decision: 'maintain',
            sourceClues: [
              '傷口 #${w.pitfallId} 驗證通過自動銷案',
              '升級依據：事實驗證（零 token），非 LLM 判斷'
            ],
            companionIds: dreamers,
            modelUsed: modelUsed ?? 'rule-engine',
            createdAt: DateTime.now(),
          ));
          if (id > 0) conclusions++;
          summary.add('發現一條舊傷口其實已經好了，替它銷案（${w.toolName}）');
        } else {
          summary.add('有條傷口還沒好，繼續觀察（${w.toolName}）');
        }
      } catch (_) {
        // fail-open：驗證失敗不擋夢
      }
    }

    // ── 議程 1：紅燈 → propose 結論卡 ─────────────
    for (final flag in redFlags) {
      final id = store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: '需要處理：$flag',
        decision: 'propose',
        sourceClues: ['紅燈: $flag'],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      if (id > 0) conclusions++;
      summary.add('發現問題：$flag');
      // [Blue 2026-09-21 拍板] 確認類訊息走全域對話——不塞彈窗不干擾工作對話
      GlobalNoticeChannel.instance.push(
      title: '夢境發現一個問題，想跟你討論',
      body: flag,
      kind: 'dream_propose',
      );
      }

    // ── 議程 2：K1 統計 → 總結論卡（maintain 或 propose）──
    if (metrics.k1Judgments >= 10) {
      final healthy = metrics.k1EscalateRate <= 0.5;
      final conclusion = healthy
          ? '守門員運作正常：這段時間 ${metrics.k1Judgments} 次判斷中，'
              '${(metrics.k1EscalateRate * 100).toStringAsFixed(0)}% 交給大腦完整思考——'
              '維持現狀，繼續累積經驗。'
          : '守門員太常把問題丟給大腦（${(metrics.k1EscalateRate * 100).toStringAsFixed(0)}%）——'
              '建議累積經驗後重新訓練判斷力。';
      final id = store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: conclusion,
        decision: healthy ? 'maintain' : 'propose',
        sourceClues: [
          'K1 判斷 ${metrics.k1Judgments} 次（need=${metrics.k1Need}）',
          '規則層分擔 ${metrics.k1RuleShare}%'
        ],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      if (id > 0) conclusions++;
      summary.add(healthy ? '守門員健康，維持現狀' : '守門員需要再訓練');
    }

    // ── 議程 3：遺憾清單 → escalate_to_user（MVP：重評交給人）──
    // [小葵 2026-10-05 生命樹代謝] 同時自動結案「已在夢裡重看過」的遺憾：
    // 夢把遺憾端上議程=重看完成。verdict 記「夢中重看」——
    // 不假裝有判斷力（LLM 深夢版未上），但清單會縮短，不再天天重複。
    var revisited = 0;
    for (final r in regrets.take(5)) {
      final id = store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: '有一條沒走的路想再看看：${_plain(r.thought)}',
        decision: 'escalate_to_user',
        sourceClues: ['遺憾 #${r.id}（源自執行記錄 ${r.ledgerId}）'],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      if (id > 0) conclusions++;
      // 代謝：這條遺憾已進夢重看 → 結案，明晚不再重複夢它
      if (r.id != null && store.markRevisited(r.id!, '夢中重看（rule-engine）：已端上議題請主人裁決') > 0) {
        revisited++;
      }
      summary.add('想請你看看一條舊分支：${_plain(r.thought)}');
      // [Blue 2026-09-21 拍板] escalate 卡走全域對話——使用者可反問討論
      GlobalNoticeChannel.instance.push(
        title: '夢裡想到一條沒走的路，想請你看看',
        body: _plain(r.thought),
        kind: 'dream_escalate',
      );
    }

    // ── 議程 4：招式體檢 [A4 修訂版 2026-12-09 Blue 拍板②] ─────────────
    // shadow 對帳（新回放器 dry-run 計畫 vs 舊座標序列）掛進做夢引擎自走：
    // 主機空檔自走、紅的（verdict=diverged）進夢境報告，
    // identical 的不噪音化（不產卡）。純函數乾跑——真機零動作，
    // 這正是 Blue「做夢時段跑」的零干擾設計。
    for (final r in routinesForCheckup) {
      if (r.events.isEmpty) continue; // 空招式=無從比對，靜默跳過
      Map<String, dynamic>? report;
      try {
        report = (shadowCompare ?? _defaultShadowCompare)(r.events);
      } catch (_) {
        continue; // fail-open：單條體檢炸不擋夢
      }
      if (report['verdict'] != 'diverged') continue; // identical 不噪音化
      final divergedSteps = (report['divergedSteps'] as num?)?.toInt() ?? 0;
      final totalSteps = (report['totalSteps'] as num?)?.toInt() ?? 0;
      final diffs = (report['diffs'] as List? ?? [])
          .whereType<Map<dynamic, dynamic>>()
          .toList();
      final topDiff = diffs.isEmpty
          ? ''
          : '第 ${diffs.first['seq']} 步：${diffs.first['new'] ?? ''}';
      final id = store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: '有招式跟舊版走法對不上：「${r.name}」全部 $totalSteps 步'
            '裡有 $divergedSteps 步會用新路線（$topDiff）。'
            '新回放器更聰明但跟示範時的走法不同——請主人確認要不要照新走。',
        decision: 'propose',
        sourceClues: [
          '招式 #${r.routineId}「${r.name}」shadow 對帳 diverged',
          '$divergedSteps/$totalSteps 步路線漂移（乾跑比對，未動電腦）',
        ],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      if (id > 0) conclusions++;
      summary.add('招式「${r.name}」新舊走法有 $divergedSteps 步對不上，想跟你確認');
    }

    // ── 議程 5：意圖兌現巡檢 [A7 2026-12-10 Blue 批准「掛進做夢議程」] ──
    // 掃最近對話，偵測「agent 宣稱要做 X 但無後續完成證據」的口頭支票。
    // 判定保守（寧漏報不誤報——誤報=狼來了，污染結論卡可信度）：
    // 意圖抽取＋兌現比對＝IntentionFulfillment 純函數（可測、無 I/O），
    // 對話源由 dream_once_tool 注真實（agent_memories L8/L9）。
    // 只有發現未兌現（diverged 語境）才出「意圖巡檢結論卡」；
    // 全兌現＝靜默零打擾（該區不出現）。
    final unfulfilled = IntentionFulfillment.detectUnfulfilledIntentions(
        conversationLog);
    for (final u in unfulfilled.take(3)) {
      final dateStr = u.claimedAt == null
          ? ''
          : '（${u.claimedAt!.year}-${u.claimedAt!.month.toString().padLeft(2, '0')}-${u.claimedAt!.day.toString().padLeft(2, '0')} 宣稱）';
      final id = store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: '我曾說過「${u.claimText}」，但後來的對話裡找不到做了'
            '「${u.target}」的證據——口頭支票沒兌現。可能完成了但沒留痕，'
            '也可能真的沒做。請主人確認要不要補。',
        decision: 'propose',
        sourceClues: [
          '意圖兌現巡檢：宣稱「${u.claimText}」$dateStr',
          '對象「${u.target}」在後續對話無完成證據（議程 5，規則判定寧漏勿誤）',
        ],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      if (id > 0) conclusions++;
      summary.add('說過要做「${u.target}」但找不到做了的證據，想跟你核對');
    }

    // ── 議程 5 副產物區：十字路口回溯補記 [A8 2026-12-10 Blue 批 A 路] ──
    // A7 掃描器的第二類發現：對話裡明顯走過十字路口（列了選項、
    // 比較過、選了其一）但 life_tree_thought_branches 沒有記錄——
    // 順手補一筆進歷史主幹。判定走 CrossroadBackfill 純函數
    // （寧漏報不誤報，同 A7 紀律）：thought=選項描述摘錄、
    // whyNotTaken 留 null（補記者不知道當時為什麼——誠實留空
    // 待重評）、source='dream_scan_backfill' 標記來源。
    // 冪等：同 thought 前綴已補記過就跳過（夢日日跑，不重複灌）。
    // 上限 5 筆/場（純函數內閘）＋ 不產結論卡不打擾（純寫入側，
    // summary 只加一行統計）。
    var backfilled = 0;
    final crossroads = CrossroadBackfill.detectCrossroads(conversationLog);
    if (crossroads.isNotEmpty) {
      final knownKeys = store.backfilledThoughtKeys();
      for (final cr in crossroads) {
        final key = cr.thought.length > 40
            ? cr.thought.substring(0, 40)
            : cr.thought;
        if (knownKeys.contains(key)) continue; // 冪等查重
        final id = store.addThoughtBranch(LifeTreeThoughtBranch(
          // 回溯補記沒有對應的執行記錄——ledgerId 用 0 標記
          // 「非帳本源」（schema NOT NULL 零違約；K5 讀取端
          // 不以 ledgerId 對帳，重評/展示只認 thought 本文）
          ledgerId: 0,
          thought: cr.thought,
          whyNotTaken: null, // 誠實留空——當時為什麼不選無人知道
          createdAt: cr.decidedAt ?? DateTime.now(),
          source: CrossroadBackfill.kSourceMark,
        ));
        if (id > 0) {
          backfilled++;
          knownKeys.add(key);
        }
      }
      if (backfilled > 0) {
        summary.add('翻了翻最近的對話，補記了 $backfilled 個當時的岔路口'
            '進生命樹（沒記下為什麼選的，之後夢裡再評）');
      }
    }

    // ── 無事可夢 → 一張「安睡卡」（夢境也要留痕，證明迴路活著）──
    if (conclusions == 0) {
      store.addDream(LifeTreeDream(
        dreamSessionId: sessionId,
        branchType: 'agent_draft',
        conclusion: '這場夢沒有發現問題：紅燈 0、遺憾 0、判斷樣本 '
            '${metrics.k1Judgments} 筆（不足 10 尚無統計意義）。安睡。',
        decision: 'maintain',
        sourceClues: ['無紅燈', '遺憾清單空'],
        companionIds: dreamers,
        modelUsed: modelUsed ?? 'rule-engine',
        createdAt: DateTime.now(),
      ));
      conclusions = 1;
      summary.add('一切平靜，沒有需要處理的事');
    }

    debugPrint('[Dream] $sessionId：$conclusions 張結論卡');
    return DreamResult(
      sessionId: sessionId,
      conclusions: conclusions,
      revisited: revisited, // [2026-10-05 代謝] 進夢即結案——清單會縮短
      backfilled: backfilled, // [A8] 十字路口回溯補記數
      summary: summary,
    );
  }

  /// 白話化（文風鐵則：禁工程術語洩漏給使用者）
  String _plain(String thought) {
    var t = thought.replaceAll(RegExp(r'[{}\[\]<>]'), '');
    return t.length > 60 ? '${t.substring(0, 60)}…' : t;
  }

  /// 議程 4 預設體檢器＝真實 shadowCompare（乾跑、零副作用）。
  /// shadowCompare 參數未注時直接吃回放器的純函數——
  /// dream_once_tool 現成單例零組裝，測試可注假覆寫。
  static Map<String, dynamic> _defaultShadowCompare(
      List<SystemRoutineEvent> events) {
    return SystemRoutinePlayer.instance.shadowCompare(events);
  }
}
