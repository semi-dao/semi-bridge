// [小葵 2026-12-28 時間炸彈修] 原測試 now 固定 2026-11-27，但 LifeTreeStore.activeLessons()
// 用 DateTime.now() 當 7 天窗口 cutoff、backdate() 也用真實 now——測試寫的當天綠，
// 7 天後必紅（兩個時鐘不同步）。改 T0=今天 21:00（避開夢窗）讓兩邊時鐘一致。
// growth_ledger_test.dart
// [RSI P1+P2 2026-11-27] GrowthLedger 匯流／消化引擎／遞迴指標／降權回歸鎖。
//
// 驗收病例（寫死在第③組測試）：2026-11-27 18:50-18:58 第六輪——
// agent 工具呼叫格式失敗 3/6 次（actionTrail 有 tool:"工具名稱" ok:false，
// conversations.json conv 1795751113331）。斷言：
//   ①格式失敗事件 emit 進 growth_ledger kind=tool_format_failure（P1 emit）
//   ②消化引擎把它組成教訓卡（含『格式失敗→引擎會附範例重試』行為提示）
//     進 activeLessons 候選（P2 消化）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/services/causal/causal_fork_service.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';
import 'package:bridge_app/services/growth/growth_engine.dart';
import 'package:bridge_app/services/growth/growth_ledger.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';

void main() {
  late Directory tmp;
  late String dbPath;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('growth_ledger');
    dbPath = '${tmp.path}/causal_ledger.db';
    LifeTreeStore.dbPathOverride = dbPath; // 同庫（與真環境同規）
    GrowthLedger.dbPathOverride = dbPath;
    CausalLedger.instance.resetForTest();
    await CausalLedger.instance.initialize(dbPath: dbPath);
    await GrowthLedger.instance.initialize(dbPath: dbPath);
  });

  tearDown(() {
    GrowthEngine.stallDaysReader = null;
    CausalForkService.onForkRecorded = null;
    GrowthLedger.instance.resetForTest();
    CausalLedger.instance.resetForTest();
    LifeTreeStore.instance.dispose();
    LifeTreeStore.dbPathOverride = null;
    GrowthLedger.dbPathOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  // 直接把 growth_ledger 某筆往回推 N 天（7 天回看路的時間機器）
  void backdate(String kind, int days) {
    final db = sqlite3.open(dbPath);
    db.execute(
        'UPDATE growth_ledger SET created_at = ? WHERE kind = ?',
        [DateTime.now()
            .subtract(Duration(days: days))
            .toIso8601String(), kind]);
    db.close();
  }

  // ─────────────────────────────────────────────
  // ① emit／佇列
  // ─────────────────────────────────────────────
  group('GrowthLedger emit／佇列', () {
    test('emit → undigested 佇列 → markDigested 銷帳＋綁 action_id', () {
      GrowthLedger.instance.emit(
          sourceOrgan: 'test', kind: 'tool_failure', payload: {'tool': 'x'});
      var rows = GrowthLedger.instance.undigested(kind: 'tool_failure');
      expect(rows.length, 1);
      expect(rows.single.origin, 'real'); // 資料衛生預設=真實互動
      GrowthLedger.instance.markDigested([rows.single.id],
          actionId: 'rsi:test:20261127');
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure'), isEmpty);
      final acted = GrowthLedger.instance.actionFirstSeen();
      expect(acted.containsKey('rsi:test:20261127'), isTrue);
    });

    test('emit fail-open：未啟用（db=null）時 no-op 不炸呼叫端', () {
      GrowthLedger.instance.resetForTest(); // 模擬 ledger 掛了
      GrowthLedger.instance.emit(sourceOrgan: 'test', kind: 'x'); // 不 throw
      GrowthLedger.instance
          .emit(sourceOrgan: 'test', kind: 'x', actionId: 'a');
      // 呼叫端活著＝通過
    });

    test('origin 分流標記（v1.1 修訂3 資料衛生）', () {
      GrowthLedger.instance
          .emit(sourceOrgan: 'growth_engine', kind: 'action_metric',
              origin: 'self');
      final rows = GrowthLedger.instance.undigested(kind: 'action_metric');
      expect(rows.single.origin, 'self');
    });

    test('countSince 7 天窗口計數', () {
      GrowthLedger.instance
          .emit(sourceOrgan: 'prompt_builder', kind: 'lesson_cited');
      GrowthLedger.instance
          .emit(sourceOrgan: 'native_agent_loop', kind: 'lesson_cited');
      expect(GrowthLedger.instance.countSince(kind: 'lesson_cited'), 2);
      expect(GrowthLedger.instance.countSince(kind: 'nonexistent'), 0);
      backdate('lesson_cited', 9); // 推回 9 天 → 窗口外
      expect(GrowthLedger.instance.countSince(kind: 'lesson_cited'), 0);
    });
  });

  // ─────────────────────────────────────────────
  // ② 四器官順路 emit（record() 通用攔截，不動 agent_loop 本體）
  // ─────────────────────────────────────────────
  group('P1 四器官順路 emit', () {
    test('【驗收病例①】tool:"工具名稱" 失敗 → kind=tool_format_failure', () {
      // 第六輪病例重現：工具名是欄位標題（非任何註冊工具）、ok:false
      CausalLedger.instance.record(CausalEntry(
        toolName: '工具名稱',
        intervention: '(無參數)',
        contextDigest: '第六輪 18:50-18:58 格式崩潰',
        observedOutcome: '[失敗] 工具「工具名稱」不存在',
        success: false,
        at: DateTime.now(),
      ));
      final rows =
          GrowthLedger.instance.undigested(kind: 'tool_format_failure');
      expect(rows.length, 1);
      expect(rows.single.sourceOrgan, 'causal_ledger');
      expect(rows.single.payload['tool'], '工具名稱');
    });

    test('合法工具名失敗 → tool_failure（不是格式失敗）', () {
      CausalLedger.instance.record(CausalEntry(
        toolName: 'canvas_add_node',
        intervention: 'do: x',
        contextDigest: '一般失敗',
        observedOutcome: '[失敗] boom',
        success: false,
        at: DateTime.now(),
      ));
      expect(
          GrowthLedger.instance.undigested(kind: 'tool_failure').length, 1);
      expect(GrowthLedger.instance
          .undigested(kind: 'tool_format_failure'), isEmpty);
    });

    test('成功筆不 emit（成敗資料裡只有失敗是教訓素材）', () {
      CausalLedger.instance.record(CausalEntry(
        toolName: 'canvas_add_node',
        intervention: 'do: ok',
        contextDigest: 'x',
        observedOutcome: '[成功] done',
        success: true,
        at: DateTime.now(),
      ));
      expect(GrowthLedger.instance.undigested(), isEmpty);
    });

    test('causal_fork 專屬路 emit（record 通用攔截刻意排除）', () async {
      final world = {'nodes': <Map<String, dynamic>>[]};
      await CausalForkService.instance.run(
        intervention: 'do: fork emit test',
        baselineDescription: 'P1 fork emit',
        getState: () async => world,
        intervene: () async => {
          'nodes': [
            ...world['nodes'] as List,
            {'id': 'p1'}
          ]
        },
        restore: (_) async {},
      );
      final rows = GrowthLedger.instance.undigested(kind: 'fork');
      expect(rows.length, 1);
      expect(rows.single.sourceOrgan, 'causal_fork');
      // 通用攔截未把 fork 誤記成 tool_failure
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure'), isEmpty);
    });

    test('格式失敗偵測純函式：snake_case 之外的名字都算崩潰', () {
      expect(looksLikeToolCallFormatFailure('工具名稱'), isTrue);
      expect(looksLikeToolCallFormatFailure('canvas_add_node'), isFalse);
      expect(looksLikeToolCallFormatFailure('read_source_file'), isFalse);
      expect(looksLikeToolCallFormatFailure('Tool Name'), isTrue);
      expect(looksLikeToolCallFormatFailure(''), isTrue);
    });
  });

  // ─────────────────────────────────────────────
  // ③ 消化引擎（掛心跳 tick 的四條路）
  // ─────────────────────────────────────────────
  group('P2 消化引擎', () {
    test('【驗收病例②】3 筆格式失敗 → 教訓卡入 activeLessons 候選', () {
      for (var i = 0; i < 3; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: '(無參數)',
          contextDigest: '第六輪第$i次',
          observedOutcome: '[失敗] 工具「工具名稱」不存在',
          success: false,
          at: DateTime.now(),
        ));
      }
      final actions =
          GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(actions, greaterThan(0));
      // 教訓卡進 activeLessons（decision=maintain 自動裁決入候補）
      final lessons = LifeTreeStore.instance.activeLessons();
      final fmt = lessons.where((d) => d.conclusion.contains('格式失敗'));
      expect(fmt, isNotEmpty,
          reason: '消化引擎必須把格式失敗素材組成教訓卡入 activeLessons');
      expect(fmt.first.conclusion, contains('範例重試'),
          reason: '教訓含行為提示『格式失敗→引擎會附範例重試』');
      // 銷帳＋綁 action_id（遞迴降權單位）
      expect(GrowthLedger.instance
          .undigested(kind: 'tool_format_failure'), isEmpty);
      expect(GrowthLedger.instance.actionFirstSeen().keys
          .any((a) => a.contains(':toolfmt:')), isTrue);
    });

    test('未達門檻（<3 筆）不發卡——續等下批素材', () {
      CausalLedger.instance.record(CausalEntry(
        toolName: '工具名稱',
        intervention: 'x',
        contextDigest: 'x',
        observedOutcome: '[失敗] x',
        success: false,
        at: DateTime.now(),
      ));
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(LifeTreeStore.instance.recentDreams(limit: 50)
          .where((d) => d.conclusion.contains('格式失敗')), isEmpty);
      // 素材保留在佇列（沒銷帳）
      expect(GrowthLedger.instance
          .undigested(kind: 'tool_format_failure').length, 1);
    });

    test('同教訓不重複長卡（修訂5 查重）：第二批只銷帳', () {
      for (var i = 0; i < 6; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: 'x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(hours: 1)));
      final cards = LifeTreeStore.instance
          .recentDreams(limit: 50)
          .where((d) => d.conclusion.contains('格式失敗'));
      expect(cards.length, 1, reason: '查重命中→不重複長卡');
      expect(GrowthLedger.instance
          .undigested(kind: 'tool_format_failure'), isEmpty);
    });

    test('消化①fork 佇列：鏡像復用 P0＋銷帳', () async {
      final world = {'nodes': <Map<String, dynamic>>[]};
      await CausalForkService.instance.run(
        intervention: 'do: digest fork',
        baselineDescription: 'P2 消化①',
        getState: () async => world,
        intervene: () async => {
          'nodes': [
            ...world['nodes'] as List,
            {'id': 'd1'}
          ]
        },
        restore: (_) async {},
      );
      // run() 的 onForkRecorded 未掛（測試環境）→ 鏡像尚未發生
      expect(LifeTreeStore.instance.snapshot()['thoughtBranches'], 0);
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(LifeTreeStore.instance.snapshot()['thoughtBranches'], 1,
          reason: 'digestTick 復用 P0 鏡像邏輯把 fork 帳長枝');
      expect(GrowthLedger.instance.undigested(kind: 'fork'), isEmpty);
    });

    test('消化③紅旗停帳 >7 天 → forced_scan 每日一次', () {
      GrowthEngine.stallDaysReader = () => 22; // 22 天停帳懸案重現
      expect(GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0))),
          greaterThan(0));
      final scans = GrowthLedger.instance.undigested(kind: 'forced_scan');
      expect(scans.length, 1);
      expect(scans.single.payload['stall_days'], 22);
      // 同日再 tick → 不重複掃描
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(minutes: 30)));
      expect(GrowthLedger.instance.undigested(kind: 'forced_scan').length, 1);
    });

    test('停帳 ≤7 天不觸發強制掃描', () {
      GrowthEngine.stallDaysReader = () => 3;
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(GrowthLedger.instance.undigested(kind: 'forced_scan'), isEmpty);
    });

    test('夢窗（02:00-05:00）跳過寫入路——地雷④錯開夢境資源', () {
      for (var i = 0; i < 3; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: 'x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      expect(GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(hours: 6))),
          0);
      expect(GrowthLedger.instance
          .undigested(kind: 'tool_format_failure').length, 3,
          reason: '夢窗內不消化（素材保留，醒來再處理）');
    });
  });

  // ─────────────────────────────────────────────
  // ④ 遞迴降權（Task 2.3）
  // ─────────────────────────────────────────────
  group('P2 遞迴降權', () {
    test('動作滿 7 天指標不動 → action_demoted（一次，冪等）', () {
      // 造一個消化②動作落地（含 action_metric 快照）
      for (var i = 0; i < 3; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: 'x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      // 時間機器：把該動作全部帳推回 8 天前
      backdate('action_metric', 8);
      backdate('tool_format_failure', 8);
      // 指標不動（無新枝產生）→ 降權
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(days: 8)));
      final demoted = GrowthLedger.instance.demotedActions();
      expect(demoted.any((a) => a.contains(':toolfmt:')), isTrue);
      // 冪等：再掃一次不重複降權
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(days: 9)));
      expect(
          GrowthLedger.instance
              .undigested(kind: 'action_demoted')
              .where((r) => r.kind == 'action_demoted')
              .length,
          1);
    });

    test('降權後家族暂停消化；新素材=重新授權', () {
      // 手動造一條 toolfmt 降權筆（action_id 帶家族段）
      GrowthLedger.instance.emit(
        sourceOrgan: 'growth_engine',
        kind: 'action_demoted',
        payload: {'metric': 'tree.new_branch'},
        actionId: 'rsi:toolfmt:20261120',
      );
      // 無新素材→消化②暫停：先塞 3 筆失敗又被銷帳才能驗證跳過，
      // 这里直接驗證「有未消化素材→重新授權發卡」：
      for (var i = 0; i < 3; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: 'x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(
          LifeTreeStore.instance
              .recentDreams(limit: 50)
              .where((d) => d.conclusion.contains('格式失敗')),
          isNotEmpty,
          reason: '降權後出現新素材→重新授權（降權不永遠閉嘴）');
    });

    test('指標移動（有新枝）→ 不降權', () {
      for (var i = 0; i < 3; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: '工具名稱',
          intervention: 'x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      backdate('action_metric', 8);
      backdate('tool_format_failure', 8);
      // 動作之後長了新枝（教訓真的改變行為）
      LifeTreeStore.instance.addThoughtBranch(LifeTreeThoughtBranch(
        ledgerId: 0,
        thought: '動作之後自己長出的新枝',
        createdAt: DateTime.now(),
      ));
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(days: 8)));
      expect(GrowthLedger.instance.demotedActions().where((a) => a.contains(':toolfmt:')),
          isEmpty,
          reason: '指標移動＝改進有效，不降權');
    });
  });

  // ─────────────────────────────────────────────
  // ⑤ 消化缺口修補（2026-11-28 病歷：growth_ledger 19 筆 tool_failure
  //    無人認領——第九/十輪 canvas_add_diagram/context_recall/slot_invoke/
  //    canvas_update_node 連環失敗 + 1 筆 dream_card 無消化路）
  // ─────────────────────────────────────────────
  group('消化缺口：tool_failure／dream_card 認領', () {
    test('【驗收病例】同工具 7 天內失敗 5 次 → 教訓卡入候補＋銷帳', () {
      // 第九輪病例重現：canvas_add_diagram 連環失敗 5 次（合法工具名，
      // 走 tool_failure 不是 tool_format_failure）
      for (var i = 0; i < 5; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: 'canvas_add_diagram',
          intervention: 'do: 畫圖 $i',
          contextDigest: '第九輪連環撞牆 $i',
          observedOutcome: '[失敗] canvas not ready',
          success: false,
          at: DateTime.now(),
        ));
      }
      final actions =
          GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(actions, greaterThan(0));
      final lessons = LifeTreeStore.instance.activeLessons();
      final tf = lessons.where((d) => d.conclusion.contains('工具連續失敗'));
      expect(tf, isNotEmpty,
          reason: 'tool_failure 連環撞牆必須組成教訓卡入 activeLessons');
      expect(tf.first.conclusion, contains('換替代路'),
          reason: '教訓含行為提示（先查 ready/參數→重試→連環撞牆換替代路）');
      expect(tf.first.sourceClues.any((c) => c.contains('canvas_add_diagram')),
          isTrue,
          reason: 'sourceClues 附客觀筆數與工具名');
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure'), isEmpty,
          reason: '達門檻筆全部銷帳');
      expect(GrowthLedger.instance.actionFirstSeen().keys
          .any((a) => a.contains(':toolfail:')), isTrue);
    });

    test('未達門檻＋超過 7 天 → 只銷帳不發卡（防佇列膨脹）', () {
      for (var i = 0; i < 2; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: 'context_recall',
          intervention: 'do: 召回 $i',
          contextDigest: '過期舊帳 $i',
          observedOutcome: '[失敗] timeout',
          success: false,
          at: DateTime.now(),
        ));
      }
      backdate('tool_failure', 8); // 時間機器：推回 8 天前（過期）
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(days: 8)));
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure'), isEmpty,
          reason: '過期筆必須銷帳——佇列不無限膨脹');
      expect(
          LifeTreeStore.instance
              .recentDreams(limit: 50)
              .where((d) => d.conclusion.contains('工具連續失敗')),
          isEmpty,
          reason: '未達門檻的過期舊筆只銷帳，不發卡');
    });

    test('7 天內未達門檻：留佇列續等下批素材（同消化②語意）', () {
      CausalLedger.instance.record(CausalEntry(
        toolName: 'slot_invoke',
        intervention: 'do: x',
        contextDigest: 'x',
        observedOutcome: '[失敗] x',
        success: false,
        at: DateTime.now(),
      ));
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure').length, 1,
          reason: '未過期未達門檻→續等（不能誤銷）');
    });

    test('dream_card 筆：流程記帳直接銷帳（夢卡本體已入 LifeTree）', () {
      // dream_scheduler 的 dream_card emit 是四器官匯流流程存檔——
      // 補的是消化端銷帳路，emit 保留（方案②取捨：不刪 emit）
      GrowthLedger.instance.emit(
        sourceOrgan: 'dream_scheduler',
        sourceRef: 'dream-session-test',
        kind: 'dream_card',
        payload: {'conclusions': 2},
      );
      GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)));
      expect(GrowthLedger.instance.undigested(kind: 'dream_card'), isEmpty,
          reason: 'dream_card 有消化路了（⑥流程銷帳）');
      expect(GrowthLedger.instance.actionFirstSeen().keys
          .any((a) => a.contains(':dreamcard:')), isTrue);
    });

    test('夢窗（02:00-05:00）新路行為不變——tool_failure/dream_card 都不消化',
        () {
      for (var i = 0; i < 5; i++) {
        CausalLedger.instance.record(CausalEntry(
          toolName: 'canvas_update_node',
          intervention: 'do: x',
          contextDigest: 'x',
          observedOutcome: '[失敗]',
          success: false,
          at: DateTime.now(),
        ));
      }
      GrowthLedger.instance.emit(
          sourceOrgan: 'dream_scheduler', kind: 'dream_card',
          payload: {'conclusions': 1});
      expect(GrowthEngine.instance.digestTick(now: (DateTime.now().copyWith(hour: 21, minute: 0, second: 0)).add(const Duration(hours: 6))),
          0);
      expect(GrowthLedger.instance.undigested(kind: 'tool_failure').length, 5,
          reason: '夢窗內不消化（地雷④行為對新路同樣生效）');
      expect(GrowthLedger.instance.undigested(kind: 'dream_card').length, 1);
    });
  });
}
