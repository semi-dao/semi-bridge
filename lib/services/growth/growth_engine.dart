// growth_engine.dart
// [RSI P0 2026-11-27 Task 0.1] fork→branch 鏡像——causal_fork 孤島的第一個讀者。
//
// 斷鏈病歷：causal_fork 92 筆寫入 agent_causal_ledger 後零讀者（孤島）。
// 本引擎把它們鏡像進生命樹歷史主幹（life_tree_thought_branches =
// 「agent 想過但未走的分支」——反事實分叉正是這個語意的直系親屬）。
//
// 鐵則（計劃書 .hermes/plans/20261127_093500-rsi-recursive-self-improvement.md）：
// - 寫入只走 LifeTreeStore.addThoughtBranch() 既有 API，禁裸 SQL 寫入
// - fail-open：鏡像失敗絕不阻斷原器官（causal_fork 記帳）主流程
// - 查重（v1.1 修訂5）：同教訓不重複長枝——ledgerId 冪等 + 教訓前綴去重
// - P1 起改走 GrowthLedger 匯流，本檔是 P0 雛形（直接掃帳本）

import 'package:flutter/foundation.dart';

import '../causal/causal_ledger_service.dart';
import '../life_tree/life_tree_store.dart';
import 'growth_ledger.dart';
import 'lesson_seeds.dart'; // [刀② 2026-11-28] 病例種子卡（prompt 補丁搬家）

/// 生長引擎雛形——目前唯一動作：fork 鏡像。
class GrowthEngine {
  GrowthEngine._();
  static final GrowthEngine instance = GrowthEngine._();

  /// [併發護欄] 心跳 tick 與 fork 寫入後 emit 可能同時進來——
  /// 單輪掃描進行中就直接跳過（下一 tick 自然補）。
  bool _inFlight = false;

  /// 掃 causal_ledger 中 tool_name='causal_fork' 的未鏡像筆，
  /// 逐筆組 ThoughtBranch 寫入生命樹。回傳本輪新鏡像筆數。
  /// fail-open：任何失敗回傳已完成的筆數，不 throw。
  int mirrorUnmirroredForks({int scanLimit = 1000}) {
    if (_inFlight) return 0;
    _inFlight = true;
    try {
      return _mirrorForks(scanLimit: scanLimit);
    } finally {
      _inFlight = false;
    }
  }

  /// 鏡像本體（不含重入鎖）——digestTick 已持鎖時內部復用，
  /// 避免自鎖（digest 的 _inFlight 擋住自己的鏡像呼叫）。
  int _mirrorForks({int scanLimit = 1000}) {
    var mirrored = 0;
    try {
      final forks = [
        for (final e in CausalLedger.instance.recentEntries(limit: scanLimit))
          if (e.toolName == 'causal_fork' && e.id != null) e
      ];
      if (forks.isEmpty) return 0;
      final knownIds = LifeTreeStore.instance.mirroredLedgerIds();
      final knownKeys = LifeTreeStore.instance.mirroredThoughtKeys();
      final batchKeys = <String>{}; // 本輪批內查重
      for (final e in forks) {
        if (knownIds.contains(e.id)) continue; // 冪等：已鏡像的帳號跳過
        final thought = _thoughtOf(e);
        final key = _lessonKey(thought);
        if (knownKeys.contains(key) || !batchKeys.add(key)) continue; // 查重
        final id = LifeTreeStore.instance.addThoughtBranch(
          LifeTreeThoughtBranch(
            ledgerId: e.id!,
            thought: thought,
            whyNotTaken: _truncate(e.observedOutcome, 200),
            createdAt: e.at,
          ),
        );
        if (id > 0) mirrored++;
      }
      if (mirrored > 0) {
        debugPrint('[Growth] fork 鏡像：本輪長出 $mirrored 條未走分支');
      }
    } catch (e) {
      debugPrint('[Growth] mirrorUnmirroredForks 失敗（fail-open）: $e');
    }
    return mirrored;
  }

  /// 一筆 fork 帳 → 未走分支的教訓文字（「想過但沒走的路」語意直系）
  String _thoughtOf(CausalEntry e) {
    final iv = _truncate(e.intervention, 120);
    return '反事實分叉未採用（do: $iv）';
  }

  /// 教訓查重鍵——前 40 字（同 activeLessons 的去重口徑）
  static String _lessonKey(String thought) =>
      thought.length <= 40 ? thought : thought.substring(0, 40);

  static String _truncate(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';

  // ─────────────────────────────────────────────
  // [RSI P2 2026-11-27 Task 2.1] 消化佇列——掛 CompassHeartbeat tick。
  // 六條消化路（依 kind 分派），全部 fail-open＋查重＋錯開夢窗：
  //   ①kind=fork 未消化 → 鏡像（P0 邏輯復用）
  //   ②tool_format_failure ≥3 筆（第二次犯才入記憶×3）→ 組教訓卡
  //     入 activeLessons 候選（自裁決綁 growth_ledger 客觀帳本，
  //     v1.1 修訂1；純自吹不發卡）
  //   ③紅旗停帳 >7 天 → 強制全類掃描＋落 gauge（stall probe 已在心跳）
  //   ④遞迴降權：action_id 7 天回看，指標不動 → action_demoted
  //   ⑤tool_failure（[RSI 消化缺口 2026-11-28] 第九/十輪病例：19 筆
  //     無人認領）→ 按工具分組，7 天內同工具 ≥5 筆 → 教訓卡；
  //     過期（>7 天）舊筆只銷帳不發卡（防佇列無限膨脹）
  //   ⑥dream_card 流程記帳銷帳——夢卡本體已走夢境自己的裁決路進
  //     LifeTree，growth_ledger 这笔只是 P1 Task 1.2 四器官匯流的
  //     流程存檔（payload 的 conclusions 計數留作歷史記錄），無下游
  //     消費者 → 直接銷帳。emit 保留不刪：四器官 emit 是計劃書
  //     刻意交付，刪 emit 違反計劃意圖。
  // 夢窗 02:00-05:00 跳過（地雷④：消化排程錯開夢窗，不搶資源）。
  // ─────────────────────────────────────────────

  /// 格式失敗組卡門檻——同病例 3 次才立案（「第二次犯才入記憶」同款配方，
  /// 第六輪病例 3/6 次正好過線）
  static const int formatFailureLessonThreshold = 3;

  /// 一般工具失敗組卡門檻——同工具 7 天內 ≥5 次才立案（比格式失敗高：
  /// 一般失敗成因雜（canvas 未 ready/參數格式/環境），單次失敗教訓價值低，
  /// 連環撞牆才是教訓。病例：第九/十輪 canvas_add_diagram/context_recall/
  /// slot_invoke/canvas_update_node 各連環失敗）
  static const int toolFailureLessonThreshold = 5;

  /// 一般工具失敗的回看窗口與過期銷帳門檻（同一個 7 天：窗口內計數、
  /// 窗口外銷帳）
  static const int toolFailureLookbackDays = 7;

  /// 一輪消化（心跳 tick 呼叫）。回傳本輪動作筆數（除降權掃外的實作數）。
  int digestTick({DateTime? now}) {
    if (_inFlight) return 0;
    _inFlight = true;
    var actions = 0;
    final t = now ?? DateTime.now();
    try {
      // 地雷④：夢窗（02:00-05:00）只做降權掃（零寫入大動作），其餘路走
      final inDreamWindow = t.hour >= 2 && t.hour < 5;
      if (!inDreamWindow) {
        actions += _digestForkQueue(t);
        actions += _digestFormatFailures(t);
        actions += _digestRedFlagStall(t);
        actions += _digestToolFailures(t);
        actions += _digestDreamCardBookkeeping(t);
        // [RSI-B+ 切片1 2026-12-10] 做夢教訓回灌——先 enqueue（掃新落成
        // 夢結論卡進候選佇列，純 emit 不碰 dream 產出端），再 reflow（過
        // 證據閘者經既有入冊鏈——查重/7天效期/降權閘全復用——回到注入讀徑）。
        // 順序有意：同輪長出的卡下一輪才有資格被回灌（證據需要時間沉澱）。
        enqueueReflowCandidates(t);
        actions += _reflowDreamConclusions(t);
        // [刀② 2026-11-28] 病例種子卡補發——prompt 病例補丁搬遷過來的
        // 規則走教訓卡通道（冪等：7 天內有同教訓就跳過；過期自動補新卡
        // ＝「最近還撞過這個坑」的續住證明）。試點第一條：禁止空回饋確認句。
        LessonSeeds.seedAll(now: t);
        // [RSI-B+ 切片3 2026-12-10] 慢迴路拍板閘——偵測教訓家族空轉徵兆
        // → 規則進化提議卡（只提議，人類拍板才改；執行端 UnimplementedError）
        slowLoopTick(t);
      }
      _sweepDemotions(t);
    } catch (e) {
      debugPrint('[Growth] digestTick 失敗（fail-open）: $e');
    } finally {
      _inFlight = false;
    }
    return actions;
  }

  /// ①fork 佇列消化：鏡像（復用 P0）＋帳本標記＋指標快照
  int _digestForkQueue(DateTime now) {
    final rows = GrowthLedger.instance.undigested(kind: 'fork', limit: 50);
    if (rows.isEmpty) return 0;
    final before = LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0;
    final mirrored = _mirrorForks(); // digestTick 已持鎖——走無鎖本體
    final actionId = _actionId('fork_mirror', now);
    GrowthLedger.instance.markDigested(rows.map((r) => r.id), actionId: actionId);
    _snapshotMetric(actionId, 'tree.new_branch',
        (LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? before));
    if (mirrored > 0) {
      debugPrint('[Growth] 消化①fork：$mirrored 筆鏡像（action $actionId）');
    }
    return 1;
  }

  /// ②工具失敗率異常 → 教訓卡入 activeLessons 候選。
  /// 自裁決綁客觀記錄（v1.1 修訂1）：growth_ledger 裡的失敗筆數就是
  /// 環境回饋（非 LLM 自評）；未達門檻不發卡（續等下批素材）。
  /// 降權閘：rsi:toolfmt 家族已被降權且無降權後新素材 → 暫停組卡。
  int _digestFormatFailures(DateTime now) {
    final rows = GrowthLedger.instance
        .undigested(kind: 'tool_format_failure', limit: 200);
    if (rows.length < formatFailureLessonThreshold) return 0;
    if (_familyDemoted('toolfmt', now)) return 0;
    final sample = rows.first.payload['tool'] as String? ?? '工具名稱';
    // 教訓文字前 40 字穩定（查重鍵=前 40 字口徑）——筆數放 sourceClues
    // 不進前綴，跨批不重複長卡
    final thought = '工具呼叫格式失敗——引擎會附完整範例重試；'
        '連續崩潰就換支援工具呼叫的模型（近期例：tool=$sample，'
        '共 ${rows.length} 次）';
    // 查重（修訂5）：7 天內已有同教訓 → 只銷帳不重複發卡
    final fresh = LifeTreeStore.instance.recentDreams(limit: 50).any(
        (d) => _lessonKey(d.conclusion) == _lessonKey(thought));
    var cardId = -1;
    if (!fresh) {
      cardId = LifeTreeStore.instance.addDream(LifeTreeDream(
        branchType: 'agent_draft',
        // decision=maintain：自動裁決入 activeLessons（候選），
        // 裁決依據=客觀失敗帳 ${rows.length} 筆（非自評）
        conclusion: thought,
        decision: 'maintain',
        sourceClues: [
          '客觀證據：growth_ledger tool_format_failure ×${rows.length}',
          for (final r in rows.take(3))
            '來源：${r.sourceOrgan}:${r.sourceRef ?? r.id}'
        ],
        createdAt: now,
      ));
    }
    final actionId = _actionId('toolfmt', now);
    GrowthLedger.instance
        .markDigested(rows.map((r) => r.id), actionId: actionId);
    _snapshotMetric(actionId, 'tree.new_branch',
        LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0);
    debugPrint('[Growth] 消化②格式失敗教訓：${rows.length} 筆'
        '${cardId > 0 ? '→長卡 #$cardId' : '（查重命中，只銷帳）'}');
    return 1;
  }

  /// ③紅旗停帳 >7 天 → 強制全類掃描（重掃 fork 鏡像）＋落 gauge 事跡。
  /// 每日最多一次（帳本查重：同日已有 forced_scan 筆 → 跳過）。
  int _digestRedFlagStall(DateTime now) {
    // stall gauge 讀取走 CompassSelfGauge（心跳已掛 RedFlagStallProbe）；
    // growth_engine 不 import compass（避免環狀依賴）——用 decision_cards
    // 讀者的輕量替代：stall 訊號由 heartbeat 探針負責數值，這裡只吃
    // growth_ledger 自家資料＋LifeTree 快照。停帳直接查 decision_cards：
    int stallDays;
    try {
      stallDays = stallDaysReader?.call() ?? -1;
    } catch (_) {
      stallDays = -1;
    }
    if (stallDays <= 7) return 0;
    final todayKey = 'forced_scan_${now.year}-${now.month}-${now.day}';
    final already = GrowthLedger.instance.actionFirstSeen().containsKey(todayKey);
    if (already) return 0;
    final mirrored = _mirrorForks(); // digestTick 已持鎖——走無鎖本體
    GrowthLedger.instance.emit(
      sourceOrgan: 'growth_engine',
      sourceRef: todayKey,
      kind: 'forced_scan',
      payload: {
        'stall_days': stallDays,
        'mirrored': mirrored,
        '_origin': 'self',
      },
      actionId: todayKey,
    );
    _snapshotMetric(todayKey, 'tree.new_branch',
        LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0);
    debugPrint('[Growth] 消化③紅旗停帳 $stallDays 天 → 強制掃描'
        '（鏡像 $mirrored，gauge 落帳）');
    return 1;
  }

  /// ⑤一般工具失敗消化（[RSI 消化缺口 2026-11-28] 第九/十輪病例：
  /// growth_ledger 堆了 19 筆 kind=tool_failure 無人認領——causal_ledger
  /// 通用攔截只把「工具名不是合法 identifier」判成 tool_format_failure，
  /// 其餘失敗都進 tool_failure，但digestTick 沒有對應消化路）。
  /// 規則：
  ///   - 7 天內同工具失敗 ≥ toolFailureLessonThreshold(5) 筆 → 組教訓卡
  ///     入 activeLessons 候選（decision=maintain，同款格式失敗卡模式：
  ///     前 40 字穩定保跨批查重、工具名與筆數放後半段＋sourceClues）
  ///   - 超過 7 天的舊筆：只銷帳不發卡（防佇列無限膨脹；綁 action_id
  ///     進 7 天降權回看）
  ///   - 7 天內未達門檻：留在佇列續等下批素材（同消化②語意）
  /// 降權閘：rsi:toolfail 家族已被降權且無降權後新素材 → 暫停組卡
  ///（銷帳照跑——銷帳是資料衛生不是行為改進，不受降權封鎖）。
  int _digestToolFailures(DateTime now) {
    final rows =
        GrowthLedger.instance.undigested(kind: 'tool_failure', limit: 200);
    if (rows.isEmpty) return 0;
    final cutoff = now.subtract(const Duration(days: toolFailureLookbackDays));
    final fresh = rows.where((r) => !r.createdAt.isBefore(cutoff)).toList();
    final expired = rows.where((r) => r.createdAt.isBefore(cutoff)).toList();
    // 發卡/銷帳綁 rsi:toolfail:<date>（進 7 天降權回看）；純過期銷帳綁
    // rsi:toolfailx:<date>（資料衛生銷帳，不污染降權回看的指標快照語意）
    final actionId = _actionId('toolfail', now);
    final expireActionId = _actionId('toolfailx', now);
    // 按工具分組（7 天窗口內）
    final byTool = <String, List<GrowthRow>>{};
    for (final r in fresh) {
      final tool = r.payload['tool'] as String? ?? '未知工具';
      byTool.putIfAbsent(tool, () => []).add(r);
    }
    final hot = byTool.entries
        .where((e) => e.value.length >= toolFailureLessonThreshold)
        .toList()
      ..sort((a, b) => b.value.length - a.value.length);
    var cardId = -1;
    if (hot.isNotEmpty && !_familyDemoted('toolfail', now)) {
      final top = hot.first;
      // 教訓文字前 40 字穩定（查重鍵=前 40 字口徑）——工具名與筆數放
      // 後半段＋sourceClues，跨批/跨工具不重複長卡
      final thought = '工具連續失敗——先查 canvas ready 與參數格式再重試，'
          '連環撞牆就換替代路（近期例：tool=${top.key}，'
          '7 天內失敗 ${top.value.length} 次，'
          '同期全部工具失敗共 ${fresh.length} 筆）';
      // 查重（修訂5）：7 天內已有同教訓 → 只銷帳不重複發卡
      final freshDup = LifeTreeStore.instance.recentDreams(limit: 50).any(
          (d) => _lessonKey(d.conclusion) == _lessonKey(thought));
      if (!freshDup) {
        cardId = LifeTreeStore.instance.addDream(LifeTreeDream(
          branchType: 'agent_draft',
          // decision=maintain：自動裁決入 activeLessons（候選），
          // 裁決依據=客觀失敗帳（非自評）
          conclusion: thought,
          decision: 'maintain',
          sourceClues: [
            '客觀證據：growth_ledger tool_failure tool=${top.key} '
                '×${top.value.length}（7 天內）',
            for (final r in top.value.take(3))
              '來源：${r.sourceOrgan}:${r.sourceRef ?? r.id}',
            if (expired.isNotEmpty)
              '同期過期銷帳：${expired.length} 筆（>7 天舊帳，只銷不發卡）',
          ],
          createdAt: now,
        ));
      }
      // 達門檻工具的筆全部銷帳（發卡與否——查重命中也銷帳，同消化②）
      GrowthLedger.instance
          .markDigested(top.value.map((r) => r.id), actionId: actionId);
    }
    // 過期筆（>7 天）：無論達沒達門檻都銷帳——佇列不無限膨脹
    if (expired.isNotEmpty) {
      GrowthLedger.instance
          .markDigested(expired.map((r) => r.id), actionId: expireActionId);
    }
    if (cardId > 0 || expired.isNotEmpty) {
      if (cardId > 0) {
        _snapshotMetric(actionId, 'tree.new_branch',
            LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0);
      }
      debugPrint('[Growth] 消化⑤工具失敗：fresh ${fresh.length} 筆'
          '${hot.isNotEmpty ? '（hot tool=${hot.first.key} ×${hot.first.value.length}）' : ''}'
          '＋過期銷帳 ${expired.length} 筆'
          '${cardId > 0 ? '→長卡 #$cardId' : ''}'
          '（action ${cardId > 0 ? actionId : expireActionId}）');
      return 1;
    }
    return 0;
  }

  /// ⑥dream_card 流程記帳銷帳（[RSI 消化缺口 2026-11-28]）：夢卡本體
  /// 已走夢境自己的裁決路進 LifeTree（dream_scheduler→DreamService→
  /// LifeTree dreams），growth_ledger 的 dream_card 筆只是 P1 Task 1.2
  /// 四器官匯流的流程存檔（payload conclusions 計數留在帳上作歷史），
  /// 無下游消費者 → 直接 markDigested 銷帳。
  /// 取捨：保留 dream_scheduler 的 emit 不刪——四器官 emit 是計劃書
  /// 刻意交付（L2 匯流表設計：所有器官經驗進一張表），刪 emit 違反
  /// 計劃意圖；缺口在消化端不在 emit 端，補消化端即可。
  int _digestDreamCardBookkeeping(DateTime now) {
    final rows =
        GrowthLedger.instance.undigested(kind: 'dream_card', limit: 100);
    if (rows.isEmpty) return 0;
    GrowthLedger.instance.markDigested(rows.map((r) => r.id),
        actionId: _actionId('dreamcard', now));
    debugPrint('[Growth] 消化⑥夢卡記帳：${rows.length} 筆銷帳'
        '（夢卡本體已入 LifeTree，此為流程存檔）');
    return 1;
  }

  /// ④遞迴降權（Task 2.3）：每個引擎動作 7 天後回看——關聯指標
  /// （tree.new_branch）與動作落地時的快照相同 → 改進無效 → 降權。
  /// 降權的行為後果：該家族（rsi:toolfmt / rsi:fork_mirror）暫停消化動作，
  /// 直到出現降權筆之後的新素材（重新授權）。
  void _sweepDemotions(DateTime now) {
    final ledger = GrowthLedger.instance;
    final firstSeen = ledger.actionFirstSeen(
        olderThan: now.subtract(const Duration(days: 7)));
    if (firstSeen.isEmpty) return;
    final demoted = ledger.demotedActions();
    final snapshots = ledger.actionMetricSnapshots();
    final nowVal =
        LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0;
    for (final entry in firstSeen.entries) {
      final id = entry.key;
      if (demoted.contains(id)) continue;
      final snap = snapshots[id];
      if (snap == null) continue;
      final then = snap['tree.new_branch'];
      if (then is int && then == nowVal) {
        ledger.emit(
          sourceOrgan: 'growth_engine',
          sourceRef: id,
          kind: 'action_demoted',
          payload: {
            'metric': 'tree.new_branch',
            'value': nowVal,
            'action_at': entry.value.toIso8601String(),
            '_origin': 'self',
          },
          actionId: id,
        );
        debugPrint('[Growth] 降權④：動作 $id 满 7 天指標不動'
            '（tree.new_branch=$nowVal）→ 家族降權');
      }
    }
  }

  /// 家族是否已被降權且無「降權之後」的新素材（新素材=重新授權）
  bool _familyDemoted(String family, DateTime now) {
    final ledger = GrowthLedger.instance;
    final demoted = ledger.demotedActions();
    final hit = demoted.where((a) {
      final parts = a.split(':');
      return parts.length >= 2 && parts[1] == family;
    });
    if (hit.isEmpty) return false;
    // 降權後出現該家族的新來源筆（未消化）→ 重新授權（降權不永遠閉嘴）
    final famKind = switch (family) {
      'toolfmt' => 'tool_format_failure',
      'fork_mirror' => 'fork',
      'toolfail' => 'tool_failure',
      _ => null,
    };
    if (famKind == null) return true;
    return ledger.undigested(kind: famKind, limit: 1).isEmpty;
  }

  /// 動作 id——家族:日期（同日同家族同一個動作，7 天回看單位）
  static String _actionId(String family, DateTime now) =>
      'rsi:$family:${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';

  /// 動作落地時的指標快照（7 天回看基準；origin=self 資料衛生標記）
  void _snapshotMetric(String actionId, String metric, int value) {
    GrowthLedger.instance.emit(
      sourceOrgan: 'growth_engine',
      sourceRef: actionId,
      kind: 'action_metric',
      payload: {metric: value, '_origin': 'self'},
      actionId: actionId,
    );
  }

  /// 紅旗停帳天數讀取器——composition root（app.dart）注入
  /// CompassSelfGauge.redFlagStallDays（避免 growth→compass 環狀依賴）。
  /// 未注入=null（停帳路跳過，其他三路照跑）。
  static int Function()? stallDaysReader;

  // ─────────────────────────────────────────────
  // [RSI-B+ 切片1 2026-12-10] 教訓回灌通道——做夢產出→行為 的後半段。
  // 沉澱側（A7 意圖巡檢/A8 十字路口補記/A4 招式體檢）已把結論卡寫進
  // LifeTree dreams；本段讓「已過證據閘的教訓候選」經 growth_ledger
  // 既有入冊鏈（查重＝前40字口徑／7天效期＝activeLessons days 參數／
  // 降權閘＝_familyDemoted 家族 rsi:reflow）回到小橋的注入讀徑——
  // 讀徑零改動：入冊後的卡跟 digest②⑤ 長出的卡走同一條 activeLessons。
  // 證據來源：①同結論卡已被白天引用過（lesson_cited sourceRef 命中＝
  // 「用了」複驗證據）②👎 負回饋輪次（切片2 回灌成的外部訊號）＋同時間
  // 軸的 tool_failure（失败在 👎 輪次附近＝證據量+1，Reflexion 外部訊號）。
  // 未過閘：留在佇列續等（defer 語意，R²Flow §4.3——不直接否決）。
  // ─────────────────────────────────────────────

  /// 回灌證據閘：至少accumulated多少分才入冊（1 分=1 次引用複驗）
  static const int reflowEvidenceThreshold = 1;

  /// 👎 負回饋與失敗事件的時間對齊窗口（前後各 30 分鐘=同輪次語意）
  static const Duration reflowFeedbackAlignWindow =
      Duration(minutes: 30);

  /// 一輪回灌（digestTick 非夢窗段呼叫）。回傳新入冊（重複教育＝長卡）數。
  /// 誠實邊界：本方法「入冊」＝再寫一張同結論的 maintain 卡進夢的藥讀徑
  /// （7 天效期自然退場，不需永久的「入冊表」新表——復用而非重造）。
  int _reflowDreamConclusions(DateTime now) {
    final ledger = GrowthLedger.instance;
    final pending = ledger.undigested(kind: 'lesson_reflow', limit: 50);
    if (pending.isEmpty) return 0;
    if (_familyDemoted('reflow', now)) {
      // 降權閘照走：降權家族只銷帳不重複長卡（資料衛生不受降權封鎖，
      // 同消化⑤語意）
      ledger.markDigested(pending.map((r) => r.id),
          actionId: _actionId('reflowx', now));
      return 0;
    }
    // 證據面取證（全部 fail-open 空清單＝證據不足，不誤入冊）
    final citedRefs = <String>{};
    for (final r in ledger.listSince(
        kind: 'lesson_cited', days: 14, limit: 500)) {
      if (r.sourceRef != null) citedRefs.addAll(r.sourceRef!.split(','));
    }
    final negativeFeedback = [
      for (final r in ledger.listSince(kind: 'user_feedback', days: 7))
        if (r.payload['polarity'] == 'negative') r
    ];
    final failures =
        ledger.listSince(kind: 'tool_failure', days: 7);

    final dreams = LifeTreeStore.instance.recentDreams(limit: 80);
    final byId = {for (final d in dreams) if (d.id != null) '${d.id}': d};
    final actionId = _actionId('reflow', now);
    var reflowed = 0;
    final consumed = <int>[];
    for (final row in pending) {
      final dreamId = row.sourceRef;
      final dream = dreamId == null ? null : byId[dreamId];
      if (dream == null) {
        consumed.add(row.id); // 來源卡已不存在（樹被清）→ 誠實銷帳
        continue;
      }
      final score = reflowEvidenceScore(
        dreamCreatedAt: dream.createdAt,
        citedBeforeNow: citedRefs.contains(dreamId),
        negativeFeedback: negativeFeedback,
        failures: failures,
      );
      if (score < reflowEvidenceThreshold) continue; // defer：佇列續等
      // 入冊鏈查重（修訂5 口徑）：7 天內注入讀徑已有同教訓→不重複長卡
      final alreadyInjected = LifeTreeStore.instance
          .activeLessons(days: 7, limit: 30)
          .any((d) => _lessonKey(d.conclusion) == _lessonKey(dream.conclusion));
      if (!alreadyInjected) {
        LifeTreeStore.instance.addDream(LifeTreeDream(
          branchType: 'agent_consensus', // 過閘複驗＝升級，非草稿抽籤
          conclusion: dream.conclusion,
          decision: 'maintain',
          sourceClues: [
            '回灌證據：引用複驗 ${citedRefs.contains(dreamId) ? 1 : 0}'
                '＋👎×失敗對齊 ${negativeFeedback.length}×${failures.length}',
            '來源夢卡 #$dreamId（${dream.createdAt.toIso8601String()}）',
          ],
          createdAt: now,
        ));
        reflowed++;
      }
      consumed.add(row.id);
    }
    if (consumed.isNotEmpty) {
      ledger.markDigested(consumed, actionId: actionId);
      _snapshotMetric(actionId, 'tree.new_branch',
          LifeTreeStore.instance.snapshot()['thoughtBranches'] ?? 0);
    }
    if (reflowed > 0 || consumed.isNotEmpty) {
      debugPrint('[Growth] 回灌⑦：${consumed.length} 筆銷帳'
          '${reflowed > 0 ? '，$reflowed 條教訓過閘入冊（走 activeLessons 同一讀徑）' : ''}');
    }
    return reflowed;
  }

  /// 回灌證據計分（純函數，可測試）——
  /// 引用複驗命中＝+2（「用了」是最硬證據）；
  /// 👎 輪次附近有失敗（時間對齊）＝+1/對齊筆（上限 2）；
  /// 只有 👎 無失敗對齊＝+1（外部負訊號本身就是一分）。
  static int reflowEvidenceScore({
    required DateTime dreamCreatedAt,
    required bool citedBeforeNow,
    required List<dynamic> negativeFeedback,
    required List<dynamic> failures,
    Duration alignWindow = reflowFeedbackAlignWindow,
  }) {
    var score = 0;
    if (citedBeforeNow) score += 2;
    var aligned = 0;
    for (final fb in negativeFeedback) {
      final fbAt = fb.createdAt as DateTime;
      final hasFailureNear = failures.any((f) =>
          (f.createdAt as DateTime).difference(fbAt).abs() <= alignWindow);
      if (hasFailureNear) aligned++;
    }
    if (negativeFeedback.isNotEmpty) score += 1;
    score += aligned > 2 ? 2 : aligned;
    return score;
  }

  /// [RSI-B+ 切片1] 做夢端順路產出回灌候選——掃本輪新落成的夢結論卡
  /// （dream_session_id 分組），為每張「還不是注入讀徑成員」的卡發一筆
  /// kind='lesson_reflow' 佇列筆（digest⑦ 的进料口，同款 P1 四器官匯流
  /// 模式）。由 digestTick 每輪順路掃（dream 卡 created_at 新於上次掃描）。
  /// 不碰 dream_service 產出端（禁動域）——純讀 dreams 表＋emit。
  int enqueueReflowCandidates(DateTime now) {
    final known = _lastReflowScan;
    final cutoff = now.subtract(const Duration(days: 2));
    final injectedKeys = {
      for (final d in LifeTreeStore.instance.activeLessons(days: 14, limit: 40))
        _lessonKey(d.conclusion)
    };
    var emitted = 0;
    for (final d in LifeTreeStore.instance.recentDreams(limit: 60)) {
      final isNew = (known == null || d.createdAt.isAfter(known)) &&
          d.createdAt.isAfter(cutoff);
      if (!isNew) continue;
      if (d.conclusion.startsWith('這場夢沒有發現問題')) continue; // 安睡卡
      if (injectedKeys.contains(_lessonKey(d.conclusion))) continue; // 已在讀徑
      // 查重（帳本層）：同夢卡已排隊過不重發（lesson_reflow 未消化筆）
      GrowthLedger.instance.emit(
        sourceOrgan: 'growth_engine',
        sourceRef: '${d.id}',
        kind: 'lesson_reflow',
        payload: {'conclusion_prefix': _lessonKey(d.conclusion)},
        origin: 'self',
      );
      emitted++;
    }
    _lastReflowScan = now;
    if (emitted > 0) {
      debugPrint('[Growth] 回灌⑦進料：$emitted 張夢結論卡進候選佇列');
    }
    return emitted;
  }

  static DateTime? _lastReflowScan;

  // ─────────────────────────────────────────────
  // [RSI-B+ 切片3 2026-12-10] 慢迴路拍板閘（MetaSkill-Evolve §3.5 保守版）
  // 快迴路演「教訓」（digestTick 六條路已有）；慢迴路偵測「改進方法本身
  // 失效徵兆」——同一教訓家族連續 N 場夢注入後指標一動不動（引用計數
  // lesson_cited 零增量）＝羅盤規則可能在空轉。DGM §5 human oversight
  // 鐵律：只產「規則進化提議卡」（DecisionCard 既有鏈、categoryKey 去重），
  // 人類拍板才改規則——執行端刻意留 UnimplementedError（見下）。
  // ─────────────────────────────────────────────

  /// 同族連續幾場夢零引用才觸發提議（樣本太少的零不算數）
  static const int slowLoopStagnantDreams = 3;

  /// 慢迴路一輪偵測（digestTick 非夢窗段呼叫，fail-open）。
  /// 回傳本輪新開的提議卡數。
  ///
  /// 偵測邏輯（純函數 [stagnantLessonFamilies]）：對照每個教訓家族的
  /// 「生成時間軸」（action_metric 快照筆）與「引用時間軸」（lesson_cited
  /// 筆）——家族生成之後、引用計數一次都沒跳過＝連續零回應。
  /// 觸發 → 開「規則進化提議卡」（categoryKey=rsi_slowloop:<家族>，
  /// tryOpenCard 原子去重：未結案不重開）。
  int slowLoopTick(DateTime now) {
    try {
      final ledger = GrowthLedger.instance;
      final firstSeen = ledger.actionFirstSeen();
      if (firstSeen.isEmpty) return 0;
      final cited = ledger.lessonCitedTimeline();
      final stagnant = stagnantLessonFamilies(
        actionFirstSeen: firstSeen,
        citedTimeline: cited,
        now: now,
      );
      if (stagnant.isEmpty) return 0;
      // 已提案且未結案的家族由 tryOpenCard 去重（同 key 不重開）；
      // 帳本層再加一道 forced_scan 同款日記帳（觀測留痕）
      var opened = 0;
      for (final fam in stagnant) {
        final citedCount =
            ledger.countSince(kind: 'lesson_cited', days: 30);
        final card = _tryOpenSlowLoopCard(fam, citedCount, now);
        if (card != null) opened++;
      }
      if (opened > 0) {
        debugPrint('[Growth] 慢迴路：$opened 個教訓家族連續 $slowLoopStagnantDreams '
            '場夢零引用 → 規則進化提議卡（等人拍板，絕不自動改）');
      }
      return opened;
    } catch (e) {
      debugPrint('[Growth] slowLoopTick 失敗（fail-open）: $e');
      return 0;
    }
  }

  /// 提議卡——走 DecisionCardStore 既有鏈（同庫不同表，獨立 initialize
  /// fail-open；App 運行中 CompassStore 已開過同一顆 db，冪等復用）。
  /// 未 initialize（純單測環境）回 null＝只記帳不開卡，誠實不假開。
  dynamic _tryOpenSlowLoopCard(
      String family, int citedLast30d, DateTime now) {
    Object? card;
    try {
      // 經 composition root 注入的函數接縫呼叫 DecisionCardStore.tryOpenCard
      // （growth 不 import compass——環狀依賴防禦，stallDaysReader 同款模式）
      final open = slowLoopCardOpener;
      if (open != null) {
        card = open(
          title: '成長規則可能空轉了：教訓「$family」連續 $slowLoopStagnantDreams 場夢沒人引用',
          body: '慢迴路觀察（MetaSkill 保守版）：\n\n'
              '從這條教訓入冊以來，白天對話從未引用過它（近 30 天 lesson_cited '
              '總量 $citedLast30d 筆，家族專屬引用為 0）。\n\n'
              '可能原因：教訓話術不對味／適用場景已變／羅盤生成規則本身失效。\n\n'
              '【重要】系統不會自己改規則——這是「規則進化提議」，\n'
              '拍板後才動手（DGM human oversight 鐵律）。選項：\n'
              'A. 修訂這條教訓的寫法（換說法再試一輪）\n'
              'B. 修改羅盤的生成規則（怎麼挑素材、怎麼組句）\n'
              'C. 讓它自然過期（7 天效期會自行退場）',
          categoryKey: 'rsi_slowloop:$family',
          source: 'dream',
        );
      }
      GrowthLedger.instance.emit(
        sourceOrgan: 'growth_engine',
        sourceRef: 'rsi_slowloop:$family',
        kind: 'slowloop_proposed',
        payload: {
          'family': family,
          'cited_last_30d': citedLast30d,
          '_origin': 'self',
        },
        actionId: _actionId('slowloop', now),
      );
      return card;
    } catch (e) {
      debugPrint('[Growth] 慢迴路開卡失敗（fail-open）: $e');
      return null;
    }
  }

  /// DecisionCardStore 開卡接縫——growth 不直接 import compass
  /// （環狀依賴防禦，stallDaysReader 同款模式）。composition root
  /// （app.dart）注入包好的閉包（內部呼叫 DecisionCardStore.tryOpenCard）；
  /// 未注入＝純單測環境，只記帳不開卡（誠實不假開）。
  static Object? Function({
    required String title,
    required String body,
    required String categoryKey,
    String source,
  })? slowLoopCardOpener;

  /// 拍板後的執行端——刻意未實作（本刀最薄）。
  /// 人類在提議卡選 A/B/C 後，由拍板路由（decision_card handler）
  /// 决定要不要呼叫這裡；目前任何呼叫都誠實拒絕，絕不悄悄改規則。
  Never applyRuleEvolution(String family, String chosenOption) {
    throw UnimplementedError(
        '[RSI-B+ 切片3] 慢迴路執行端刻意未實作：規則進化必經人工拍板後'
        '另行派工（family=$family, option=$chosenOption）。'
        '案卷：docs/case/2026-12-10-rsi-b-plus-recursive-loop.md');
  }

  /// 停滯家族偵測（純函數，可測試）——
  /// [actionFirstSeen]：action_id 到動作落地時間的對應表（含家族 rsi:家族名:日期）
  /// [citedTimeline]：lesson_cited 筆的 created_at 清單
  /// 回傳「動作落地之後再也沒有任何引用筆」的家族清單
  /// （且該家族至少有一個滿 $slowLoopStagnantDreams 天以上的動作＝樣本存在）。
  static List<String> stagnantLessonFamilies({
    required Map<String, DateTime> actionFirstSeen,
    required List<DateTime> citedTimeline,
    required DateTime now,
    int stagnantDays = 7,
  }) {
    final lastCited = citedTimeline.isEmpty
        ? null
        : citedTimeline.reduce((a, b) => a.isAfter(b) ? a : b);
    final families = <String>{};
    for (final e in actionFirstSeen.entries) {
      final parts = e.key.split(':');
      if (parts.length < 3 || parts.first != 'rsi') continue;
      final fam = parts[1];
      if (fam.endsWith('x')) continue; // 純銷帳家族（toolfailx 等）非行為動作
      if (now.difference(e.value).inDays < stagnantDays) continue; // 樣本未滿
      // 該動作落地之後有無引用筆？有＝有回應，不算停滯
      final responded =
          lastCited != null && lastCited.isAfter(e.value);
      if (!responded) families.add(fam);
    }
    return families.toList()..sort();
  }
}
